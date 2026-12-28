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
  final restingBottom = tester.getRect(composer).bottom;
  await tester.tap(field);
  await tester.pumpAndSettle();
  expect(tester.testTextInput.isVisible, isTrue);
  addTearDown(tester.view.resetViewInsets);
  tester.view.viewInsets = FakeViewPadding(bottom: 300 * tester.view.devicePixelRatio);
  await tester.pumpAndSettle();
  expect(tester.getRect(composer).bottom, closeTo(restingBottom - 300, .001));
  expect(MediaQuery.viewInsetsOf(tester.element(field)).bottom, 0);
  expect(tester.getRect(field).bottom, lessThanOrEqualTo(restingBottom - 300));
  tester.testTextInput.enterText('Kyoto');
  await tester.pumpAndSettle();
  expect(tester.widget<TextField>(field).controller!.text, 'Kyoto');
  expect(tester.getRect(send).bottom, lessThanOrEqualTo(restingBottom - 300));
  expect(send.hitTestable(), findsOneWidget);
  await tester.tap(send);
  await tester.pumpAndSettle();
  expect(tester.widget<TextField>(field).controller!.text, isEmpty);
}

void main() {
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

  testWidgets('page content remains readable after the dock grows', (tester) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    Widget page(double height) => _host(
      AideaAppShell(
        toolbar: const Text('tools'),
        dock: SizedBox(key: const Key('dock'), height: height),
        child: AideaPageContainer(
          controller: scroll,
          child: const Column(children: [Text('first'), SizedBox(height: 1050), Text('last')]),
        ),
      ),
    );
    await tester.pumpWidget(page(50));
    await tester.pumpAndSettle();
    final toolbar = tester.getRect(find.byType(AideaFloatingToolbar));
    expect(tester.getRect(find.text('first')).top, greaterThanOrEqualTo(toolbar.bottom));
    final original = scroll.position.maxScrollExtent;
    await tester.pumpWidget(page(180));
    await tester.pumpAndSettle();
    expect(scroll.position.maxScrollExtent, greaterThan(original));
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pumpAndSettle();
    final last = tester.getRect(find.text('last'));
    expect(last.top, greaterThanOrEqualTo(toolbar.bottom));
    expect(last.bottom, lessThanOrEqualTo(tester.getRect(find.byKey(const Key('dock'))).top));
  });

  for (final (host, resize) in [('Material', null), ('resizing Scaffold', true), ('fixed Scaffold', false)]) {
    testWidgets('send and scroll to the final row with the keyboard open in $host', (tester) async {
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
      final composer = find.byType(AideaComposer);
      final restingBottom = tester.getRect(composer).bottom;
      await _sendWithKeyboard(tester);
      expect(sent, ['Kyoto']);
      await tester.drag(find.byType(ListView), const Offset(0, -1100));
      await tester.pumpAndSettle();
      expect(scroll.position.extentAfter, closeTo(0, .01));
      final last = tester.getRect(find.text('row 24'));
      expect(last.top, greaterThanOrEqualTo(tester.getRect(find.byType(ListView)).top));
      expect(last.bottom, lessThanOrEqualTo(tester.getRect(composer).top));
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(tester.getRect(composer).bottom, closeTo(restingBottom, .001));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('full-screen sandbox sends with the keyboard open', (tester) async {
    await _gallery(tester, 'AideaAppShell', 393);
    await tester.tap(find.byTooltip('全屏预览'));
    await tester.pumpAndSettle();
    await _sendWithKeyboard(tester);
    final sent = find.byWidgetPredicate((w) => w is AideaMessageBubble && w.user && w.text == 'Kyoto');
    expect(sent, findsOneWidget);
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
    await tester.tap(picker);
    await tester.pumpAndSettle();
    expect(find.text('低'), findsNothing);
    await tester.tap(find.text('GPT-5'));
    await tester.pumpAndSettle();
    expect(tester.widget<AideaModelPickerPill>(picker).thinking, isNull);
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
