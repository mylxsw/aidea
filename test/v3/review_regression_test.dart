// ignore: implementation_imports
import 'package:aidea_design/src/foundation/action.dart';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/agent/session.dart';
import 'package:askaide/v3/agent/projection.dart';
import 'package:askaide/v3/security/secret_store.dart';
import 'package:askaide/v3/ui/desktop.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:flutter_agent_harness/harness.dart' show ThinkingLevel;
import 'fixture.dart';
import 'session_test.dart' show reply;

class LocalHttp extends HttpOverrides {}

const chat = ModelDescriptor('aidea', 'chat');
const custom = ModelDescriptor('local', 'alt');
Future<void> start(Fixture f, {bool signedIn = true}) async {
  await f.start(login: signedIn);
  await f.app.settings.save(
    workspace: f.work.path,
    model: chat,
    catalog: [chat],
    providers: [ModelProviderConfig('local', f.url)],
    customModels: [custom],
  );
}

Future<void> mount(
  WidgetTester t,
  Fixture f, {
  Size size = const Size(1240, 820),
}) async {
  await t.binding.setSurfaceSize(size);
  addTearDown(() => t.binding.setSurfaceSize(null));
  await t.runAsync(() async {
    await t.pumpWidget(
      MaterialApp(
        theme: const AideaThemeData(
          density: AideaDensity.pointer,
        ).toMaterialTheme(),
        home: Desktop(f.app),
      ),
    );
  });
  for (
    int i = 0;
    i < 100 &&
        f.app.agent.selected != null &&
        find.byType(AideaEmptyState).evaluate().isNotEmpty;
    i++
  ) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await t.pump(const Duration(milliseconds: 100));
  }
  await t.pumpAndSettle();
}

Future<void> flush(WidgetTester t, bool Function() ok) async {
  for (int i = 0; i < 100 && !ok(); i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await t.pump(const Duration(milliseconds: 100));
  }
  expect(ok(), true);
  await t.pumpAndSettle();
}

void main() {
  test('partial usage snapshots merge within each run and attempt', () {
    final c = Conversation();
    addTearDown(c.dispose);
    void usage(String run, String attempt, int? input, int? output) {
      c.accept({
        'type': 'modelUsageReported',
        'runId': run,
        'attemptId': attempt,
        'usage': {'inputTokens': ?input, 'outputTokens': ?output},
      }, official: true);
    }

    usage('a', '1', 11, 1);
    usage('a', '1', null, 3);
    usage('a', '2', 2, 1);
    usage('b', '1', 5, 2);
    expect((c.inputTokens, c.outputTokens), (18, 6));
  });
  testWidgets('first model choice preserves off', (t) async {
    final f = Fixture();
    await t.runAsync(() async {
      await f.start(login: false);
      await f.app.settings.save(
        workspace: f.work.path,
        providers: [ModelProviderConfig('local', f.url)],
        customModels: [
          const ModelDescriptor('local', 'alt', supportReasoning: true),
        ],
      );
    });
    await mount(t, f);
    expect(f.app.settings.model, isNull);
    expect(f.app.settings.thinking.name, 'off');
    await t.tap(find.byType(AideaModelPickerPill));
    await t.pumpAndSettle();
    final action = t.widget<AideaAction>(
      find
          .ancestor(of: find.text('alt'), matching: find.byType(AideaAction))
          .first,
    );
    await t.runAsync(() async {
      action.onPressed!();
    });
    await flush(t, () => f.app.settings.model?.id == 'alt');
    expect(f.app.settings.thinking.name, 'off');
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('cumulative SSE, live inspector after restore', (t) async {
    final f = Fixture();
    late AgentSession s;
    await t.runAsync(
      () => HttpOverrides.runWithHttpOverrides(() async {
        await start(f);
        final id = await f.app.agent.create(
          'counter',
          thinking: ThinkingLevel.high,
        );
        s = await f.app.agent.open(id);
        f.server.listen((r) async {
          final request = jsonDecode(await utf8.decoder.bind(r).join());
          expect(request['reasoning_effort'], isNull);
          final res = r.response;
          res.headers.contentType = ContentType('text', 'event-stream');
          void frame(Map data) => res.write('data: ${jsonEncode(data)}\n\n');
          frame({
            'choices': [
              {
                'index': 0,
                'delta': {'content': 'hi'},
              },
            ],
            'usage': {'prompt_tokens': 11, 'completion_tokens': 1},
          });
          frame({
            'choices': [
              {'index': 0, 'delta': {}, 'finish_reason': 'stop'},
            ],
          });
          frame({
            'choices': [],
            'usage': {'prompt_tokens': 11, 'completion_tokens': 3},
          });
          res.write('data: [DONE]\n\n');
          await res.close();
        });
        expect((await f.app.agent.send(id, 'hello'))?.answer, 'hi');
      }, LocalHttp()),
    );
    final events = s.conversation.timeline
        .where(
          (e) =>
              e.kind == TimelineKind.modelUsageReported &&
              e.inputTokens != null,
        )
        .toList();
    expect(events.map((e) => e.attemptId).toSet(), hasLength(1));
    expect(events.map((e) => e.outputTokens), [1, 3]);
    await mount(t, f);
    expect(find.byTooltip('检视面板'), findsNothing);
    await t.tap(
      find.descendant(
        of: find.byType(AideaFloatingToolbar),
        matching: find.byTooltip('更多'),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('任务详情'));
    await t.pumpAndSettle();
    final counter = t.widget<Text>(find.textContaining('输入  ')).data;
    expect(counter, '输入  11     输出  3');
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('expired ask_user resumes without a stale answer', (t) async {
    final f = Fixture();
    late String id;
    late AgentSession s;
    await t.runAsync(
      () => HttpOverrides.runWithHttpOverrides(() async {
        await start(f);
        id = await f.app.agent.create('paused');
        s = await f.app.agent.open(id);
        int count = 0;
        f.server.listen((r) async {
          await r.drain<void>();
          if (++count == 1) {
            await reply(
              r.response,
              tool: 'ask_user',
              args: {
                'question': 'Q1',
                'timeoutMs': 1000,
                'allowFreeText': true,
              },
            );
          } else {
            await reply(r.response);
          }
        });
        expect((await f.app.agent.send(id, 'ask'))?.status, 'paused');
        await Future<void>.delayed(const Duration(milliseconds: 1200));
        await s.restore(true);
      }, LocalHttp()),
    );
    await mount(t, f);
    expect(find.text('跳过'), findsNothing);
    expect(
      t.widget<AideaComposer>(find.byType(AideaComposer)).enabled,
      isFalse,
    );
    final button = t.widget<AideaButton>(
      find.widgetWithText(AideaButton, '继续任务'),
    );
    await t.runAsync(
      () => HttpOverrides.runWithHttpOverrides(() async {
        button.onPressed!();
      }, LocalHttp()),
    );
    await flush(t, () => s.conversation.status == 'completed' && !s.busy);
    expect(find.textContaining('hello'), findsWidgets);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('switch model from failure card updates only this session', (
    t,
  ) async {
    final f = Fixture();
    late String id;
    late AgentSession session;
    await t.runAsync(
      () => HttpOverrides.runWithHttpOverrides(() async {
        await start(f);
        await f.app.models.credentials(
          f.app.settings.providers.single,
          key: 'test-only',
        );
        id = await f.app.agent.create('recover');
        session = await f.app.agent.open(id);
        f.server.listen((r) async {
          final body = jsonDecode(await utf8.decoder.bind(r).join());
          if (body['model'] == 'alt') {
            expect(body['messages'].last['content'], 'first');
            await reply(r.response);
          } else {
            r.response.statusCode = 402;
            r.response.write('{"error":{"message":"quota"}}');
            await r.response.close();
          }
        });
        expect((await f.app.agent.send(id, 'first'))?.status, 'failed');
      }, LocalHttp()),
    );
    final request = session.failedRequestId;
    expect(request, isNotNull);
    await mount(t, f);
    await t.tap(find.text('切换模型'));
    await t.pumpAndSettle();
    final action = t.widget<AideaAction>(
      find
          .ancestor(of: find.text('alt'), matching: find.byType(AideaAction))
          .first,
    );
    await t.runAsync(() async {
      action.onPressed!();
    });
    await flush(t, () => f.app.agent.info(id).model.id == 'alt');
    expect(f.app.settings.model?.id, 'chat');
    expect(session.failedRequestId, request);
    final retry = t.widget<AideaButton>(find.widgetWithText(AideaButton, '重试'));
    await t.runAsync(
      () => HttpOverrides.runWithHttpOverrides(() async {
        retry.onPressed!();
      }, LocalHttp()),
    );
    await flush(
      t,
      () => session.conversation.status == 'completed' && !session.busy,
    );
    expect(session.failedRequestId, isNull);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('attachment clears on new chat after default workspace changes', (
    t,
  ) async {
    final f = Fixture();
    late File picked;
    late Directory other;
    await t.runAsync(() async {
      await start(f, signedIn: false);
      picked = File('${f.work.path}/doc.txt')..writeAsStringSync('A');
      other = Directory('${f.root.path}/other')..createSync();
      File('${other.path}/doc.txt').writeAsStringSync('B');
    });
    final channel =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    channel.setMockMethodCallHandler(
      MacSecretStore.channel,
      (call) async => call.method == 'file' ? picked.path : other.path,
    );
    addTearDown(
      () => channel.setMockMethodCallHandler(MacSecretStore.channel, null),
    );
    await mount(t, f);
    AideaComposer composer() =>
        t.widget<AideaComposer>(find.byType(AideaComposer));
    composer().onAttach!();
    await t.pumpAndSettle();
    expect(composer().attachments, ['doc.txt']);
    await t.tap(
      find.byWidgetPredicate((w) => w is AideaIconButton && w.tooltip == '设置'),
    );
    await t.pumpAndSettle();
    final row = t.widget<AideaButtonListItem>(
      find.widgetWithText(AideaButtonListItem, '默认工作区'),
    );
    await t.runAsync(() async {
      row.onPressed!();
    });
    await flush(
      t,
      () => f.app.settings.workspace == other.resolveSymbolicLinksSync(),
    );
    Navigator.of(t.element(find.text('默认工作区'))).pop();
    await t.pumpAndSettle();
    expect(composer().attachments, isEmpty);
    final send = composer().onSend;
    await t.runAsync(() => (send as Future<void> Function(String))('read'));
    await t.pump();
    final info = f.app.agent.info(f.app.agent.selected!);
    expect(info.workspace, other.resolveSymbolicLinksSync());
    expect(info.title, isNot(contains('doc.txt')));
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('800x560 welcome and model', (t) async {
    final f = Fixture();
    await t.runAsync(() => start(f, signedIn: false));
    await mount(t, f, size: const Size(800, 560));
    expect(t.takeException(), isNull);
    await t.tap(find.byType(AideaModelPickerPill));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.textContaining('支持 4 档'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('401 login action reauthenticates signed-in account', (t) async {
    final f = Fixture();
    await t.runAsync(
      () => HttpOverrides.runWithHttpOverrides(() async {
        await start(f);
        final id = await f.app.agent.create('reauth');
        f.server.listen((r) async {
          await r.drain<void>();
          r.response.statusCode = 401;
          r.response.write('{"error":{"message":"expired"}}');
          await r.response.close();
        });
        expect((await f.app.agent.send(id, 'login'))?.status, 'failed');
      }, LocalHttp()),
    );
    await mount(t, f);
    await t.tap(find.text('登录'));
    await t.pumpAndSettle();
    expect(find.byType(AideaAuthCard), findsOneWidget);
    expect(find.text('退出登录'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });
}
