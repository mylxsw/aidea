import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:askaide/v3/app/services.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:askaide/v3/scheduling/local_schedule_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

import 'fixture.dart' show Memory;
import 'fixtures/schedule_conversation_host.dart';

const scope = (ownerId: 'test-owner', deviceId: 'test-mac', epoch: 0);

final class SchedulePeer extends ChangeNotifier implements LocalScheduleHost {
  SchedulePeer(this.target);

  final ScheduleTarget target;
  @override
  ScheduleAuthority? authority = scope;
  ScheduleReadiness readiness = ScheduleReadiness.ready;
  ScheduleTarget? Function(String)? binding;
  Future<ScheduleReadiness> Function(LocalSchedulePlan)? preflight;
  Future<ScheduleResult> Function(ScheduleInvocation)? submit;
  final List<ScheduleInvocation> submissions = [];
  final List<String> reconciled = [];
  final Map<String, ScheduleResult> receipts = {};

  void changeAuthority(ScheduleAuthority? next) {
    authority = next;
    notifyListeners();
  }

  @override
  Future<ScheduleTarget?> resolveTarget(String conversationId) async =>
      binding == null ? target : binding!(conversationId);

  @override
  Future<ScheduleReadiness> check(LocalSchedulePlan plan) async =>
      preflight == null ? readiness : await preflight!(plan);

  @override
  Future<ScheduleResult> execute(ScheduleInvocation invocation) async {
    invocation.requireAuthority();
    submissions.add(invocation);
    return submit == null
        ? ScheduleResult.completed('turn-${invocation.run.requestId}')
        : await submit!(invocation);
  }

  @override
  Future<ScheduleResult?> recover(ScheduleInvocation invocation) async {
    invocation.requireAuthority();
    reconciled.add(invocation.run.requestId);
    return receipts[invocation.run.requestId];
  }
}

Matcher scheduleError(ScheduleError code) => throwsA(
  isA<ScheduleException>().having((error) => error.code, 'code', code),
);

ScheduleRule daily({String timeZone = 'UTC', int hour = 9, int minute = 0}) =>
    ScheduleRule.recurring(
      frequency: ScheduleFrequency.daily,
      timeZone: timeZone,
      hour: hour,
      minute: minute,
    );

void main() {
  group('local schedule service', () {
    late Directory root, workspace, storage;
    late LocalScheduleService service;
    late SchedulePeer peer;
    late DateTime now;
    late List<LocalScheduleService> schedulers;

    LocalScheduleService open([SchedulePeer? host]) {
      final service = LocalScheduleService(
        storage,
        host ?? peer,
        now: () => now,
      );
      schedulers.add(service);
      return service;
    }

    ScheduleDraft draft({
      ScheduleRule? rule,
      String instruction = 'Read the fixture',
    }) => ScheduleDraft(
      title: 'Scheduled project update',
      conversationId: 'test-conversation',
      instruction: instruction,
      rule: rule ?? daily(),
    );

    Future<LocalSchedulePlan> create([ScheduleRule? rule]) =>
        service.create(draft(rule: rule), creationKey: 'tool-call-1');

    setUp(() async {
      root = await Directory.systemTemp.createTemp('aidea-schedule-');
      workspace = await Directory(p.join(root.path, 'workspace')).create();
      storage = Directory(p.join(root.path, 'schedule-ledger'));
      peer = SchedulePeer((
        workspace: workspace.resolveSymbolicLinksSync(),
        providerId: 'fixture-provider',
        modelId: 'fixture-model',
        reasoningId: 'moderate',
      ));
      now = DateTime.utc(2026, 12, 25, 8);
      schedulers = [];
      service = open();
    });

    tearDown(() async {
      await Future.wait(schedulers.map((scheduler) => scheduler.close()));
      peer.dispose();
      await root.delete(recursive: true);
    });

    test(
      'creation deduplicates two writers and isolates owners and computers',
      () async {
        final second = open();
        final results = await Future.wait([
          create(),
          second.create(draft(), creationKey: 'tool-call-1'),
        ]);
        final first = results.first;
        expect(results.last.id, first.id);
        expect(first.target, peer.target);
        expect(first.draft.conversationId, 'test-conversation');
        expect(first.ownerId, scope.ownerId);
        expect(first.deviceId, scope.deviceId);
        expect(open().list().single.id, first.id);

        peer.binding = (_) => null;
        expect((await create()).id, first.id);
        await expectLater(
          service.create(
            draft(instruction: 'different'),
            creationKey: 'tool-call-1',
          ),
          scheduleError(ScheduleError.conflict),
        );
        peer.binding = null;
        peer.changeAuthority((
          ownerId: scope.ownerId,
          deviceId: 'another-mac',
          epoch: 1,
        ));
        expect(service.list(), isEmpty);
        expect(
          () => service.runs(first.id),
          scheduleError(ScheduleError.notFound),
        );
        now = now.add(const Duration(hours: 2));
        await service.tick();
        expect(peer.submissions, isEmpty);

        peer.changeAuthority((
          ownerId: 'other-owner',
          deviceId: scope.deviceId,
          epoch: 2,
        ));
        expect(service.list(), isEmpty);
        expect((await create()).id, isNot(first.id));
        peer.changeAuthority(null);
        await expectLater(create(), scheduleError(ScheduleError.noAuthority));
        expect(service.list(), isEmpty);
      },
    );

    test(
      'sleep and offline intervals coalesce, then clock rollback cannot rerun',
      () async {
        final plan = await create();
        peer.readiness = ScheduleReadiness.offline;
        now = DateTime.utc(2026, 12, 28, 12);
        await service.tick();
        expect(service.list().single.readiness, ScheduleReadiness.offline);
        expect(service.runs(plan.id), isEmpty);
        expect(peer.submissions, isEmpty);

        await service.close();
        service = open();
        peer.readiness = ScheduleReadiness.ready;
        final completion = service.completed.first;
        await service.tick();
        final run = service.runs(plan.id).single;
        expect(run.dueAt, DateTime.utc(2026, 12, 28, 9));
        expect(run.state, ScheduleRunState.completed);
        expect((await completion).requestId, run.requestId);
        expect(peer.submissions.single.run.requestId, run.requestId);
        expect(service.list().single.nextAt, DateTime.utc(2026, 12, 29, 9));

        now = DateTime.utc(2026, 12, 28, 8);
        await service.tick();
        now = DateTime.utc(2026, 12, 28, 10);
        await service.tick();
        expect(peer.submissions, hasLength(1));
      },
    );

    test(
      'busy waits, pause wins an in-flight check, and resume starts in the future',
      () async {
        final original = await create();
        now = DateTime.utc(2026, 12, 25, 9);
        peer.readiness = ScheduleReadiness.busy;
        await service.tick();
        final busy = service.list().single;
        expect(busy.readiness, ScheduleReadiness.busy);
        await expectLater(
          service.setEnabled(
            original.id,
            false,
            expectedRevision: original.revision,
          ),
          scheduleError(ScheduleError.conflict),
        );

        final entered = Completer<void>();
        final checked = Completer<ScheduleReadiness>();
        peer.preflight = (_) {
          entered.complete();
          return checked.future;
        };
        final tick = service.tick();
        await entered.future;
        final paused = await service.setEnabled(
          busy.id,
          false,
          expectedRevision: busy.revision,
        );
        checked.complete(ScheduleReadiness.ready);
        await tick;
        expect(paused.enabled, isFalse);
        expect(paused.nextAt, isNull);
        expect(service.runs(paused.id), isEmpty);

        peer.preflight = null;
        peer.readiness = ScheduleReadiness.ready;
        now = DateTime.utc(2026, 12, 30, 10);
        final resumed = await service.setEnabled(
          paused.id,
          true,
          expectedRevision: paused.revision,
        );
        expect(resumed.nextAt, DateTime.utc(2026, 12, 31, 9));
        await service.tick();
        expect(peer.submissions, isEmpty);
        now = resumed.nextAt!;
        await service.tick();
        expect(peer.submissions, hasLength(1));
      },
    );

    test(
      'authorization loss after check prevents a claim and hard denial stops the plan',
      () async {
        final plan = await create();
        final entered = Completer<void>();
        final checked = Completer<ScheduleReadiness>();
        peer.preflight = (_) {
          entered.complete();
          return checked.future;
        };
        now = plan.nextAt!;
        final tick = service.tick();
        await entered.future;
        peer.changeAuthority(null);
        peer.changeAuthority((
          ownerId: scope.ownerId,
          deviceId: scope.deviceId,
          epoch: 2,
        ));
        checked.complete(ScheduleReadiness.ready);
        await tick;
        expect(peer.submissions, isEmpty);
        expect(service.runs(plan.id), isEmpty);

        peer.preflight = null;
        peer.readiness = ScheduleReadiness.unauthorized;
        await service.tick();
        final suspended = service.list().single;
        expect(suspended.enabled, isFalse);
        expect(suspended.readiness, ScheduleReadiness.unauthorized);
        await expectLater(
          service.setEnabled(
            plan.id,
            true,
            expectedRevision: suspended.revision,
          ),
          scheduleError(ScheduleError.targetUnavailable),
        );
        expect(peer.submissions, isEmpty);
      },
    );

    test('revocation cancels a pending executor before its effect', () async {
      final plan = await create();
      final entered = Completer<ScheduleInvocation>();
      var effect = false;
      peer.submit = (invocation) async {
        entered.complete(invocation);
        await invocation.cancellation.signal;
        invocation.requireAuthority();
        effect = true;
        return const ScheduleResult.completed('should-not-be-written');
      };
      now = plan.nextAt!;
      final tick = service.tick();
      final pending = await entered.future;
      expect(service.runs(plan.id).single.state, ScheduleRunState.running);
      peer.changeAuthority((
        ownerId: scope.ownerId,
        deviceId: scope.deviceId,
        epoch: 1,
      ));
      await tick;
      expect(pending.cancellation.cancelled, isTrue);
      expect(effect, isFalse);
      expect(
        service.runs(plan.id).single.failure,
        ScheduleRunFailure.authorizationChanged,
      );
      expect(service.list().single.enabled, isFalse);
    });

    test(
      'one-off claims once and an expired paused occurrence cannot be enabled',
      () async {
        final due = now.add(const Duration(minutes: 5));
        final rule = ScheduleRule.once(at: due, timeZone: 'UTC');
        final first = await create(rule);
        final second = await service.create(
          draft(rule: rule),
          creationKey: 'other',
        );
        final paused = await service.setEnabled(
          second.id,
          false,
          expectedRevision: second.revision,
        );
        now = due;
        await service.tick();
        await service.tick();
        expect(peer.submissions, hasLength(1));
        expect(service.runs(first.id).single.dueAt, due);
        expect(service.list().where((plan) => plan.enabled), isEmpty);
        await expectLater(
          service.setEnabled(
            second.id,
            true,
            expectedRevision: paused.revision,
          ),
          scheduleError(ScheduleError.pastDue),
        );
      },
    );

    test(
      'an executor response loss reconciles before marking the run interrupted',
      () async {
        final plan = await create();
        now = plan.nextAt!;
        peer.submit = (invocation) async {
          peer.receipts[invocation.run.requestId] =
              const ScheduleResult.completed('committed-turn');
          throw StateError('The reply was lost after committing');
        };
        await service.tick();
        final run = service.runs(plan.id).single;
        expect(run.turnId, 'committed-turn');
        expect(run.state, ScheduleRunState.completed);
        expect(peer.reconciled, [run.requestId]);
        expect(peer.submissions, hasLength(1));
        expect(service.list().single.enabled, isTrue);
      },
    );

    test(
      'pausing after a clock rollback cannot rewind an already claimed period',
      () async {
        final plan = await create();
        now = DateTime.utc(2026, 12, 29, 12);
        await service.tick();
        final advanced = service.list().single;
        expect(
          service.runs(plan.id).single.dueAt,
          DateTime.utc(2026, 12, 29, 9),
        );

        now = DateTime.utc(2026, 12, 26, 12);
        final paused = await service.setEnabled(
          plan.id,
          false,
          expectedRevision: advanced.revision,
        );
        final resumed = await service.setEnabled(
          plan.id,
          true,
          expectedRevision: paused.revision,
        );
        expect(resumed.nextAt, DateTime.utc(2026, 12, 30, 9));
        await service.tick();
        expect(peer.submissions, hasLength(1));
      },
    );

    test(
      'restart reconciles committed claims, suppresses replay and marks unknown outcomes',
      () async {
        final known = await create();
        final unknown = await service.create(draft(), creationKey: 'unknown');
        await service.close();

        // The legacy scheduler permanently interrupted one run on a read
        // failure. The other desktop died after persisting its claim.
        final file = File(p.join(storage.path, 'schedules.json'));
        final rows =
            jsonDecode(await file.readAsString()) as Map<String, dynamic>;
        final ids = <String>[];
        for (final plan in [known, unknown]) {
          final id =
              'schedule-${plan.id}-${plan.nextAt!.microsecondsSinceEpoch}';
          ids.add(id);
          final row = rows[plan.id] as Map<String, dynamic>;
          final legacy = plan.id == known.id;
          row['enabled'] = !legacy;
          row['nextAt'] = legacy
              ? null
              : plan.nextAt!
                    .add(const Duration(days: 1))
                    .microsecondsSinceEpoch;
          row['runs'] = {
            id: {
              'requestId': id,
              'dueAt': plan.nextAt!.microsecondsSinceEpoch,
              'startedAt': plan.nextAt!.microsecondsSinceEpoch,
              'state': legacy ? 'interrupted' : 'running',
              if (legacy) 'failure': 'outcomeUnknown',
            },
          };
        }
        await file.writeAsString(jsonEncode(rows), flush: true);
        peer.receipts[ids.first] = const ScheduleResult.completed(
          'durable-turn',
        );
        now = known.nextAt!.add(const Duration(minutes: 5));
        service = open();
        final completions = <ScheduleRun>[];
        final subscription = service.completed.listen(completions.add);
        addTearDown(subscription.cancel);
        await service.tick();
        await service.tick();
        expect(peer.reconciled, ids);
        expect(peer.submissions, isEmpty);
        expect(completions, isEmpty);
        expect(service.runs(known.id).single.turnId, 'durable-turn');
        expect(
          service.list().firstWhere((plan) => plan.id == known.id).enabled,
          isFalse,
        );
        expect(
          service.runs(unknown.id).single.state,
          ScheduleRunState.interrupted,
        );
        expect(
          service.list().singleWhere((plan) => plan.id == unknown.id).enabled,
          isFalse,
        );
      },
    );

    test(
      'separate service instances do not re-claim a running occurrence',
      () async {
        final first = await create();
        final second = open();
        final entered = Completer<void>();
        final completion = Completer<ScheduleResult>();
        peer.submit = (_) {
          entered.complete();
          return completion.future;
        };
        now = first.nextAt!;
        final ticking = service.tick();
        await entered.future;
        await second.tick();
        expect(peer.submissions, hasLength(1));
        expect(second.runs(first.id).single.state, ScheduleRunState.running);
        expect(peer.reconciled, isEmpty);

        completion.complete(const ScheduleResult.completed('turn-once'));
        await ticking;
        await second.tick();
        expect(second.runs(first.id).single.turnId, 'turn-once');
        expect(peer.submissions, hasLength(1));
      },
    );

    test(
      'a separate process holding the runner lease excludes this runner',
      () async {
        final first = await create();
        now = first.nextAt!;
        final child = await Process.start('/usr/bin/python3', [
          '-c',
          'import fcntl, sys\n'
              'with open(sys.argv[1], "a") as lease:\n'
              ' fcntl.lockf(lease, fcntl.LOCK_EX)\n'
              ' print("locked", flush=True)\n'
              ' sys.stdin.read()\n',
          p.join(storage.path, 'retry.lock'),
        ]);
        try {
          expect(
            await child.stdout
                .transform(utf8.decoder)
                .transform(const LineSplitter())
                .first
                .timeout(const Duration(seconds: 5)),
            'locked',
          );
          await service.tick();
          expect(peer.submissions, isEmpty);
          expect(service.runs(first.id), isEmpty);
        } finally {
          await child.stdin.close();
          expect(await child.exitCode, 0);
        }
        await service.tick();
        expect(peer.submissions, hasLength(1));
      },
      skip: File('/usr/bin/python3').existsSync()
          ? false
          : 'Requires the POSIX fixture',
    );

    test(
      'closing stops the runner but only a revoked grant stops the recurring plan',
      () async {
        for (final scenario in ['return', 'recheck', 'pause', 'revoke']) {
          final support = Directory(p.join(root.path, 'close-$scenario'));
          late ScheduleConversationHost host;
          ScheduleAuthority? restoredAuthority;
          Future<V3AppServices> boot() => V3AppServices.bootstrap(
            directory: support,
            home: root,
            secrets: Memory(),
            apiBaseUrl: 'http://127.0.0.1:9',
            client: MockClient((_) async {
              throw StateError('Fixture has no network access');
            }),
            localScheduleHost: (agent, _) {
              host = ScheduleConversationHost(agent, support);
              if (restoredAuthority != null) {
                host.changeAuthority(restoredAuthority);
              }
              return host;
            },
            localScheduleClock: () => now,
          );
          now = DateTime.utc(2026, 12, 28, 8);
          var app = await boot();
          final release = Completer<void>();
          try {
            await app.credentialsReady;
            final conversation = await app.agent.create(
              'Original scheduled conversation',
              workspace: workspace,
              model: const ModelDescriptor('fixture-provider', 'fixture-model'),
            );
            final local = app.localSchedules!;
            final plan = await local.create(
              ScheduleDraft(
                title: 'Lifecycle fixture',
                conversationId: conversation,
                instruction: 'Run the daily report',
                rule: daily(),
              ),
              creationKey: 'close-$scenario',
            );
            final persisted = Completer<ScheduleInvocation>();
            host.afterJournalCommit = (invocation) async {
              persisted.complete(invocation);
              await release.future;
              if (scenario != 'return') invocation.requireAuthority();
            };
            now = plan.nextAt!;
            final tick = local.tick();
            final invocation = await persisted.future.timeout(
              const Duration(seconds: 5),
            );
            final turnId = host.committedTurnId;
            final claimed = local.list().single;
            final beforeClose = scenario == 'pause'
                ? await local.setEnabled(
                    plan.id,
                    false,
                    expectedRevision: claimed.revision,
                  )
                : claimed;
            final closed = local.close();
            if (scenario == 'revoke') {
              final authority = host.authority!;
              restoredAuthority = (
                ownerId: authority.ownerId,
                deviceId: authority.deviceId,
                epoch: authority.epoch + 1,
              );
              host.changeAuthority(restoredAuthority);
            }
            release.complete();
            await Future.wait([tick, closed]);
            expect(host.modelCalls, 1, reason: scenario);
            expect(host.recoveredRequests, isEmpty, reason: scenario);
            await app.dispose();
            host.dispose();

            app = await boot();
            final reopened = app.localSchedules!;
            final completions = <ScheduleRun>[];
            final listener = reopened.completed.listen(completions.add);
            try {
              await reopened.tick();
              await reopened.tick();
              final restored = reopened.list().single;
              expect(host.recoveredRequests, [
                invocation.run.requestId,
              ], reason: scenario);
              expect(
                reopened.runs(plan.id).single.turnId,
                turnId,
                reason: scenario,
              );
              expect(host.modelCalls, 0, reason: scenario);
              expect(completions, isEmpty, reason: scenario);
              final revoked = scenario == 'revoke';
              expect(
                restored.enabled,
                !revoked && beforeClose.enabled,
                reason: scenario,
              );
              expect(
                restored.nextAt,
                revoked ? null : beforeClose.nextAt,
                reason: scenario,
              );
              expect(
                restored.revision,
                beforeClose.revision + (revoked ? 1 : 0),
                reason: scenario,
              );
              if (revoked) {
                expect(restored.readiness, ScheduleReadiness.unauthorized);
              }

              now = claimed.nextAt!;
              await reopened.tick();
              await reopened.tick();
              expect(
                host.modelCalls,
                restored.enabled ? 1 : 0,
                reason: scenario,
              );
              expect(
                reopened.runs(plan.id),
                hasLength(restored.enabled ? 2 : 1),
                reason: scenario,
              );
              expect(await app.agent.searchMessages(conversation), [
                'Run the daily report',
                '本机定时验证结果',
                if (restored.enabled) ...['Run the daily report', '本机定时验证结果'],
              ], reason: scenario);
            } finally {
              await listener.cancel();
            }
          } finally {
            if (!release.isCompleted) release.complete();
            await app.dispose();
            host.dispose();
          }
        }
      },
    );

    test(
      'lost reply and unreadable journal reconcile across restart and reauthorization without undoing pause',
      () async {
        var requests = 0;
        final support = Directory(p.join(root.path, 'recover-app'));
        late ScheduleConversationHost host;
        Future<V3AppServices> boot() => V3AppServices.bootstrap(
          directory: support,
          home: root,
          secrets: Memory(),
          apiBaseUrl: 'http://127.0.0.1:9',
          client: MockClient((_) async {
            requests++;
            throw StateError('Fixture has no network');
          }),
          localScheduleHost: (agent, _) =>
              host = ScheduleConversationHost(agent, support),
          localScheduleClock: () => now,
        );
        var app = await boot();
        try {
          await app.credentialsReady;
          final original = await app.agent.create(
            'Recover persisted result',
            workspace: workspace,
            model: const ModelDescriptor('fixture-provider', 'fixture-model'),
          );
          var local = app.localSchedules!;
          final plan = await local.create(
            ScheduleDraft(
              title: 'Read after restart',
              conversationId: original,
              instruction: 'Append once',
              rule: daily(),
            ),
            creationKey: 'recover-entry',
          );
          now = plan.nextAt!;
          host.loseExecutionReply = true;
          host.receiptReadable = false;
          await local.tick();
          final pending = local.runs(plan.id).single;
          expect(pending.state, ScheduleRunState.reconciling);
          expect(pending.endedAt, isNull);
          expect(local.list().single.enabled, isTrue);
          expect(host.modelCalls, 1);
          expect(host.recoveredRequests, [pending.requestId]);
          final originalTurn = host.committedTurnId!;
          final completedHistory = await app.agent.searchMessages(original);
          expect(completedHistory, ['Append once', '本机定时验证结果']);

          // Even a later due time cannot submit while the receipt is unresolved.
          now = now.add(const Duration(days: 1));
          await local.tick();
          expect(host.modelCalls, 1);
          expect(host.recoveredRequests, [
            pending.requestId,
            pending.requestId,
          ]);
          final paused = await local.setEnabled(
            plan.id,
            false,
            expectedRevision: local.list().single.revision,
          );
          final authority = host.authority!;
          await app.dispose();
          host.dispose();
          app = await boot();
          local = app.localSchedules!;
          final notifications = <ScheduleRun>[];
          final listener = local.completed.listen(notifications.add);
          addTearDown(listener.cancel);
          host.changeAuthority((
            ownerId: 'different-owner',
            deviceId: authority.deviceId,
            epoch: 2,
          ));
          await local.tick();
          expect(local.list(), isEmpty);
          expect(host.recoveredRequests, isEmpty);
          host.workspaceAuthorized = false;
          host.changeAuthority((
            ownerId: authority.ownerId,
            deviceId: authority.deviceId,
            epoch: 3,
          ));
          await local.tick();
          expect(
            local.runs(plan.id).single.state,
            ScheduleRunState.reconciling,
          );
          expect(host.recoveredRequests, isEmpty);

          host.workspaceAuthorized = true;
          host.changeAuthority((
            ownerId: authority.ownerId,
            deviceId: authority.deviceId,
            epoch: 4,
          ));
          await local.tick();
          await local.tick();
          final receipt = local.runs(plan.id).single;
          expect(receipt.state, ScheduleRunState.completed);
          expect(receipt.requestId, pending.requestId);
          expect(receipt.turnId, originalTurn);
          expect(host.recoveredRequests, [pending.requestId]);
          expect(host.modelCalls, 0);
          expect(local.list().single.enabled, isFalse);
          expect(local.list().single.nextAt, isNull);
          expect(local.list().single.revision, paused.revision);
          expect(await app.agent.searchMessages(original), completedHistory);
          expect(notifications, isEmpty);
          expect(requests, 0);
        } finally {
          await app.dispose();
          host.dispose();
        }
      },
    );

    test(
      'desktop services append one controlled result to the original journal across restart',
      () async {
        var requests = 0;
        final support = Directory(p.join(root.path, 'app'));
        late ScheduleConversationHost host;
        Future<V3AppServices> boot() => V3AppServices.bootstrap(
          directory: support,
          home: root,
          secrets: Memory(),
          apiBaseUrl: 'http://127.0.0.1:9',
          client: MockClient((_) async {
            requests++;
            throw StateError('This fixture has no network access');
          }),
          localScheduleHost: (agent, _) =>
              host = ScheduleConversationHost(agent, support),
          localScheduleClock: () => now,
        );
        var app = await boot();
        try {
          await app.credentialsReady;
          final conversation = await app.agent.create(
            'Planned conversation',
            workspace: workspace,
            model: const ModelDescriptor('fixture-provider', 'fixture-model'),
          );
          final schedules = app.localSchedules!;
          final plan = await schedules.create(
            ScheduleDraft(
              title: 'App schedule',
              conversationId: conversation,
              instruction: 'Use the original task thread',
              rule: daily(),
            ),
            creationKey: 'app-entry',
          );
          expect(plan.target.workspace, workspace.resolveSymbolicLinksSync());
          expect(plan.target.modelId, 'fixture-model');
          now = plan.nextAt!;
          final completion = schedules.completed.first;
          await schedules.tick();
          final run = await completion.timeout(const Duration(seconds: 5));
          expect(run.state, ScheduleRunState.completed);
          expect(host.modelCalls, 1);
          expect(await app.agent.searchMessages(conversation), [
            'Use the original task thread',
            '本机定时验证结果',
          ]);
          await app.dispose();
          host.dispose();
          app = await boot();
          await app.localSchedules!.tick();
          expect(
            app.localSchedules!.list().single.draft.conversationId,
            conversation,
          );
          expect(app.localSchedules!.runs(plan.id).single.turnId, run.turnId);
          expect(await app.agent.searchMessages(conversation), [
            'Use the original task thread',
            '本机定时验证结果',
          ]);
          expect(host.modelCalls, 0);
          expect(requests, 0);
        } finally {
          await app.dispose();
          host.dispose();
        }
      },
    );
  });

  group('calendar', () {
    test(
      'workdays cross weekend and calendar year in the captured time zone',
      () {
        final rule = ScheduleRule.recurring(
          frequency: ScheduleFrequency.weekdays,
          timeZone: 'Asia/Shanghai',
          hour: 9,
          minute: 0,
        );
        expect(
          rule.nextAfter(DateTime.utc(2027, 1, 1, 1)),
          DateTime.utc(2027, 1, 4, 1),
        );
        expect(
          rule.latestAtOrBefore(DateTime.utc(2027, 1, 3)),
          DateTime.utc(2027, 1, 1, 1),
        );
        expect(ScheduleRule.fromJson(rule.toJson()).timeZone, 'Asia/Shanghai');
      },
    );

    test('weekly keeps the weekday and skips a DST spring gap', () {
      final rule = ScheduleRule.recurring(
        frequency: ScheduleFrequency.weekly,
        weekday: DateTime.sunday,
        timeZone: 'America/New_York',
        hour: 2,
        minute: 30,
      );
      expect(
        rule.nextAfter(DateTime.utc(2026, 3, 7)),
        DateTime.utc(2026, 3, 15, 6, 30),
      );
      expect(
        rule.latestAtOrBefore(DateTime.utc(2026, 3, 9)),
        DateTime.utc(2026, 3, 1, 7, 30),
      );
    });

    test('a daylight saving fold yields one occurrence on that local day', () {
      final rule = daily(timeZone: 'America/New_York', hour: 1, minute: 30);
      final first = rule.nextAfter(DateTime.utc(2026, 11, 1))!;
      expect(
        first,
        anyOf(
          DateTime.utc(2026, 11, 1, 5, 30),
          DateTime.utc(2026, 11, 1, 6, 30),
        ),
      );
      expect(rule.nextAfter(first), DateTime.utc(2026, 11, 2, 6, 30));
      expect(rule.latestAtOrBefore(DateTime.utc(2026, 11, 1, 9)), first);
    });
  });
}
