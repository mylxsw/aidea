import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:aidea_design/reasoning.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:flutter_agent_harness/harness.dart';
import '../models/router.dart';
import 'retry.dart';

typedef Message = ({String runId, String role, String text});
typedef Artifact = ({String path, String operation, String summary});
typedef ArtifactVersion = ({
  String hash,
  String body,
  String? runId,
  int sequence,
});
const previewLimit = 256 * 1024;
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
  TimelineEntry(Json row, {this.sequence = 0}) : data = freezeEvent(row);
  final int sequence;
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

String taskIntentSummary(String prompt) {
  final sentence = prompt
      .split(RegExp(r'[\r\n。！？!?]'))
      .map((part) => part.trim())
      .firstWhere((part) => part.isNotEmpty, orElse: () => '');
  final intent = sentence.replaceFirst(RegExp(r'^(请帮我|帮我|请你|麻烦你|请)\s*'), '');
  if (intent.isEmpty) return '处理请求';
  final characters = intent.characters;
  return characters.length > 42 ? '${characters.take(42)}…' : intent;
}

String toolDisplayName(String? name) => switch (name) {
  'write_file' || 'files.write' => '写入文件',
  'edit_file' || 'files.edit' => '编辑文件',
  'delete_file' || 'files.delete' => '删除文件',
  'read_file' || 'files.read' => '读取文件',
  'list_dir' => '列出文件',
  'glob_files' => '按模式查找文件',
  'search_text' => '搜索文本',
  'run_code' || 'execute_code' || 'code.execute' => '代码执行',
  'run_command' || 'run_shell' || 'shell.run' => '终端命令',
  'mcp_discover' => '获取工具列表',
  'mcp_call' => '调用外部工具',
  'ask_user' => '询问用户',
  'schedule_create' => '创建本机定时任务',
  _ => '调用工具',
};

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
  final _versions = <String, List<ArtifactVersion>>{};
  List<ArtifactVersion> versions(String path) =>
      List.unmodifiable(_versions[path] ?? const <ArtifactVersion>[]);

  // Only trust complete journal text whose bytes match the tool receipt.
  // A ranged read, redaction or approximate edit is not a restorable version.
  void _remember(TimelineEntry entry, String path, Map result) {
    final hash = result['version'];
    if (hash is! String || hash.length != 64) return;
    final history = _versions[path] ??= [];
    final prior = history.lastOrNull;
    final args = entry.data['arguments'];
    var body = entry.tool == 'read_file' ? result['content'] : args['content'];
    if (entry.tool == 'edit_file' && prior != null) {
      final old = args['oldText'], next = args['newText'];
      if (old is String && old.isNotEmpty && next is String) {
        final count = args['replaceAll'] == true
            ? old.allMatches(prior.body).length
            : 1;
        if (prior.body.length + count * (next.length - old.length) >
            previewLimit) {
          return;
        }
        body = args['replaceAll'] == true
            ? prior.body.replaceAll(old, next)
            : prior.body.replaceFirst(old, next);
      }
    }
    if (body is! String ||
        body.length > previewLimit ||
        body.contains('\x00')) {
      return;
    }
    final bytes = utf8.encode(body);
    if (bytes.length > previewLimit ||
        sha256.convert(bytes).toString() != hash) {
      return;
    }
    if (entry.tool == 'read_file' && prior?.hash == hash) return;
    history.add((
      hash: hash,
      body: body,
      runId: entry.runId,
      sequence: entry.sequence,
    ));
  }

  final _attempts = <String, Attempt>{};
  // Deltas never enter the journal. Retain completed thinking in this session only.
  final _started = <String, DateTime>{};
  final _levels = <String, AideaReasoning>{};
  AideaReasoning? levelOf(TimelineEntry e) => _levels[e.attemptId];
  final _thoughts = <String, Thought>{};
  final _runTimes = <String, DateTime>{};
  // Group activity by the first input without rewriting attempt IDs. Reply
  // edits and task history still target the attempt that produced the reply.
  final _inputs = <String, String>{};
  String inputRun(String run) => _inputs[run] ?? run;
  DateTime? runTime(String run) => _runTimes[inputRun(run)];
  Duration elapsed(String id) =>
      DateTime.now().difference(_started[id] ?? DateTime.now());
  Thought? thought(TimelineEntry event) => _thoughts[event.attemptId];

  // Usage events are cumulative snapshots. A partial update can omit either field.
  final _usage = <(String?, String), ({int input, int output})>{};
  int get inputTokens => _usage.values.fold(0, (n, u) => n + u.input);
  int get outputTokens => _usage.values.fold(0, (n, u) => n + u.output);
  String? _status, _error;
  bool hasCompletedReply(Transcript history, String runId) =>
      history.finishes[runId]?['status'] == 'completed' &&
      _messages.any((m) => m.runId == runId && m.role == 'assistant');

  bool replyUsedTools(Transcript history, String runId) => history.events.any(
    (e) =>
        e['runId'] is String &&
        inputRun(e['runId']) == inputRun(runId) &&
        (e['toolCallId'] != null ||
            const {
              'toolStarted',
              'toolFinished',
              'approvalRequested',
              'approvalDecided',
              'questionAsked',
            }.contains(e['type'])),
  );

  List<Message> get messages => List.unmodifiable(_messages);
  List<TimelineEntry> get timeline => List.unmodifiable(_timeline);
  Map<String, Artifact> get artifacts => Map.unmodifiable(_artifacts);
  Map<String, Attempt> get attempts => Map.unmodifiable(_attempts);
  String? get status => _status;
  String? get error => _error;

  final _deletedReplies = <String, String>{};
  String? deletedReply(String runId) => _deletedReplies[runId];

  String? replyBody(String runId) => _messages
      .where((message) => message.runId == runId && message.role == 'assistant')
      .lastOrNull
      ?.text;

  void _restoreEditedReplies(Transcript history) {
    _deletedReplies.clear();
    if (!history.events.any(
      (e) => const {
        'replyRegenerated',
        'replyDeleted',
        'replyRestored',
      }.contains(e['type']),
    )) {
      return;
    }
    _messages.clear();

    for (final turn in history.visibleTurns) {
      if (inputRun(turn.runId) == turn.runId) {
        _messages.add((
          runId: turn.runId,
          role: 'user',
          text: turn.userMessage,
        ));
      }
      if (turn.answer case final answer?) {
        _messages.add((runId: turn.runId, role: 'assistant', text: answer));
      }
      if (turn.deleteOperationId case final operation?) {
        _deletedReplies[inputRun(turn.runId)] = operation;
      }
    }
    for (final event in history.effectiveEvents) {
      if (event['type'] != 'replyRegenerated') continue;
      final runId = event['runId'] as String;
      final index = _timeline.indexWhere(
        (entry) =>
            entry.kind == TimelineKind.modelResponded && entry.runId == runId,
      );
      final binding = event['model'];
      Object? pair;
      if (binding is String) {
        try {
          pair = jsonDecode(binding);
        } on FormatException {
          // Hosts can also journal an unqualified model ID.
        }
      }
      final model = switch (pair) {
        [String provider, String id] ||
        [
          String provider,
          String id,
          String _,
        ] => {'provider': provider, 'model': id},
        _ => null,
      };
      _thoughts.removeWhere((_, thought) => thought.runId == runId);
      _timeline.removeWhere(
        (entry) =>
            entry.kind == TimelineKind.modelResponded && entry.runId == runId,
      );
      final replacement = TimelineEntry({
        ...event,
        'type': 'modelResponded',
        'model': model,
      }, sequence: event['sequence'] as int);
      _timeline.insert(index < 0 ? _timeline.length : index, replacement);
    }
  }

  void restore(Transcript history, {required bool official}) {
    _messages.clear();
    _timeline.clear();
    _inputs.clear();
    _started.clear();
    _usage.clear();
    _artifacts.clear();
    _versions.clear();
    _attempts.clear();
    _status = null;
    _error = null;
    for (final event in history.events) {
      _apply(event, official, restoring: true);
    }
    _restoreEditedReplies(history);
    final completed = _timeline
        .where((e) => e.kind == TimelineKind.modelResponded)
        .map((e) => e.attemptId)
        .toSet();
    _levels.removeWhere((id, _) => !completed.contains(id));
    _thoughts.removeWhere((id, _) => !completed.contains(id));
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
    final entry = TimelineEntry(e, sequence: _timeline.length);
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
      if (!restoring) _levels[id] = level;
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
        if (retryParent(e['requestId']) case final parent?) {
          _inputs[e['runId']] = inputRun(parent);
        } else {
          _messages.add((runId: e['runId'], role: 'user', text: e['message']));
        }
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
          _remember(entry, path, result);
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
