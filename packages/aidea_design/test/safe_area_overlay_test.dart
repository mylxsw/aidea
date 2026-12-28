import 'dart:ui' as ui;

import 'package:aidea_design/aidea_design.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// An iPhone-like viewport with a status bar and a home indicator.
Widget phone(
  Widget child, {
  EdgeInsets padding = const EdgeInsets.only(top: 59, bottom: 34),
  AideaDensity density = AideaDensity.touch,
  TextScaler? textScaler,
  EdgeInsets? viewInsets,
}) => MaterialApp(
  theme: AideaThemeData(density: density, reducedMotion: true).toMaterialTheme(),
  builder: (context, app) => MediaQuery(
    data: MediaQuery.of(context)
        .copyWith(padding: padding, viewPadding: padding, textScaler: textScaler, viewInsets: viewInsets),
    child: app!,
  ),
  home: child,
);

Finder toolbarFor(String tooltip) =>
    find.ancestor(of: find.byTooltip(tooltip), matching: find.byType(AideaFloatingToolbar)).first;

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

  testWidgets('phone drawer floats at screen inset 8 and keeps content safe', (tester) async {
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
    // Phone chrome is two solo capsules. Conversation actions are available
    // on the drawer row via long press and accessibility custom actions.
    expect(find.byTooltip('更多').hitTestable(), findsNothing);
    expect(find.byTooltip('任务'), findsNothing);
    shell.currentState!.showSidebar(true);
    await tester.pumpAndSettle();
    final drawer = tester.getRect(find.byKey(const ValueKey('drawer')));
    expect(drawer, Rect.fromLTWH(8, 8, 326, size.height - 16));
    final surface = find.descendant(of: find.byType(AideaSidebar), matching: find.byType(AideaGlassSurface));
    final glass = tester.widget<AideaGlassSurface>(surface);
    expect(
      glass.radius,
      const BorderRadius.horizontal(left: Radius.circular(44), right: Radius.circular(28)),
    );
    expect(glass.padding, const EdgeInsets.fromLTRB(12, 51, 12, 26));
    expect(tester.getRect(find.byKey(const Key('header'))).top, 59);
    expect(tester.getRect(find.byKey(const Key('footer'))).bottom, size.height - 34);
    expect(MediaQuery.paddingOf(tester.element(find.text('侧栏'))), EdgeInsets.zero);
    expect(tester.getRect(find.byType(ModalBarrier).last), Offset.zero & size);
    await tester.tapAt(const Offset(390, 300));
    await tester.pumpAndSettle();
    expect(shell.currentState!.sidebarOpen, isFalse);
  });

  for (final top in [0.0, 20.0, 47.0, 59.0, 71.0]) {
    testWidgets('phone toolbar uses 48 pt capsules and adapts to top inset $top', (tester) async {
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
      final toolbarTop = top < 11 ? 8.0 : top - 3;
      expect(tester.getRect(toolbarFor('打开侧栏')), Rect.fromLTWH(14, toolbarTop, 48, 48));
      expect(tester.getRect(toolbarFor('新对话')), Rect.fromLTWH(size.width - 62, toolbarTop, 48, 48));
      final toggle = find.byTooltip('打开侧栏');
      expect(tester.getSize(toggle), const Size.square(44));
      expect(tester.getTopLeft(toggle), Offset(16, toolbarTop + 2));
      expect(tester.getSize(find.byTooltip('新对话')), const Size.square(44));
      expect(tester.getRect(find.byKey(const Key('body'))).top, toolbarTop + 48 + 6);
      await tester.tap(find.byTooltip('新对话'));
      expect(creates, 1);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(shell.currentState!.sidebarOpen, isTrue);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('phone paints chrome past the old safe edges and scrolls under fades', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    final boundary = GlobalKey();
    await tester.pumpWidget(
      phone(
        RepaintBoundary(
          key: boundary,
          child: AideaAppShell(
            wrapToolbar: false,
            toolbar: const ColoredBox(color: Color(0xFFFF0000), child: SizedBox(height: 48)),
            dock: const ColoredBox(
              color: Color(0xFF00FF00),
              child: SizedBox(height: 60, width: double.infinity),
            ),
            extendBody: true,
            child: ListView(children: const [SizedBox(height: 1600)]),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final chrome = tester.widget<Stack>(find.byKey(const ValueKey('shell-chrome')));
    expect(chrome.clipBehavior, Clip.none);
    expect(tester.getRect(find.byType(ListView)), Offset.zero & size);
    expect(
      MediaQuery.paddingOf(tester.element(find.byType(ListView))),
      const EdgeInsets.only(top: 112, bottom: 200),
    );
    expect(tester.getRect(find.byKey(const ValueKey('toolbar-fade'))), Rect.fromLTWH(0, 0, size.width, 126));
    expect(
      tester.getRect(find.byKey(const ValueKey('dock-fade'))),
      Rect.fromLTWH(0, size.height - 150, size.width, 150),
    );
    final raster = await tester.runAsync(() async {
      final image = await (boundary.currentContext!.findRenderObject() as RenderRepaintBoundary).toImage();
      try {
        return (bytes: (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!, width: image.width);
      } finally {
        image.dispose();
      }
    });
    List<int> pixel(int x, int y) => [
      for (var channel = 0; channel < 4; channel++)
        raster!.bytes.getUint8((y * raster.width + x) * 4 + channel),
    ];
    // These points had correct widget bounds but were clipped in the old
    // inner Stack: y=57 is above the 59-pt safe edge; y=849 below its bottom.
    expect(pixel(100, 57), [255, 0, 0, 255]);
    expect(pixel(100, 849), [0, 255, 0, 255]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone chrome does not depend on navigation slots being supplied', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    await tester.pumpWidget(
      phone(
        AideaAppShell(
          toolbar: AideaButton('模型', onPressed: () {}),
          onMore: () {},
          child: const SizedBox.expand(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.getRect(toolbarFor('更多')), Rect.fromLTWH(size.width - 62, 56, 48, 48));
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

  testWidgets('large text grows the phone toolbar and its logical content inset', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    for (final scale in [1.0, 3.0]) {
      await tester.pumpWidget(
        phone(
          AideaAppShell(
            sidebar: const AideaSidebar(child: Text('侧栏')),
            onNewConversation: () {},
            toolbar: AideaButton('模型', onPressed: () {}),
            child: const SizedBox.expand(key: Key('body')),
          ),
          textScaler: TextScaler.linear(scale),
        ),
      );
      await tester.pumpAndSettle();
      final model = tester.getRect(
        find.ancestor(of: find.text('模型'), matching: find.byType(AideaFloatingToolbar)),
      );
      expect(model.top, 56);
      expect(model.height, scale == 1 ? equals(48) : greaterThan(48));
      expect(tester.getRect(find.byKey(const Key('body'))).top, closeTo(model.bottom + 6, .01));
      expect(find.byTooltip('新对话').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  for (final bottom in [0.0, 21.0, 34.0, 48.0]) {
    testWidgets('phone dock is 10 pt from the sides and 24 pt from the screen at inset $bottom', (
      tester,
    ) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      await tester.pumpWidget(
        phone(
          const AideaAppShell(
            dock: SizedBox(key: Key('dock'), height: 60, width: double.infinity),
            child: SizedBox.expand(key: Key('body')),
          ),
          padding: EdgeInsets.only(top: 59, bottom: bottom),
        ),
      );
      await tester.pumpAndSettle();
      final dock = tester.getRect(find.byKey(const Key('dock')));
      expect(dock, Rect.fromLTWH(10, size.height - 24 - 60, size.width - 20, 60));
      expect(tester.getRect(find.byKey(const Key('body'))).bottom, dock.top - 8);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('phone dock remeasures when it grows and keeps its screen offset', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    for (final height in [60.0, 150.0]) {
      await tester.pumpWidget(
        phone(
          AideaAppShell(
            dock: SizedBox(key: const Key('dock'), height: height, width: double.infinity),
            child: const SizedBox.expand(key: Key('body')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final dock = tester.getRect(find.byKey(const Key('dock')));
      expect(dock.bottom, size.height - 24);
      expect(tester.getRect(find.byKey(const Key('body'))).bottom, dock.top - 8);
    }
  });

  testWidgets('landscape phone protects horizontal insets without turning into tablet chrome', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    const landscape = Size(874, 402);
    tester.view.physicalSize = landscape;
    final shell = GlobalKey<AideaAppShellState>();
    await tester.pumpWidget(
      phone(
        AideaAppShell(
          key: shell,
          sidebar: const AideaSidebar(
            header: SizedBox(key: Key('header'), height: 44),
            child: Text('侧栏'),
          ),
          onNewConversation: () {},
          dock: const SizedBox(key: Key('dock'), height: 60, width: double.infinity),
          child: const SizedBox.expand(),
        ),
        padding: const EdgeInsets.fromLTRB(59, 0, 59, 21),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.getRect(toolbarFor('打开侧栏')), const Rect.fromLTWH(73, 8, 48, 48));
    final dock = tester.getRect(find.byKey(const Key('dock')));
    // Preserve the shared 700-point maximum width in a wide phone viewport.
    expect(dock.width, 700);
    expect(dock.center.dx, landscape.width / 2);
    expect(dock.bottom, landscape.height - 24);
    shell.currentState!.showSidebar(true);
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byKey(const ValueKey('drawer'))), const Rect.fromLTWH(8, 8, 326, 386));
    expect(tester.getTopLeft(find.byKey(const Key('header'))), const Offset(59, 58));
    expect(tester.getRect(find.byType(ModalBarrier).last), Offset.zero & landscape);
    expect(tester.takeException(), isNull);
  });

  testWidgets('short phone viewport keeps the compact dock above the safe bottom', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(402, 320);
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
      ),
    );
    await tester.pumpAndSettle();
    expect(short, isTrue);
    expect(tester.getRect(find.byKey(const Key('dock'))).bottom, 320 - 34 - 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a tall phone dock never pushes the toolbar under the status bar', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    await tester.pumpWidget(
      phone(
        Scaffold(
          body: AideaAppShell(
            onNewConversation: () {},
            sidebar: const AideaSidebar(child: Text('侧栏')),
            dock: const SizedBox(height: 420, width: double.infinity),
            child: const SizedBox.expand(),
          ),
        ),
        padding: const EdgeInsets.only(top: 59),
        viewInsets: const EdgeInsets.only(bottom: 336),
      ),
    );
    await tester.pumpAndSettle();
    // Same position as when the dock is short: 3 pt into the 59 pt inset.
    expect(tester.getRect(toolbarFor('打开侧栏')).top, 56);
    expect(tester.takeException(), isNull);
  });

  for (final resize in [null, true, false]) {
    testWidgets('phone dock follows the keyboard once with Scaffold resize $resize', (tester) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      const shell = AideaAppShell(
        dock: SizedBox(key: Key('dock'), height: 60, width: double.infinity),
        child: SizedBox.expand(key: Key('body')),
      );
      await tester.pumpWidget(
        phone(
          resize == null ? shell : Scaffold(resizeToAvoidBottomInset: resize, body: shell),
          padding: const EdgeInsets.only(top: 59),
          viewInsets: const EdgeInsets.only(bottom: 300),
        ),
      );
      await tester.pumpAndSettle();
      final dock = tester.getRect(find.byKey(const Key('dock')));
      expect(dock.bottom, size.height - 300 - 24);
      expect(tester.getRect(find.byKey(const Key('body'))).bottom, dock.top - 8);
      expect(tester.takeException(), isNull);
    });
  }

  for (final (viewport, density) in [
    (const Size(820, 1180), AideaDensity.touch),
    (const Size(1280, 800), AideaDensity.pointer),
    (size, AideaDensity.pointer),
  ]) {
    testWidgets('nonphone $viewport $density retains toolbar, dock and sidebar geometry', (tester) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = viewport;
      final shell = GlobalKey<AideaAppShellState>();
      await tester.pumpWidget(
        phone(
          AideaAppShell(
            key: shell,
            sidebarVisible: false,
            sidebar: const AideaSidebar(child: Text('侧栏')),
            onNewConversation: () {},
            dock: const SizedBox(key: Key('dock'), height: 60, width: double.infinity),
            child: const SizedBox.expand(),
          ),
          padding: const EdgeInsets.only(top: 20, bottom: 12),
          density: density,
        ),
      );
      await tester.pumpAndSettle();
      final toolbar = tester.getRect(toolbarFor('打开侧栏'));
      expect(toolbar.topLeft, const Offset(12, 30));
      expect(toolbar.height, density == AideaDensity.touch ? 50 : 36);
      expect(
        tester.getRect(find.byKey(const Key('dock'))).bottom,
        viewport.height - 12 - (viewport.width < 640 ? 18 : 16),
      );
      if (viewport.width < 1024) {
        shell.currentState!.showSidebar(true);
        await tester.pumpAndSettle();
        final drawer = tester.getRect(find.byKey(const ValueKey('drawer')));
        expect(drawer.topLeft, const Offset(8, 28));
        expect(drawer.bottom, viewport.height - 12 - 8);
        final surface = find.descendant(
          of: find.byType(AideaSidebar),
          matching: find.byType(AideaGlassSurface),
        );
        expect(tester.widget<AideaGlassSurface>(surface).padding, const EdgeInsets.all(12));
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('phone artifact table fits every column inside its card', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(393, 852);
    final table = AideaTableData([
      ['日期', '订单', '收入'],
      ['2026-12-20', '1,284', '¥92,000'],
    ]);
    await tester.pumpWidget(
      phone(
        Material(
          child: Center(
            child: SizedBox(width: 325, child: AideaDataTable(data: table)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(Table)).width, 325);
    final bounds = tester.getRect(find.byType(Table));
    expect(bounds.contains(tester.getCenter(find.text('收入'))), isTrue);
    expect(bounds.contains(tester.getCenter(find.text('¥92,000'))), isTrue);
    final scroll = tester.state<ScrollableState>(find.byType(Scrollable));
    expect(scroll.position.maxScrollExtent, 0);
    expect(tester.takeException(), isNull);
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
    // The prototype explains automatic sign-up under the account field.
    expect(find.text('未注册的账号验证后将自动注册'), findsOneWidget);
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
    // The floating drawer grows its bottom padding only to clear the home indicator.
    expect(tester.getRect(footer).bottom, closeTo(size.height - 34, 1));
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

  testWidgets('phone login uses the shared thick glass form card', (tester) async {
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
    final card = find.byType(AideaGlassSurface);
    expect(card, findsOneWidget);
    expect(tester.widget<AideaGlassSurface>(card).tier, AideaGlassTier.thick);
    expect(tester.getRect(find.byType(AideaTextField)).width, inInclusiveRange(300, 360));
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
