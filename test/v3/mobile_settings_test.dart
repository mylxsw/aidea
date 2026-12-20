import 'dart:convert';
import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/ui/desktop.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart';
import 'review_r2_test.dart' show io, press, LoginFixture;
import 'review_regression_test.dart' as ui;

Future<void> open(
  WidgetTester t,
  Fixture f,
  Size size, {
  bool viaAccount = false,
}) async {
  await t.binding.setSurfaceSize(size);
  addTearDown(() => t.binding.setSurfaceSize(null));
  await t.runAsync(
    () => t.pumpWidget(
      MaterialApp(
        theme: AideaThemeData(
          density: AideaDensity.touch,
          brightness: size.width < 600 ? Brightness.dark : Brightness.light,
        ).toMaterialTheme(),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: AideaButton(
                '设置',
                onPressed: () => viaAccount
                    ? showAccount(
                        context,
                        f.app,
                        () => showTouchPreferences(context, f.app, 1, null),
                      )
                    : showTouchPreferences(context, f.app, 0, null),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
  await t.tap(find.text('设置'));
  await t.pumpAndSettle();
}

Future<void> tap(WidgetTester t, String label) async {
  final overview = find.byKey(const ValueKey('phone-preferences-overview'));
  final onOverview = overview.evaluate().isNotEmpty;
  final target = onOverview
      ? label == '账户与安全'
            ? find.byTooltip(label)
            : find.widgetWithText(AideaButtonListItem, label)
      : find.text(label).first;
  if (onOverview) {
    await t.scrollUntilVisible(
      target,
      180,
      scrollable: find.descendant(
        of: overview,
        matching: find.byType(Scrollable),
      ),
    );
  } else {
    await t.ensureVisible(target);
  }
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pumpAndSettle();
}

Future<void> back(WidgetTester t) async {
  await t.binding.handlePopRoute();
  await t.pumpAndSettle();
}

void main() {
  testWidgets(
    'mobile drawer opens settings and guest login without stacking the drawer',
    (t) async {
      final f = Fixture(mobile: true);
      await io(t, () => f.start(login: false));
      // The view, not just the surface, so layout sees a phone-width screen.
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(375, 812);
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          theme: const AideaThemeData(
            density: AideaDensity.touch,
          ).toMaterialTheme(),
          home: Desktop(f.app),
        ),
      );
      await t.pumpAndSettle();
      final shell = t.state<AideaAppShellState>(find.byType(AideaAppShell));
      for (final login in [false, true]) {
        await t.tap(find.byTooltip('打开侧栏'));
        await t.pumpAndSettle();
        await t.tap(login ? find.text('游客模式') : find.byTooltip('设置'));
        await t.pumpAndSettle();
        expect(shell.drawerOpen, isFalse);
        if (login) {
          expect(find.byType(AideaAuthCard), findsOneWidget);
          expect(find.widgetWithText(AideaButton, '使用自配模型'), findsNothing);
          final card = t.getRect(
            find.byKey(const ValueKey('phone-auth-glass-card')),
          );
          final alternative = t.getRect(find.byType(AideaAuthAlternative));
          expect(card.left, 8);
          expect(card.right, 367);
          expect(card.bottom, closeTo(804, .1));
          expect(alternative.bottom, lessThan(card.bottom));
          expect(alternative.center.dx, closeTo(card.center.dx, .1));
          expect(find.byKey(const ValueKey('phone-auth-hero')), findsOneWidget);
          // Phone auth keeps closing available alongside later steps' back.
          expect(find.byTooltip('关闭'), findsOneWidget);
          await tap(t, '创建账号');
          expect(find.byTooltip('关闭'), findsOneWidget);
          expect(
            t
                .widget<AideaIconButton>(
                  find.ancestor(
                    of: find.byTooltip('关闭'),
                    matching: find.byType(AideaIconButton),
                  ),
                )
                .onPressed,
            isNotNull,
          );
          await t.tap(find.byTooltip('返回'));
          await t.pumpAndSettle();
          expect(find.byTooltip('关闭'), findsOneWidget);
          await tap(t, '使用自配模型');
          expect(find.text('添加服务商'), findsOneWidget);
          await back(t);
        }
        expect(
          find.byKey(const ValueKey('phone-preferences-overview')),
          findsOneWidget,
        );
        expect(find.byTooltip('账户与安全'), findsOneWidget);
        await back(t);
      }
      await t.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
  testWidgets('touch preferences index, details and system back', (t) async {
    final f = Fixture(disposeTimeout: const Duration(seconds: 4));
    await io(t, () => ui.start(f));
    await open(t, f, const Size(360, 800));
    for (final (label, title) in [
      ('账户与安全', '账户与安全'),
      ('智慧果与邀请', '智慧果与邀请'),
      ('对话与默认设置', '通用'),
      ('工具与审批', '工具与审批'),
      ('Skills', 'Skills'),
      ('MCP 服务器', 'MCP 服务器'),
      ('模型与服务商', '模型与服务商'),
    ]) {
      await tap(t, label);
      expect(find.byTooltip('返回'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('phone-preferences-overview')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('preference-detail')), findsOneWidget);
      expect(find.text(title), findsOneWidget);
      if (label == 'MCP 服务器') {
        await tap(t, '添加 MCP 服务器');
        expect(find.text('文件系统'), findsNothing);
        await tap(t, '自定义');
        expect(find.text('HTTP'), findsOneWidget);
        await tap(t, 'JSON 配置');
        await t.enterText(
          find.byKey(const ValueKey('JSON')),
          '{"id":"local","type":"stdio","command":"notes"}',
        );
        await tap(t, '按 JSON 填写上面的表单');
        expect(find.textContaining('无法运行本地命令'), findsOneWidget);
        expect(find.text('HTTP'), findsOneWidget);
        await back(t);
      }
      if (label == '工具与审批') {
        final previous = f.app.settings.approval;
        await tap(t, '自动');
        await tap(t, '取消');
        expect(f.app.settings.approval, previous);
      }
      if (label == 'Skills') {
        await tap(t, '新建 Skill');
        await press(t, '保存');
        await ui.flush(t, () => find.text('保存').evaluate().isEmpty);
        await io(t, () async {
          expect(
            (await f.app.capabilities.scan(f.work)).map((item) => item.name),
            contains('weekly-report'),
          );
        });
      }
      await back(t);
    }
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('wide touch layout keeps the category list beside the editor', (
    t,
  ) async {
    final f = Fixture(disposeTimeout: const Duration(seconds: 4));
    await io(t, () => ui.start(f));
    await open(t, f, const Size(820, 1040));
    await tap(t, '模型与服务商');
    await tap(t, '添加服务商');
    expect(find.text('工具与审批'), findsOneWidget);
    await tap(t, 'OpenAI');
    await t.enterText(find.byKey(const ValueKey('API Key')), 'draft');
    await t.binding.setSurfaceSize(const Size(390, 800));
    await t.pumpAndSettle();
    t.view.viewInsets = FakeViewPadding(bottom: 560 * t.view.devicePixelRatio);
    addTearDown(t.view.resetViewInsets);
    await t.pumpAndSettle();
    expect(
      t
          .widget<AideaTextField>(find.byKey(const ValueKey('API Key')))
          .controller!
          .text,
      'draft',
    );
    expect(
      t.getSize(find.byType(AideaHudOverlay).last).height,
      lessThanOrEqualTo(240),
    );
    t.view.resetViewInsets();
    await t.pumpAndSettle();
    await back(t);
    expect(find.text('添加服务商'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('mobile account, balance and logout', (t) async {
    final f = LoginFixture();
    await io(t, () => ui.start(f, signedIn: false));
    await open(t, f, const Size(390, 844));
    await tap(t, '账户与安全');
    await t.tap(find.widgetWithText(AideaButton, '登录 AIdea'));
    await t.pumpAndSettle();
    await t.enterText(
      find
          .descendant(
            of: find.byType(AideaAuthCard),
            matching: find.byType(TextField),
          )
          .first,
      'user@example.com',
    );
    await t.ensureVisible(find.byType(AideaCheckbox));
    await t.tap(find.byType(AideaCheckbox));
    await t.pumpAndSettle();
    await press(t, '继续');
    await ui.flush(t, () => find.text('密码登录').evaluate().isNotEmpty);
    await tap(t, '密码登录');
    await t.enterText(find.byKey(const ValueKey('password')), 'test-only');
    await press(t, '登录');
    await ui.flush(
      t,
      () =>
          find.byType(AideaBalanceCard).evaluate().isNotEmpty &&
          find.byType(AideaProgressRing).evaluate().isEmpty,
    );
    expect(f.app.account.quota?.total, 20);
    await t.tap(find.byTooltip('关闭').last);
    await t.pumpAndSettle();
    await tap(t, '退出登录');
    await tap(t, '取消');
    expect(f.app.account.signedIn, isTrue);
    await tap(t, '退出登录');
    await tap(t, '确定');
    await ui.flush(t, () => !f.app.account.signedIn);
    expect(find.text('登录 AIdea'), findsWidgets);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('phone provider discovery, cancellation and reboot', (t) async {
    final f = Fixture();
    var count = 0;
    await io(t, () async {
      await f.start(login: false);
      await f.app.settings.save(workspace: f.work.path);
      f.server.listen((req) async {
        expect(req.headers.value('Authorization'), 'Bearer draft-key');
        count++;
        if (count == 1) {
          req.response.statusCode = 401;
        } else {
          req.response.write(
            jsonEncode({
              'data': [
                {'id': 'alpha'},
                if (count > 3) {'id': 'beta'},
              ],
            }),
          );
        }
        await req.response.close();
      });
    });
    await open(t, f, const Size(360, 800));
    await tap(t, '模型与服务商');
    Future<void> draft() async {
      await tap(t, '添加服务商');
      await tap(t, '自定义兼容服务');
      for (final e in {
        '显示名称': 'Loop',
        'Base URL': '${f.url}/v1',
        'API Key': 'draft-key',
      }.entries) {
        await t.enterText(find.byKey(ValueKey(e.key)), e.value);
      }
    }

    await draft();
    await press(t, '连接并获取模型');
    await ui.flush(
      t,
      () => find.textContaining('HTTP 401').evaluate().isNotEmpty,
    );
    await press(t, '连接并获取模型');
    await ui.flush(t, () => find.text('alpha').evaluate().isNotEmpty);
    await back(t);
    expect(f.app.settings.providers, isEmpty);
    expect(f.memory.data, isEmpty);
    await draft();
    await press(t, '连接并获取模型');
    await ui.flush(t, () => find.text('alpha').evaluate().isNotEmpty);
    await tap(t, '设为默认');
    await press(t, '保存');
    await ui.flush(t, () => find.text('保存').evaluate().isEmpty);
    await tap(t, 'Loop');
    await press(t, '同步模型列表');
    await ui.flush(t, () => find.text('beta').evaluate().isNotEmpty);
    await press(t, '保存');
    await ui.flush(t, () => find.text('保存').evaluate().isEmpty);
    await t.pumpWidget(const SizedBox());
    await io(t, () async {
      await f.app.dispose();
      await f.boot();
      expect(f.app.settings.model?.id, 'alpha');
      expect(f.app.settings.providers.single.inactive, ['beta']);
      expect(f.contents, isNot(contains('draft-key')));
    });
  });

  testWidgets('remote MCP discovery and save over HTTP', (t) async {
    final f = Fixture();
    await io(t, () async {
      await ui.start(f, signedIn: false);
      f.server.listen((req) async {
        final raw = await utf8.decoder.bind(req).join();
        if (req.method != 'POST') {
          req.response.statusCode = 405;
        } else {
          final msg = jsonDecode(raw);
          if (msg['id'] == null) {
            req.response.statusCode = 202;
          } else {
            req.response.headers.set('content-type', 'application/json');
            req.response.write(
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
                            'name': 'echo',
                            'description': 'echo',
                            'inputSchema': {'type': 'object'},
                          },
                        ],
                      },
              }),
            );
          }
        }
        await req.response.close();
      });
    });
    await open(t, f, const Size(390, 844));
    for (final label in ['MCP 服务器', '添加 MCP 服务器', '自定义']) {
      await tap(t, label);
    }
    await t.enterText(find.byKey(const ValueKey('ID')), 'notes');
    await t.enterText(find.byKey(const ValueKey('URL')), '${f.url}/notes');
    await press(t, '连接');
    await t.pump();
    for (
      var i = 0;
      i < 150 && find.byType(AideaProgressRing).evaluate().isNotEmpty;
      i++
    ) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await t.pump(const Duration(milliseconds: 100));
    }

    await ui.flush(
      t,
      () => find.textContaining('发现 1 个工具').evaluate().isNotEmpty,
    );
    await press(t, '保存');
    await ui.flush(t, () => find.text('保存').evaluate().isEmpty);
    expect(f.app.settings.servers.single.id, 'notes');
    expect(find.text('已连接'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets(
    'guest login opens the same provider list and preserves the selected model',
    (t) async {
      final f = Fixture();
      await io(t, () => ui.start(f, signedIn: false));
      await open(t, f, const Size(375, 812), viaAccount: true);
      await tap(t, '使用自配模型');
      expect(find.text('local'), findsOneWidget);
      expect(find.text('添加服务商'), findsOneWidget);
      expect(f.app.settings.model?.id, 'chat');
      await back(t);
      await tap(t, '模型与服务商');
      expect(find.text('local'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );
}
