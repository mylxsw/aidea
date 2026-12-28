import 'package:aidea_design/aidea_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// An iPhone-like viewport with a status bar and a home indicator.
Widget phone(Widget child, {EdgeInsets padding = const EdgeInsets.only(top: 59, bottom: 34)}) => MaterialApp(
  theme: const AideaThemeData(density: AideaDensity.touch, reducedMotion: true).toMaterialTheme(),
  builder: (context, app) => MediaQuery(
    data: MediaQuery.of(context).copyWith(padding: padding, viewPadding: padding),
    child: app!,
  ),
  home: child,
);

void main() {
  const size = Size(402, 874);

  testWidgets('tapping outside closes the phone drawer', (tester) async {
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
          sidebar: const AideaSidebar(
            header: SizedBox(key: Key('header'), height: 44),
            footer: SizedBox(key: Key('footer'), height: 56),
            child: Text('侧栏'),
          ),
          child: const SizedBox.expand(),
        ),
      ),
    );
    expect(find.byTooltip('更多').hitTestable(), findsNothing);
    expect(find.byTooltip('任务'), findsNothing);
    shell.currentState!.showSidebar(true);
    await tester.pumpAndSettle();
    expect(shell.currentState!.sidebarOpen, isTrue);
    await tester.tapAt(const Offset(390, 300));
    await tester.pumpAndSettle();
    expect(shell.currentState!.sidebarOpen, isFalse);
  });

  for (final top in [0.0, 20.0, 47.0, 59.0, 71.0]) {
    testWidgets('phone toolbar creates a conversation and opens the drawer at inset $top', (tester) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      final shell = GlobalKey<AideaAppShellState>();
      var creates = 0;
      await tester.pumpWidget(
        phone(
          AideaAppShell(
            key: shell,
            sidebar: const AideaSidebar(child: Text('侧栏')),
            onNewConversation: () => creates++,
            toolbar: AideaButton('模型', onPressed: () {}),
            child: const SizedBox.expand(key: Key('body')),
          ),
          padding: EdgeInsets.only(top: top, bottom: 34),
        ),
      );
      await tester.pumpAndSettle();
      final toggle = find.byTooltip('打开侧栏');
      await tester.tap(find.byTooltip('新对话'));
      expect(creates, 1);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(shell.currentState!.sidebarOpen, isTrue);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('phone conversation actions stay reachable without a visible ellipsis', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    var selected = 0, menus = 0;
    await tester.pumpWidget(
      phone(
        Material(
          child: AideaConversationRow(
            '对话',
            status: AideaTaskStatus.waitingConfirm,
            onPressed: () => selected++,
            onMore: () => menus++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('更多').hitTestable(), findsNothing);
    await tester.longPress(find.text('对话'));
    expect(menus, 1);
    expect(selected, 0);
    final actions = find.byWidgetPredicate(
      (widget) => widget is Semantics && widget.properties.customSemanticsActions?.isNotEmpty == true,
    );
    final semantics = tester.widget<Semantics>(actions);
    semantics.properties.customSemanticsActions!.values.single();
    expect(menus, 2);
    await tester.tap(find.text('对话'));
    expect(selected, 1);
  });

  testWidgets('phone login explains automatic signup without other login methods', (tester) async {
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
    expect(find.text('未注册的账号验证后将自动注册'), findsOneWidget);
    expect(find.text('其它登录方式', findRichText: true), findsNothing);
  });
}
