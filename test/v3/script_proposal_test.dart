import 'dart:convert';

import 'package:askaide/v3/agent/projection.dart';
import 'package:askaide/v3/agent/script_proposal.dart';
import 'package:askaide/v3/ui/desktop.dart' show taskSteps;
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

ScriptCall call(
  String id,
  String name,
  Map<String, dynamic> args, {
  bool redacted = false,
}) =>
    (toolCallId: id, name: name, arguments: args, argumentsRedacted: redacted);

const write = {
  'path': 'photos.py',
  'outputSlot': 'photos',
  'content': 'print("照片")',
};
const run = {
  'scriptInput': {'slot': 'photos', 'kind': 'writeResult.v1'},
};
final a = call('a', 'write_file', write);
final b = call('b', 'run_command', run);
final c = call('c', 'write_file', {'path': 'photos.py', 'content': 'previous'});

TimelineEntry event(String type, Map<String, dynamic> fields) =>
    TimelineEntry({'type': type, 'sessionId': 's', 'runId': 'r', ...fields});
TimelineEntry response({bool local = true, String source = 'a'}) =>
    event('modelResponded', {
      'calls': [
        for (final v in [a, b])
          {
            'toolCallId': v.toolCallId,
            'name': v.name,
            'arguments': v.arguments,
            if (v == a) 'localFile': local,
          },
      ],
      'successDependencies': {
        'b': [source],
      },
    });
TimelineEntry approval([Map<String, dynamic> extra = const {}]) => event(
  'approvalRequested',
  {'toolCallId': 'a', 'name': 'write_file', 'arguments': write, ...extra},
);

void main() {
  test('only the typed unique output binds, independent of adjacent calls', () {
    for (final batch in [
      [a, c, b],
      [c, a, b],
      [a, b, c],
    ]) {
      final plan = ScriptPlan.validate(batch);
      expect(plan.bindings, {
        'b': ['a'],
      });
      expect(
        plan.inputs['b']!.version,
        sha256.convert(utf8.encode(write['content']!)).toString(),
      );
    }
    final cmd = call('d', 'run_command', {
      'executable': 'python3',
      'args': ['photos.py'],
    });
    final text = call('e', 'write_file', {
      'path': 'note',
      'content': jsonEncode(run),
    });
    expect(ScriptPlan.validate([a, cmd, text, c]).bindings, isEmpty);
  });

  test(
    'invalid declared inputs cannot silently fall back to a normal command',
    () {
      for (final batch in [
        [b],
        [b, a],
        [c, b],
        [a, b, call('z', 'write_file', write)],
        [call('a', 'mcp_write', write), b],
        [call('a', 'write_file', write, redacted: true), b],
        [a, call('b', 'run_command', run, redacted: true)],
        [
          a,
          call('b', 'run_command', {'scriptInput': null}),
        ],
        [
          a,
          call('b', 'run_command', {
            ...run,
            'args': ['old.py'],
          }),
        ],
        [
          a,
          call('b', 'run_command', {
            'scriptInput': {
              'kind': 'writeResult.v1',
              'slot': 'photos',
              'path': 'old.py',
            },
          }),
        ],
        for (final path in [
          '../p.py',
          '/p.py',
          'C:/p.py',
          'p//p.py',
          'x/./p.py',
          'p.txt',
        ])
          [
            call('a', 'write_file', {...write, 'path': path}),
            b,
          ],
        [
          call('a', 'write_file', {...write, 'expectedVersion': 'unknown'}),
          b,
        ],
        [
          call('a', 'write_file', {...write, 'content': ''}),
          b,
        ],
      ]) {
        final plan = ScriptPlan.validate(batch);
        expect(plan.bindings, {
          'b': ['b'],
        });
        expect(plan.inputs, isEmpty);
      }
      expect(() => ScriptPlan.validate([a, a, b]), throwsFormatException);
    },
  );

  test(
    'read-only draft requires the original local proposal and a matching approval',
    () {
      final approved = approval();
      final start = event('toolStarted', {'toolCallId': 'a'});
      expect(
        scriptDrafts([response(), approved, approved]).single.content,
        write['content'],
      );
      for (final events in [
        [response()],
        [response(local: false), approved],
        [response(source: 'c'), approved],
        [response(), approved, start],
        [
          response(),
          approved,
          approval({'argumentsRedacted': true}),
        ],
        [
          response(),
          approved,
          event('toolFinished', {
            'toolCallId': 'a',
            'result': {'status': 'unknown'},
          }),
        ],
        for (final mismatch in [
          {'runId': 'other'},
          {'sessionId': 'elsewhere'},
          {'toolCallId': 'c'},
          {'argumentsRedacted': true},
          {
            'arguments': {...write, 'content': 'different'},
          },
        ])
          [response(), approval(mismatch)],
      ]) {
        expect(scriptDrafts(events), isEmpty);
      }
    },
  );

  test('only a matching denied predecessor explains a dependency skip', () {
    final denied = event('toolFinished', {
      'toolCallId': 'a',
      'name': 'write_file',
      'result': {'status': 'denied'},
    });
    final skipped = event('toolFinished', {
      'toolCallId': 'b',
      'name': 'run_command',
      'result': {
        'status': 'skipped',
        'reason': 'dependencyDenied',
        'toolCallId': 'b',
        'dependencyToolCallId': 'a',
      },
    });
    final events = [response(), approval(), denied, skipped];
    for (final mismatch in [
      {'sessionId': 'other'},
      {'sessionId': null},
      {'name': 'read_file'},
      {
        'result': {...skipped.data['result'] as Map, 'toolCallId': 'other'},
      },
      {
        'result': {
          ...skipped.data['result'] as Map,
          'reason': 'dependencyFailed',
        },
      },
    ]) {
      final forged = TimelineEntry({...skipped.data, ...mismatch});
      expect(
        taskSteps([response(), denied, forged], 'completed').last.detail,
        '已跳过',
      );
    }
    expect(scriptDrafts(events).single.path, 'photos.py');
    expect(taskSteps(events, 'completed').last.detail, '已跳过 · 写入文件被拒绝');
    expect(
      taskSteps([
        response(source: 'c'),
        denied,
        skipped,
      ], 'completed').last.detail,
      '已跳过',
    );
  });
}
