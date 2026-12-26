import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:askaide/v3/app/services.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:askaide/v3/scheduling/desktop_host.dart';
import 'package:askaide/v3/scheduling/local_schedule_service.dart';
import 'package:flutter_agent_harness/harness.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

import 'fixture.dart';
import 'session_test.dart' show reply;

class _RecoveryFixture extends Fixture {
  _RecoveryFixture(DateTime Function() clock)
    : super(localScheduleClock: clock);

  final grants = <String>{};
  late DesktopScheduleHost host;
  bool identityOffline = false;
  bool quotaUnavailable = false;
  int originalIdentityRequests = 0;
  int unavailableQuotaRequests = 0;
  Completer<http.Response>? lateIdentity;
  final retryArrived = Completer<void>();
  final lateIdentityReturned = Completer<void>();

  @override
  Future<void> boot() async {
    app = await V3AppServices.bootstrap(
      directory: support,
      home: root,
      secrets: memory,
      apiBaseUrl: url,
      localScheduleClock: localScheduleClock,
      localScheduleHost: (agent, account) => host = DesktopScheduleHost(
        agent,
        account,
        'isolated-test-computer',
        <T>(path, action) async =>
            grants.contains(path) ? await action() : null,
      ),
      client: MockClient((request) async {
        final original =
            request.headers['Authorization'] == 'Bearer test-login-secret';
        switch (request.url.path) {
          case '/v1/users/current':
            if (original) {
              originalIdentityRequests++;
              if (identityOffline) {
                throw const SocketException('fixture offline');
              }
              if (lateIdentity case final pending?) {
                retryArrived.complete();
                final response = await pending.future;
                lateIdentityReturned.complete();
                return response;
              }
            }
            return _profile(original ? 7 : 8);
          case '/v1/users/quota':
            if (quotaUnavailable) {
              unavailableQuotaRequests++;
              return http.Response('temporarily unavailable', 503);
            }
            return http.Response('{"total":42,"details":[]}', 200);
          case '/v1/auth/sign-in':
            return http.Response(
              '{"id":8,"name":"Other","token":"other-test-token"}',
              200,
            );
          default:
            throw StateError('Unexpected account request ${request.url.path}');
        }
      }),
    );
    await app.credentialsReady;
  }

  Future<void> restart() async {
    await app.dispose();
    host.dispose();
    await boot();
  }
}

http.Response _profile(int id) =>
    http.Response('{"user":{"id":$id},"control":{}}', 200);

Future<void> _waitFor(bool Function() ready) async {
  final elapsed = Stopwatch()..start();
  while (!ready() && elapsed.elapsed < const Duration(seconds: 5)) {
    await Future<void>.delayed(const Duration(milliseconds: 15));
  }
  expect(ready(), isTrue);
}

void main() {
  late _RecoveryFixture fixture;
  late LocalSchedulePlan plan;
  late DateTime clock, due;
  late String a, chat;
  late File aJournal;
  late FileSessionRepository bJournal;
  late List<int> originalA;
  late int executions;

  setUp(() async {
    clock = DateTime.utc(2027, 1, 3, 23);
    executions = 0;
    fixture = _RecoveryFixture(() => clock);
    await fixture.start();
    addTearDown(() async {
      await fixture.app.dispose();
      fixture.host.dispose();
    });

    a = fixture.work.resolveSymbolicLinksSync();
    final b = (Directory(
      p.join(fixture.root.path, 'workspace-b'),
    )..createSync()).resolveSymbolicLinksSync();
    fixture.grants.addAll([a, b]);
    const model = ModelDescriptor('fixture-local', 'gpt-4.1');
    final provider = ModelProviderConfig(model.provider, '${fixture.url}/v1');
    final app = fixture.app;
    await app.settings.save(
      workspace: a,
      model: model,
      customModels: [model],
      providers: [provider],
    );
    await app.models.credentials(provider, key: 'fixture-loopback-key');
    fixture.server.listen((request) async {
      executions++;
      expect(await utf8.decoder.bind(request).join(), contains('Only B'));
      await reply(request.response, text: 'B result');
    });

    final agent = app.agent;
    chat = await agent.create('Same conversation in A and B');
    aJournal = File(
      p.join(agent.journalForWorkspace(chat, a).path, 'events.jsonl'),
    );
    await agent.changeWorkspace(chat, Directory(b));
    bJournal = FileSessionRepository(agent.journalForWorkspace(chat, b));
    final schedules = app.localSchedules!;
    plan = await schedules.create(
      ScheduleDraft(
        title: 'B account recovery',
        conversationId: chat,
        instruction: 'Only B',
        rule: ScheduleRule.recurring(
          frequency: ScheduleFrequency.weekdays,
          timeZone: 'Asia/Singapore',
          hour: 9,
          minute: 0,
        ),
      ),
      creationKey: 'account-recovery',
    );
    await agent.changeWorkspace(chat, Directory(a));
    originalA = aJournal.readAsBytesSync();
    clock = plan.nextAt!;
    await schedules.tick();
    expect(executions, 1);
    due = schedules.list().single.nextAt!;
    clock = due.add(const Duration(minutes: 12));
  });

  for (final quotaFailure in [false, true]) {
    test(
      quotaFailure
          ? 'quota 503 never blocks automatic catch-up after restart'
          : 'temporary identity failure retries and catches up after restart',
      () async {
        fixture.identityOffline = !quotaFailure;
        fixture.quotaUnavailable = quotaFailure;
        final identityBefore = fixture.originalIdentityRequests;
        await fixture.restart();
        final app = fixture.app;
        final schedules = app.localSchedules!;
        expect(app.account.signedIn, isTrue);
        if (quotaFailure) {
          expect(app.account.authenticatedUserId, 7);
          expect(app.account.quota, isNull);
          expect(fixture.unavailableQuotaRequests, 1);
        } else {
          expect(app.account.authenticatedUserId, isNull);
          expect(schedules.list(), isEmpty);
          expect(executions, 1);
          fixture.identityOffline = false;
        }

        await _waitFor(
          () =>
              app.account.authenticatedUserId == 7 &&
              schedules
                  .runs(plan.id)
                  .any(
                    (run) =>
                        run.dueAt == due &&
                        run.state == ScheduleRunState.completed,
                  ),
        );
        final resumed = schedules
            .runs(plan.id)
            .singleWhere((run) => run.dueAt == due);
        expect(schedules.runs(plan.id), hasLength(2));
        final history = Transcript.fold(await bJournal.history());
        expect(history.requests[resumed.requestId]?['runId'], resumed.turnId);
        expect(app.agent.info(chat).workspace, a);
        expect(aJournal.readAsBytesSync(), originalA);
        expect(
          fixture.originalIdentityRequests,
          identityBefore + (quotaFailure ? 1 : 2),
        );
        await schedules.tick();
        expect(executions, 2);
      },
    );
  }

  for (final switchAccount in [false, true]) {
    test('an in-flight identity retry cannot run a plan after '
        '${switchAccount ? 'switching accounts' : 'logout'}', () async {
      fixture.identityOffline = true;
      await fixture.restart();
      final app = fixture.app;
      final schedules = app.localSchedules!;
      expect(app.account.authenticatedUserId, isNull);
      expect(schedules.list(), isEmpty);
      expect(executions, 1);

      final oldResponse = fixture.lateIdentity = Completer<http.Response>();
      fixture.identityOffline = false;
      await fixture.retryArrived.future.timeout(const Duration(seconds: 5));
      if (switchAccount) {
        await app.account.login('other', 'fixture-password');
      } else {
        await app.account.logout();
      }
      oldResponse.complete(_profile(7));
      await fixture.lateIdentityReturned.future;
      await Future<void>.delayed(Duration.zero);
      await schedules.tick();
      expect(app.account.authenticatedUserId, switchAccount ? 8 : isNull);
      expect(app.account.user?.user.id, switchAccount ? 8 : isNull);
      expect(schedules.list(), isEmpty);
      expect(executions, 1);
      expect(Transcript.fold(await bJournal.history()).requests, hasLength(1));
      expect(aJournal.readAsBytesSync(), originalA);
    });
  }
}
