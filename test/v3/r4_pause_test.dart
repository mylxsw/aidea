import 'dart:async';
import 'dart:io';

import 'package:askaide/v3/models/config.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart';
import 'session_test.dart' show reply;

void main() {
  test('cancel from an old pause must not cancel a different turn', () async {
    final f = Fixture();
    await f.start();
    final first = f.app;
    addTearDown(first.dispose);
    final id = await first.agent.create(
      'overlap',
      workspace: f.work,
      model: const ModelDescriptor('aidea', 'demo'),
    );
    await f.boot();
    final second = f.app;
    final started = Completer<void>();
    final release = Completer<void>();
    var calls = 0;
    f.server.listen((HttpRequest r) async {
      await r.drain<void>();
      final n = ++calls;
      if (n == 3) {
        started.complete();
        await release.future;
      }
      await reply(
        r.response,
        tool: n.isOdd ? 'ask_user' : null,
        args: {'question': n == 1 ? 'City?' : 'Day?', 'allowFreeText': true},
      );
    });
    final original = await first.agent.send(id, 'task one');
    expect(original?.status, 'paused');
    final stale = await second.agent.open(id);
    expect((await first.agent.resume(id, 'Paris'))?.status, 'completed');
    final issuing = first.agent.send(id, 'task two');
    await started.future.timeout(const Duration(seconds: 12));
    expect(stale.conversation.status, 'paused');
    expect(
      stale.conversation.timeline.lastWhere((e) => e.type == 'runPaused').runId,
      original?.turnId,
    );
    // The second owner sees only task one. Task two has no pause on disk yet.
    final cancel = stale.cancelAsync().then(
      (_) => 'returned',
      onError: (Object e) => e.runtimeType.toString(),
    );
    final early = await cancel.timeout(
      const Duration(milliseconds: 350),
      onTimeout: () => 'queued',
    );
    release.complete();
    final newer = await issuing;
    expect(newer?.status, 'paused');
    expect(newer?.turnId, isNot(original?.turnId));
    final outcome = await cancel;
    expect(outcome, 'StateError');
    expect(
      stale.conversation.timeline.lastWhere((e) => e.type == 'runPaused').runId,
      newer?.turnId,
    );
    final current = await first.agent.open(id);
    await current.restore(true);
    final events = current.conversation.timeline.where(
      (e) => e.runId == newer?.turnId,
    );
    expect(
      current.conversation.status,
      'paused',
      reason:
          'cancel=$early/$outcome, task two=${events.map((e) => e.type).join(",")}',
    );
    expect(events.where((e) => e.type == 'cancelRequested'), isEmpty);
    expect(calls, 3);
  });
}
