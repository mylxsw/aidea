import 'dart:convert';
import 'dart:io';
import 'package:askaide/v3/agent/session.dart';
import 'package:askaide/v3/capabilities/config.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'fixture.dart';
import 'session_test.dart' show reply;

const old = 'print("old")';
const code =
    'from pathlib import Path\nwith Path("ran.txt").open("a") as f: f.write("new")\nprint("ok")';
String hash(String s) => sha256.convert(utf8.encode(s)).toString();

void main() {
  if (!Platform.isMacOS || !const bool.fromEnvironment('AIDEA_SCRIPT_PROBE')) {
    return;
  }
  for (final scenario in [
    'success',
    'denied',
    'reopen',
    'replace',
    'sameSize',
    'missing',
    'denyB',
    'revoke',
    'wrongReceipt',
    'read',
    'readGlobal',
    'readDenied',
    'ordinary',
    'disabled',
  ]) {
    test(scenario, () async {
      final f = Fixture(disposeTimeout: const Duration(seconds: 5));
      await f.start();
      await f.app.settings.save(
        workspace: f.work.path,
        model: const ModelDescriptor('aidea', 'demo'),
      );
      final read = scenario.startsWith('read');
      final ordinary = scenario == 'ordinary';
      final disabled = scenario == 'disabled';
      if (disabled) {
        await f.app.capabilities.changeMode('run_command', ApprovalMode.deny);
      }
      if (read) {
        await f.app.capabilities.changeMode('read_file', ApprovalMode.ask);
      }
      final id = await f.app.agent.create('整理照片');
      var session = await f.app.agent.select(id);
      final journal = File('${f.support.path}/sessions/$id/events.jsonl');
      final file = File('${session.workspace.path}/photos.py')
        ..writeAsStringSync(old);
      final output = File('${session.workspace.path}/ran.txt');
      final note = File('${session.workspace.path}/note.txt');
      List<Map> rows() =>
          journal.readAsLinesSync().map((s) => jsonDecode(s) as Map).toList();
      final proposals = ordinary || disabled
          ? [
              ('write_file', {'path': 'note.txt', 'content': 'independent'}),
              if (ordinary)
                (
                  'run_command',
                  {
                    'executable': 'python3',
                    'args': ['-I', '-S', '-c', 'print(42)'],
                  },
                ),
            ]
          : read
          ? [
              ('read_file', {'path': 'photos.py'}),
              ('read_file', {'path': 'photos.py'}),
            ]
          : [
              (
                'write_file',
                {
                  'path': 'photos.py',
                  'content': code,
                  'expectedVersion': hash(old),
                  'outputSlot': 'photos',
                },
              ),
              (
                'run_written_script',
                {
                  'scriptInput': {'kind': 'writeResult.v1', 'slot': 'photos'},
                },
              ),
              ('write_file', {'path': 'note.txt', 'content': 'independent'}),
            ];
      int requests = 0;
      f.server.listen((r) async {
        final body = await utf8.decoder.bind(r).join();
        if (++requests > 1) return reply(r.response);
        expect(body.contains('run_written_script'), !disabled);
        debugPrint('registered=${body.contains("run_written_script")}');
        final calls = [
          for (final (i, c) in proposals.indexed)
            {
              'index': i,
              'id': 'p$i',
              'type': 'function',
              'function': {'name': c.$1, 'arguments': jsonEncode(c.$2)},
            },
        ];
        final chunk = {
          'choices': [
            {
              'index': 0,
              'delta': {'role': 'assistant', 'tool_calls': calls},
              'finish_reason': 'tool_calls',
            },
          ],
        };
        r.response.headers.contentType = ContentType(
          'text',
          'event-stream',
          charset: 'utf-8',
        );
        r.response.write('data: ${jsonEncode(chunk)}\n\ndata: [DONE]\n\n');
        await r.response.close();
      });
      final prompts = <String>[];
      final seenIds = <String>[];
      Future<void> drive(Future<dynamic> turn, {bool interrupt = false}) async {
        var ended = false;
        final future = turn.whenComplete(() {
          ended = true;
        });
        List<int>? prefix;
        for (var n = 0; !ended && n < 1200; n++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          if (session.approvals.isEmpty) continue;
          final item = session.approvals.single;
          final name = item.proposal['name'];
          prompts.add(name);
          seenIds.add(item.proposal['toolCallId']);
          if (interrupt && (read || name == 'run_written_script')) {
            prefix = journal.readAsBytesSync();
            await session.cancelAsync();
            break;
          }
          if (name == 'run_written_script') {
            expect(file.readAsStringSync(), code);
            expect(item.proposal['launchPreview']['version'], hash(code));
            expect(item.supportsSession, false);
            if (scenario == 'revoke') {
              await f.app.capabilities.changeMode(
                'run_command',
                ApprovalMode.deny,
              );
            }
            if (scenario == 'replace') file.writeAsStringSync(old);
            if (scenario == 'sameSize') {
              file.writeAsStringSync(code.replaceFirst('new', 'bad'));
            }
            if (scenario == 'missing') file.deleteSync();
          }
          session.decide(
            item,
            (scenario == 'denied' && prompts.length == 1) ||
                    scenario == 'denyB' && name == 'run_written_script' ||
                    scenario == 'readDenied'
                ? Decision.deny
                : Decision.once,
          );
        }
        await future.timeout(const Duration(seconds: 5));
        if (interrupt) {
          expect(prefix, isNotNull);
          await f.app.dispose();
          journal.writeAsBytesSync(prefix!);
          if (scenario == 'wrongReceipt') {
            // Isolate the receipt check while keeping the actual file intact.
            final copy = rows();
            copy.singleWhere(
              (r) => r['type'] == 'toolFinished',
            )['result']['version'] = hash(
              old,
            );
            journal.writeAsStringSync('${copy.map(jsonEncode).join('\n')}\n');
          }
          await f.boot();
          if (read) {
            await f.app.capabilities.changeMode('read_file', ApprovalMode.auto);
          }
          if (scenario == 'readGlobal') {
            await f.app.settings.save(approval: ApprovalMode.auto);
          }
          session = await f.app.agent.open(id);
          await drive(
            f.app.agent.resumeApproval(id, session.pausedApprovalRun!),
          );
        }
      }

      await drive(
        f.app.agent.send(id, '整理照片'),
        interrupt: scenario == 'reopen' || scenario == 'wrongReceipt' || read,
      );
      final events = rows();
      List<Map> of(String type) =>
          events.where((e) => e['type'] == type).toList();
      debugPrint(
        'case=$scenario prompts=$prompts requests=$requests error=${session.error} outcomes=${of("toolFinished").map((e) => e["result"])}',
      );
      expect(requests, 2);
      if (ordinary || disabled) {
        expect(prompts, ['write_file', if (ordinary) 'run_command']);
        expect(of('jobSpawned').length, ordinary ? 1 : 0);
        expect(of('modelResponded').first['successDependencies'], isEmpty);
        if (ordinary) {
          expect(of('toolFinished').last['result']['stdout'], '42\n');
        }
      } else if (read) {
        expect(seenIds.first, seenIds.last);
        expect(prompts, ['read_file', 'read_file']);
        expect(of('toolStarted'), hasLength(scenario == 'readDenied' ? 1 : 2));
        expect(of('toolFinished').last['toolCallId'], isNot(seenIds.first));
        expect(of('toolFinished').last['result']['content'], old);
      } else {
        final denied = scenario == 'denied';
        final executes = scenario == 'success' || scenario == 'reopen';
        if (scenario == 'reopen') expect(seenIds[1], seenIds[2]);
        expect(prompts, [
          'write_file',
          if (!denied) 'run_written_script',
          if (scenario == 'reopen') 'run_written_script',
          'write_file',
        ]);
        if (scenario == 'missing') {
          expect(file.existsSync(), false);
        } else {
          expect(
            file.readAsStringSync(),
            denied || scenario == 'replace'
                ? old
                : scenario == 'sameSize'
                ? code.replaceFirst('new', 'bad')
                : code,
          );
        }
        final result = of('toolFinished')[1]['result'];
        if (executes) {
          expect(result['exitCode'], 0);
          expect(result['status'], 'ok');
        } else if (denied) {
          expect(result['reason'], 'dependencyDenied');
        } else if (scenario == 'wrongReceipt') {
          expect(result['reason'], 'missingWriteReceipt');
        } else if (scenario == 'revoke') {
          expect(result['reason'], 'scriptDisabled');
        } else if (scenario == 'denyB') {
          expect(result['status'], 'denied');
        } else {
          expect(result['reason'], 'scriptVersionMismatch');
        }
        expect(note.readAsStringSync(), 'independent');
        expect(output.existsSync(), executes);
        if (executes) expect(output.readAsStringSync(), 'new');
        expect(of('jobSpawned').length, executes ? 1 : 0);
        expect(of('toolFinished').length, 3);
      }
      final saved = journal.readAsBytesSync();
      await f.app.dispose();
      await f.boot();
      await f.app.agent.open(id);
      expect(journal.readAsBytesSync(), saved);
      expect(requests, 2);
    });
  }
}
