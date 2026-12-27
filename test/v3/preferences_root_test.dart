import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:askaide/v3/settings/store.dart';
import 'package:askaide/v3/ui/desktop.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';
import 'review_regression_test.dart' show flush;

Future<Fixture> openPreferences(
  WidgetTester tester, {
  required Brightness brightness,
  Size size = const Size(393, 852),
  bool signedIn = true,
  double safeTop = 54,
}) async {
  final fixture = Fixture(mobile: true);
  await tester.runAsync(() async {
    await fixture.start(login: signedIn);
    await fixture.app.settings.save(
      workspace: fixture.work.path,
      catalog: const [
        ModelDescriptor('aidea', 'first'),
        ModelDescriptor('aidea', 'second'),
      ],
    );
  });
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.view.padding = FakeViewPadding(top: safeTop, bottom: 34);
  tester.view.viewPadding = FakeViewPadding(top: safeTop, bottom: 34);
  await tester.binding.setSurfaceSize(size);
  addTearDown(() async {
    tester.view.reset();
    await tester.binding.setSurfaceSize(null);
  });
  await tester.pumpWidget(
    MaterialApp(
      theme: AideaThemeData(
        density: AideaDensity.touch,
        brightness: brightness,
      ).toMaterialTheme(),
      home: Scaffold(
        body: Builder(
          builder: (context) => AideaButton(
            '打开设置',
            onPressed: () =>
                showTouchPreferences(context, fixture.app, 0, null),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开设置'));
  await tester.pumpAndSettle();
  return fixture;
}

void main() {
  for (final brightness in Brightness.values) {
    testWidgets(
      'phone preferences root uses safe grouped overview in ${brightness.name}',
      (tester) async {
        final size = brightness == Brightness.dark
            ? const Size(320, 740)
            : const Size(393, 852);
        await openPreferences(tester, brightness: brightness, size: size);
        final overview = find.byKey(
          const ValueKey('phone-preferences-overview'),
        );
        expect(find.byType(AideaNavItem), findsNothing);
        expect(find.byTooltip('关闭'), findsNothing);
        final back = find.byTooltip('返回对话');
        expect(tester.getSize(back), const Size(44, 44));
        expect(tester.getTopLeft(back).dy, 58);
        final title = find.text('设置');
        expect(tester.widget<Text>(title).style!.fontSize, 32);
        expect(tester.widget<Text>(title).style!.fontWeight, FontWeight.w700);
        expect(tester.getTopLeft(title).dy, 112);
        expect(tester.getTopLeft(title).dx, 20);
        expect(tester.getRect(overview), Offset.zero & size);
        expect(
          find.byKey(const ValueKey('phone-preferences-top-fade')),
          findsOneWidget,
        );
        expect(
          find.ancestor(of: overview, matching: find.byType(SafeArea)),
          findsNothing,
        );
        expect(find.text('Sam'), findsOneWidget);
        expect(find.text('账号 ID 7'), findsOneWidget);
        expect(find.text('42'), findsOneWidget);
        expect(find.text('2 个可用'), findsOneWidget);
        final account = find.ancestor(
          of: find.text('Sam'),
          matching: find.byType(AideaCard),
        );
        expect(tester.getSize(account).height, 66);
        final model = find.widgetWithText(AideaButtonListItem, '模型与服务商');
        expect(tester.getSize(model).height, 52);
        await tester.tap(model);
        await tester.pumpAndSettle();
        expect(find.byTooltip('返回'), findsOneWidget);
        expect(find.byTooltip('返回对话'), findsNothing);
        await tester.tap(find.text('添加服务商'));
        await tester.pumpAndSettle();
        expect(find.text('添加服务商或模型'), findsOneWidget);
        expect(find.text('①  选择服务商'), findsNothing);
        expect(find.byKey(const ValueKey('editor-step-1')), findsOneWidget);
        final first = tester.getRect(
          find.byKey(const ValueKey('provider-choice-openai')),
        );
        final custom = tester.getRect(
          find.byKey(const ValueKey('provider-choice-custom')),
        );
        expect(first.width, closeTo((size.width - 32 - 16) / 3, .1));
        expect(custom.width, closeTo(first.width * 2 + 8, .1));
        final second = tester.getRect(
          find.byKey(const ValueKey('provider-choice-anthropic')),
        );
        expect(second.top, first.top);
        expect(second.left - first.right, closeTo(8, .1));
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('添加服务商'), findsOneWidget);
        await tester.tap(find.byTooltip('返回'));
        await tester.pumpAndSettle();
        expect(find.text('Sam'), findsOneWidget);
        for (final (label, title) in [
          ('对话与默认设置', '通用'),
          ('AIdea API Key', 'AIdea API Key'),
          ('系统与诊断', '系统与诊断'),
          ('关于 AIdea', '关于'),
        ]) {
          final row = find.widgetWithText(AideaButtonListItem, label);
          await tester.scrollUntilVisible(
            row,
            180,
            scrollable: find.descendant(
              of: overview,
              matching: find.byType(Scrollable),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(row);
          await tester.pumpAndSettle();
          expect(find.byTooltip('返回'), findsOneWidget);
          expect(overview, findsNothing);
          expect(
            find.byKey(const ValueKey('preference-detail')),
            findsOneWidget,
          );
          expect(find.text(title), findsOneWidget);
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(overview, findsOneWidget);
        }
        await tester.tap(find.byTooltip('返回对话'));
        await tester.pumpAndSettle();
        expect(overview, findsNothing);
        expect(find.text('打开设置'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }

  testWidgets(
    'phone inline preferences persist and guest subpages keep explanatory cards',
    (tester) async {
      final fixture = await openPreferences(
        tester,
        brightness: Brightness.light,
        signedIn: false,
        safeTop: 59,
      );
      final overview = find.byKey(const ValueKey('phone-preferences-overview'));
      final scrolling = find.descendant(
        of: overview,
        matching: find.byType(Scrollable),
      );
      expect(tester.getTopLeft(find.text('设置')).dy, 112);
      expect(tester.getTopLeft(find.byTooltip('返回对话')).dy, 58);
      await tester.scrollUntilVisible(
        find.text('外观'),
        160,
        scrollable: scrolling,
      );
      await tester.pumpAndSettle();
      final appearance = find.widgetWithText(AideaButtonListItem, '外观');
      final choice = find.descendant(
        of: appearance,
        matching: find.byType(AideaSegmentedControl<Appearance>),
      );
      expect(choice, findsOneWidget);
      // A present semantics label is not enough if a trailing control steals
      // all of its painted width (the original simulator regression).
      final paintedLabel = find.descendant(
        of: find.text('外观'),
        matching: find.byType(RichText),
      );
      final richText = tester.widget<RichText>(paintedLabel);
      final natural = TextPainter(
        text: richText.text,
        textDirection: richText.textDirection ?? TextDirection.ltr,
        textScaler: richText.textScaler,
      )..layout();
      expect(
        tester.getSize(paintedLabel).width,
        greaterThanOrEqualTo(natural.width - .1),
      );
      natural.dispose();
      expect(
        tester.getCenter(find.text('外观')).dy,
        closeTo(tester.getCenter(choice).dy, 2),
      );
      await tester.runAsync(
        () => tester.tap(
          find.descendant(of: appearance, matching: find.text('深色')),
        ),
      );
      await flush(
        tester,
        () => fixture.app.settings.appearance == Appearance.dark,
      );
      for (final (label, title) in [
        ('智慧果与邀请', '登录后查看智慧果'),
        ('AIdea API Key', '登录后管理 API Key'),
      ]) {
        final row = find.widgetWithText(AideaButtonListItem, label);
        await tester.scrollUntilVisible(
          row,
          label == '智慧果与邀请' ? -160 : 160,
          scrollable: scrolling,
        );
        await Scrollable.ensureVisible(tester.element(row), alignment: 0.5);
        await tester.pumpAndSettle();
        await tester.tap(row);
        await tester.pumpAndSettle();
        expect(find.text(title), findsOneWidget);
        expect(find.byType(AideaCard), findsOneWidget);
        expect(find.widgetWithText(AideaButton, '登录 AIdea'), findsOneWidget);
        expect(
          tester
              .getRect(find.byKey(const ValueKey('preference-detail')))
              .bottom,
          852,
        );
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }
      final mcp = find.widgetWithText(AideaButtonListItem, 'MCP 服务器');
      await tester.scrollUntilVisible(mcp, -160, scrollable: scrolling);
      await tester.tap(mcp);
      await tester.pumpAndSettle();
      expect(find.text('应用工作区'), findsNothing);
      expect(find.text('还没有 MCP 服务器'), findsOneWidget);
      await tester.tap(find.text('添加 MCP 服务器'));
      await tester.pumpAndSettle();
      expect(find.text('添加 MCP 服务器'), findsOneWidget);
      final github = tester.getRect(
        find.byKey(const ValueKey('service-choice-github')),
      );
      final custom = tester.getRect(
        find.byKey(const ValueKey('service-choice-custom')),
      );
      expect(github.width, closeTo((393 - 48) / 3, .1));
      expect(custom.width, closeTo(github.width * 2 + 8, .1));
      expect(find.text('文件系统'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets('phone root distinguishes guest and unavailable account data', (
    tester,
  ) async {
    final fixture = await openPreferences(
      tester,
      brightness: Brightness.light,
      signedIn: false,
    );
    expect(find.text('登录 AIdea'), findsOneWidget);
    expect(find.text('登录后查看'), findsOneWidget);
    expect(find.text('退出登录'), findsNothing);
    await tester.tap(find.text('登录 AIdea'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AideaButton, '登录 AIdea'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await fixture.memory.write('account.session', 'test-login-secret');
      await fixture.app.account.restore();
    });
    await tester.pumpAndSettle();
    expect(find.text('Sam'), findsOneWidget);
    fixture.app.account.user = null;
    fixture.app.account.quota = null;
    await tester.runAsync(
      () => fixture.app.settings.save(reducedTransparency: true),
    );
    await tester.pumpAndSettle();
    expect(find.text('账户信息未获取'), findsOneWidget);
    expect(find.text('未获取'), findsOneWidget);
    expect(find.text('0'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
