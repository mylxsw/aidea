import 'dart:async';
import 'dart:io';

import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/agent/projection.dart';
import 'package:askaide/v3/agent/session.dart';
import 'package:askaide/v3/capabilities/config.dart';
import 'package:askaide/v3/ui/desktop.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';
import 'gul943_touch_test.dart' show startPhone;
import 'session_test.dart' show reply;

Future<Approval> nextPrompt(AgentSession session) {
  final pending = Completer<Approval>();
  void check() {
    if (session.approvals.isEmpty) return;
    session.removeListener(check);
    pending.complete(session.approvals.single);
  }

  session.addListener(check);
  return pending.future.timeout(const Duration(seconds: 8));
}

void main() {
  for (final tool in [
    'read_file',
    'write_file',
    'list_dir',
    'search_text',
    'glob_files',
  ]) {
    final fileTool = tool == 'read_file' || tool == 'write_file';
    for (final mode in [
      if (fileTool) ...['global', 'tool', 'disabled'],
      'deny',
    ]) {
      test('$tool cold approval with $mode policy', () async {
        final f = Fixture(mobile: true);
        await startPhone(f);
        final read = readTools.contains(tool);
        if (read) await f.app.capabilities.changeMode(tool, ApprovalMode.ask);
        final id = await f.app.agent.create('审批');
        final first = await f.app.agent.open(id);
        final file = File('${first.workspace.path}/note.txt');
        if (read) file.writeAsStringSync('original');
        final journal = File('${f.support.path}/sessions/$id/events.jsonl');
        var requests = 0;
        f.server.listen((r) async {
          await r.drain<void>();
          await reply(
            r.response,
            tool: ++requests == 1 ? tool : null,
            args: {
              if (fileTool) 'path': 'note.txt',
              if (tool == 'search_text') 'query': 'original',
              if (!read) 'content': 'approved',
            },
          );
        });
        final prompt = nextPrompt(first);
        final sending = f.app.agent.send(id, '请求');
        await prompt;
        final pending = journal.readAsBytesSync();
        expect(
          (await f.app.agent.taskEvents(id)).last['type'],
          'approvalRequested',
        );
        await first.cancelAsync();
        await sending;
        await f.app.dispose();
        journal.writeAsBytesSync(pending);
        await f.boot();
        final agent = f.app.agent;
        final session = await agent.open(id);
        final run = session.pausedApprovalRun!;
        expect(session.acceptsText, isFalse);
        if (mode == 'disabled') {
          await f.app.capabilities.changeMode(tool, ApprovalMode.deny);
          await expectLater(agent.resume(id), throwsStateError);
          expect(session.pausedApprovalRun, run);
          await session.cancelApproval(run);
          expect(session.acceptsText, isTrue);
          expect(session.conversation.status, 'cancelled');
          expect(
            session.conversation.timeline.where((e) => e.type == 'toolStarted'),
            isEmpty,
          );
          expect((await agent.send(id, '下一条'))?.status, 'completed');
        } else {
          if (mode == 'global') {
            if (read) {
              await f.app.capabilities.changeMode(tool, ApprovalMode.auto);
            }
            await f.app.settings.save(approval: ApprovalMode.auto);
          } else if (mode == 'tool') {
            await f.app.capabilities.changeMode(tool, ApprovalMode.auto);
          }
          final again = nextPrompt(session);
          final resumed = agent.resume(id);
          final item = await again;
          expect(requests, 1);
          expect(file.existsSync(), read);
          final deny = mode == 'deny';
          session.decide(item, deny ? Decision.deny : Decision.once);
          await resumed;
          final entries = session.conversation.timeline;
          expect(
            entries.where((e) => e.type == 'approvalRequested'),
            hasLength(2),
          );
          expect(
            entries
                .singleWhere((e) => e.type == 'approvalDecided')
                .data['approved'],
            !deny,
          );
          expect(
            entries.where((e) => e.type == 'toolStarted'),
            hasLength(deny ? 0 : 1),
          );
          final end = entries.singleWhere((e) => e.type == 'toolFinished');
          expect(
            taskSteps([end], 'completed').single.status,
            deny ? AideaTaskStatus.denied : AideaTaskStatus.done,
          );
          expect(taskSucceeded(session.conversation, run), !deny);
        }
        if (read) {
          expect(file.readAsStringSync(), 'original');
        } else if (mode == 'disabled' || mode == 'deny') {
          expect(file.existsSync(), isFalse);
        } else {
          expect(file.readAsStringSync(), 'approved');
          expect(session.conversation.versions('note.txt'), hasLength(1));
        }
      });
    }
  }

  test(
    'legacy read denial, interrupted start and real errors stay distinct',
    () {
      AideaTaskStatus state(String name, String status, String reason) =>
          taskSteps([
            TimelineEntry({
              'type': 'toolFinished',
              'name': name,
              'toolCallId': 'c',
              'result': {'status': status, 'reason': reason},
            }),
          ], 'completed').single.status;
      expect(
        state('read_file', 'rejected', 'permissionDenied'),
        AideaTaskStatus.denied,
      );
      expect(
        state('read_file', 'rejected', 'invalidArguments'),
        AideaTaskStatus.failed,
      );
      expect(
        state('write_file', 'rejected', 'permissionDenied'),
        AideaTaskStatus.failed,
      );
      expect(
        state('read_file', 'notStarted', 'interrupted'),
        AideaTaskStatus.interrupted,
      );
    },
  );
}
