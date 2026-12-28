import 'dart:convert';
import 'dart:io';

import 'package:askaide/v3/agent/session.dart';
import 'package:askaide/v3/capabilities/config.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:askaide/v3/scheduling/desktop_host.dart';
import 'package:askaide/v3/scheduling/local_schedule_service.dart';
import 'package:askaide/v3/settings/store.dart';
import 'package:flutter_agent_harness/harness.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'fixture.dart';
import 'gul943_recovery_test.dart' show nextPrompt;
import 'session_test.dart' show reply;

void main() {
  test(
    'desktop host schedules the authorized B journal while A is visible',
    () async {
      final grants = <String>{};
      late DesktopScheduleHost host;
      var clock = DateTime.utc(2027, 1, 3, 23);
      final fixture = Fixture(
        localScheduleClock: () => clock,
        localScheduleHost: (agent, account) => host = DesktopScheduleHost(
          agent,
          account,
          'isolated-test-computer',
          <T>(path, action) async =>
              grants.contains(path) ? await action() : null,
        ),
      );
      await fixture.start();
      addTearDown(() async {
        await fixture.app.dispose();
        host.dispose();
      });
      await fixture.app.credentialsReady;
      final services = fixture.app;
      final schedules = services.localSchedules!;
      final agent = services.agent;
      final a = fixture.work.resolveSymbolicLinksSync();
      final b = (Directory(
        p.join(fixture.root.path, 'workspace-b'),
      )..createSync()).resolveSymbolicLinksSync();
      grants.addAll([a, b]);
      const model = ModelDescriptor('fixture-local', 'gpt-4.1');
      final provider = ModelProviderConfig(model.provider, '${fixture.url}/v1');
      await services.settings.save(
        workspace: a,
        model: model,
        customModels: [model],
        providers: [provider],
      );
      var executions = 0;
      fixture.server.listen((request) async {
        executions++;
        expect(request.uri.path, '/v1/chat/completions');
        expect(await utf8.decoder.bind(request).join(), contains('Only B'));
        await reply(request.response, text: 'B result');
      });

      final id = await agent.create('Original conversation');
      await agent.changeWorkspace(id, Directory(b));
      final plan = await schedules.create(
        ScheduleDraft(
          title: 'B only',
          conversationId: id,
          instruction: 'Only B',
          rule: ScheduleRule.recurring(
            frequency: ScheduleFrequency.weekdays,
            timeZone: 'Asia/Singapore',
            hour: 9,
            minute: 0,
          ),
        ),
        creationKey: 'desktop-host-test',
      );
      final journal = FileSessionRepository(agent.journalForWorkspace(id, b));
      await agent.changeWorkspace(id, Directory(a));
      clock = plan.nextAt!;
      await schedules.tick();
      expect(schedules.runs(plan.id), isEmpty);
      expect(schedules.list().single.readiness, ScheduleReadiness.unavailable);
      expect(schedules.list().single.enabled, isTrue);
      await services.models.credentials(provider, key: 'fixture-loopback-key');
      await schedules.tick();
      await schedules.tick();
      final occurrence = schedules.runs(plan.id).single;
      expect(occurrence.state, ScheduleRunState.completed);
      expect(executions, 1);
      expect(schedules.list().single.enabled, isTrue);
      expect(await agent.searchMessages(id), isEmpty);
      final bHistory = Transcript.fold(await journal.history());
      expect(
        bHistory.requests[occurrence.requestId]?['runId'],
        occurrence.turnId,
      );
      await agent.changeWorkspace(id, Directory(b));
      expect(
        agent.loaded(id)?.visibleReply(occurrence.turnId!)?.body,
        'B result',
      );

      final ledger = AtomicJson(
        File(p.join(fixture.support.path, 'local-schedules', 'schedules.json')),
      );
      try {
        await ledger.update((data) {
          data['wrong'] = {
            ...data[plan.id] as Json,
            'id': 'wrong',
            'journalId': id,
            'runs': <String, Object>{},
          };
        });
        clock = schedules.list().single.nextAt!;
        await schedules.tick();
        expect(
          schedules.list().singleWhere((p) => p.id == 'wrong').readiness,
          ScheduleReadiness.targetUnavailable,
        );
        expect(schedules.runs('wrong'), isEmpty);
        expect(executions, 2);

        grants.remove(b);
        final enabled = schedules.list().singleWhere((p) => p.id == plan.id);
        clock = enabled.nextAt!;
        await schedules.tick();
        expect(
          schedules.list().singleWhere((p) => p.id == plan.id).readiness,
          ScheduleReadiness.unauthorized,
        );
        expect(schedules.runs(plan.id), hasLength(2));
        expect(executions, 2);
      } finally {
        await ledger.close();
      }
      await services.account.logout();
      expect(schedules.list(), isEmpty);
      expect(host.authority, isNull);
    },
  );
  test(
    'a journal locked by a peer leaves the occurrence available without replay',
    () async {
      final grants = <String>{};
      late DesktopScheduleHost host;
      var clock = DateTime.utc(2027, 1, 3, 23);
      final fixture = Fixture(
        localScheduleClock: () => clock,
        localScheduleHost: (agent, account) => host = DesktopScheduleHost(
          agent,
          account,
          'isolated-test-computer',
          <T>(path, action) async =>
              grants.contains(path) ? await action() : null,
        ),
      );
      await fixture.start();
      final services = fixture.app;
      var schedules = services.localSchedules!;
      addTearDown(() async {
        await schedules.close();
        await services.dispose();
        host.dispose();
      });
      await services.credentialsReady;
      final agent = services.agent;
      final a = fixture.work.resolveSymbolicLinksSync();
      final b = (Directory(
        p.join(fixture.root.path, 'workspace-b'),
      )..createSync()).resolveSymbolicLinksSync();
      grants.addAll([a, b]);
      const model = ModelDescriptor('fixture-local', 'gpt-4.1');
      final provider = ModelProviderConfig(model.provider, '${fixture.url}/v1');
      await services.settings.save(
        workspace: a,
        model: model,
        customModels: [model],
        providers: [provider],
      );
      await services.models.credentials(provider, key: 'fixture-loopback-key');
      var executions = 0;
      fixture.server.listen((request) async {
        executions++;
        expect(await utf8.decoder.bind(request).join(), contains('Only B'));
        await reply(request.response, text: 'B result');
      });

      final id = await agent.create('Same conversation in A and B');
      final aJournal = FileSessionRepository(agent.journalForWorkspace(id, a));
      await agent.changeWorkspace(id, Directory(b));
      final bJournal = FileSessionRepository(agent.journalForWorkspace(id, b));
      final plan = await schedules.create(
        ScheduleDraft(
          title: 'B under a peer lock',
          conversationId: id,
          instruction: 'Only B',
          rule: ScheduleRule.recurring(
            frequency: ScheduleFrequency.weekdays,
            timeZone: 'Asia/Singapore',
            hour: 9,
            minute: 0,
          ),
        ),
        creationKey: 'desktop-peer-lock',
      );
      await agent.changeWorkspace(id, Directory(a));
      final aBefore = await aJournal.history();

      LocalSchedulePlan current() => schedules.list().single;

      Future<void> withPeerLock(Future<void> Function() action) async {
        final child = await Process.start('/usr/bin/python3', [
          '-c',
          """
import fcntl, sys
with open(sys.argv[1], "a") as lease:
    fcntl.lockf(lease, fcntl.LOCK_EX)
    print("locked", flush=True)
    sys.stdin.read()
""",
          p.join(aJournal.directory.path, 'retry.lock'),
        ]);
        final error = child.stderr.transform(utf8.decoder).join();
        try {
          expect(
            await child.stdout
                .transform(utf8.decoder)
                .transform(const LineSplitter())
                .first
                .timeout(const Duration(seconds: 5)),
            'locked',
          );
          await action();
        } finally {
          await child.stdin.close();
          expect(await child.exitCode, 0, reason: await error);
        }
      }

      Future<void> expectWaiting(int completed) async {
        final due = current().nextAt!;
        clock = due;
        await schedules.tick().timeout(const Duration(seconds: 5));
        await schedules.tick().timeout(const Duration(seconds: 5));
        expect(current().enabled, isTrue);
        expect(current().nextAt, due);
        expect(current().readiness, ScheduleReadiness.busy);
        expect(schedules.runs(plan.id), hasLength(completed));
        expect(executions, completed);
        final history = Transcript.fold(await bJournal.history());
        expect(history.requests, hasLength(completed));
      }

      await withPeerLock(() async {
        await expectWaiting(0);
        await schedules.close();
        schedules = LocalScheduleService(
          Directory(p.join(fixture.support.path, 'local-schedules')),
          host,
          now: () => clock,
        );
        await expectWaiting(0);
      });
      await schedules.tick();
      await schedules.tick();
      final receipt = schedules.runs(plan.id).single;
      expect(receipt.dueAt, plan.nextAt);
      expect(receipt.state, ScheduleRunState.completed);
      expect(executions, 1);
      expect(current().enabled, isTrue);
      expect(current().nextAt, DateTime.utc(2027, 1, 5, 1));
      expect(await aJournal.history(), aBefore);
      await agent.changeWorkspace(id, Directory(b));
      expect(agent.loaded(id)?.visibleReply(receipt.turnId!)?.body, 'B result');
      await agent.changeWorkspace(id, Directory(a));

      await withPeerLock(() async {
        await expectWaiting(1);
        await schedules.setEnabled(
          plan.id,
          false,
          expectedRevision: current().revision,
        );
      });
      await schedules.tick();
      expect(current().enabled, isFalse);
      expect(current().nextAt, isNull);
      expect(schedules.runs(plan.id), hasLength(1));
      expect(executions, 1);

      await schedules.setEnabled(
        plan.id,
        true,
        expectedRevision: current().revision,
      );
      await withPeerLock(() async {
        await expectWaiting(1);
        grants.remove(b);
        await schedules.tick();
        expect(current().readiness, ScheduleReadiness.unauthorized);
        expect(current().enabled, isFalse);
        expect(current().nextAt, isNull);
      });
      await schedules.tick();
      expect(schedules.runs(plan.id), hasLength(1));
      expect(executions, 1);
      expect(await aJournal.history(), aBefore);
    },
    skip: File('/usr/bin/python3').existsSync()
        ? false
        : 'Requires the POSIX fixture',
  );
  test(
    'a cold unanswered approval defers the same scheduled occurrence',
    () async {
      var clock = DateTime.utc(2027, 1, 3, 23);
      final hosts = <DesktopScheduleHost>[];
      final fixture = Fixture(
        localScheduleClock: () => clock,
        localScheduleHost: (agent, account) {
          final host = DesktopScheduleHost(
            agent,
            account,
            'schedule-approval-test',
            <T>(path, action) async => await action(),
          );
          hosts.add(host);
          return host;
        },
      );
      await fixture.start();
      addTearDown(() async {
        await fixture.app.dispose();
        for (final host in hosts) {
          host.dispose();
        }
      });
      final app = fixture.app;
      const model = ModelDescriptor('fixture-local', 'gpt-4.1');
      final provider = ModelProviderConfig(model.provider, '${fixture.url}/v1');
      await app.settings.save(
        workspace: fixture.work.path,
        model: model,
        customModels: [model],
        providers: [provider],
        approval: ApprovalMode.ask,
      );
      await app.models.credentials(provider, key: 'fixture-loopback-key');
      final id = await app.agent.create('Existing approval');
      final initial = await app.agent.open(id);
      final journal = File('${fixture.support.path}/sessions/$id/events.jsonl');
      final output = File('${fixture.work.path}/approved.txt');
      final plan = await app.localSchedules!.create(
        ScheduleDraft(
          title: 'Wait before claiming',
          conversationId: id,
          instruction: 'Scheduled follow-up',
          rule: ScheduleRule.recurring(
            frequency: ScheduleFrequency.weekdays,
            timeZone: 'Asia/Singapore',
            hour: 9,
            minute: 0,
          ),
        ),
        creationKey: 'approval-collision',
      );

      final requests = <String>[];
      fixture.server.listen((request) async {
        requests.add(await utf8.decoder.bind(request).join());
        await reply(
          request.response,
          tool: requests.length == 1 ? 'write_file' : null,
          args: {'path': 'approved.txt', 'content': 'Approved once'},
        );
      });
      final prompted = nextPrompt(initial);
      final sending = app.agent.send(id, 'Prepare a file');
      await prompted;
      final prefix = journal.readAsBytesSync();
      await initial.cancelAsync();
      await sending;
      await app.dispose();
      journal.writeAsBytesSync(prefix);
      await fixture.boot();

      final reopened = fixture.app;
      final schedules = reopened.localSchedules!;
      clock = plan.nextAt!;
      await schedules.tick();
      expect(schedules.list().single.nextAt, plan.nextAt);
      expect(schedules.list().single.readiness, ScheduleReadiness.busy);
      expect(schedules.runs(plan.id), isEmpty);
      expect(journal.readAsBytesSync(), prefix);
      expect(requests, hasLength(1));

      final session = await reopened.agent.open(id);
      final runId = session.pausedApprovalRun!;
      final approval = nextPrompt(session);
      final resumed = reopened.agent.resumeApproval(id, runId);
      final pending = await approval;
      expect(output.existsSync(), isFalse);
      session.decide(pending, Decision.once);
      expect((await resumed)?.turnId, runId);
      expect(output.readAsStringSync(), 'Approved once');

      await schedules.tick();
      await schedules.tick();
      final occurrence = schedules.runs(plan.id).single;
      expect(occurrence.dueAt, plan.nextAt);
      expect(occurrence.state, ScheduleRunState.completed);
      expect(
        requests.where((r) => r.contains('Scheduled follow-up')),
        hasLength(1),
      );
      final history = Transcript.fold(
        await FileSessionRepository(journal.parent).history(),
      );
      expect(
        history.events.where((event) => event['type'] == 'toolStarted'),
        hasLength(1),
      );
      expect(
        history.requests[occurrence.requestId]?['runId'],
        occurrence.turnId,
      );
    },
  );
}
