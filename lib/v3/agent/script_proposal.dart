import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Structural subset shared with the experimental Harness binder. The caller
/// supplies one trusted workspace batch with locally allocated IDs. Never pass
/// provider IDs, previous batches or user text here.
typedef ScriptCall = ({
  String toolCallId,
  String name,
  Map<String, dynamic> arguments,
  bool argumentsRedacted,
});

typedef ScriptDraft = ({
  String callId,
  String path,
  String content,
  String version,
  String? expectedVersion,
});

final _slot = RegExp(r'^[A-Za-z][A-Za-z0-9_-]{0,63}$');
final _version = RegExp(r'^[a-f0-9]{64}$');
final _unsafePath = RegExp(r'[\\:\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]');

ScriptDraft? _draft(ScriptCall call) {
  final args = call.arguments;
  final path = args['path'];
  final content = args['content'];
  final expected = args['expectedVersion'];
  if (call.name != 'write_file' ||
      call.argumentsRedacted ||
      args.keys.any(
        (k) => !const {
          'path',
          'content',
          'expectedVersion',
          'outputSlot',
        }.contains(k),
      ) ||
      path is! String ||
      !path.endsWith('.py') ||
      _unsafePath.hasMatch(path) ||
      path
          .split('/')
          .any((s) => s.isEmpty || s == '.' || s == '..' || s.trim() != s) ||
      content is! String ||
      content.isEmpty ||
      content.contains('\x00') ||
      args.containsKey('expectedVersion') &&
          (expected is! String || !_version.hasMatch(expected))) {
    return null;
  }
  final bytes = utf8.encode(content);
  if (utf8.decode(bytes) != content) return null;
  return (
    callId: call.toolCallId,
    path: path,
    content: content,
    version: sha256.convert(bytes).toString(),
    expectedVersion: expected as String?,
  );
}

/// Proposal only. A successful dependency still requires an executor that
/// checks the receipt and consumes these exact bytes under normal approval.
class ScriptPlan {
  ScriptPlan._(this.inputs, this.invalid);
  final Map<String, ScriptDraft> inputs;
  final Set<String> invalid;

  // Harness rejects self references on admission and persists them as null
  // (invalidDependency). Omitting an invalid consumer would allow dispatch.
  Map<String, List<String>> get bindings => {
    for (final e in inputs.entries) e.key: [e.value.callId],
    for (final id in invalid) id: [id],
  };

  factory ScriptPlan.validate(List<ScriptCall> calls) {
    final producers = <String, int?>{};
    final ids = <String>{};
    for (final (index, call) in calls.indexed) {
      if (call.toolCallId.isEmpty || !ids.add(call.toolCallId)) {
        throw const FormatException('Invalid local call identity');
      }
      final slot = call.arguments['outputSlot'];
      if (slot is String && _slot.hasMatch(slot)) {
        producers[slot] = producers.containsKey(slot) ? null : index;
      }
    }
    final inputs = <String, ScriptDraft>{};
    final invalid = <String>{};
    for (final (index, call) in calls.indexed) {
      final args = call.arguments;
      if (call.name != 'run_written_script' &&
          (call.name != 'run_command' || !args.containsKey('scriptInput'))) {
        continue;
      }
      final ref = args['scriptInput'];
      if (!call.argumentsRedacted &&
          args.length == 1 &&
          ref is Map &&
          ref.length == 2 &&
          ref['kind'] == 'writeResult.v1' &&
          ref['slot'] is String) {
        final source = producers[ref['slot']];
        if (source != null && source < index) {
          final draft = _draft(calls[source]);
          if (draft != null) {
            inputs[call.toolCallId] = draft;
            continue;
          }
        }
      }
      invalid.add(call.toolCallId);
    }
    return ScriptPlan._(Map.unmodifiable(inputs), Set.unmodifiable(invalid));
  }
}
