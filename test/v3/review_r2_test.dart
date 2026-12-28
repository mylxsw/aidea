import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/agent/session.dart';
import 'package:askaide/v3/app/services.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:askaide/v3/security/secret_store.dart';
import 'package:askaide/v3/capabilities/config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_agent_harness/harness.dart'
    show DurableSession, SessionStore, TurnOutcome, newId;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fixture.dart';
import 'review_regression_test.dart' as r;
import 'session_test.dart' show reply;

class LoginFixture extends Fixture {
  @override
  Future<void> boot() async {
    app = await V3AppServices.bootstrap(
      directory: support,
      home: root,
      secrets: memory,
      apiBaseUrl: url,
      client: MockClient(
        (req) async => http.Response(
          jsonEncode(switch (req.url.path) {
            '/v1/users/current' => {
              'user': {'id': 7, 'name': 'Sam'},
              'control': {},
            },
            '/v1/users/quota' => {'total': 20, 'details': []},
            '/v1/auth/2in1/check' => {
              'exist': true,
              'sign_in_method': 'password',
            },
            '/v1/auth/sign-in' => {
              'id': 7,
              'name': 'Sam',
              'token': 'test-renewed',
            },
            '/v2/models' => [
              {
                'id': 'chat',
                'name': 'Chat',
                'category': 'chat',
                'is_chat': true,
                'is_image': false,
              },
            ],
            _ => throw StateError(req.url.path),
          }),
          200,
        ),
      ),
    );
  }
}

Future<void> io(WidgetTester t, Future<void> Function() f) async {
  final ok = await t.runAsync(
    () => HttpOverrides.runWithHttpOverrides(() async {
      await f();
      return true;
    }, r.LocalHttp()),
  );
  expect(ok, true);
}

Future<void> press(WidgetTester t, String title) async {
  final button = t.widget<AideaButton>(
    find.widgetWithText(AideaButton, title).last,
  );
  await io(t, () async {
    button.onPressed!();
  });
}

void main() {
  testWidgets('multi-select labels survive refresh and submit both choices', (
    t,
  ) async {
    final f = Fixture();
    late AgentSession session;
    int requests = 0;
    await io(t, () async {
      await r.start(f);
      final id = await f.app.agent.create('multiple');
      session = await f.app.agent.open(id);
      f.server.listen((req) async {
        final body = jsonDecode(await utf8.decoder.bind(req).join());
        if (++requests == 1) {
          await reply(
            req.response,
            tool: 'ask_user',
            args: {
              'question': 'Select many',
              'multiSelect': true,
              'allowFreeText': false,
              'options': [
                for (final id in ['red', 'blue']) {'id': id, 'label': id},
              ],
            },
          );
        } else {
          expect(jsonDecode(body['messages'].last['content'])['choiceIds'], [
            'red',
            'blue',
          ]);
          await reply(req.response);
        }
      });
      expect((await f.app.agent.send(id, 'choose'))?.status, 'paused');
    });
    await r.mount(t, f);
    for (final label in ['red', 'blue']) {
      await t.tap(find.text(label).hitTestable());
      await t.pumpAndSettle();
    }
    await io(t, () => f.app.account.refresh());
    await t.pumpAndSettle();
    expect(
      t
          .widgetList<AideaCheckbox>(find.byType(AideaCheckbox))
          .map((w) => w.value),
      [true, true],
    );
    await press(t, '提交');
    await r.flush(
      t,
      () => session.conversation.status == 'completed' && !session.busy,
    );
    expect(requests, 2);
    final card = t.widget<AideaTaskCard>(find.byType(AideaTaskCard));
    expect(card.status, AideaTaskStatus.done);
    expect(card.steps.map((step) => step.tool), ['ask_user', null]);
    expect(card.steps.map((step) => step.title), ['询问用户', '生成回复']);
    await t.pumpWidget(const SizedBox());
  });

  for (final paused in [true, false]) {
    test(
      'removed model blocks ${paused ? "resume" : "retry"} until reselected',
      () => HttpOverrides.runWithHttpOverrides(() async {
        final f = Fixture();
        await r.start(f, signedIn: false);
        await f.app.models.credentials(
          f.app.settings.providers.single,
          key: 'test-only',
        );
        const keep = ModelDescriptor('local', 'keep');
        final agent = f.app.agent;
        final id = await agent.create('bound', model: r.custom);
        final session = await agent.open(id);
        int calls = 0;
        f.server.listen((req) async {
          final body = jsonDecode(await utf8.decoder.bind(req).join());
          if (++calls == 1) {
            if (paused) {
              await reply(
                req.response,
                tool: 'ask_user',
                args: {'question': 'Continue?', 'allowFreeText': true},
              );
            } else {
              req.response.statusCode = 400;
              await req.response.close();
            }
          } else {
            expect(body['model'], 'keep');
            await reply(req.response);
          }
        });
        expect(
          (await agent.send(id, 'task'))?.status,
          paused ? 'paused' : 'failed',
        );
        final failure = session.failedRequestId;
        final question = session.pendingQuestion;
        await f.app.settings.save(customModels: [keep]);
        Future<TurnOutcome?> submit() => paused
            ? agent.resume(id, 'yes')
            : agent.retry(id, expectedRequestId: failure);
        await expectLater(submit(), throwsA(isA<StateError>()));
        expect(calls, 1);
        expect(session.failedRequestId, failure);
        expect(session.pendingQuestion, question);
        await agent.edit(id, model: keep);
        expect((await submit())?.status, 'completed');
        expect(calls, 2);
      }, r.LocalHttp()),
    );
  }

  testWidgets(
    'failed bookmark restore lists the directory and allows reauthorization',
    (t) async {
      final f = Fixture();
      await io(t, () => r.start(f, signedIn: false));
      bool granted = false;
      final channel =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      channel.setMockMethodCallHandler(MacSecretStore.channel, (call) async {
        if (call.method == 'directory') {
          granted = true;
          return f.work.path;
        }
        expect(call.method, 'directories');
        expect(call.arguments, [f.work.path]);
        return granted ? <String>[] : [f.work.path];
      });
      addTearDown(
        () => channel.setMockMethodCallHandler(MacSecretStore.channel, null),
      );
      await f.app.syncDirectories();
      await r.mount(t, f);
      expect(f.app.failedDirectories.value, [f.work.path]);
      await t.tap(find.text('目录授权失效，请重新授权'));
      await t.pumpAndSettle();
      expect(f.app.failedDirectories.value, isEmpty);
      expect(granted, isTrue);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets('401 -> password reauth -> original request completes', (
    t,
  ) async {
    final f = LoginFixture();
    late AgentSession s;
    int count = 0;
    await io(t, () async {
      await r.start(f);
      final id = await f.app.agent.create('expired');
      s = await f.app.agent.open(id);
      f.server.listen((req) async {
        final body = jsonDecode(await utf8.decoder.bind(req).join());
        expect(body['messages'].last['content'], 'same draft');
        if (++count == 1) {
          req.response.statusCode = 401;
          req.response.write('{"error":{"message":"expired"}}');
          await req.response.close();
        } else {
          expect(req.headers.value('authorization'), 'Bearer test-renewed');
          await reply(req.response);
        }
      });
      expect((await f.app.agent.send(id, 'same draft'))?.status, 'failed');
    });
    final original = s.failedRequestId;
    expect(original, isNotNull);
    await r.mount(t, f);
    await t.tap(find.text('登录'));
    await t.pumpAndSettle();
    await t.enterText(
      find
          .descendant(
            of: find.byType(AideaAuthCard),
            matching: find.byType(TextField),
          )
          .first,
      'test@example.com',
    );
    await t.tap(find.byType(AideaCheckbox));
    await t.pumpAndSettle();
    await press(t, '继续');
    await r.flush(t, () => find.text('密码登录').evaluate().isNotEmpty);
    await t.tap(find.text('密码登录'));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('password')), 'test-only');
    await press(t, '登录');
    await r.flush(t, () => find.byType(AideaAuthCard).evaluate().isEmpty);
    expect(s.failedRequestId, original);
    await press(t, '重试');
    await r.flush(t, () => s.conversation.status == 'completed' && !s.busy);
    expect(count, 2);
    expect(s.failedRequestId, isNull);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets(
    'visible single choices survive refresh and externally answered resume',
    (t) async {
      final f = Fixture();
      late AgentSession s;
      late String id;
      int count = 0;
      await io(t, () async {
        await r.start(f);
        id = await f.app.agent.create('question');
        s = await f.app.agent.open(id);
        f.server.listen((req) async {
          final body = jsonDecode(await utf8.decoder.bind(req).join());
          if (++count == 1) {
            await reply(
              req.response,
              tool: 'ask_user',
              args: {
                'question': 'Select one',
                'allowFreeText': false,
                'options': [
                  for (final name in ['red', 'blue'])
                    {'id': name, 'label': name},
                ],
              },
            );
          } else {
            expect(jsonDecode(body['messages'].last['content'])['choiceIds'], [
              'red',
            ]);
            await reply(req.response);
          }
        });
        expect((await f.app.agent.send(id, 'choose'))?.status, 'paused');
        // Wait for the automatic catalog refresh before testing a second, explicit refresh.
        await f.app.settings.save(catalog: []);
      });
      await r.mount(t, f);
      await r.flush(t, () => f.app.settings.catalog.isNotEmpty);
      bool enabled() =>
          t.widget<AideaComposer>(find.byType(AideaComposer)).enabled;
      expect(enabled(), isFalse);
      expect(find.text('Select one'), findsOneWidget);
      final boxes = find.byType(AideaCheckbox);
      expect(t.widgetList<AideaCheckbox>(boxes).map((e) => e.label), [
        'red',
        'blue',
      ]);
      for (final label in ['red', 'blue']) {
        expect(find.text(label).hitTestable(), findsOneWidget);
      }
      await t.tap(find.text('blue'));
      await t.pumpAndSettle();
      await t.tap(boxes.first);
      await t.pumpAndSettle();
      expect(find.text('提交'), findsOneWidget);
      await io(t, () => f.app.account.refresh());
      await t.pumpAndSettle();
      expect(find.text('提交'), findsOneWidget);
      expect(t.widget<AideaCheckbox>(boxes.last).value, isFalse);
      expect(t.widget<AideaCheckbox>(boxes.first).value, isTrue);
      await io(t, () async {
        final store = SessionStore(Directory('${f.support.path}/sessions'));
        final peer = DurableSession(store.resolveId(id), store: store);
        try {
          await peer.answer(
            s.pendingQuestion!['questionId'],
            newId(),
            choice: 'red',
          );
        } finally {
          await peer.close();
        }
        await s.restore(true);
      });
      await t.pumpAndSettle();
      expect(s.pendingQuestion, isNull);
      expect(enabled(), isFalse);
      await press(t, '继续任务');
      await r.flush(t, () => s.conversation.status == 'completed' && !s.busy);
      expect(enabled(), isTrue);
      expect(count, 2);
      await t.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
  testWidgets('discard an old MCP probe after workspace switch', (t) async {
    final f = Fixture();
    late Directory other;
    late Completer<void> requested, release, responded;
    await io(t, () async {
      requested = Completer<void>();
      release = Completer<void>();
      responded = Completer<void>();
      await r.start(f, signedIn: false);
      other = Directory('${f.root.path}/other')..createSync();
      await f.app.capabilities.put(
        McpServer('notes', McpType.streamableHttp, url: '${f.url}/mcp'),
      );
      f.server.listen((req) async {
        final res = req.response;
        if (req.method != 'POST') {
          res.statusCode = 405;
          await res.close();
          return;
        }
        final msg = jsonDecode(await utf8.decoder.bind(req).join());
        if (msg['id'] == null) {
          res.statusCode = 202;
          await res.close();
          return;
        }
        if (msg['method'] == 'tools/list') {
          requested.complete();
          await release.future;
        }
        res.headers.contentType = ContentType.json;
        res.write(
          jsonEncode({
            'jsonrpc': '2.0',
            'id': msg['id'],
            'result': msg['method'] == 'initialize'
                ? {
                    'protocolVersion': '2025-06-18',
                    'capabilities': {'tools': {}},
                  }
                : {
                    'tools': [
                      {
                        'name': 'old_workspace_result',
                        'description': 'From scan A',
                        'inputSchema': {'type': 'object'},
                      },
                    ],
                  },
          }),
        );
        await res.close();
        if (msg['method'] == 'tools/list') responded.complete();
      });
    });
    final channel =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    channel.setMockMethodCallHandler(
      MacSecretStore.channel,
      (call) async => other.path,
    );
    addTearDown(
      () => channel.setMockMethodCallHandler(MacSecretStore.channel, null),
    );
    await r.mount(t, f);
    await t.tap(find.byTooltip('设置'));
    await t.pumpAndSettle();
    await t.tap(find.text('MCP 服务器').first);
    await t.pumpAndSettle();
    await press(t, '探测测试');
    for (var i = 0; i < 80 && !requested.isCompleted; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await t.pump(const Duration(milliseconds: 25));
    }
    expect(requested.isCompleted, isTrue);
    final row = t.widget<AideaButtonListItem>(
      find.widgetWithText(AideaButtonListItem, '默认工作区'),
    );
    await io(t, () async {
      row.onPressed!();
      for (
        var i = 0;
        i < 100 && f.app.settings.workspace != other.resolveSymbolicLinksSync();
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(f.app.settings.workspace, other.resolveSymbolicLinksSync());
      release.complete();
    });
    await io(t, () async {
      await responded.future;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await t.pumpAndSettle();
    expect(find.text('old_workspace_result'), findsNothing);
    expect(
      t
          .widget<AideaButtonListItem>(
            find.widgetWithText(AideaButtonListItem, '探测工作区'),
          )
          .subtitle,
      endsWith('/other'),
    );
    await t.pumpWidget(const SizedBox());
  });
  testWidgets(
    'warn when disk content differs from recorded version; check preview limits and reveal path',
    (t) async {
      final f = Fixture();
      late File file;
      late AgentSession s;
      int count = 0;
      await io(t, () async {
        await r.start(f);
        await f.app.settings.save(approval: ApprovalMode.auto);
        final id = await f.app.agent.create('local report');
        s = await f.app.agent.open(id);
        f.server.listen((req) async {
          await req.drain<void>();
          await reply(
            req.response,
            tool: ++count == 1 ? 'write_file' : null,
            args: {'path': 'report.md', 'content': '# old body'},
          );
        });
        expect(
          (await f.app.agent.send(
            id,
            'make report\n工作区附件：["notes.txt"]',
          ))?.status,
          'completed',
        );
        file = File('${f.work.path}/report.md');
        expect(file.readAsStringSync(), '# old body');
        file.writeAsStringSync('# edited later');
      });
      final version = s.conversation.artifacts['report.md']!.summary;
      expect(version, hasLength(64));
      String? revealed;
      final channel =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      channel.setMockMethodCallHandler(MacSecretStore.channel, (call) async {
        if (call.method == 'reveal') revealed = call.arguments;
        return null;
      });
      addTearDown(
        () => channel.setMockMethodCallHandler(MacSecretStore.channel, null),
      );
      await r.mount(t, f);
      await t.tap(find.byTooltip('检视面板'));
      await t.pumpAndSettle();
      final thoughts = find.byType(AideaThinkingBlock);
      final tool = find.byType(AideaTaskCard);
      expect(thoughts, findsNWidgets(2));
      // The task card summarizes the run. The file receipt belongs between
      // the two model responses in the conversation itself.
      final receipt = find.byType(AideaArtifactCard);
      expect(t.widget<AideaArtifactCard>(receipt).title, 'old body');
      final attempts = s.conversation.timeline.where(
        (e) => e.type == 'modelResponded',
      );
      expect(
        t.widgetList<AideaThinkingBlock>(thoughts).map((w) => w.key),
        attempts.map((e) => ValueKey(e.attemptId)),
      );
      expect(
        t.getRect(thoughts.first).bottom,
        lessThanOrEqualTo(t.getRect(receipt).top),
      );
      expect(
        t.getRect(receipt).bottom,
        lessThanOrEqualTo(t.getRect(thoughts.last).top),
      );
      expect(
        s.conversation.timeline.map((entry) => entry.type),
        containsAllInOrder([
          'modelResponded',
          'toolFinished',
          'modelResponded',
        ]),
      );
      expect(find.textContaining('已思考 0 秒'), findsNothing);
      expect(find.textContaining('秒 · 关闭'), findsNWidgets(2));
      final task = t.widget<AideaTaskCard>(tool);
      expect(task.steps.first.tool, 'write_file');
      final toggle = find.descendant(of: tool, matching: find.text(task.title));
      final replyStep = find.descendant(of: tool, matching: find.text('生成回复'));
      expect(replyStep, findsNothing);
      await t.tap(toggle);
      await t.pumpAndSettle();
      final writeStep = find.descendant(
        of: tool,
        matching: find.text(task.steps.first.title),
      );
      expect(
        t.getRect(writeStep).bottom,
        lessThanOrEqualTo(t.getRect(replyStep).top),
      );
      await t.tap(toggle);
      await t.pumpAndSettle();
      expect(replyStep, findsNothing);
      final pane = t.widget<AideaSplitPane>(find.byType(AideaSplitPane));
      final panel = find.byWidget(pane.panel);
      final before = t.getRect(panel);
      await t.dragFrom(
        before.centerLeft - const Offset(5, 0),
        const Offset(80, 0),
      );
      await t.pumpAndSettle();
      expect(t.getRect(panel).width, lessThan(before.width));
      Future<void> open() async {
        await io(t, () async {
          await t.tap(find.widgetWithText(AideaButtonListItem, 'report.md'));
          await t.pump();
        });
      }

      Future<void> back() async {
        await t.tap(find.byTooltip('返回任务详情'));
        await t.pumpAndSettle();
      }

      await open();
      await r.flush(t, () => find.text('edited later').evaluate().isNotEmpty);
      expect(
        find.byWidgetPredicate(
          (w) => w is SelectableText && w.data?.contains(version) == true,
        ),
        findsOneWidget,
      );
      expect(find.textContaining('文件已在磁盘上更改'), findsOneWidget);
      await t.tap(find.byTooltip('在访达中显示'));
      await t.pumpAndSettle();
      expect(revealed, file.resolveSymbolicLinksSync());
      await back();
      const limit = 256 * 1024;
      final body = '# exact\n\n'.padRight(limit);
      file.writeAsStringSync(body);
      await open();
      await r.flush(
        t,
        () => find
            .byWidgetPredicate(
              (w) => w is AideaMarkdownBody && w.source == body,
            )
            .evaluate()
            .isNotEmpty,
      );
      await back();
      for (final bytes in [
        utf8.encode('${body}x'),
        [0xff, 0xfe],
        [65, 0, 66],
      ]) {
        file.writeAsBytesSync(bytes);
        await open();
        await r.flush(
          t,
          () => find.text('仅预览 256 KB 以内的 UTF-8 文本').evaluate().isNotEmpty,
        );
        await back();
      }
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'removed BYOK model blocks sending until reselection and retains draft',
    (t) async {
      final f = Fixture();
      late AgentSession s;
      final received = <String>[];
      await io(t, () async {
        await r.start(f, signedIn: false);
        await f.app.models.credentials(
          f.app.settings.providers.single,
          key: 'test-only',
        );
        const keep = ModelDescriptor('local', 'keep');
        await f.app.settings.save(
          model: r.custom,
          customModels: [r.custom, keep],
        );
        final id = await f.app.agent.create('old chat');
        s = await f.app.agent.open(id);
        f.server.listen((req) async {
          final body = jsonDecode(await utf8.decoder.bind(req).join());
          received.add(body['model']);
          await reply(req.response);
        });
      });
      await r.mount(t, f);
      await t.tap(find.byTooltip('设置'));
      await t.pumpAndSettle();
      await t.tap(find.text('模型与服务商').first);
      await t.pumpAndSettle();
      await t.tap(find.text('local').first);
      await t.pumpAndSettle();
      final toggle = find.descendant(
        of: find.widgetWithText(AideaButtonListItem, 'alt').last,
        matching: find.byType(AideaSwitch),
      );
      await t.ensureVisible(toggle);
      await t.pumpAndSettle();
      await t.tap(toggle);
      await t.pumpAndSettle();
      await press(t, '保存');
      await r.flush(t, () => find.text('保存').evaluate().isEmpty);
      Navigator.of(t.element(find.text('添加服务商'))).pop();
      await t.pumpAndSettle();
      expect(f.app.settings.model, isNull);
      expect(f.app.settings.customModels.single.id, 'keep');
      expect(
        t.widget<AideaModelPickerPill>(find.byType(AideaModelPickerPill)).model,
        '请重新选择模型',
      );
      final send = t.widget<AideaComposer>(find.byType(AideaComposer)).onSend;
      await io(t, () => (send as Future<void> Function(String))('next'));
      await t.pumpAndSettle();
      expect(received, isEmpty);
      expect(
        t.widget<AideaComposer>(find.byType(AideaComposer)).controller!.text,
        'next',
      );
      await io(t, () async {
        await f.app.agent.edit(
          f.app.agent.selected!,
          model: f.app.settings.customModels.single,
        );
        await f.app.agent.send(f.app.agent.selected!, 'next');
      });
      expect(received, ['keep']);
      expect(s.conversation.status, 'completed');
      await t.pumpWidget(const SizedBox());
    },
  );
}
