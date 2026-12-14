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

class Conversation extends ChangeNotifier {
  final _messages = <Message>[];
  final _timeline = <TimelineEntry>[];
  final _artifacts = <String, Artifact>{};
  final _attempts = <String, Attempt>{};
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
    _artifacts.clear();
    _attempts.clear();
    _status = null;
    _error = null;
    for (final event in history.events) {
      _apply(event, official);
    }
    if (_status == 'running') _status = 'interrupted';
    notifyListeners();
  }

  void accept(Json event, {required bool official}) {
    _apply(event, official);
    notifyListeners();
  }

  void _apply(Json e, bool official) {
    final id = e['attemptId'] as String?;
    final type = e['type'];
    if (type == 'thinkingDelta' || type == 'textDelta') {
      if (id == null) return;
      final old = _attempts[id] ?? (thinking: '', text: '');
      final String text = e['text'];
      _attempts[id] = (
        text: old.text + (type == 'textDelta' ? text : ''),
        thinking: old.thinking + (type == 'thinkingDelta' ? text : ''),
      );
      return;
    }
    _timeline.add(TimelineEntry(e));
    switch (type) {
      case 'runStarted':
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
