import 'package:aidea_design/aidea_design.dart';
import 'package:aidea_design/gallery.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> gallery(WidgetTester tester, {double width = 1400, String page = 'AideaGlassSurface'}) async {
  await tester.binding.setSurfaceSize(Size(width, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      home: AideaDesignGallery(
        initialComponent: page,
        initialTheme: const AideaThemeData(density: AideaDensity.pointer),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shortcut, live filtering, parameter updates and generated Dart clipboard', (tester) async {
    await gallery(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus, isTrue);
    await tester.enterText(find.byType(TextField), 'AideaButton');
    await tester.pumpAndSettle();
    expect(find.text('任务卡片'), findsNothing);
    await tester.tap(find.text('按钮'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('danger'));
    await tester.pumpAndSettle();
    expect(find.text('删除对话'), findsOneWidget);
    await tester.tap(find.text('用法与代码'));
    await tester.pumpAndSettle();
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = call.arguments['text'] as String;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.tap(find.text('复制代码'));
    await tester.pump();
    expect(copied, contains('AideaButtonRole.danger'));
    expect(find.text('已复制代码'), findsOneWidget);
    await tester.tap(find.text('状态'));
    // The states tab contains a loading indicator that never settles.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('带图标'), findsWidgets);
    expect(find.text('参数 · API'), findsNothing);
    await tester.tap(find.text('预览'));
    await tester.pumpAndSettle();
    expect(find.text('带图标'), findsNothing);
    expect(find.text('删除对话'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
  });
  testWidgets('appearance, transparency, density, mobile simulation and drawer', (tester) async {
    await gallery(tester);
    await tester.tap(find.byTooltip('Dark'));
    await tester.pumpAndSettle();
    expect(tester.element(find.byType(AideaAppShell)).colors.isDark, isTrue);
    await tester.tap(find.byWidgetPredicate((w) => w is AideaSwitch && w.label == "降低透明度"));
    await tester.pumpAndSettle();
    expect(
      tester.widget<AideaTheme>(find.byType(AideaTheme)).data.reducedTransparency,
      isTrue,
      reason: "gallery",
    );
    expect(tester.element(find.byType(AideaAppShell)).aidea.reducedTransparency, isTrue, reason: "scope");
    await tester.tap(find.text('Pointer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Touch'));
    await tester.pumpAndSettle();
    expect(tester.element(find.byType(AideaAppShell)).aidea.touch, isTrue);
    await tester.tap(find.text('Full'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mobile'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('打开侧栏'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('按钮'));
    await tester.pumpAndSettle();
    expect(find.text('按钮').hitTestable(), findsOneWidget);
  });
  testWidgets('Cmd K reopens compact navigation after selection', (tester) async {
    await gallery(tester, width: 390);
    for (var i = 0; i < 2; i++) {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus, isTrue);
      await tester.enterText(find.byType(TextField), 'AideaButton');
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: find.byType(AideaSidebar), matching: find.text('按钮')));
      await tester.pumpAndSettle();
      expect(find.text('新建对话'), findsOneWidget);
    }
  });
  testWidgets('sandbox approval completes the task and final step', (tester) async {
    await gallery(tester, page: 'AideaAppShell');
    await tester.tap(find.text('批准'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: find.byType(AideaConfirmCard), matching: find.textContaining('已批准 ·')),
      findsOneWidget,
    );
    final task = tester.widget<AideaTaskCard>(find.byType(AideaTaskCard));
    expect(task.status, AideaTaskStatus.done);
    expect(task.progress, 1);
    expect(task.steps.last.status, AideaTaskStatus.done);
  });
  testWidgets('declined calendar access ends the task without reporting a write', (tester) async {
    await gallery(tester, page: 'AideaAppShell');
    await tester.tap(find.text('拒绝'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: find.byType(AideaConfirmCard), matching: find.textContaining('已拒绝 ·')),
      findsOneWidget,
    );
    expect(find.text('已拒绝 · 写入日历'), findsOneWidget);
    final task = tester.widget<AideaTaskCard>(find.byType(AideaTaskCard));
    expect(task.status, AideaTaskStatus.denied);
    expect(task.progress, 1);
    expect(task.steps.last.status, AideaTaskStatus.denied);
    await tester.tap(find.text('同步京都行程'));
    await tester.pumpAndSettle();
    expect(find.text('已跳过 · 你拒绝了这一步'), findsOneWidget);
    expect(find.text('确认结果'), findsNothing);
  });
  testWidgets('composer shortcut updates the playground, snippet and API', (tester) async {
    await gallery(tester, page: 'AideaComposer');
    final composer = find.byType(AideaComposer);
    expect(tester.widget<AideaComposer>(composer).sendMode, AideaSendMode.enter);
    await tester.tap(find.text('⌘/Ctrl+Enter'));
    await tester.pumpAndSettle();
    expect(tester.widget<AideaComposer>(composer).sendMode, AideaSendMode.modifierEnter);
    await tester.enterText(find.descendant(of: composer, matching: find.byType(TextField)), '京都');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(tester.widget<AideaComposer>(composer).busy, isFalse);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(tester.widget<AideaComposer>(composer).busy, isTrue);
    await tester.tap(find.text('用法与代码'));
    await tester.pumpAndSettle();
    expect(find.text('sendMode'), findsOneWidget);
    expect(
      tester.widget<SelectableText>(find.byType(SelectableText)).data,
      contains('sendMode: AideaSendMode.modifierEnter'),
    );
  });
}
