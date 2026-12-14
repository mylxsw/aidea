import 'dart:convert';
import 'dart:io';
import 'package:askaide/v3/agent/session.dart';
import 'package:askaide/v3/capabilities/config.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:flutter_agent_harness/harness.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart';
import 'session_test.dart' show reply;

void main() {
  late Fixture f;
  late String id;
  late AgentSession session;
  const model = ModelDescriptor('aidea', 'demo');
  Future<void> restart() async {
    await f.app.dispose();
    await f.boot();
    session = await f.app.agent.open(id);
  }

  setUp(() async {
    f = Fixture();
    await f.start();
    id = await f.app.agent.create('R2', workspace: f.work, model: model);
    session = await f.app.agent.open(id);
  });

  List<String> serve({bool failFirst = false}) {
    final tasks = <String>[];
    f.server.listen((r) async {
      final body = jsonDecode(await utf8.decoder.bind(r).join());
      tasks.add(body['messages'].last['content']);
      if (failFirst && tasks.length == 1) {
        r.response.statusCode = 400;
        r.response.write('{"error":{"message":"invalid"}}');
        await r.response.close();
      } else {
        await reply(r.response);
      }
    });
    return tasks;
  }

  test('restart forgets draft and cannot replay a successful task', () async {
    final tasks = serve();
    await expectLater(f.app.agent.retry(id), throwsStateError);
    expect((await f.app.agent.send(id, 'A'))?.status, 'completed');
    await f.app.account.logout();
    expect(await f.app.agent.send(id, 'draft B'), isNull);
    expect(session.failureStage, FailureStage.beforeSubmit);
    expect(f.contents, isNot(contains('draft B')));
    await restart();
    await f.app.account.login('sam', 'password');
    expect(session.failureStage, isNull);
    await expectLater(f.app.agent.retry(id), throwsStateError);
    expect(tasks, ['A']);
  });

  test(
    'retry after restart uses committed failure and a fresh request ID',
    () async {
      final tasks = serve(failFirst: true);
      expect((await f.app.agent.send(id, 'committed A'))?.status, 'failed');
      expect(session.failureStage, FailureStage.failedTurn);
      await restart();
      expect(session.failureStage, FailureStage.failedTurn);
      expect((await f.app.agent.retry(id))?.status, 'completed');
      expect(tasks, ['committed A', 'committed A']);
      final ids = session.conversation.timeline
          .where((e) => e.type == 'runStarted')
          .map((e) => e.data['requestId']);
      expect(ids.toSet(), hasLength(2));
      expect(ids, isNot(contains(null)));
      await restart();
      await expectLater(f.app.agent.retry(id), throwsStateError);
    },
  );

  test(
    'bound retry accepts only the current committed failure after restart',
    () async {
      final tasks = serve(failFirst: true);
      expect((await f.app.agent.send(id, 'task'))?.status, 'failed');
      final target = session.failedRequestId!;
      await restart();
      expect(session.failedRequestId, target);
      await expectLater(
        f.app.agent.retry(id, expectedRequestId: 'stale'),
        throwsStateError,
      );
      expect(session.failedRequestId, target);
      expect(tasks, ['task']);
      expect(
        (await f.app.agent.retry(id, expectedRequestId: target))?.status,
        'completed',
      );
      expect(tasks, ['task', 'task']);
      expect(session.failedRequestId, isNull);
    },
  );

  test(
    'a stale retry button cannot run the newer draft or the old failure',
    () async {
      final tasks = serve(failFirst: true);
      await f.app.agent.send(id, 'first');
      final oldId = session.failedRequestId!;
      await f.app.account.logout();
      expect(await f.app.agent.send(id, 'private draft'), isNull);
      final draftId = session.failedRequestId!;
      expect(draftId, isNot(oldId));
      await f.app.account.login('sam', 'password');
      await expectLater(
        f.app.agent.retry(id, expectedRequestId: oldId),
        throwsStateError,
      );
      expect(session.failedRequestId, draftId);
      expect(tasks, ['first']);
      expect(f.contents, isNot(contains('private draft')));
      final marker = File('${f.support.path}/sessions/$id/retry.json');
      expect(jsonDecode(await marker.readAsString()), {
        'supersededRequestId': oldId,
      });
      await restart();
      for (final target in [oldId, draftId]) {
        await expectLater(
          f.app.agent.retry(id, expectedRequestId: target),
          throwsStateError,
        );
      }
      expect(tasks, ['first']);
    },
  );

  test('failure drafts are isolated between sessions', () async {
    final tasks = serve();
    final other = await f.app.agent.create(
      'Other',
      workspace: f.work,
      model: model,
    );
    await f.app.account.logout();
    for (final key in [id, other]) {
      expect(await f.app.agent.send(key, 'draft $key'), isNull);
      expect(
        (await f.app.agent.open(key)).failureStage,
        FailureStage.beforeSubmit,
      );
    }
    await f.app.account.login('sam', 'password');
    for (final key in [other, id]) {
      expect((await f.app.agent.retry(key))?.status, 'completed');
      await expectLater(f.app.agent.retry(key), throwsStateError);
    }
    expect(tasks, ['draft $other', 'draft $id']);
  });

  test(
    'new unsubmitted draft supersedes older failed request on restart',
    () async {
      final tasks = serve(failFirst: true);
      expect((await f.app.agent.send(id, 'task A'))?.status, 'failed');
      await f.app.account.logout();
      expect(await f.app.agent.send(id, 'task B'), isNull);
      expect(session.failureStage, FailureStage.beforeSubmit);
      expect(f.contents, isNot(contains('task B')));
      await restart();
      await f.app.account.login('sam', 'password');
      expect(session.failureStage, isNull);
      await expectLater(f.app.agent.retry(id), throwsStateError);
      expect(tasks, ['task A']);
    },
  );

  test(
    'retry after restart must not repeat an earlier tool after a superseding draft',
    () async {
      await f.app.settings.save(approval: ApprovalMode.auto);
      final prompts = <String>[];
      var calls = 0;
      f.server.listen((r) async {
        final body = jsonDecode(await utf8.decoder.bind(r).join());
        final last = body['messages'].last;
        calls++;
        if (last['role'] == 'user') {
          final String text = last['content'];
          prompts.add(text);
          if (text == 'Create one new note') {
            final call = {
              'index': 0,
              'type': 'function',
              'id': 'note_$calls',
              'function': {
                'name': 'write_file',
                'arguments': jsonEncode({
                  'path': 'note-${prompts.length}.md',
                  'content': 'example',
                }),
              },
            };
            final response = r.response;
            response.headers.contentType = ContentType('text', 'event-stream');
            for (final end in [false, true]) {
              final frame = {
                'choices': [
                  {
                    'index': 0,
                    'delta': end
                        ? {}
                        : {
                            'role': 'assistant',
                            'tool_calls': [call],
                          },
                    'finish_reason': end ? 'tool_calls' : null,
                  },
                ],
              };
              response.write('data: ${jsonEncode(frame)}\n\n');
            }
            response.write('data: [DONE]\n\n');
            await response.close();
            return;
          }
        }
        if (calls == 2) {
          r.response.statusCode = 400;
          r.response.write('{"error":{"message":"invalid"}}');
          await r.response.close();
        } else {
          await reply(r.response);
        }
      });
      expect(
        (await f.app.agent.send(id, 'Create one new note'))?.status,
        'failed',
      );
      expect(File('${f.work.path}/note-1.md').readAsStringSync(), 'example');
      await f.app.account.logout();
      expect(await f.app.agent.send(id, 'Summarize my notes'), isNull);
      expect(session.failureStage, FailureStage.beforeSubmit);
      await restart();
      await f.app.account.login('sam', 'password');
      expect(prompts, ['Create one new note']);
      await expectLater(f.app.agent.retry(id), throwsStateError);
      expect(
        File('${f.work.path}/note-2.md').existsSync(),
        false,
        reason: 'prompts=$prompts calls=$calls',
      );
      expect(prompts, ['Create one new note']);
    },
  );

  test(
    'writer busy before runStarted does not discard the pending request',
    () async {
      final tasks = serve();
      final repo = FileSessionRepository(
        Directory('${f.support.path}/sessions/$id'),
      );
      final writer = await repo.open();
      try {
        expect(await f.app.agent.send(id, 'draft'), isNull);
        expect(session.error, contains('占用'));
        expect(session.error, isNot(contains('密钥')));
        expect(
          session.conversation.timeline.where((e) => e.type == 'runStarted'),
          isEmpty,
        );
      } finally {
        writer.close();
      }
      expect(
        session.failureStage,
        FailureStage.beforeSubmit,
        reason: session.error,
      );
      expect((await f.app.agent.retry(id))?.status, 'completed');
      expect(tasks, ['draft']);
    },
  );

  test('official protocol tag is only present on the wire', () async {
    final client = await f.app.models.client(model, ThinkingLevel.medium);
    expect(client.credentialValues, isNot(contains('openai')));
    expect(client.extraHeaders.containsKey('x-aidea-protocol'), isFalse);
    f.server.listen((r) async {
      expect(r.headers.value('X-AIdea-Protocol'), 'openai');
      final body = jsonDecode(await utf8.decoder.bind(r).join());
      expect(body['messages'].last['content'], 'openai.md');
      await reply(r.response);
    });
    expect((await f.app.agent.send(id, 'openai.md'))?.answer, 'hello');
  });

  test(
    'single choice and typed text resume twice with new operation IDs',
    () async {
      final requests = <Map<String, dynamic>>[];
      f.server.listen((r) async {
        requests.add(jsonDecode(await utf8.decoder.bind(r).join()));
        if (requests.length > 1) {
          final result = jsonDecode(requests.last['messages'].last['content']);
          if (requests.length == 2) {
            expect(result['choiceIds'], ['blue']);
          } else {
            expect(result['text'], 'openai.md');
          }
        }
        await reply(
          r.response,
          tool: requests.length < 3 ? 'ask_user' : null,
          args: requests.length == 1
              ? {
                  'question': 'pick one',
                  'options': [
                    {'id': 'blue', 'label': 'Blue'},
                    {'id': 'red', 'label': 'Red'},
                  ],
                  'multiSelect': false,
                  'allowFreeText': false,
                }
              : {'question': 'file?', 'allowFreeText': true},
        );
      });
      final first = await f.app.agent.send(id, 'task');
      expect(first?.status, 'paused');
      for (final bad in [
        <String>[],
        ['blue', 'red'],
        ['blue,red'],
        [''],
      ]) {
        expect(
          await f.app.agent.resumeWithAnswer(id, QuestionAnswer.choices(bad)),
          isNull,
        );
        expect(session.error, contains('回答格式'));
      }
      await expectLater(f.app.agent.send(id, 'new task'), throwsStateError);
      final second = await f.app.agent.resumeWithAnswer(
        id,
        QuestionAnswer.choices(['blue']),
      );
      expect(second?.status, 'paused');
      expect(second?.turnId, first?.turnId);
      await restart();
      expect(
        await f.app.agent.resumeWithAnswer(id, const QuestionAnswer.text('  ')),
        isNull,
      );
      expect(requests, hasLength(2));
      final result = await f.app.agent.resumeWithAnswer(
        id,
        const QuestionAnswer.text('openai.md'),
      );
      expect(result?.status, 'completed');
      expect(result?.turnId, first?.turnId);
      final events = session.conversation.timeline;
      final ops = events.where(
        (e) =>
            ['runStarted', 'questionAnswered', 'runResumed'].contains(e.type),
      );
      expect(ops.map((e) => e.runId).toSet(), {first?.turnId});
      expect(
        ops.map((e) => e.data['requestId']).whereType<String>().toSet(),
        hasLength(5),
      );
      expect(
        events
            .where((e) => e.type == 'runPaused')
            .map((e) => e.data['sequence'])
            .toSet(),
        hasLength(2),
      );
    },
  );

  test(
    'a typed answer should not trigger an unrelated rate limit retry',
    () async {
      int calls = 0;
      f.server.listen((r) async {
        await r.drain<void>();
        if (++calls == 1) {
          r.response.statusCode = 429;
          r.response.headers.set('Retry-After', '61');
          r.response.write('{"error":{"type":"rate_limit_error","code":429}}');
          await r.response.close();
        } else {
          await reply(r.response);
        }
      });
      expect((await f.app.agent.send(id, 'task'))?.status, 'paused');
      await expectLater(f.app.agent.retry(id), throwsStateError);
      for (final answer in [
        const QuestionAnswer.decline(),
        const QuestionAnswer.text('hello'),
        QuestionAnswer.choices(['blue']),
      ]) {
        expect(await f.app.agent.resumeWithAnswer(id, answer), isNull);
        expect(session.error, contains('没有待回答'));
      }
      expect(await f.app.agent.resume(id, 'hello'), isNull);
      expect(
        session.conversation.timeline.where((e) => e.type == 'runResumed'),
        isEmpty,
      );
      expect(calls, 1, reason: 'status=${session.conversation.status}');
      expect(session.conversation.status, 'paused');
      expect((await f.app.agent.resume(id))?.status, 'completed');
    },
  );
}
