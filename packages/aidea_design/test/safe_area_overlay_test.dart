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

  testWidgets('consent box lines up with the login fields', (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(size);
    await tester.pumpWidget(
      phone(
        Material(
          child: SingleChildScrollView(
            child: AideaAuthCard(onSubmit: (_) {}, onSendCode: (_, _) {}, onTerms: () {}, onPrivacy: () {}),
          ),
        ),
      ),
    );
    final box = find
        .descendant(of: find.byType(AideaCheckbox), matching: find.byType(AnimatedContainer))
        .last;
    expect(tester.getRect(box).left, closeTo(tester.getRect(find.byType(AideaTextField)).left, 1));
    expect(find.textContaining('自动注册'), findsNothing);
    expect(find.text('其它登录方式', findRichText: true), findsNothing);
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
