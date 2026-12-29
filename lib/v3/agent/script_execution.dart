import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter_agent_harness/harness.dart';

import 'script_proposal.dart';

const scriptTool = 'run_written_script';

// This is fixed host code. Never interpolate provider arguments into the
// loader or expose the script body in process arguments. Check the bytes in
// the interpreter too: a pathname can change after the last host check.
const _loader = r'''
import hashlib, os, stat, sys
path, expected, size = sys.argv[1:]
parts = path.split('/')
directory = os.open('.', os.O_RDONLY | os.O_DIRECTORY)
for part in parts[:-1]:
    child = os.open(part, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=directory)
    os.close(directory)
    directory = child
fd = os.open(parts[-1], os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=directory)
os.close(directory)
with os.fdopen(fd, 'rb') as source:
    if not stat.S_ISREG(os.fstat(source.fileno()).st_mode):
        sys.exit('scriptVersionMismatch')
    snapshot = source.read(int(size) + 1)
if len(snapshot) != int(size) or hashlib.sha256(snapshot).hexdigest() != expected:
    sys.exit('scriptVersionMismatch')
sys.argv = [path]
exec(compile(snapshot, path, 'exec'), {'__name__': '__main__', '__file__': path})
''';

/// One instance per submit. Reconstruct only the active journal batch on
/// resume. Provider identifiers, previous responses and paths are not keys.
class ScriptExecution {
  ScriptExecution(this.history, this.request, this.root);
  final Transcript history;
  final String request, root;
  String? _session, _run;
  final _sources = <String, ScriptDraft>{};
  final _slots = <String, String>{};
  final _written = <String>{};

  void observe(Json event) {
    if (event['type'] == 'runStarted' || event['type'] == 'runResumed') {
      if (event['requestId'] != request ||
          event['sessionId'] != history.events.first['sessionId'] ||
          event['type'] == 'runResumed' &&
              event['runId'] != history.pause?['runId']) {
        throw StateError('脚本会话已变更');
      }
      _session = event['sessionId'];
      _run = event['runId'];
      if (event['type'] == 'runResumed') history.events.forEach(_record);
    }
    _record(event);
  }

  Map<String, List<String>> bind(ToolCallBatch batch) {
    if (batch.sessionId != _session || batch.runId != _run) {
      throw StateError('脚本批次已变更');
    }
    return ScriptPlan.validate(batch.calls).bindings;
  }

  void _record(Json row) {
    if (row['sessionId'] != _session || row['runId'] != _run) return;
    if (row['type'] == 'modelResponded' && row['purpose'] != 'compaction') {
      _sources.clear();
      _slots.clear();
      _written.clear();
      final edges = row['successDependencies'];
      final calls = row['calls'];
      if (edges is! Map || edges.isEmpty || calls is! List) return;
      final views = <ScriptCall>[];
      for (final call in calls) {
        views.add((
          toolCallId: call['toolCallId'] as String,
          name: call['name'] as String,
          arguments: call['arguments'] as Json,
          argumentsRedacted:
              call['argumentsRedacted'] == true ||
              call['argumentsError'] != null ||
              call['name'] == 'write_file' && call['localFile'] != true,
        ));
      }
      final plan = ScriptPlan.validate(views);
      for (final call in views.where((c) => c.name == scriptTool)) {
        final draft = plan.inputs[call.toolCallId];
        if (draft == null) continue;
        if (edges[call.toolCallId] case [
          final source,
        ] when source == draft.callId) {
          _sources[call.toolCallId] = draft;
          _slots[call.toolCallId] = call.arguments['scriptInput']['slot'];
        }
      }
    }
    if (row['type'] == 'toolFinished' && row['name'] == 'write_file') {
      for (final entry in _sources.entries) {
        final d = entry.value;
        if (d.callId != row['toolCallId']) continue;
        _written.remove(entry.key);
        if (row['result']?['status'] == 'ok' &&
            row['result']?['version'] == d.version &&
            row['argumentsRedacted'] != true &&
            row['arguments'] is Json &&
            mapEquals(row['arguments'] as Json, {
              'path': d.path,
              'content': d.content,
              'outputSlot': _slots[entry.key],
              if (d.expectedVersion != null)
                'expectedVersion': d.expectedVersion,
            })) {
          _written.add(entry.key);
        }
      }
    }
  }

  Tool? register(HarnessPolicy gate, bool Function() allowed) {
    final write = gate.tools['write_file'];
    final command = gate.tools['run_command'];
    final reader = gate.tools['read_file'];
    if (!allowed() ||
        !gate.commandsAvailable ||
        reader == null ||
        command == null ||
        write == null ||
        write.workspaceRoot != root ||
        gate.fileRoot != root) {
      return null;
    }
    write.schema['properties']['outputSlot'] = {
      'type': 'string',
      'description':
          'Optional unique Python output slot for run_written_script in this batch.',
    };

    ({CapabilityResource resource, Json launch}) resolve(
      Json args, [
      ToolContext? context,
    ]) {
      if (!allowed()) throw ToolFailure('scriptDisabled');
      final ref = args['scriptInput'];
      if (args.length != 1 ||
          ref is! Map ||
          ref.length != 2 ||
          ref['kind'] != 'writeResult.v1' ||
          ref['slot'] is! String) {
        throw ToolFailure('invalidScriptInput');
      }
      final invocation = context?.invocation;
      if (context != null &&
          (invocation == null ||
              invocation.sessionId != _session ||
              invocation.runId != _run ||
              invocation.workspace != root)) {
        throw ToolFailure('scriptIdentityMismatch');
      }
      final id =
          invocation?.toolCallId ??
          _written.where((id) => _slots[id] == ref['slot']).firstOrNull;
      final draft = _sources[id];
      if (draft == null ||
          !_written.contains(id) ||
          _slots[id] != ref['slot']) {
        throw ToolFailure('missingWriteReceipt');
      }
      final size = utf8.encode(draft.content).length;
      final launch = <String, dynamic>{
        'executable': 'python3',
        'args': [
          '-I',
          '-S',
          '-B',
          '-c',
          _loader,
          draft.path,
          draft.version,
          '$size',
        ],
      };
      final target = gate.decision('run_command', command, launch);
      final resolved = target['resource'];
      if (target['verdict'] == 'deny' ||
          resolved is! Json ||
          resolved['blocked'] == true ||
          resolved['local'] == true ||
          resolved['kind'] != 'command') {
        throw ToolFailure('scriptDenied');
      }
      final read = gate.decision('read_file', reader, {'path': draft.path});
      if (read['verdict'] == 'deny') throw ToolFailure('scriptDenied');
      try {
        final path = gate.workspace.resolve(draft.path);
        if (FileSystemEntity.typeSync(path, followLinks: false) !=
                FileSystemEntityType.file ||
            File(path).lengthSync() != size ||
            gate.workspace.observe(draft.path) != draft.version) {
          throw ToolFailure('scriptVersionMismatch');
        }
      } on FileSystemException {
        throw ToolFailure('scriptVersionMismatch');
      } on ArgumentError {
        throw ToolFailure('scriptVersionMismatch');
      }
      final resource = CapabilityResource(
        'written:${draft.callId}',
        draft.version,
        requiresApproval: true,
        readPath: draft.path,
        command: resolved,
        launchPreview: {
          'path': draft.path,
          'version': draft.version,
          ...launch,
        },
      );
      if (context != null && !mapEquals(context.resource, resource.toJson())) {
        throw ToolFailure('scriptIdentityMismatch');
      }
      return (resource: resource, launch: launch);
    }

    return Tool(
      (_) => throw ToolFailure('scriptContextRequired'),
      meta: const ToolMeta(
        scriptTool,
        '1.0.0',
        SideEffect.exec,
        resourceKind: 'capability',
      ),
      schema: const {
        'type': 'object',
        'description':
            'Run exactly the Python output of a preceding write_file in this batch. Requires separate approval.',
        'additionalProperties': false,
        'required': ['scriptInput'],
        'properties': {
          'scriptInput': {
            'type': 'object',
            'additionalProperties': false,
            'required': ['kind', 'slot'],
            'properties': {
              'kind': {
                'type': 'string',
                'enum': ['writeResult.v1'],
              },
              'slot': {'type': 'string'},
            },
          },
        },
      },
      resolveCapability: (args) => resolve(args).resource,
      prepare: (args, ctx) {
        resolve(args, ctx);
      },
      start: (args, ctx) async {
        final checked = resolve(args, ctx);
        final outcome = await gate.commands.run(
          checked.launch,
          ToolContext(
            ctx.cancellation,
            ctx.emit,
            checked.resource.command,
            ctx.effectiveTimeoutMs,
            ctx.invocation,
          ),
        );
        if (outcome['status'] == 'ok' && outcome['exitCode'] != 0) {
          return {...outcome, 'status': 'failed'};
        }
        return outcome;
      },
    );
  }
}
