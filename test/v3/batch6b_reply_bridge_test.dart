import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/agent/session.dart';
import 'package:askaide/v3/app/services.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_agent_harness/harness.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'batch6b_r2_test.dart' as r2;
import 'fixture.dart';
import 'review_r2_test.dart' show io;
import 'review_regression_test.dart' as host;
import 'session_test.dart' show reply;

class _ReplyWriter implements ReplyHistoryWriter {
  Transcript? view;
  bool failRegeneration = false;
  Future<void> Function(Cancellation)? beforeCommit;
  final seen = <ReplyHistoryEdit>[];
  final deleted = <String, (String, String)>{};

  @override
  Future<Transcript> read(DurableSession session) async =>
      view ?? await session.read();

  @override
  Future<ReplyHistoryCommit?> apply(
    DurableSession session,
    ReplyHistoryEdit edit, {
    required Cancellation cancel,
    ModelClient? client,
  }) async {
    final before = await read(session);
    expect(before.events.last['sequence'], edit.expected.sequence);
    expect(client != null, edit.action == ReplyHistoryAction.regenerate);
    seen.add(edit);
    await beforeCommit?.call(cancel);
    if (cancel.cancelled || failRegeneration) return null;
    final (runId, restored) = edit.action == ReplyHistoryAction.undo
        ? deleted.remove(edit.target)!
        : (edit.target, null);
    if (edit.action == ReplyHistoryAction.delete) {
      deleted[edit.operationId] = (
        runId,
        before.finishes[runId]!['answer'] as String,
      );
    }
    final edited = view = Transcript.fold([
      for (final event in before.events)
        {
          ...event,
          if (event['runId'] == runId) ...{
            if (event['type'] == 'runFinished')
              'answer': switch (edit.action) {
                ReplyHistoryAction.regenerate => '替换后的答复',
                ReplyHistoryAction.delete => null,
                ReplyHistoryAction.undo => restored,
              },
            if (event['type'] == 'modelResponded')
              if (edit.model case final model?)
                'model': {'provider': model.provider, 'model': model.id},
          },
        },
      {
        'type': 'replyEditFixture',
        'sequence': edit.expected.sequence + 1,
        'sessionId': before.events.first['sessionId'],
      },
    ]);
    return (
      history: edited,
      deleteOperationId: edit.action == ReplyHistoryAction.delete
          ? edit.operationId
          : null,
    );
  }
}

class _BridgeFixture extends Fixture {
  _BridgeFixture(this.writer);
  final _ReplyWriter writer;

  @override
  Future<void> boot() async {
    app = await V3AppServices.bootstrap(
      directory: support,
      home: root,
      secrets: memory,
      apiBaseUrl: url,
      replyHistoryWriter: writer,
      client: MockClient(
        (request) async => http.Response(
          jsonEncode(switch (request.url.path) {
            '/v1/users/current' => {
              'user': {'id': 7, 'name': 'Test'},
              'control': {},
            },
            '/v2/models' => [
              for (final (id, name) in [
                ('chat', 'Model A'),
                ('second', 'Model B'),
              ])
                {'id': id, 'name': name, 'is_chat': true, 'category': 'chat'},
            ],
            _ => {},
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        ),
      ),
    );
  }
}

Future<(String, AgentSession)> _seed(_BridgeFixture f) async {
  await host.start(f);
  await f.app.settings.save(
    catalog: const [
      ModelDescriptor('aidea', 'chat', name: 'Model A'),
      ModelDescriptor('aidea', 'second', name: 'Model B'),
    ],
  );
  expect(f.app.account.signedIn, isTrue);
  f.server.listen((request) async {
    await request.drain<void>();
    await reply(request.response);
  });
  final id = await f.app.agent.create('回复桥接测试');
  for (final prompt in ['第一问', '后续问题']) {
    final outcome = await HttpOverrides.runWithHttpOverrides(
      () => f.app.agent.send(id, prompt),
      host.LocalHttp(),
    );
    expect(outcome?.status, 'completed');
  }
  final session = await f.app.agent.open(id);
  expect(session.conversation.messages.map((m) => m.role), [
    'user',
    'assistant',
    'user',
    'assistant',
  ]);
  return (id, session);
}

void main() {
  testWidgets(
    'reply menu selects the model, deletes only the reply, and undoes in place',
    (t) async {
      final writer = _ReplyWriter();
      final f = _BridgeFixture(writer);
      late AgentSession session;
      await io(t, () async {
        final (_, seeded) = await _seed(f);
        session = seeded;
      });
      await host.mount(t, f);
      final old = session.conversation.messages;
      Finder more() => find.descendant(
        of: find.byType(AideaMessageActions).last,
        matching: find.byTooltip('更多'),
      );
      await r2.tap(t, more());
      await io(t, () async {
        await t.tap(find.text('Model B'));
        await t.pump(const Duration(milliseconds: 350));
      });
      expect(find.text('重新发送'), findsNothing);
      await host.flush(t, () => writer.seen.length == 1 && !session.busy);
      expect(writer.seen.single.model!.id, 'second');
      expect(session.conversation.messages, [
        ...old.take(3),
        (runId: old[3].runId, role: 'assistant', text: '替换后的答复'),
      ]);
      final replaced = session.conversation.messages;
      await r2.tap(t, more());
      await io(t, () async {
        await t.tap(find.text('删除这条回复'));
        await t.pump();
      });
      await host.flush(t, () => writer.seen.length == 2 && !session.busy);
      expect(session.conversation.messages, old.take(3).toList());
      expect(find.text('已删除这条回复'), findsOneWidget);
      await io(t, () async {
        await t.tap(find.text('撤销'));
        await t.pump();
      });
      await host.flush(t, () => writer.seen.length == 3 && !session.busy);
      expect(writer.seen.last.target, writer.seen[1].operationId);
      expect(session.conversation.messages, replaced);
      await t.pumpWidget(const SizedBox());
      // The picker updates the index from the widget clock. Pump its queued
      // callbacks while the real file handles close.
      var disposed = false;
      await io(t, () async {
        unawaited(f.app.dispose().then((_) => disposed = true));
      });
      await host.flush(t, () => disposed);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  test(
    'bridge rejects a stale revision and leaves the reply on backend failure or cancellation',
    () async {
      final writer = _ReplyWriter();
      final f = _BridgeFixture(writer);
      final (id, session) = await _seed(f);
      final before = session.conversation.messages;
      final revision = session.replyHistoryRevision!;
      await expectLater(
        f.app.deleteReply(id, (
          workspace: revision.workspace,
          sequence: revision.sequence - 1,
        ), before[1].runId),
        throwsStateError,
      );
      expect(writer.seen, isEmpty);

      writer.failRegeneration = true;
      expect(
        await f.app.regenerateReply(id, revision, before[1].runId, host.chat),
        isFalse,
      );
      expect(session.conversation.messages, before);
      writer.failRegeneration = false;
      final entered = Completer<void>();
      final release = Completer<void>();
      writer.beforeCommit = (cancel) async {
        entered.complete();
        await release.future;
        expect(cancel.cancelled, isTrue);
      };
      final pending = f.app.regenerateReply(
        id,
        revision,
        before[1].runId,
        host.chat,
      );
      await entered.future;
      final stopped = session.cancelAsync();
      release.complete();
      await stopped;
      expect(await pending, isFalse);
      expect(session.conversation.messages, before);
      writer.beforeCommit = null;
      expect(
        await f.app.regenerateReply(id, revision, before[1].runId, host.chat),
        isTrue,
      );
      final regenerated = session.conversation.messages;
      expect(regenerated, [
        before[0],
        (runId: before[1].runId, role: 'assistant', text: '替换后的答复'),
        before[2],
        before[3],
      ]);
      final erased = await f.app.deleteReply(
        id,
        session.replyHistoryRevision!,
        before[1].runId,
      );
      expect(erased, isNotNull);
      expect(session.conversation.messages, [before[0], before[2], before[3]]);
      expect(
        await f.app.undoReply(id, session.replyHistoryRevision!, erased!),
        isTrue,
      );
      expect(session.conversation.messages, regenerated);
    },
  );
}
