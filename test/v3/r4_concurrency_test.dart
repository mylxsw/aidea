import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:askaide/v3/agent/session.dart';
import 'package:askaide/v3/agent/session_lock.dart';
import 'package:askaide/v3/app/services.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:flutter_agent_harness/harness.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart';
import 'session_test.dart' show reply;

void main() {
  const model = ModelDescriptor('aidea', 'demo');
  const wait = Duration(seconds: 4);
  late Fixture f;
  late String id;
  late V3AppServices first, second;
  late AgentSession owner;
  late int calls;

  setUp(() async {
    f = Fixture();
    await f.start();
    first = f.app;
    addTearDown(first.dispose);
    id = await first.agent.create('shared', workspace: f.work, model: model);
    owner = await first.agent.open(id);
    await f.boot();
    second = f.app;
    calls = 0;
  });

  Future<String> observe(Future<TurnOutcome?> task) async {
    try {
      return (await task)?.status ?? 'no turn';
    } catch (e) {
      return e.runtimeType.toString();
    }
  }

  Future<({Approval item, Future<String> result})> hold() async {
    final pending = Completer<Approval>();
    owner.addListener(() {
      if (owner.approvals.isNotEmpty && !pending.isCompleted) {
        pending.complete(owner.approvals.single);
      }
    });
    f.server.listen((r) async {
      await r.drain<void>();
      await reply(
        r.response,
        tool: ++calls == 1 ? 'write_file' : null,
        args: {'path': 'approved.txt', 'content': 'example'},
      );
    });
    final result = observe(first.agent.send(id, 'write'));
    final item = await pending.future.timeout(const Duration(seconds: 12));
    return (item: item, result: result);
  }

  test('a queued answer to question one cannot answer question two', () async {
    final arrived = Completer<void>();
    final release = Completer<void>();
    final answers = <String>[];
    f.server.listen((r) async {
      final body = jsonDecode(await utf8.decoder.bind(r).join());
      final n = ++calls;
      if (n > 1) {
        final result = jsonDecode(body['messages'].last['content']);
        answers.add(result['text']);
      }
      if (n == 2) {
        arrived.complete();
        await release.future;
      }
      await reply(
        r.response,
        tool: n < 3 ? 'ask_user' : null,
        args: {
          'question': n == 1 ? 'Which city?' : 'What day?',
          'allowFreeText': true,
        },
      );
    });
    final paused = await first.agent.send(id, 'plan');
    expect(paused?.status, 'paused');
    final other = await second.agent.open(id);
    final seq = other.conversation.timeline
        .lastWhere((e) => e.type == 'runPaused')
        .data['sequence'];
    final firstAnswer = first.agent.resumeWithAnswer(
      id,
      const QuestionAnswer.text('Paris'),
    );
    await arrived.future.timeout(const Duration(seconds: 12));
    // The second owner still displays the first question. The response carrying
    // the second question has not even been sent by our HTTP server.
    final stale = observe(
      second.agent.resumeWithAnswer(id, const QuestionAnswer.text('Rome')),
    );
    await Future<void>.delayed(const Duration(milliseconds: 150));
    final wasBusy = other.busy;
    release.complete();
    final next = await firstAnswer;
    expect(next?.status, 'paused');
    expect(next?.turnId, paused?.turnId);
    final secondSeq = owner.conversation.timeline
        .lastWhere((e) => e.type == 'runPaused')
        .data['sequence'];
    expect(secondSeq, isNot(seq));
    final result = await stale;
    expect(result, 'StateError');
    expect(
      other.conversation.timeline
          .lastWhere((e) => e.type == 'runPaused')
          .data['sequence'],
      secondSeq,
    );
    await other.restore(true);
    expect(
      answers,
      ['Paris'],
      reason:
          'pause $seq -> $secondSeq, queued=$wasBusy, result=$result, calls=$calls',
    );
    expect(calls, 2);
    expect(other.conversation.status, 'paused');
    expect(
      other.conversation.timeline.where((e) => e.type == 'questionAnswered'),
      hasLength(1),
    );
    expect(
      (await second.agent.resumeWithAnswer(
        id,
        const QuestionAnswer.text('Friday'),
      ))?.status,
      'completed',
    );
    expect(answers, ['Paris', 'Friday']);
  });

  test(
    'dispose during first open is independent of another owner approval',
    () async {
      final turn = await hold();
      final opened = second.agent
          .open(id)
          .then(
            (_) => 'opened',
            onError: (Object e) => e.runtimeType.toString(),
          );
      final closing = second.dispose();
      final done = await closing
          .then((_) => true)
          .timeout(wait, onTimeout: () => false);
      final waiting = owner.approvals.isNotEmpty;
      owner.decide(turn.item, Decision.deny);
      await turn.result;
      final openedAs = await opened;
      await closing;
      expect(openedAs, 'StateError');
      expect(waiting, isTrue);
      expect(
        done,
        isTrue,
        reason:
            'dispose pending until unrelated approval was released, open=$openedAs',
      );
    },
  );

  test('cancelling a queued send finishes before the holder answers', () async {
    final other = await second.agent.open(id);
    final turn = await hold();
    final queued = observe(other.send(model, ThinkingLevel.off, 'queued'));
    var refreshed = false;
    final follower = other.restore(true).then((_) => refreshed = true);
    await other.cancelAsync();
    final busyAfterCancel = other.busy;
    final early = await queued.timeout(wait, onTimeout: () => 'pending');
    final busy = other.busy;
    final bypassedOwner = await follower.timeout(
      const Duration(milliseconds: 150),
      onTimeout: () => false,
    );
    final waiting = owner.approvals.isNotEmpty;
    owner.decide(turn.item, Decision.deny);
    final outcome = await turn.result;
    final eventual = await queued;
    await follower;
    expect(refreshed, isTrue);
    expect(bypassedOwner, isFalse);
    expect(busyAfterCancel, isFalse);
    expect(waiting, isTrue);
    expect(outcome, 'completed');
    expect(calls, 2);
    expect(
      early,
      isNot('pending'),
      reason: 'busy=$busy, after approval=$eventual',
    );
    expect(busy, isFalse);
  });

  test('delete respects the other owner active approval and journal', () async {
    await second.agent.open(id);
    final turn = await hold();
    final dir = Directory('${f.support.path}/sessions/$id');
    final deletion = second.agent
        .delete(id)
        .then<Object>((_) => 'deleted', onError: (Object e) => e);
    final early = await deletion.timeout(wait, onTimeout: () => 'pending');
    final exists = dir.existsSync();
    final pending = owner.approvals.isNotEmpty;
    owner.decide(turn.item, Decision.once);
    final outcome = await turn.result;
    final finalState = await deletion;
    expect(
      finalState,
      isA<SessionLockBusy>().having(
        (error) => error.message,
        'message',
        '会话正被占用，请稍后重试',
      ),
    );
    expect(second.agent.info(id).id, id);
    expect(outcome, 'completed');
    final wrote = File('${f.work.path}/approved.txt').existsSync();
    expect(wrote, isTrue);
    expect(
      exists || !pending,
      isTrue,
      reason:
          'before approval=$early, pending=$pending, dir=$exists, result=$outcome, wrote=$wrote, delete=$finalState',
    );
  });

  test('a different session can run while one awaits approval', () async {
    final key = await first.agent.create(
      'independent',
      workspace: f.work,
      model: model,
    );
    final turn = await hold();
    final other = observe(first.agent.send(key, 'separate'));
    final result = await other.timeout(wait, onTimeout: () => 'pending');
    owner.decide(turn.item, Decision.deny);
    await turn.result;
    await other;
    expect(result, 'completed');
  });

  test('rejecting a stale target releases locks for the valid retry', () async {
    f.server.listen((r) async {
      await r.drain<void>();
      if (++calls == 1) {
        r.response.statusCode = 400;
        r.response.write('{"error":{"message":"invalid"}}');
        await r.response.close();
      } else {
        await reply(r.response);
      }
    });
    expect((await first.agent.send(id, 'A'))?.status, 'failed');
    final a = owner.failedRequestId!;
    await second.agent.open(id);
    await expectLater(
      first.agent.retry(id, expectedRequestId: 'wrong'),
      throwsStateError,
    );
    expect(
      (await second.agent.retry(id, expectedRequestId: a))?.status,
      'completed',
    );
    expect(calls, 2);
  });

  test('paused retry still directs the caller to resume', () async {
    f.server.listen((r) async {
      await r.drain<void>();
      await reply(
        r.response,
        tool: 'ask_user',
        args: {'question': 'Name?', 'allowFreeText': true},
      );
    });
    expect((await first.agent.send(id, 'question'))?.status, 'paused');
    await expectLater(
      first.agent.retry(id),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('resume'),
        ),
      ),
    );
  });
}
