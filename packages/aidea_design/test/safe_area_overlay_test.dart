import 'package:aidea_design/aidea_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// An iPhone-like viewport with a status bar and a home indicator.
Widget phone(Widget child) => MaterialApp(
  theme: AideaThemeData(density: AideaDensity.touch, reducedMotion: true).toMaterialTheme(),
  builder: (context, app) => MediaQuery(
    data: MediaQuery.of(context).copyWith(padding: const EdgeInsets.only(top: 59, bottom: 34)),
    child: app!,
  ),
  home: child,
);

void main() {
  const size = Size(402, 874);

  testWidgets('drawer scrim covers the status bar and home indicator', (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(size);
    final shell = GlobalKey<AideaAppShellState>();
    await tester.pumpWidget(
      phone(
        AideaAppShell(
          key: shell,
          sidebar: const AideaSidebar(child: Text('侧栏')),
          child: const SizedBox.expand(),
        ),
      ),
    );
    shell.currentState!.showSidebar(true);
    await tester.pumpAndSettle();
    final barrier = tester.getRect(find.byType(ModalBarrier).last);
    expect(barrier.top, 0);
    expect(barrier.bottom, size.height);
    expect(barrier.left, 0);
    expect(barrier.right, size.width);
  });

  testWidgets('phone drawer fills the screen height and keeps content inside', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    final shell = GlobalKey<AideaAppShellState>();
    await tester.pumpWidget(
      phone(
        AideaAppShell(
          key: shell,
          onNewConversation: () {},
          onMore: () {},
          onTasks: () {},
          sidebar: const AideaSidebar(child: Text('侧栏')),
          child: const SizedBox.expand(),
        ),
      ),
    );
    // Conversation actions live in the toolbar; tasks are a sidebar destination.
    expect(find.byTooltip('更多').hitTestable(), findsOneWidget);
    expect(find.byTooltip('任务'), findsNothing);
    shell.currentState!.showSidebar(true);
    await tester.pumpAndSettle();
    final drawer = tester.getRect(find.byKey(const ValueKey('drawer')));
    expect(drawer.topLeft, Offset.zero);
    expect(drawer.bottom, size.height);
    expect(tester.getRect(find.text('侧栏')).top, greaterThanOrEqualTo(59));
  });

  testWidgets('consent row is centred under the login fields', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    await tester.pumpWidget(
      phone(
        Material(
          child: SingleChildScrollView(
            child: AideaAuthCard(onSubmit: (_) {}, onSendCode: (_, _) {}, onTerms: () {}, onPrivacy: () {}),
          ),
        ),
      ),
    );
    // The visible row, box to last link, is centred under the field.
    final box = find
        .descendant(of: find.byType(AideaCheckbox), matching: find.byType(AnimatedContainer))
        .last;
    final centre = (tester.getRect(box).left + tester.getRect(find.text('隐私政策')).right) / 2;
    expect(centre, closeTo(tester.getRect(find.byType(AideaTextField)).center.dx, 1));
    expect(find.textContaining('自动注册'), findsNothing);
    expect(find.text('其它登录方式', findRichText: true), findsNothing);
  });

  testWidgets('sidebar footer stays at the bottom and scrolls only when too short', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    final shell = GlobalKey<AideaAppShellState>();
    await tester.pumpWidget(
      phone(
        AideaAppShell(
          key: shell,
          onNewConversation: () {},
          sidebar: AideaSidebar(
            header: const Text('品牌'),
            footer: const SizedBox(key: Key('footer'), height: 56),
            child: Column(
              children: [for (var i = 0; i < 40; i++) SizedBox(height: 44, child: Text('对话 $i'))],
            ),
          ),
          child: const SizedBox.expand(),
        ),
      ),
    );
    shell.currentState!.showSidebar(true);
    await tester.pumpAndSettle();
    final footer = find.byKey(const Key('footer'));
    // Home indicator (34) plus the drawer's own padding (12).
    expect(tester.getRect(footer).bottom, closeTo(size.height - 34 - 12, 1));
    final before = tester.getRect(footer);
    await tester.drag(find.text('对话 3'), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(tester.getRect(footer), before);

    tester.view.physicalSize = const Size(402, 320);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(footer);
    await tester.pumpAndSettle();
    expect(tester.getRect(footer).bottom, lessThanOrEqualTo(320));
  });

  testWidgets('phone login sits on the page without a card', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    await tester.pumpWidget(
      phone(
        Material(
          child: SingleChildScrollView(
            child: AideaAuthCard(onSubmit: (_) {}, onSendCode: (_, _) {}),
          ),
        ),
      ),
    );
    expect(find.byType(AideaOverlaySurface), findsNothing);
    expect(tester.getRect(find.byType(AideaTextField)).width, greaterThan(360));
  });

  testWidgets('phone signup shows only the short password placeholder', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    await tester.pumpWidget(
      phone(
        Material(
          child: SingleChildScrollView(
            child: AideaAuthCard(initialMode: AideaAuthMode.signup, onSubmit: (_) {}, onSendCode: (_, _) {}),
          ),
        ),
      ),
    );
    expect(find.text('设置密码'), findsOneWidget);
    expect(find.textContaining('8–20 位'), findsNothing);
  });

  test('snack bars float on the card colour instead of the Material default', () {
    final theme = AideaThemeData(brightness: Brightness.dark);
    final bar = theme.toMaterialTheme().snackBarTheme;
    expect(bar.behavior, SnackBarBehavior.floating);
    expect(bar.backgroundColor, theme.colors.card);
  });

  testWidgets('a full-bleed dialog can opt out of the safe area', (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(size);
    for (final safe in [true, false]) {
      late BuildContext context;
      await tester.pumpWidget(
        phone(
          Builder(
            builder: (c) {
              context = c;
              return const SizedBox();
            },
          ),
        ),
      );
      showAideaGlassDialog<void>(
        context: context,
        useSafeArea: safe,
        builder: (_) => const SizedBox.expand(key: Key('panel')),
      );
      await tester.pumpAndSettle();
      final panel = tester.getRect(find.byKey(const Key('panel')));
      expect(panel.top, safe ? 59 : 0);
      expect(panel.bottom, safe ? size.height - 34 : size.height);
      Navigator.of(context, rootNavigator: true).pop();
      await tester.pumpAndSettle();
    }
  });
}
