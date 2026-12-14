import 'package:aidea_design/aidea_design.dart';
import 'package:aidea_design/gallery.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host(Widget child, {AideaThemeData theme = const AideaThemeData(density: AideaDensity.pointer)}) =>
    MaterialApp(
      home: Scaffold(
        body: AideaTheme(
          data: theme,
          child: Center(child: child),
        ),
      ),
    );

Future<void> _gallery(WidgetTester tester, String page, double width) async {
  await tester.binding.setSurfaceSize(Size(width, 852));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      home: AideaDesignGallery(
        initialComponent: page,
        initialTheme: AideaThemeData(density: width < 640 ? AideaDensity.touch : AideaDensity.pointer),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _sendWithKeyboard(WidgetTester tester) async {
  final composer = find.byType(AideaComposer);
  final field = find.descendant(of: composer, matching: find.byType(TextField));
  final send = find.descendant(of: composer, matching: find.byIcon(LucideIcons.arrowUp));
  final initial = tester.getRect(composer);
  await tester.tap(field);
  await tester.pumpAndSettle();
  expect(tester.testTextInput.isVisible, isTrue);
  addTearDown(tester.view.resetViewInsets);
  tester.view.viewInsets = FakeViewPadding(bottom: 300 * tester.view.devicePixelRatio);
  await tester.pumpAndSettle();
  expect(tester.getRect(composer).bottom, closeTo(initial.bottom - 300, .01));
  expect(tester.getRect(composer).bottom, lessThanOrEqualTo(552));
  expect(MediaQuery.viewInsetsOf(tester.element(field)).bottom, 0);
  tester.testTextInput.enterText('Kyoto');
  await tester.pumpAndSettle();
  expect(tester.widget<TextField>(field).controller!.text, 'Kyoto');
  expect(tester.getRect(send).bottom, lessThan(552));
  expect(send.hitTestable(), findsOneWidget);
  await tester.tap(send);
  await tester.pumpAndSettle();
  expect(tester.widget<TextField>(field).controller!.text, isEmpty);
}

void main() {
  for (final density in [AideaDensity.pointer, AideaDensity.touch]) {
    testWidgets('all button roles share a height and a single toolbar filter in $density', (tester) async {
      for (final brightness in Brightness.values) {
        final theme = AideaThemeData(density: density, brightness: brightness);
        await tester.pumpWidget(
          _host(
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final role in AideaButtonRole.values) AideaButton('确定', role: role, onPressed: () {}),
                AideaButtonGroup(
                  style: AideaButtonGroupStyle.glassToolbar,
                  children: [
                    AideaButton('编辑', role: AideaButtonRole.glass, onPressed: () {}),
                    AideaIconButton(
                      LucideIcons.share,
                      style: AideaIconButtonStyle.glass,
                      tooltip: '分享',
                      onPressed: () {},
                    ),
                  ],
                ),
              ],
            ),
            theme: theme,
          ),
        );
        await tester.pumpAndSettle();
        for (final el in find.byType(AideaButton).evaluate()) {
          expect(el.size!.height, theme.metrics.control);
        }
        expect(find.byType(AideaGlassSurface), findsNWidgets(2));
        expect(find.byType(BackdropFilter), findsNWidgets(2));
      }
    });

    testWidgets('a short value leaves the title room and separators align in $density', (tester) async {
      const title = 'abcdefghijklmnop';
      const long = 'abcdefghijklmnopqrstuvwxyz';
      await tester.pumpWidget(
        _host(
          const SizedBox(
            width: 360,
            child: AideaButtonList(
              items: [
                AideaButtonListItem('one'),
                AideaButtonListItem(title, leading: Icon(LucideIcons.user), value: '9'),
                AideaButtonListItem('two', value: long),
              ],
            ),
          ),
          theme: AideaThemeData(density: density),
        ),
      );
      final left = tester.getTopLeft(find.byType(AideaButtonList)).dx;
      final dividers = tester.widgetList<Divider>(find.byType(Divider)).toList();
      for (final (i, name) in [title, 'two'].indexed) {
        expect(dividers[i].indent, tester.getTopLeft(find.text(name)).dx - left);
        expect(dividers[i].thickness, .5);
      }
      expect(tester.getSize(find.text(title)).width, greaterThan(180));
      expect(tester.getSize(find.text(long)).width, lessThan(360 * .42));
      expect(tester.getTopRight(find.text('9')).dx, tester.getTopRight(find.text(long)).dx);
    });
  }

  testWidgets('nested and solid surfaces retain their rims without redundant filtering', (tester) async {
    for (final opaque in [false, true]) {
      await tester.pumpWidget(
        _host(
          const AideaGlassSurface(
            padding: EdgeInsets.all(10),
            child: AideaGlassSurface(child: Text('nested')),
          ),
          theme: AideaThemeData(reducedTransparency: opaque),
        ),
      );
      expect(find.byType(BackdropFilter), findsNWidgets(opaque ? 0 : 1));
      final rims = find.descendant(
        of: find.byType(AideaGlassSurface).first,
        matching: find.byWidgetPredicate((w) => w is CustomPaint && w.foregroundPainter != null),
      );
      expect(rims, findsNWidgets(2));
    }
  });

  testWidgets('search clears once, disabling the password hides it and blocks the suffix', (tester) async {
    final events = <String>[];
    final text = TextEditingController();
    addTearDown(text.dispose);
    await tester.pumpWidget(
      _host(
        AideaTextField(
          controller: text,
          clearable: true,
          onChanged: events.add,
          trailing: const AideaKeycap('K'),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'Kyoto');
    await tester.pump();
    await tester.tap(find.byTooltip('清除'));
    await tester.pump();
    expect(text.text, isEmpty);
    expect(events, ['Kyoto', '']);
    expect(find.byType(AideaKeycap), findsOneWidget);
    Widget password(bool enabled) =>
        _host(AideaTextField(controller: text, obscureText: true, revealable: true, enabled: enabled));
    await tester.pumpWidget(password(true));
    await tester.tap(find.byTooltip('显示密码'));
    await tester.pump();
    expect(tester.widget<TextField>(find.byType(TextField)).obscureText, isFalse);
    await tester.pumpWidget(password(false));
    await tester.tapAt(tester.getCenter(find.byTooltip('显示密码')));
    await tester.pumpWidget(password(true));
    expect(tester.widget<TextField>(find.byType(TextField)).obscureText, isTrue);
  });

  testWidgets('noninteractive and outgoing HUDs let taps through, actions remain usable', (tester) async {
    final controller = AideaHudController();
    addTearDown(controller.dispose);
    int taps = 0, undo = 0;
    await tester.pumpWidget(
      _host(
        AideaHudOverlay(
          controller: controller,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => taps++,
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );
    controller.show('saved');
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getCenter(find.text('saved')));
    controller.show('removed', action: AideaButton('undo', onPressed: () => undo++));
    await tester.pumpAndSettle();
    final target = tester.getCenter(find.text('undo'));
    await tester.tapAt(target);
    controller.dismiss();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('undo'), findsOneWidget);
    await tester.tapAt(target);
    await tester.pumpAndSettle();
    expect(find.byType(AideaHud), findsNothing);
    expect(undo, 1);
    expect(taps, 2);
  });

  testWidgets('the viewport extends beneath both bars and updates its scroll range when the dock grows', (
    tester,
  ) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    Widget page(double height) => _host(
      AideaAppShell(
        toolbar: const SizedBox(height: 32, child: Text('tools')),
        dock: AideaGlassSurface(
          child: SizedBox(height: height, child: const Text('dock')),
        ),
        child: AideaPageContainer(
          controller: scroll,
          child: const Column(children: [Text('first'), SizedBox(height: 1050), Text('last')]),
        ),
      ),
    );
    await tester.pumpWidget(page(50));
    await tester.pumpAndSettle();
    final viewport = tester.getRect(find.byType(SingleChildScrollView));
    final tools = tester.getRect(find.byType(AideaFloatingToolbar));
    final start = tester.getRect(find.text('first'));
    expect(viewport.top, lessThan(tools.top));
    expect(start.top, greaterThan(tools.bottom));
    scroll.jumpTo(start.center.dy - tools.center.dy);
    await tester.pumpAndSettle();
    expect(tools.contains(tester.getCenter(find.text('first'))), isTrue);
    final original = scroll.position.maxScrollExtent;
    await tester.pumpWidget(page(124));
    await tester.pumpAndSettle();
    expect(scroll.position.maxScrollExtent, closeTo(original + 74, .01));
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pumpAndSettle();
    final dock = tester.getRect(find.byType(AideaGlassSurface).first);
    expect(tester.getBottomLeft(find.text('last')).dy, lessThan(dock.top));
    expect(viewport.bottom, greaterThan(dock.bottom));
  });

  for (final (host, resize) in [('Material', null), ('resizing Scaffold', true), ('fixed Scaffold', false)]) {
    testWidgets('keyboard lifts the list and composer once with $host', (tester) async {
      await tester.binding.setSurfaceSize(const Size(393, 852));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      final sent = <String>[];
      final shell = AideaAppShell(
        dock: AideaComposer(onSend: sent.add),
        child: ListView(
          controller: scroll,
          itemExtent: 48,
          children: [for (var i = 0; i < 25; i++) Text('row $i')],
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: const AideaThemeData(density: AideaDensity.touch).toMaterialTheme(),
          home: resize == null
              ? Material(child: shell)
              : Scaffold(resizeToAvoidBottomInset: resize, body: shell),
        ),
      );
      await tester.pumpAndSettle();
      final bottom = tester.getBottomLeft(find.byType(AideaComposer)).dy;
      final originalExtent = scroll.position.maxScrollExtent;
      await _sendWithKeyboard(tester);
      expect(sent, ['Kyoto']);
      expect(tester.getRect(find.byType(ListView)).bottom, 552);
      expect(scroll.position.maxScrollExtent, closeTo(originalExtent + 300, .01));
      await tester.drag(find.byType(ListView), const Offset(0, -1100));
      await tester.pumpAndSettle();
      expect(scroll.position.extentAfter, closeTo(0, .01));
      final gap =
          tester.getTopLeft(find.byType(AideaComposer)).dy - tester.getBottomLeft(find.text('row 24')).dy;
      expect(gap, inInclusiveRange(0, 20));
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(tester.getBottomLeft(find.byType(AideaComposer)).dy, bottom);
      expect(scroll.position.maxScrollExtent, originalExtent);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('full-screen sandbox sends and reveals a message above the keyboard', (tester) async {
    await _gallery(tester, 'AideaAppShell', 393);
    await tester.tap(find.byTooltip('全屏预览'));
    await tester.pumpAndSettle();
    expect(Scaffold.of(tester.element(find.byType(AideaComposer))).widget.resizeToAvoidBottomInset, isTrue);
    await _sendWithKeyboard(tester);
    final sent = find.byWidgetPredicate((w) => w is AideaMessageBubble && w.user && w.text == 'Kyoto');
    expect(sent, findsOneWidget);
    expect(tester.getRect(sent).top, greaterThan(0));
    expect(tester.getRect(sent).bottom, lessThanOrEqualTo(tester.getRect(find.byType(AideaComposer)).top));
    expect(tester.takeException(), isNull);
  });

  testWidgets('weekly artifact tracks the compact inspector overlay', (tester) async {
    await _gallery(tester, 'AideaAppShell', 393);
    await tester.tap(find.byTooltip('全屏预览'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('打开侧栏'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('本周工作周报'));
    await tester.pumpAndSettle();
    final card = find.byType(AideaArtifactCard);
    expect(tester.widget<AideaArtifactCard>(card).selected, isFalse);
    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(find.text('本周结果'), findsOneWidget);
    expect(tester.widget<AideaArtifactCard>(card).selected, isTrue);
    await tester.tap(find.byTooltip('关闭').hitTestable().first);
    await tester.pumpAndSettle();
    expect(tester.widget<AideaArtifactCard>(card).selected, isFalse);
  });

  testWidgets('touch sandbox opens a searchable model sheet and applies the selection', (tester) async {
    await _gallery(tester, 'AideaAppShell', 320);
    await tester.tap(find.byTooltip('全屏预览'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(AideaModelPickerPill));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(of: find.byType(AideaSheet), matching: find.byType(TextField)),
      'deep',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('DeepSeek V3.2'));
    await tester.pumpAndSettle();
    expect(find.byType(AideaSheet), findsNothing);
    expect(
      tester.widget<AideaModelPickerPill>(find.byType(AideaModelPickerPill)).provider,
      AideaProvider.deepSeek,
    );
  });

  testWidgets('desktop sandbox switches between real conversation and artifact panes', (tester) async {
    await _gallery(tester, 'AideaAppShell', 1400);
    await tester.tap(find.byTooltip('全屏预览'));
    await tester.pumpAndSettle();
    final picker = find.byType(AideaModelPickerPill);
    final trigger = tester.getRect(picker);
    await tester.tap(picker);
    await tester.pumpAndSettle();
    final popover = tester.getRect(find.byType(AideaPopover));
    expect(popover.top, greaterThan(trigger.bottom));
    expect(popover.height, lessThanOrEqualTo(500));
    await tester.tap(find.text('低'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('GPT-5'));
    await tester.pumpAndSettle();
    expect(tester.widget<AideaModelPickerPill>(picker).thinking, '思考 低');
    final draft = find.descendant(of: find.byType(AideaComposer), matching: find.byType(TextField));
    await tester.enterText(draft, 'draft');
    for (final visible in [false, true]) {
      await tester.tap(find.byTooltip('检视面板'));
      await tester.pumpAndSettle();
      expect(find.byType(AideaSplitPane), visible ? findsOneWidget : findsNothing);
      expect(tester.widget<TextField>(draft).controller!.text, 'draft');
      expect(tester.widget<AideaArtifactCard>(find.byType(AideaArtifactCard)).selected, visible);
    }
    await tester.tap(find.text('任务'));
    await tester.pumpAndSettle();
    expect(tester.widget<AideaComposer>(find.byType(AideaComposer)).busy, isTrue);
    expect(find.text('更新行程单'), findsOneWidget);
    await tester.tap(find.text('暂停'));
    await tester.pumpAndSettle();
    expect(tester.widget<AideaComposer>(find.byType(AideaComposer)).busy, isFalse);
    await tester.tap(find.text('继续'));
    await tester.pumpAndSettle();
    expect(tester.widget<AideaComposer>(find.byType(AideaComposer)).busy, isTrue);
    await tester.tap(find.text('本周工作周报'));
    await tester.pumpAndSettle();
    expect(find.text('本周结果'), findsOneWidget);
    expect(find.byType(AideaConfirmCard), findsNothing);
    final weekly = find.byType(AideaArtifactCard);
    expect(tester.widget<AideaArtifactCard>(weekly).selected, isTrue);
    await tester.tap(weekly);
    await tester.pumpAndSettle();
    expect(find.text('本周结果'), findsNothing);
    expect(tester.widget<AideaArtifactCard>(weekly).selected, isFalse);
    await tester.tap(find.byTooltip('检视面板'));
    await tester.pumpAndSettle();
    expect(find.text('本周结果'), findsOneWidget);
    expect(tester.widget<AideaArtifactCard>(weekly).selected, isTrue);
    await tester.tap(find.text('京都五日行程'));
    await tester.pumpAndSettle();
    expect(find.byType(AideaConfirmCard), findsOneWidget);
    await tester.tap(find.byTooltip('退出全屏'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('全屏预览'), findsOneWidget);
  });

  testWidgets('verification example counts down then allows another request', (tester) async {
    await _gallery(tester, 'AideaTextField', 1400);
    await tester.tap(find.byWidgetPredicate((w) => w is AideaSwitch && w.label == '验证码'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('获取验证码'));
    await tester.pump();
    expect(find.text('60s'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('59s'), findsOneWidget);
    await tester.pump(const Duration(seconds: 59));
    expect(find.text('获取验证码'), findsOneWidget);
  });
}
