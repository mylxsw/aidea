import 'package:aidea_design/aidea_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// An iPhone-like viewport with a status bar and a home indicator.
Widget phone(
  Widget child, {
  EdgeInsets? viewInsets,
  EdgeInsets padding = const EdgeInsets.only(top: 59, bottom: 34),
}) => MaterialApp(
  theme: const AideaThemeData(density: AideaDensity.touch, reducedMotion: true).toMaterialTheme(),
  builder: (context, app) => MediaQuery(
    data: MediaQuery.of(context).copyWith(padding: padding, viewPadding: padding, viewInsets: viewInsets),
    child: app!,
  ),
  home: child,
);

Finder toolbarFor(String tooltip) =>
    find.ancestor(of: find.byTooltip(tooltip), matching: find.byType(AideaFloatingToolbar)).first;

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
      for (final action in ['打开侧栏', '新对话']) {
        expect(tester.getCenter(toolbarFor(action)).dy, greaterThan(top));
      }
      await tester.tap(find.byTooltip('新对话'));
      expect(creates, 1);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(shell.currentState!.sidebarOpen, isTrue);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('landscape phone protects horizontal insets without turning into tablet chrome', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    const landscape = Size(874, 402);
    tester.view.physicalSize = landscape;
    const safe = EdgeInsets.fromLTRB(59, 0, 59, 21);
    await tester.pumpWidget(
      phone(
        AideaAppShell(
          sidebar: const AideaSidebar(
            header: SizedBox(key: Key('header'), height: 44),
            child: Text('侧栏'),
          ),
          onNewConversation: () {},
          dock: const SizedBox(key: Key('dock'), height: 60, width: double.infinity),
          child: const SizedBox.expand(),
        ),
        padding: safe,
      ),
    );
    await tester.pumpAndSettle();
    final toggle = find.byTooltip('打开侧栏');
    for (final control in [toggle, find.byTooltip('新对话'), find.byKey(const Key('dock'))]) {
      final bounds = tester.getRect(control);
      expect(bounds.left, greaterThanOrEqualTo(safe.left));
      expect(bounds.right, lessThanOrEqualTo(landscape.width - safe.right));
    }
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byKey(const Key('header'))).left, greaterThanOrEqualTo(safe.left));
  });

  testWidgets('short phone viewport keeps the compact dock above the safe bottom', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(402, 320);
    const padding = EdgeInsets.only(top: 59, bottom: 34);
    var short = false;
    await tester.pumpWidget(
      phone(
        AideaAppShell(
          dock: Builder(
            builder: (context) {
              short = AideaAppShell.shortDockOf(context);
              return const SizedBox(key: Key('dock'), height: 60, width: double.infinity);
            },
          ),
          child: const SizedBox.expand(),
        ),
        padding: padding,
      ),
    );
    await tester.pumpAndSettle();
    expect(short, isTrue);
    final bottom = tester.getRect(find.byKey(const Key('dock'))).bottom;
    expect(bottom, lessThanOrEqualTo(tester.view.physicalSize.height - padding.bottom));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a tall dock keeps toolbar actions clear of the status bar while typing', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    const padding = EdgeInsets.only(top: 59);
    var creates = 0;
    double? normalTop;
    for (final height in [60.0, 420.0]) {
      await tester.pumpWidget(
        phone(
          Scaffold(
            body: AideaAppShell(
              onNewConversation: () => creates++,
              sidebar: const AideaSidebar(child: Text('侧栏')),
              dock: SizedBox(height: height, width: double.infinity),
              child: const SizedBox.expand(),
            ),
          ),
          padding: padding,
          viewInsets: const EdgeInsets.only(bottom: 336),
        ),
      );
      await tester.pumpAndSettle();
      final toolbar = tester.getRect(toolbarFor('打开侧栏'));
      normalTop ??= toolbar.top;
      expect(toolbar.top, greaterThanOrEqualTo(normalTop));
      for (final action in ['打开侧栏', '新对话']) {
        final button = find.byTooltip(action).hitTestable();
        expect(tester.getCenter(button).dy, greaterThan(padding.top));
      }
    }
    await tester.tap(find.byTooltip('新对话'));
    expect(creates, 1);
  });

  for (final resize in [null, true, false]) {
    testWidgets('phone dock follows the keyboard once with Scaffold resize $resize', (tester) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      double? restingBottom;
      for (final (inset, height) in [
        (0.0, 60.0),
        (300.0, 60.0),
        (300.0, 220.0),
        (0.0, 220.0),
        (300.0, 60.0),
      ]) {
        final shell = AideaAppShell(
          dock: SizedBox(key: const Key('dock'), height: height, width: double.infinity),
          child: const SizedBox.expand(key: Key('body')),
        );
        await tester.pumpWidget(
          phone(
            resize == null ? shell : Scaffold(resizeToAvoidBottomInset: resize, body: shell),
            padding: const EdgeInsets.only(top: 59),
            viewInsets: EdgeInsets.only(bottom: inset),
          ),
        );
        await tester.pumpAndSettle();
        final dock = tester.getRect(find.byKey(const Key('dock')));
        final body = tester.getRect(find.byKey(const Key('body')));
        restingBottom ??= dock.bottom;
        expect(dock.bottom, closeTo(restingBottom - inset, .001));
        expect(dock.bottom, lessThanOrEqualTo(size.height - inset));
        expect(body.height, greaterThan(0));
        expect(body.bottom, lessThanOrEqualTo(dock.top));
      }
    });
  }

  testWidgets('a full-bleed dialog can opt out of the safe area', (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(size);
    const insets = EdgeInsets.only(top: 59, bottom: 34);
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
          padding: insets,
        ),
      );
      showAideaGlassDialog<void>(
        context: context,
        useSafeArea: safe,
        builder: (_) => const SizedBox.expand(key: Key('panel')),
      );
      await tester.pumpAndSettle();
      final panel = tester.getRect(find.byKey(const Key('panel')));
      expect(panel.top, safe ? insets.top : 0);
      expect(panel.bottom, size.height - (safe ? insets.bottom : 0));
      Navigator.of(context, rootNavigator: true).pop();
      await tester.pumpAndSettle();
    }
  });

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
  testWidgets('sidebar actions remain reachable after scrolling and resizing', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    final shell = GlobalKey<AideaAppShellState>();
    var taps = 0;
    await tester.pumpWidget(
      phone(
        AideaAppShell(
          key: shell,
          onNewConversation: () {},
          sidebar: AideaSidebar(
            header: const Text('品牌'),
            footer: AideaButton('设置', onPressed: () => taps++),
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
    final footer = find.widgetWithText(AideaButton, '设置');
    await tester.drag(find.text('对话 3'), const Offset(0, -300));
    await tester.pumpAndSettle();
    await tester.tap(footer);
    expect(taps, 1);
    tester.view.physicalSize = const Size(402, 320);
    await tester.pumpAndSettle();
    await tester.ensureVisible(footer);
    await tester.pumpAndSettle();
    await tester.tap(footer);
    expect(taps, 2);
  });
}
