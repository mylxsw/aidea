import 'dart:async';
import 'dart:io';
import 'package:askaide/v3/agent/session.dart';
import 'package:askaide/v3/agent/session_lock.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:flutter_agent_harness/harness.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart';
import 'session_test.dart' show reply;

void main() {
  const model = ModelDescriptor('aidea', 'demo');
  const limit = Duration(seconds: 4);
  test(
    'cancel head waiters and middle waiters without losing FIFO or releasing the owner',
    () async {
      final d = await Directory.systemTemp.createTemp('r5-queue-');
      addTearDown(() => d.delete(recursive: true));
      final entered = Completer<void>(), release = Completer<void>();
      final dir = d.resolveSymbolicLinksSync();
      final held = SessionLock.run(dir, () async {
        entered.complete();
        await release.future;
      }, waiting: Cancellation());
      await entered.future;
      final order = <int>[];
      final tokens = List.generate(10, (_) => Cancellation());
      final futures = [
        for (var i = 0; i < tokens.length; i++)
          SessionLock.run(dir, () async {
            order.add(i);
            return i;
          }, waiting: tokens[i]).then(
            (n) => n,
            onError: (Object e) {
              expect(e, isA<StateError>());
              return -1;
            },
          ),
      ];
      const dropped = [5, 0, 9, 1, 6];
      try {
        for (final i in dropped) {
          tokens[i].cancel();
        }
        for (final i in dropped) {
          expect(await futures[i].timeout(limit), -1);
        }
        expect(order, isEmpty);
        await expectLater(
          SessionLock.run(dir, () async => order.add(20)),
          throwsStateError,
        );
      } finally {
        release.complete();
        await held;
      }
      await Future.wait(futures).timeout(limit);
      expect(order, [2, 3, 4, 7, 8]);
      await SessionLock.run(dir, () async {
        order.add(10);
      });
      expect(order.last, 10);
    },
  );

  test(
    'plain resume of a stale rate limit cannot resume a newer rate limit',
    () async {
      final f = Fixture();
      await f.start();
      final first = f.app;
      addTearDown(first.dispose);
      final id = await first.agent.create(
        'paused',
        workspace: f.work,
        model: model,
      );
      await f.boot();
      var calls = 0;
      f.server.listen((r) async {
        await r.drain<void>();
        if (++calls <= 2) {
          r.response.statusCode = 429;
          r.response.headers.set('Retry-After', '61');
          r.response.write('{"error":{"type":"rate_limit_error","code":429}}');
          await r.response.close();
        } else {
          await reply(r.response);
        }
      });
      final original = await first.agent.send(id, 'A');
      expect(original?.status, 'paused');
      final stale = await f.app.agent.open(id);
      int sequence(AgentSession s) => s.conversation.timeline
          .lastWhere((e) => e.type == 'runPaused')
          .data['sequence'];
      final before = sequence(stale);
      final next = await first.agent.resume(id);
      expect(next?.status, 'paused');
      expect(next?.turnId, original?.turnId);
      final after = sequence(await first.agent.open(id));
      expect(after, isNot(before));
      await expectLater(f.app.agent.resume(id), throwsStateError);
      expect(sequence(stale), after);
      expect(stale.conversation.status, 'paused');
      expect(calls, 2);
      await expectLater(
        f.app.agent.retry(id, expectedRequestId: 'stale'),
        throwsStateError,
      );
      expect(calls, 2);
      expect((await f.app.agent.resume(id))?.status, 'completed');
      expect(calls, 3);
    },
  );

  test(
    'disposing multiple cold opens leaves the holder and a third observer intact',
    () async {
      final f = Fixture();
      await f.start();
      final first = f.app;
      addTearDown(first.dispose);
      final id = await first.agent.create('A', workspace: f.work, model: model);
      final owner = await first.agent.open(id);
      await f.boot();
      final second = f.app;
      addTearDown(second.dispose);
      await f.boot();
      final third = f.app;
      final pending = Completer<Approval>();
      owner.addListener(() {
        if (owner.approvals.isNotEmpty && !pending.isCompleted) {
          pending.complete(owner.approvals.single);
        }
      });
      var calls = 0;
      f.server.listen((r) async {
        await r.drain<void>();
        await reply(
          r.response,
          tool: ++calls == 1 ? 'write_file' : null,
          args: {'path': 'kept.md', 'content': 'once'},
        );
      });
      final turn = first.agent.send(id, 'write');
      final item = await pending.future.timeout(const Duration(seconds: 12));
      final opens = List.generate(
        8,
        (_) => expectLater(second.agent.open(id), throwsStateError),
      );
      var observed = false;
      final read = third.agent.open(id).then((s) {
        observed = true;
        return s;
      });
      try {
        await Future.wait([
          ...opens,
          second.dispose(),
          second.dispose(),
        ]).timeout(limit);
        expect(observed, isFalse);
        expect(owner.approvals.single, same(item));
        expect(calls, 1);
      } finally {
        owner.decide(item, Decision.once);
      }
      expect((await turn)?.status, 'completed');
      expect((await read).conversation.status, 'completed');
      expect(File('${f.work.path}/kept.md').readAsStringSync(), 'once');
      expect(calls, 2);
    },
  );
}
