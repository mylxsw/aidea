import 'package:aidea_design/reasoning.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_agent_harness/harness.dart';
import '../models/router.dart';

typedef Message = ({String runId, String role, String text});
typedef Artifact = ({String path, String operation, String summary});
typedef Attempt = ({String text, String thinking});

Object? _freeze(Object? value) => switch (value) {
  Map m => Map<String, dynamic>.unmodifiable({
    for (final e in m.entries) e.key as String: _freeze(e.value),
  }),
  List l => List.unmodifiable(l.map(_freeze)),
  _ => value,
};
Json freezeEvent(Json event) => _freeze(event) as Json;

enum TimelineKind {
  runStarted,
  runResumed,
  runPaused,
  runFinished,
  toolStarted,
  approvalRequested,
  approvalDecided,
  toolFinished,
  modelUsageReported,
  modelResponded,
  modelAttemptFailed,
  modelAttemptAborted,
  questionAsked,
  questionAnswered,
  other,
}

/// Keep unknown events available as immutable evidence across Harness upgrades.
class TimelineEntry {
  TimelineEntry(Json row) : data = freezeEvent(row);
  final Json data;
  String get type => data['type'];
  TimelineKind get kind =>
      TimelineKind.values.asNameMap()[type] ?? TimelineKind.other;
  String? get attemptId => data['attemptId'];
  String? get runId => data['runId'];
  String? get tool => data['name'];
  String? get toolCallId => data['toolCallId'];
  int? get inputTokens => data['usage']?['inputTokens'];
  int? get outputTokens => data['usage']?['outputTokens'];
  DateTime? get at => DateTime.tryParse(data['at'] ?? '');
}

typedef Thought = ({
  String runId,
  String text,
  Duration elapsed,
  AideaReasoning level,
});

class Conversation extends ChangeNotifier {
  final _messages = <Message>[];
  final _timeline = <TimelineEntry>[];
  final _artifacts = <String, Artifact>{};
  final _attempts = <String, Attempt>{};
  // Deltas never enter the journal. Retain completed thinking in this session only.
  final _started = <String, DateTime>{};
  final _thoughts = <String, Thought>{};
  final _runTimes = <String, DateTime>{};
  DateTime? runTime(String run) => _runTimes[run];
  Duration elapsed(String id) =>
      DateTime.now().difference(_started[id] ?? DateTime.now());
  Thought? thought(TimelineEntry event) => _thoughts[event.attemptId];

  // Usage events are cumulative snapshots. A partial update can omit either field.
  final _usage = <(String?, String), ({int input, int output})>{};
  int get inputTokens => _usage.values.fold(0, (n, u) => n + u.input);
  int get outputTokens => _usage.values.fold(0, (n, u) => n + u.output);
  String? _status, _error;
  List<Message> get messages => List.unmodifiable(_messages);
  List<TimelineEntry> get timeline => List.unmodifiable(_timeline);
  Map<String, Artifact> get artifacts => Map.unmodifiable(_artifacts);
  Map<String, Attempt> get attempts => Map.unmodifiable(_attempts);
  String? get status => _status;
  String? get error => _error;

  void restore(Transcript history, {required bool official}) {
    _messages.clear();
    _timeline.clear();
    _started.clear();
    _usage.clear();
    _artifacts.clear();
    _attempts.clear();
    _status = null;
    _error = null;
    for (final event in history.events) {
      _apply(event, official, restoring: true);
    }
    _thoughts.removeWhere(
      (id, _) => !_timeline.any(
        (e) => e.kind == TimelineKind.modelResponded && e.attemptId == id,
      ),
    );
    if (_status == 'running') _status = 'interrupted';
    notifyListeners();
  }

  void accept(
    Json event, {
    required bool official,
    AideaReasoning level = AideaReasoning.off,
  }) {
    _apply(event, official, level: level);
    notifyListeners();
  }

  void _apply(
    Json e,
    bool official, {
    bool restoring = false,
    AideaReasoning level = AideaReasoning.off,
  }) {
    final id = e['attemptId'] as String?;
    final type = e['type'];
    if (type == 'thinkingDelta' || type == 'textDelta') {
      if (id == null) return;
      if (type == 'thinkingDelta') {
        _started.putIfAbsent(
          id,
          () => DateTime.tryParse(e['at'] ?? '') ?? DateTime.now(),
        );
      }
      final old = _attempts[id] ?? (thinking: '', text: '');
      final String text = e['text'];
      _attempts[id] = (
        text: old.text + (type == 'textDelta' ? text : ''),
        thinking: old.thinking + (type == 'thinkingDelta' ? text : ''),
      );
      return;
    }
    final entry = TimelineEntry(e);
    _timeline.add(entry);
    if (entry.kind == TimelineKind.modelUsageReported) {
      final key = (entry.runId, id ?? 'event-${_timeline.length}');
      final prior = _usage[key];
      _usage[key] = (
        input: entry.inputTokens ?? prior?.input ?? 0,
        output: entry.outputTokens ?? prior?.output ?? 0,
      );
    }
    if (type == 'modelResponded' && id != null && entry.runId != null) {
      final text = _attempts[id]?.thinking;
      if (text != null && text.isNotEmpty) {
        _thoughts[id] = (
          runId: entry.runId!,
          text: text,
          elapsed: elapsed(id),
          level: level,
        );
      }
    }
    if ([
      'modelResponded',
      'modelAttemptAborted',
      'modelAttemptFailed',
    ].contains(type)) {
      _started.remove(id);
    }
    switch (type) {
      case 'runStarted':
        if (entry.at != null) {
          _runTimes[e['runId']] = entry.at!;
        } else if (!restoring) {
          _runTimes.putIfAbsent(e['runId'], DateTime.now);
        }
        _messages.add((runId: e['runId'], role: 'user', text: e['message']));
        _status = 'running';
        _error = null;
      case 'runResumed':
        _status = 'running';
        _error = null;
      case 'runPaused':
        _status = 'paused';
        _attempts.clear();
      case 'runFinished':
        _status = e['status'];
        _attempts.clear();
        if (e['answer'] case final String answer) {
          _messages.add((runId: e['runId'], role: 'assistant', text: answer));
        }
      case 'modelAttemptFailed':
        _attempts.remove(id);
        if (e['disposition'] != 'retry') {
          _error = modelError(e['error'] ?? {}, official: official);
        }
      case 'modelAttemptAborted' || 'modelResponded':
        _attempts.remove(id);
      case 'toolFinished':
        final result = e['result'];
        final name = e['name'];
        final path = e['arguments']?['path'];
        if (path is String &&
            const {
              'read_file',
              'write_file',
              'edit_file',
              'delete_file',
            }.contains(name) &&
            result is Map &&
            (result['status'] == null || result['status'] == 'ok')) {
          _artifacts[path] = (
            path: path,
            operation: name,
            summary:
                (result['version'] ??
                        result['bytes'] ??
                        result['status'] ??
                        'ok')
                    .toString(),
          );
        }
    }
  }
}
