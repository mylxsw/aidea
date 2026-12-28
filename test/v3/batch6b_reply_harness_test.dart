import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:aidea_design/aidea_design.dart';
import 'package:aidea_design/src/foundation/action.dart' show AideaAction;
import 'package:askaide/v3/agent/session.dart';
import 'package:askaide/v3/app/services.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_agent_harness/harness.dart'
    show Cancellation, DurableSession, SessionStore, ThinkingLevel, newId;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fixture.dart';
import 'review_r2_test.dart' show io;
import 'review_regression_test.dart' as host;

class _LoopbackModel {
  final requests = <Map<String, dynamic>>[];
  int? failure;
  bool includeThoughts = false;
  (Completer<void>, Completer<void>)? stalled;
  Map<String, dynamic>? proposedTool;

  void attach(HttpServer server) {
    server.listen((request) async {
      final body =
          jsonDecode(await utf8.decoder.bind(request).join())
              as Map<String, dynamic>;
      requests.add(body);
      if (stalled case (final entered, final release)) {
        entered.complete();
        await release.future;
      }
      final response = request.response;
      if (failure case final status?) {
        response.statusCode = status;
        response.write('fixture error');
        await response.close();
        return;
      }
      response.headers.contentType = ContentType('text', 'event-stream');
      void emit(Map<String, dynamic> data, [String? finish]) {
        response.write(
          'data: ${jsonEncode({
            'choices': [
              {'index': 0, 'delta': data, 'finish_reason': finish},
            ],
          })}\n\n',
        );
      }

      if (proposedTool case final tool?) {
        proposedTool = null;
        emit({
          'role': 'assistant',
          'tool_calls': [tool],
        });
        emit({}, 'tool_calls');
      } else {
        if (includeThoughts) {
          emit({'reasoning_content': 'Thought ${requests.length}'});
          if (requests.length >= 3) {
            emit({'reasoning_content': ' test-login-'});
            emit({'reasoning_content': 'secret'});
          }
        }
        emit({'role': 'assistant', 'content': 'answer-${requests.length}'});
        emit({}, 'stop');
      }
      response.write('data: [DONE]\n\n');
      await response.close();
    });
  }
}

const second = ModelDescriptor('aidea', 'second', name: 'Model B');

Future<(Fixture, _LoopbackModel)> _fixture() async {
  final f = Fixture();
  await host.start(f);
  await f.app.settings.save(catalog: [host.chat, second]);
  final model = _LoopbackModel()..attach(f.server);
  return (f, model);
}

List<String> _inputs(Map<String, dynamic> request) => [
  for (final row in request['messages'] as List)
    if (row['role'] == 'user' || row['role'] == 'assistant')
      row['content'] as String,
];

Future<V3AppServices> openReplyPeer(Fixture f) => V3AppServices.bootstrap(
  directory: f.support,
  home: f.root,
  secrets: f.memory,
  apiBaseUrl: f.url,
  client: MockClient(
    (_) async =>
        http.Response('{"user":{"id":7,"name":"Sam"},"control":{}}', 200),
  ),
);

// Widget tests install a fake HTTP client for their binding. The durable
// cases in this file still need their actual loopback transport.
void durableTest(String name, Future<void> Function() body) => test(
  name,
  () => HttpOverrides.runWithHttpOverrides(body, host.LocalHttp()),
);

void main() {
  durableTest(
    'durable reply edits use the selected model and replay into later context',
    () async {
      final (f, server) = await _fixture();
      final id = await f.app.agent.create('恢复答复');
      for (final prompt in ['first', 'later']) {
        expect((await f.app.agent.send(id, prompt))?.status, 'completed');
      }
      var session = await f.app.agent.open(id);
      final original = session.conversation.messages;
      final first = original[1].runId;
      expect(
        await f.app.regenerateReply(
          id,
          session.replyHistoryRevision!,
          first,
          second,
        ),
        isTrue,
      );
      expect(session.conversation.messages.map((m) => m.text), [
        'first',
        'answer-3',
        'later',
        'answer-2',
      ]);
      expect(server.requests.last['model'], 'second');
      expect(f.app.agent.info(id).model.id, second.id);
      expect(f.app.settings.model?.id, host.chat.id);
      expect(_inputs(server.requests.last), ['first']);
      expect(server.requests.last['tools'] as List? ?? [], isEmpty);
      expect((await f.app.agent.send(id, 'after edit'))?.status, 'completed');
      expect(server.requests.last['model'], second.id);
      expect(_inputs(server.requests.last), [
        'first',
        'answer-3',
        'later',
        'answer-2',
        'after edit',
      ]);

      final peer = await openReplyPeer(f);
      addTearDown(peer.dispose);
      final peerSession = await peer.agent.open(id);
      final stale = peerSession.replyHistoryRevision!;
      final erased = await f.app.deleteReply(
        id,
        session.replyHistoryRevision!,
        first,
      );
      expect(erased, isNotNull);
      await expectLater(
        peer.deleteReply(id, stale, original[3].runId),
        throwsStateError,
      );
      expect(session.conversation.messages.map((m) => m.text), [
        'first',
        'later',
        'answer-2',
        'after edit',
        'answer-4',
      ]);
      expect(server.requests, hasLength(4));
      await f.app.dispose();
      await f.boot();
      session = await f.app.agent.open(id);
      expect(f.app.agent.info(id).model.id, second.id);
      expect(session.conversation.deletedReply(first), erased);
      expect(session.conversation.messages.map((m) => m.text), [
        'first',
        'later',
        'answer-2',
        'after edit',
        'answer-4',
      ]);
      expect((await f.app.agent.send(id, 'after delete'))?.status, 'completed');
      expect(server.requests.last['model'], second.id);
      expect(_inputs(server.requests.last), [
        'first',
        'later',
        'answer-2',
        'after edit',
        'answer-4',
        'after delete',
      ]);
      expect(
        await f.app.undoReply(id, session.replyHistoryRevision!, erased!),
        isTrue,
      );
      expect(session.conversation.messages[1].text, 'answer-3');
      expect(session.conversation.deletedReply(first), isNull);

      await peerSession.restore(true);
      final raceRevision = session.replyHistoryRevision!;
      expect(peerSession.replyHistoryRevision!.sequence, raceRevision.sequence);
      final outcomes = await Future.wait(
        [f.app, peer].map((window) async {
          try {
            return await window.deleteReply(id, raceRevision, first);
          } catch (error) {
            return error;
          }
        }),
      );
      expect(outcomes.whereType<String>(), hasLength(1));
      expect(
        outcomes.whereType<Exception>().length +
            outcomes.whereType<StateError>().length,
        1,
      );
      await session.restore(true);
      expect(
        session.conversation.deletedReply(first),
        outcomes.whereType<String>().single,
      );
      expect(session.conversation.messages.map((m) => m.text), [
        'first',
        'later',
        'answer-2',
        'after edit',
        'answer-4',
        'after delete',
        'answer-5',
      ]);
    },
  );

  durableTest(
    'provider failure, cancellation and a tool proposal preserve the old answer without file effects',
    () async {
      final (f, server) = await _fixture();
      final id = await f.app.agent.create('保留旧答复');
      expect((await f.app.agent.send(id, 'first'))?.status, 'completed');
      final session = await f.app.agent.open(id);
      final before = session.conversation.messages;
      final runId = before.last.runId;
      Map row() =>
          (jsonDecode(File('${f.support.path}/index.json').readAsStringSync())
                  as Map)[id]
              as Map;
      Future<bool> regenerate() => f.app.regenerateReply(
        id,
        session.replyHistoryRevision!,
        runId,
        second,
      );

      server.failure = 500;
      await expectLater(regenerate(), throwsStateError);
      expect(f.app.agent.info(id).model.id, host.chat.id);
      expect(session.conversation.messages, before);
      expect(row().containsKey('replyRoute'), isFalse);
      server.failure = null;
      final entered = Completer<void>(), release = Completer<void>();
      server.stalled = (entered, release);
      final pending = regenerate();
      await entered.future;
      expect(row().containsKey('replyRoute'), isTrue);
      final stopped = session.cancelAsync();
      release.complete();
      await stopped;
      expect(await pending, isFalse);
      expect(row().containsKey('replyRoute'), isFalse);
      expect(f.app.agent.info(id).model.id, host.chat.id);
      expect(session.conversation.messages, before);
      server.stalled = null;

      server.proposedTool = {
        'index': 0,
        'id': 'fixture-call',
        'type': 'function',
        'function': {
          'name': 'write_file',
          'arguments': '{"path":"effect.txt","content":"tool response"}',
        },
      };
      await expectLater(regenerate(), throwsStateError);
      expect(session.conversation.messages, before);
      expect(File('${f.work.path}/effect.txt').existsSync(), isFalse);
      expect(server.requests.last['tools'] as List? ?? [], isEmpty);
    },
  );
  durableTest(
    'only the winning model switch persists and ordinary retry keeps its reply model',
    () async {
      final (f, server) = await _fixture();
      const chat = ModelDescriptor('aidea', 'chat', supportReasoning: true);
      const modelB = ModelDescriptor('aidea', 'second', name: 'Qwen3 Thinking');
      const modelC = ModelDescriptor(
        'aidea',
        'third',
        name: 'Kimi K2 Thinking',
      );
      await f.app.settings.save(model: chat, catalog: [chat, modelB, modelC]);
      final id = await f.app.agent.create('并发模型切换');
      await f.app.agent.edit(id, thinking: ThinkingLevel.high);
      expect(f.app.agent.info(id).thinking, ThinkingLevel.high);
      await f.app.agent.send(id, 'first');
      await f.app.agent.send(id, 'later');
      final session = await f.app.agent.open(id);
      final originals = session.conversation.messages;
      final peer = await openReplyPeer(f);
      addTearDown(peer.dispose);
      final peerSession = await peer.agent.open(id);
      final revision = session.replyHistoryRevision!;
      expect(peerSession.replyHistoryRevision, revision);

      final wins = await Future.wait([
        for (final (app, model) in [(f.app, modelB), (peer, modelC)])
          () async {
            try {
              return await app.regenerateReply(
                    id,
                    revision,
                    originals.last.runId,
                    model,
                  )
                  ? model.id
                  : null;
            } catch (_) {
              return null;
            }
          }(),
      ]);
      final winner = wins.whereType<String>().single;
      expect(server.requests, hasLength(3));
      expect(server.requests.last['model'], winner);

      await f.app.dispose();
      await f.boot();
      expect(f.app.agent.info(id).model.id, winner);
      expect(f.app.agent.info(id).thinking, ThinkingLevel.medium);
      expect(f.app.settings.model!.id, chat.id);
      final reopened = await f.app.agent.open(id);
      expect(reopened.conversation.messages, [
        ...originals.take(3),
        (runId: originals.last.runId, role: 'assistant', text: 'answer-3'),
      ]);
      expect(
        await f.app.regenerateReply(
          id,
          reopened.replyHistoryRevision!,
          originals[1].runId,
          chat,
          adoptModel: false,
        ),
        isTrue,
      );
      expect(server.requests.last['model'], chat.id);
      expect(f.app.agent.info(id).model.id, winner);
      expect(f.app.agent.info(id).thinking, ThinkingLevel.medium);
      await f.app.agent.send(id, 'next');
      expect(server.requests.last['model'], winner);
    },
  );
  for (final commitReply in [false, true]) {
    durableTest(
      'recovers the route only if the prepared reply committed ($commitReply)',
      () async {
        final (f, server) = await _fixture();
        const chat = ModelDescriptor('aidea', 'chat', supportReasoning: true);
        const next = ModelDescriptor('aidea', 'second', name: 'Qwen3 Thinking');
        await f.app.settings.save(model: chat, catalog: [chat, next]);
        final id = await f.app.agent.create(
          '恢复模型',
          thinking: ThinkingLevel.high,
        );
        final session = await f.app.agent.open(id);
        await f.app.agent.send(id, 'first');
        final first = session.conversation.messages.last;
        final edit = ReplyHistoryEdit.regenerate(
          operationId: newId(),
          expected: session.replyHistoryRevision!,
          runId: first.runId,
          model: next,
        );
        await f.app.agent.prepareReplyRoute(id, edit, ThinkingLevel.medium);
        expect(f.app.agent.info(id).model.id, chat.id);
        if (commitReply) {
          // Simulate exiting after the journal commit but before publishing a
          // new projection or selecting the chat again.
          final store = SessionStore(Directory('${f.support.path}/sessions'));
          final journal = DurableSession(store.resolveId(id), store: store);
          try {
            await journal.regenerate(
              runId: first.runId,
              expectedSequence: edit.expected.sequence,
              client: await f.app.models.client(next, ThinkingLevel.medium),
              cancel: Cancellation(),
              model: edit.modelBinding,
            );
          } finally {
            await journal.close();
          }
        }
        await f.app.dispose();
        await f.boot();
        final expectedModel = commitReply ? next : chat;
        final expectedThinking = commitReply
            ? ThinkingLevel.medium
            : ThinkingLevel.high;
        expect(f.app.agent.info(id).model.id, expectedModel.id);
        expect(f.app.agent.info(id).thinking, expectedThinking);
        final restored = await f.app.agent.open(id);
        final answer = commitReply ? 'answer-2' : first.text;
        expect(restored.conversation.replyBody(first.runId), answer);
        await f.app.agent.send(id, 'next');
        expect(server.requests.last['model'], expectedModel.id);
        expect(server.requests.last['reasoning_effort'], expectedThinking.name);
        expect(_inputs(server.requests.last), ['first', answer, 'next']);
      },
    );
  }
  testWidgets(
    'reply retry preserves its own thought from the compose and reply menus',
    (t) async {
      late Fixture f;
      late _LoopbackModel server;
      const original = ModelDescriptor(
        'aidea',
        'chat',
        name: 'Fixture Chat',
        supportReasoning: true,
      );
      const alternate = ModelDescriptor(
        'aidea',
        'second',
        name: 'Fixture Alternate',
        supportReasoning: true,
      );
      await io(t, () async {
        (f, server) = await _fixture();
        server.includeThoughts = true;
        f.modelResponse = [
          for (final model in [original, alternate])
            {
              'id': model.id,
              'name': model.name!,
              'category': 'chat',
              'is_chat': true,
              'is_image': false,
              'support_reasoning': true,
              'tag': '',
            },
        ];
        await f.app.settings.save(
          model: original,
          catalog: [original, alternate],
          thinking: ThinkingLevel.high,
        );
      });
      await host.mount(t, f);
      final composer = find.byType(AideaComposer);
      Future<void> click(Finder finder) async {
        await io(t, () async {
          await t.tap(finder.hitTestable().last);
          await t.pump();
        });
      }

      Future<void> send(String text) async {
        await t.enterText(
          find.descendant(of: composer, matching: find.byType(EditableText)),
          text,
        );
        await t.pumpAndSettle();
        await click(
          find.byWidgetPredicate((w) => w is AideaAction && w.label == '发送'),
        );
      }

      Future<void> answer(int n) => host.flush(
        t,
        () =>
            find.textContaining('answer-$n').evaluate().isNotEmpty &&
            f.app.agent.loaded(f.app.agent.selected!)?.busy == false,
      );
      Finder action(AideaMessageAction kind) => find.descendant(
        of: find.byType(AideaMessageActions).last,
        matching: find.byIcon(kind.icon),
      );
      void thoughts(List<int> numbers) {
        final blocks = t.widgetList<AideaThinkingBlock>(
          find.byType(AideaThinkingBlock),
        );
        expect(blocks.map((w) => w.text), [
          for (final n in numbers)
            n >= 3 ? 'Thought $n [redacted]' : 'Thought $n',
        ]);
      }

      await send('Other turn');
      await answer(1);
      await send('Regenerate this reply');
      await answer(2);
      thoughts([1, 2]);
      await click(action(AideaMessageAction.retry));
      await answer(3);
      thoughts([1, 3]);
      await click(action(AideaMessageAction.more));
      await t.pumpAndSettle();
      await click(find.text('Fixture Alternate'));
      await answer(4);
      thoughts([1, 4]);

      server.failure = 400;
      await click(action(AideaMessageAction.retry));
      await host.flush(
        t,
        () => find.text('重新生成失败，已保留原回复').evaluate().isNotEmpty,
      );
      expect(server.requests, hasLength(5));
      expect(find.textContaining('answer-4'), findsWidgets);
      thoughts([1, 4]);

      server.failure = null;
      await click(action(AideaMessageAction.retry));
      await answer(6);
      thoughts([1, 6]);

      final id = f.app.agent.selected!;
      expect(f.app.agent.info(id).model.id, alternate.id);
      expect(server.requests.map((r) => r['model']), [
        'chat',
        'chat',
        'chat',
        'second',
        'second',
        'second',
      ]);
      expect(
        server.requests.map((r) => r['reasoning_effort']),
        everyElement('high'),
      );
      expect(
        server.requests.skip(2).map(_inputs),
        everyElement(['Other turn', 'answer-1', 'Regenerate this reply']),
      );
      final journal = File(
        '${f.support.path}/sessions/$id/events.jsonl',
      ).readAsStringSync();
      expect(journal, isNot(contains('Thought ')));
      expect(journal, isNot(contains('test-login-secret')));
      await t.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
  for (final expired in [false, true]) {
    testWidgets(
      'a peer model switch preserves the existing draft (route expired: $expired)',
      (t) async {
        late Fixture f;
        late _LoopbackModel server;
        late AgentSession session;
        late String id;
        await io(t, () async {
          (f, server) = await _fixture();
          final provider = f.app.settings.providers.single;
          await f.app.models.credentials(
            provider,
            key: 'fixture-local-provider-key',
          );
          id = await f.app.agent.create('跨窗口草稿');
          session = await f.app.agent.open(id);
          await f.app.agent.send(id, 'first');
        });
        await host.mount(t, f);
        AideaComposer composer() =>
            t.widget<AideaComposer>(find.byType(AideaComposer));
        composer().controller!.text = 'typed before the peer switch';
        await t.pump();
        late V3AppServices peer;
        await io(t, () async {
          peer = await openReplyPeer(f);
          final other = await peer.agent.open(id);
          expect(
            await peer.regenerateReply(
              id,
              other.replyHistoryRevision!,
              other.conversation.messages.last.runId,
              host.custom,
            ),
            isTrue,
          );
          if (expired) await peer.settings.save(customModels: []);
        });
        addTearDown(peer.dispose);
        expect(composer().controller!.text, 'typed before the peer switch');
        await io(t, () async {
          await t.tap(
            find.byWidgetPredicate((w) => w is AideaAction && w.label == '发送'),
          );
          await t.pump();
        });
        final invalid = find.text('模型配置已变更，请重新选择模型');
        await host.flush(
          t,
          () =>
              !session.busy &&
              (expired
                  ? invalid.evaluate().isNotEmpty
                  : server.requests.length == 3),
        );
        expect(f.app.agent.info(id).model.id, host.custom.id);
        if (expired) {
          expect(server.requests, hasLength(2));
          expect(composer().controller!.text, 'typed before the peer switch');
          expect(session.conversation.messages.last.text, 'answer-2');
        } else {
          expect(composer().controller!.text, isEmpty);
          expect(server.requests.last['model'], host.custom.id);
          expect(_inputs(server.requests.last), [
            'first',
            'answer-2',
            'typed before the peer switch',
          ]);
        }
        await t.pumpWidget(const SizedBox());
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  }
  durableTest(
    'an unreadable and then deleted prepared chat does not block an unloaded peer sidebar',
    () async {
      final (f, _) = await _fixture();
      final x = await f.app.agent.create('X');
      final session = await f.app.agent.open(x);
      final first = await f.app.agent.send(x, 'first');
      final edit = ReplyHistoryEdit.regenerate(
        operationId: newId(),
        expected: session.replyHistoryRevision!,
        runId: first!.turnId,
        model: second,
      );
      // Simulate an interruption before the reply commit. A peer that never
      // opens X still has to render every other conversation.
      await f.app.agent.prepareReplyRoute(x, edit, ThinkingLevel.off);
      final ordinary = await f.app.agent.create('Unprepared');
      final y = await f.app.agent.create('Y');
      final peer = await openReplyPeer(f);
      addTearDown(peer.dispose);
      await peer.agent.select(y);
      expect(peer.agent.loaded(x), isNull);

      final journal = File('${f.support.path}/sessions/$x/events.jsonl');
      final mode = (journal.statSync().mode & 0x1ff).toRadixString(8);
      expect((await Process.run('chmod', ['000', journal.path])).exitCode, 0);
      try {
        expect(journal.readAsBytesSync, throwsA(isA<FileSystemException>()));
        expect(
          peer.agent.sessions.singleWhere((row) => row.id == x).model.id,
          host.chat.id,
        );
        expect(peer.agent.sessions.map((row) => row.id), contains(y));
      } finally {
        expect((await Process.run('chmod', [mode, journal.path])).exitCode, 0);
      }

      await f.app.agent.delete(x);
      await f.app.agent.delete(ordinary);
      expect(peer.agent.sessions.map((row) => row.id), [y]);
      final created = await peer.agent.create('新对话');
      expect(
        peer.agent.sessions.map((row) => row.id),
        containsAll([y, created]),
      );
    },
  );
}
