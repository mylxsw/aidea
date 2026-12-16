import 'dart:convert';
import 'dart:io';
import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/agent/session.dart';
import 'package:askaide/v3/capabilities/config.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:askaide/v3/models/router.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart';
import 'review_regression_test.dart' as ui;
import 'review_r2_test.dart' show io;
import 'review_r3_test.dart' show byok, removeInPeer;
import 'session_test.dart' show reply;

class _McpMemory extends Memory {
  Future<void> Function()? onRead;

  @override
  Future<String?> read(String key) async {
    final value = await super.read(key);
    final hook = onRead;
    if (key.startsWith('mcp.') && hook != null) {
      onRead = null;
      await hook();
    }
    return value;
  }
}

class _Fixture extends Fixture {
  final _memory = _McpMemory();
  @override
  _McpMemory get memory => _memory;
}

McpServer notes(Fixture f) => McpServer(
  'notes',
  McpType.streamableHttp,
  url: '${f.url}/mcp',
  secretEnv: ['NOTES'],
);

void main() {
  for (final op in ['send', 'resume', 'retry']) {
    testWidgets(
      '$op preserves state when a peer removes the model during MCP key lookup',
      (t) async {
        final f = _Fixture();
        late String id;
        late AgentSession s;
        const keep = ModelDescriptor('local', 'keep');
        final models = <String>[];
        final messages = <String>[];
        var commits = 0;
        await io(t, () async {
          await byok(f);
          final a = f.app;
          id = await a.agent.create('A');
          s = await a.agent.open(id);
          f.server.listen((req) async {
            final raw = await utf8.decoder.bind(req).join();
            if (req.uri.path == '/mcp') {
              if (req.method != 'POST') {
                req.response.statusCode = 405;
              } else {
                final msg = jsonDecode(raw);
                if (msg['id'] == null) {
                  req.response.statusCode = 202;
                } else {
                  req.response.headers.contentType = ContentType.json;
                  req.response.write(
                    jsonEncode({
                      'jsonrpc': '2.0',
                      'id': msg['id'],
                      'result': msg['method'] == 'initialize'
                          ? {
                              'protocolVersion': '2025-06-18',
                              'capabilities': {'tools': {}},
                              'serverInfo': {'name': 'notes', 'version': '1'},
                            }
                          : {'tools': []},
                    }),
                  );
                }
              }
              await req.response.close();
              return;
            }
            final body = jsonDecode(raw);
            models.add(body['model']);
            messages.add(body['messages'].last['content']);
            if (models.length == 1 && op == 'retry') {
              req.response.statusCode = 400;
              await req.response.close();
            } else if (models.length == 1 && op == 'resume') {
              await reply(
                req.response,
                tool: 'ask_user',
                args: {'question': 'Continue?', 'allowFreeText': true},
              );
            } else {
              await reply(req.response);
            }
          });
          if (op != 'send') {
            final run = await a.agent.send(id, 'original');
            expect(run?.status, op == 'resume' ? 'paused' : 'failed');
          }
          final server = notes(f);
          await a.capabilities.put(server);
          await a.capabilities.secret(server, 'NOTES', 'notes-stub');
          f.memory.onRead = () async {
            await removeInPeer(f);
            commits++;
          };
        });
        await ui.mount(t, f);
        final agent = f.app.agent;
        final question = s.pendingQuestion?['questionId'],
            failure = s.failedRequestId;
        if (op == 'resume') expect(question, isNotNull);
        if (op == 'retry') expect(failure, isNotNull);
        final composer = t.widget<AideaComposer>(find.byType(AideaComposer));
        final controller = composer.controller!;
        if (op == 'send') controller.text = 'draft';
        final status = s.conversation.status;
        final marker = File('${f.support.path}/sessions/$id/retry.json');
        String? markerData() =>
            marker.existsSync() ? marker.readAsStringSync() : null;
        final originalMarker = markerData();
        final before = models.length;
        final priorStarts = s.conversation.timeline
            .where((e) => e.type == 'runStarted')
            .length;
        Future<void> submit() async {
          if (op == 'send') {
            await (composer.onSend as Future<void> Function(String))(
              controller.text,
            );
          } else if (op == 'resume') {
            await agent.resumeWithAnswer(id, const QuestionAnswer.text('yes'));
          } else {
            await agent.retry(id, expectedRequestId: failure);
          }
        }

        await io(t, () async {
          if (op == 'send') {
            await submit();
          } else {
            await expectLater(submit(), throwsA(isA<ModelUnavailable>()));
          }
        });
        await t.pumpAndSettle();
        expect(commits, 1);
        expect(models.length, before);
        expect(s.busy, isFalse);
        expect(s.conversation.status, status);
        expect(s.pendingQuestion?['questionId'], question);
        expect(s.failedRequestId, failure);
        expect(markerData(), originalMarker);
        expect(
          s.conversation.timeline.where((e) => e.type == 'runStarted'),
          hasLength(priorStarts),
        );
        if (op == 'send') expect(controller.text, 'draft');
        expect(
          t
              .widget<AideaModelPickerPill>(find.byType(AideaModelPickerPill))
              .model,
          '请重新选择模型',
        );
        expect(f.app.settings.customModels.single.id, 'keep');
        await io(t, () => agent.edit(id, model: keep));
        await t.pumpAndSettle();
        await io(t, submit);
        await t.pumpAndSettle();
        expect(models.skip(before), ['keep']);
        expect(s.conversation.status, 'completed');
        if (op == 'send') expect(messages.last, 'draft');
        if (op == 'retry') expect(messages.last, 'original');
        if (op == 'resume') expect(messages.last, contains('yes'));
        await t.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'a missing MCP key isolates only notes and clears the chat warning on recovery',
    (t) async {
      final f = Fixture();
      final prompts = <String>[];
      final paths = <String>[];
      late String id;
      late AgentSession session;
      await io(t, () async {
        await byok(f);
        final agent = f.app.agent;
        id = await agent.create('config');
        session = await agent.open(id);
        f.server.listen((request) async {
          paths.add(request.uri.path);
          final body = jsonDecode(await utf8.decoder.bind(request).join());
          prompts.add(body['messages'].last['content']);
          if (prompts.length == 1) {
            request.response.statusCode = 400;
            await request.response.close();
          } else {
            await reply(request.response);
          }
        });
        expect((await agent.send(id, 'first'))?.status, 'failed');
        final original = session.failedRequestId!;
        await f.app.capabilities.put(notes(f));
        expect((await agent.send(id, 'draft'))?.status, 'completed');
        expect(session.failedRequestId, isNull);
        expect(session.failureStage, isNull);
        await expectLater(
          agent.retry(id, expectedRequestId: original),
          throwsStateError,
        );
      });
      await ui.mount(t, f);
      final warning = find.textContaining('部分 MCP 服务不可用（notes）');
      expect(warning, findsOneWidget);
      expect(find.text('重试'), findsNothing);
      expect(prompts, ['first', 'draft']);
      expect(paths, isNot(contains('/mcp')));
      await io(t, () async {
        await f.app.capabilities.remove('notes');
        expect((await f.app.agent.send(id, 'next'))?.status, 'completed');
      });
      await t.pumpAndSettle();
      expect(session.capabilityWarning, isNull);
      expect(warning, findsNothing);
      expect(prompts, ['first', 'draft', 'next']);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'missing model credentials retain a pre-submit draft until a single retry',
    (t) async {
      final f = Fixture();
      final prompts = <String>[];
      late String id;
      late AgentSession session;
      await io(t, () async {
        await ui.start(f, signedIn: false);
        await f.app.settings.save(model: ui.custom);
        id = await f.app.agent.create('draft');
        session = await f.app.agent.open(id);
        f.server.listen((request) async {
          final body = jsonDecode(await utf8.decoder.bind(request).join());
          prompts.add(body['messages'].last['content']);
          await reply(request.response);
        });
        expect(await f.app.agent.send(id, 'unsent draft'), isNull);
      });
      expect(session.failureStage, FailureStage.beforeSubmit);
      final draft = session.failedRequestId!;
      await ui.mount(t, f);
      await io(t, () async {
        await f.app.models.credentials(
          f.app.settings.providers.single,
          key: 'isolated',
        );
        await expectLater(
          f.app.agent.retry(id, expectedRequestId: 'stale'),
          throwsStateError,
        );
      });
      expect(session.failedRequestId, draft);
      expect(prompts, isEmpty);
      final retry = find.widgetWithText(AideaButton, '重试');
      await t.ensureVisible(retry);
      await t.pumpAndSettle();
      await io(t, () => t.tap(retry));
      // The terminal model event can precede journal and capability cleanup.
      // Keep pumping real I/O while the composer still animates its busy state.
      await ui.flush(
        t,
        () => !session.busy && session.conversation.status == 'completed',
      );
      expect(session.failedRequestId, isNull);
      expect(retry, findsNothing);
      await io(
        t,
        () => expectLater(
          f.app.agent.retry(id, expectedRequestId: draft),
          throwsStateError,
        ),
      );
      expect(prompts, ['unsent draft']);
      await t.pumpWidget(const SizedBox());
    },
  );
}
