import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:askaide/v3/agent/projection.dart';
import 'package:askaide/v3/agent/session.dart';
import 'package:askaide/v3/agent/service.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:askaide/v3/capabilities/config.dart';
import 'package:flutter_agent_harness/harness.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart';

Future<void> reply(
  HttpResponse r, {
  String? tool,
  Json args = const {},
  String text = 'hello',
}) async {
  r.headers.contentType = ContentType('text', 'event-stream');
  void frame(Json j) => r.write('data: ${jsonEncode(j)}\n\n');
  void delta(Json d, [String? finish]) => frame({
    'choices': [
      {'index': 0, 'delta': d, 'finish_reason': finish},
    ],
  });
  delta({'role': 'assistant', 'reasoning_content': 'thought'});
  if (tool == null) {
    delta({'content': text});
  } else {
    delta({
      'tool_calls': [
        {
          'index': 0,
          'id': 'call1',
          'type': 'function',
          'function': {'name': tool, 'arguments': jsonEncode(args)},
        },
      ],
    });
  }
  delta({}, tool == null ? 'stop' : 'tool_calls');
  frame({
    'choices': [],
    'usage': {'prompt_tokens': 11, 'completion_tokens': 3, 'total_tokens': 14},
  });
  r.write('data: [DONE]\n\n');
  await r.close();
}

void main() {
  late Fixture f;
  late String id;
  late AgentSession s;
  setUp(() async {
    f = Fixture();
    await f.start();
    await f.app.settings.save(
      workspace: f.work.path,
      model: const ModelDescriptor('aidea', 'demo', supportReasoning: true),
      thinking: ThinkingLevel.high,
    );
    id = await f.app.agent.create('First');
    s = await f.app.agent.open(id);
  });
  test(
    'weekly review survives restart, rejects stale edits and never runs a prompt',
    () async {
      final before = WeeklyReview.following(DateTime(2026, 12, 28, 8, 59));
      expect(before.next, DateTime(2026, 12, 28, 9));
      final after = WeeklyReview.following(before.next);
      expect(after.next, DateTime(2027, 1, 4, 9));
      await f.app.agent.setWeekly(id, null, before);
      final paused = WeeklyReview(before.next, paused: true);
      await f.app.agent.setWeekly(id, before, paused);
      await expectLater(
        f.app.agent.setWeekly(id, before, null),
        throwsStateError,
      );
      await f.app.dispose();
      await f.boot();
      final agent = f.app.agent;
      expect(agent.sessions.single.weekly!.paused, isTrue);
      await agent.setWeekly(id, paused, after);
      expect(agent.sessions.single.weekly!.next, after.next);
      await agent.setWeekly(id, after, null);
      expect(agent.sessions.single.weekly, isNull);
      expect(await agent.taskEvents(id), isEmpty);
    },
  );
  for (final restart in [false, true]) {
    test(
      'pause and restore a scheduled response once, restart=$restart',
      () async {
        final received = Completer<void>();
        final paused = Completer<void>();
        var count = 0;
        f.server.listen((r) async {
          count++;
          await r.drain<void>();
          received.complete();
          await paused.future.timeout(const Duration(seconds: 5));
          await reply(r.response);
        });
        final agent = f.app.agent;
        final outcome = agent.send(id, 'timed response');
        await received.future;
        await agent.schedule(
          id,
          restart
              ? const Duration(minutes: 5)
              : const Duration(milliseconds: 400),
        );
        await agent.togglePlan(id, agent.info(id).plan!);
        // Release the response only after the plan is paused, regardless of
        // index write latency. Still cross the original 400 ms deadline.
        paused.complete();
        expect(s.scheduled, isNull);
        expect(s.held, isTrue);
        expect(agent.info(id).plan!.paused, isTrue);
        await Future<void>.delayed(const Duration(milliseconds: 450));
        expect(s.busy, isTrue);
        await agent.togglePlan(id, agent.info(id).plan!);
        final deadline = agent.info(id).plan!.next;
        expect(s.scheduled, isNotNull);
        if (restart) {
          await f.app.dispose();
          await outcome;
          await f.boot();
          final restored = f.app.agent;
          final plan = restored.info(id).plan!;
          expect(plan.next, deadline);
          await expectLater(restored.togglePlan(id, plan), throwsStateError);
          expect(restored.info(id).plan!.paused, isFalse);
          expect(restored.info(id).plan!.next, deadline);
          await restored.clearPlan(id, plan);
          expect(restored.info(id).plan, isNull);
        } else {
          expect((await outcome)?.status, 'completed');
          // Journal completion and index writes are separate transactions.
          final cleared = Completer<void>();
          void check() {
            if (!cleared.isCompleted && agent.info(id).plan == null) {
              cleared.complete();
            }
          }

          agent.addListener(check);
          check();
          await cleared.future.timeout(const Duration(seconds: 3));
          agent.removeListener(check);
          expect(agent.info(id).plan, isNull);
        }
        expect(count, 1);
      },
    );
  }
  test(
    'timed pause holds provider response without resending the turn',
    () async {
      final received = Completer<void>(), release = Completer<void>();
      var count = 0;
      f.server.listen((r) async {
        count++;
        await r.drain<void>();
        received.complete();
        await release.future;
        await reply(r.response);
      });
      final outcome = f.app.agent.send(id, 'test pause');
      await received.future;
      s.hold();
      release.complete();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(s.busy, isTrue);
      expect(s.held, isTrue);
      s.hold(resumeAfter: const Duration(milliseconds: 50));
      expect(s.scheduled, isNotNull);
      expect((await outcome)?.status, 'completed');
      expect(s.scheduled, isNull);
      expect(s.held, isFalse);
      expect(count, 1);
    },
  );
  test(
    'guest BYOK never forwards account credentials or journals private input',
    () async {
      await f.app.account.logout();
      final config = ModelProviderConfig(
        'openrouter',
        f.url,
        endpointPath: '/custom',
        includeStreamUsage: false,
      );
      await f.app.settings.save(
        providers: [config],
        customModels: [const ModelDescriptor('openrouter', 'example')],
      );
      await f.app.models.credentials(
        config,
        key: 'mock-key-private',
        headers: {'X-Gateway': 'mock-header-private'},
      );
      await f.app.agent.edit(
        id,
        model: const ModelDescriptor('openrouter', 'example'),
      );
      f.server.listen((r) async {
        expect(r.uri.path, '/custom');
        expect(r.headers.value('Authorization'), 'Bearer mock-key-private');
        expect(r.headers.value('X-Gateway'), 'mock-header-private');
        expect(r.headers.value('X-Title'), 'AIdea');
        expect(r.headers.value('X-AIdea-Protocol'), isNull);
        final body = await utf8.decoder.bind(r).join();
        expect(body, isNot(contains('mock-key-private')));
        expect(body, isNot(contains('stream_options')));
        await reply(r.response);
      });
      expect(
        (await f.app.agent.send(
          id,
          'test mock-key-private mock-header-private',
        ))?.answer,
        'hello',
      );
      expect(f.contents, isNot(contains('mock-key-private')));
      expect(f.contents, isNot(contains('mock-header-private')));
    },
  );
  test(
    'official SSE, real tool, continuation, usage, recovery and metadata',
    () async {
      File('${f.work.path}/note').writeAsStringSync('local file');
      final requests = <Json>[];
      f.server.listen((r) async {
        expect(r.uri.path, '/v1/chat/completions');
        expect(r.headers.value('Authorization'), 'Bearer test-login-secret');
        expect(r.headers.value('X-AIdea-Protocol'), 'openai');
        requests.add(jsonDecode(await utf8.decoder.bind(r).join()));
        await reply(
          r.response,
          tool: requests.length == 1 ? 'read_file' : null,
          args: {'path': 'note'},
        );
      });
      final c = s.conversation;
      final live = <Attempt>[];
      c.addListener(() => live.addAll(c.attempts.values));
      final result = await f.app.agent.send(id, 'read note');
      expect(
        result?.answer,
        'hello',
        reason: '${s.error} ${c.error} ${c.status}',
      );
      expect(requests, hasLength(2));
      final first = requests.first;
      expect(first['reasoning_effort'], 'high');
      expect(first['tool_choice'], 'auto');
      expect(first['parallel_tool_calls'], false);
      expect(first['stream_options']['include_usage'], true);
      expect(first['tools'], isNotEmpty);
      final messages = requests.last['messages'] as List;
      expect(messages.last['role'], 'tool');
      expect(messages.last['content'], contains('local file'));
      expect(messages[messages.length - 2]['reasoning_content'], 'thought');
      expect(live.any((e) => e.thinking == 'thought'), isTrue);
      expect(live.any((e) => e.text == 'hello'), isTrue);
      expect(c.messages.last.text, 'hello');
      expect(c.attempts, isEmpty);
      expect(
        c.timeline.map((e) => e.type),
        containsAll([
          'toolStarted',
          'toolFinished',
          'modelUsageReported',
          'modelResponded',
        ]),
      );
      final usage = c.timeline.lastWhere(
        (e) => e.kind == TimelineKind.modelUsageReported,
      );
      expect(usage.inputTokens, 11);
      expect(usage.outputTokens, 3);
      expect(c.artifacts['note']?.operation, 'read_file');
      await f.app.agent.edit(
        id,
        pinned: true,
        title: 'Pinned',
        archived: true,
        thinking: ThinkingLevel.low,
      );
      final second = await f.app.agent.create('Second');
      expect(f.app.agent.selected, second);
      await f.app.agent.select(id);
      await f.app.dispose();
      await f.boot();
      expect(f.app.agent.selected, id);
      final info = f.app.agent.sessions.first;
      expect(info.title, 'Pinned');
      expect(info.archived, isTrue);
      expect(info.thinking, ThinkingLevel.low);
      final restored = (await f.app.agent.open(id)).conversation;
      expect(restored.messages.map((e) => e.text), ['read note', 'hello']);
      expect(restored.artifacts.containsKey('note'), isTrue);
      expect(f.contents, isNot(contains('test-login-secret')));
      await f.app.agent.delete(id);
      expect(f.app.agent.sessions.single.id, second);
    },
  );
  for (final status in [400, 401, 402]) {
    test('HTTP $status maps to Chinese recovery and retry', () async {
      var first = true;
      f.server.listen((r) async {
        await r.drain<void>();
        if (first) {
          first = false;
          r.response.statusCode = status;
          r.response.write('{"error":{"message":"private"}}');
          await r.response.close();
        } else {
          await reply(r.response);
        }
      });
      expect((await f.app.agent.send(id, 'hi'))?.status, 'failed');
      expect(
        s.conversation.error,
        contains({400: '30 分钟', 401: '登录', 402: '智慧果'}[status]!),
      );
      expect((await f.app.agent.retry(id))?.answer, 'hello');
      expect(s.conversation.error, isNull);
    });
  }
  test('answer a paused question after restart', () async {
    var first = true;
    f.server.listen((r) async {
      final body = jsonDecode(await utf8.decoder.bind(r).join());
      if (first) {
        first = false;
        await reply(
          r.response,
          tool: 'ask_user',
          args: {'question': 'continue?', 'allowFreeText': true},
        );
      } else {
        expect(body['messages'].last['content'], contains('yes'));
        await reply(r.response);
      }
    });
    final paused = await f.app.agent.send(id, 'ask');
    expect(paused?.status, 'paused');
    await f.app.dispose();
    await f.boot();
    final resumed = await f.app.agent.resume(id, 'yes');
    expect(resumed?.turnId, paused?.turnId);
    expect(resumed?.answer, 'hello');
  });
  test('cancel live HTTP request', () async {
    final started = Completer<void>();
    f.server.listen((r) async {
      await r.drain<void>();
      started.complete();
    });
    final task = f.app.agent.send(id, 'stop');
    await started.future.timeout(const Duration(seconds: 4));
    await s.cancelAsync();
    expect((await task)?.status, 'cancelled');
    expect(s.busy, isFalse);
  });
  for (final mode in [ApprovalMode.auto, ApprovalMode.deny]) {
    test(
      'workspace write respects ${mode.name} without pending approval',
      () async {
        await f.app.settings.save(approval: mode);
        var first = true;
        f.server.listen((r) async {
          await r.drain<void>();
          final tool = first ? 'write_file' : null;
          first = false;
          await reply(
            r.response,
            tool: tool,
            args: {'path': 'result.txt', 'content': 'saved'},
          );
        });
        final result = await f.app.agent.send(id, 'write file');
        expect(result?.answer, 'hello');
        expect(
          s.conversation.timeline.map((e) => e.type),
          isNot(contains('approvalRequested')),
        );
        expect(
          File('${f.work.path}/result.txt').existsSync(),
          mode == ApprovalMode.auto,
        );
      },
    );
  }
  for (final decision in [...Decision.values, null]) {
    test('write approval $decision', () async {
      var first = true;
      f.server.listen((r) async {
        await r.drain<void>();
        final tool = first ? 'write_file' : null;
        first = false;
        await reply(
          r.response,
          tool: tool,
          args: {'path': 'new.txt', 'content': 'saved'},
        );
      });
      final pending = Completer<Approval>();
      s.addListener(() {
        if (s.approvals.isNotEmpty && !pending.isCompleted) {
          pending.complete(s.approvals.single);
        }
      });
      final task = f.app.agent.send(id, 'write');
      final item = await pending.future.timeout(const Duration(seconds: 4));
      if (decision == null) {
        await s.cancelAsync();
      } else {
        if (decision == Decision.session) expect(item.supportsSession, isTrue);
        s.decide(item, decision);
      }
      final result = await task;
      expect(s.approvals, isEmpty);
      expect(result?.status, decision == null ? 'cancelled' : 'completed');
      expect(
        File('${f.work.path}/new.txt').existsSync(),
        decision == Decision.once || decision == Decision.session,
      );
      expect(
        s.conversation.timeline.map((e) => e.type),
        contains('approvalRequested'),
      );
      if (decision != null) {
        expect(
          s.conversation.timeline.map((e) => e.type),
          contains('approvalDecided'),
        );
      }
    });
  }
  test('discard only the affected attempt', () {
    final c = s.conversation;
    for (final id in ['a', 'b']) {
      for (final type in ['textDelta', 'thinkingDelta']) {
        c.accept({'type': type, 'attemptId': id, 'text': id}, official: true);
      }
    }
    c.accept({
      'type': 'modelAttemptFailed',
      'attemptId': 'a',
      'disposition': 'retry',
    }, official: true);
    expect(c.attempts.keys, ['b']);
    expect(c.attempts['b']?.thinking, 'b');
    c.accept({'type': 'modelAttemptAborted', 'attemptId': 'b'}, official: true);
    expect(c.attempts, isEmpty);
  });
}
