import 'package:aidea_design/aidea_design.dart';
import 'package:aidea_design/src/foundation/action.dart' show AideaAction;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Widget host(Widget child) => MaterialApp(
  home: Scaffold(body: Center(child: child)),
);

void main() {
  for (final width in [390.0, 820.0]) {
    testWidgets('$width pt touch sheet dismisses from title and handle, leaving header buttons independent', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 860);
      addTearDown(tester.view.reset);
      var saves = 0;
      await tester.pumpWidget(
        host(
          AideaTheme(
            data: const AideaThemeData(density: AideaDensity.touch),
            child: Builder(
              builder: (context) => AideaButton(
                '打开',
                onPressed: () => showAideaSheet<void>(
                  context,
                  title: '详情',
                  trailing: AideaButton('保存', onPressed: () => saves++),
                  builder: (_) => const Text('内容'),
                ),
              ),
            ),
          ),
        ),
      );
      for (final handle in [false, true]) {
        await tester.tap(find.text('打开'));
        await tester.pumpAndSettle();
        final sheet = tester.getRect(find.byType(AideaGlassSurface));
        if (width < 640) {
          expect(sheet.bottom, closeTo(852, 1));
        } else {
          expect(sheet.center.dy, closeTo(430, 1));
        }
        await tester.tap(find.text('保存'));
        await tester.pumpAndSettle();
        expect(saves, handle ? 2 : 1);
        await tester.drag(find.text('保存'), const Offset(0, 120));
        await tester.pumpAndSettle();
        expect(find.text('内容'), findsOneWidget);
        final origin = handle ? sheet.topCenter + const Offset(0, 10) : tester.getCenter(find.text('详情'));
        await tester.timedDragFrom(origin, const Offset(0, 150), const Duration(milliseconds: 500));
        await tester.pumpAndSettle();
        expect(find.text('内容'), findsNothing);
      }
    });
  }

  for (final handle in [false, true]) {
    testWidgets(
      'PointerCancel after an accepted sheet ${handle ? 'handle' : 'title'} drag restores position',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(820, 860));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          host(
            AideaTheme(
              data: const AideaThemeData(density: AideaDensity.touch),
              child: Builder(
                builder: (context) => AideaButton(
                  '打开',
                  onPressed: () =>
                      showAideaSheet<void>(context, title: '详情', builder: (_) => const Text('内容')),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('打开'));
        await tester.pumpAndSettle();
        final surface = find.byType(AideaGlassSurface);
        final original = tester.getRect(surface);
        final origin = handle ? original.topCenter + const Offset(0, 10) : tester.getCenter(find.text('详情'));
        final gesture = await tester.startGesture(origin);
        // Cross the drag slop first, then move past the dismissal threshold.
        await gesture.moveBy(const Offset(0, 25));
        await gesture.moveBy(const Offset(0, 80));
        await tester.pump();
        expect(tester.getRect(surface).top - original.top, greaterThan(60));

        await gesture.cancel();
        await tester.pumpAndSettle();
        expect(find.byType(AideaSheet), findsOneWidget);
        expect(tester.getRect(surface), original);

        await tester.timedDragFrom(origin, const Offset(0, 150), const Duration(milliseconds: 500));
        await tester.pumpAndSettle();
        expect(find.byType(AideaSheet), findsNothing);
      },
    );
  }

  testWidgets('narrow pointer sheet does not treat title motion as touch dismissal', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var closed = false;
    await tester.pumpWidget(
      host(
        AideaTheme(
          data: const AideaThemeData(density: AideaDensity.pointer),
          child: AideaSheet(title: '标题', onClose: () => closed = true, child: const Text('内容')),
        ),
      ),
    );
    await tester.drag(find.text('标题'), const Offset(0, 120));
    await tester.pumpAndSettle();
    expect(closed, isFalse);
    await tester.tap(find.byTooltip('关闭'));
    expect(closed, isTrue);
  });

  testWidgets('long model labels leave room for the arrow without repeating the thinking level', (
    tester,
  ) async {
    const model = '非常长的中文模型名称和厂商名称';
    const thinking = '使用最高级别深度思考并进行多轮推理和检查';
    for (final width in [280.0, 160.0]) {
      await tester.pumpWidget(
        host(
          SizedBox(
            width: width,
            child: AideaModelPickerPill(
              provider: AideaProvider.qwen,
              model: model,
              thinking: thinking,
              onPressed: () {},
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      final bounds = tester.getRect(find.byType(AideaModelPickerPill));
      final arrow = tester.getRect(find.byIcon(LucideIcons.chevronDown));
      expect(arrow.width, 14);
      expect(arrow.right, lessThan(bounds.right));
      final label = tester.widget<Text>(find.text(model));
      expect(label.maxLines, 1);
      expect(label.overflow, TextOverflow.ellipsis);
      expect(tester.getRect(find.text(model)).right, lessThan(arrow.left));
      expect(find.text(thinking), findsNothing);
    }
  });

  for (final mode in AideaSendMode.values) {
    testWidgets('composer $mode handles selection, line breaks, IME, shortcut and busy state', (
      tester,
    ) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      final sent = <String>[];
      Future<void> mount({bool busy = false}) async {
        await tester.pumpWidget(
          host(
            AideaComposer(
              controller: controller,
              sendMode: mode,
              onSend: sent.add,
              busy: busy,
              onStop: () {},
            ),
          ),
        );
        await tester.tap(find.byType(TextField));
        await tester.pump();
      }

      Future<void> enter([LogicalKeyboardKey? modifier]) async {
        if (modifier != null) await tester.sendKeyDownEvent(modifier);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        if (modifier != null) await tester.sendKeyUpEvent(modifier);
        await tester.pump();
      }

      await mount();
      final usesModifier = mode == AideaSendMode.modifierEnter;
      final sendKey = usesModifier ? LogicalKeyboardKey.controlLeft : null;
      const composing = TextEditingValue(
        text: 'jing',
        selection: TextSelection.collapsed(offset: 4),
        composing: TextRange(start: 0, end: 4),
      );
      tester.testTextInput.updateEditingValue(composing);
      await tester.pump();
      await enter(sendKey);
      await enter(LogicalKeyboardKey.shiftLeft);
      expect(controller.value, composing);
      expect(sent, isEmpty);
      controller.value = const TextEditingValue(
        text: '第一行替换第二行',
        selection: TextSelection(baseOffset: 3, extentOffset: 5),
      );
      await enter(LogicalKeyboardKey.shiftLeft);
      expect(controller.text, '第一行\n第二行');
      expect(controller.selection, const TextSelection.collapsed(offset: 4));
      await enter(usesModifier ? null : LogicalKeyboardKey.metaLeft);
      expect(sent, isEmpty);
      final expected = usesModifier ? '第一行\n\n第二行' : '第一行\n第二行';
      expect(controller.text, expected);
      await enter(sendKey);
      expect(sent, [expected]);
      expect(controller.text, isEmpty);
      await enter(sendKey);
      expect(sent, hasLength(1));
      if (usesModifier) {
        await tester.enterText(find.byType(TextField), '  macOS  ');
        await enter(LogicalKeyboardKey.metaLeft);
        expect(sent.last, 'macOS');
      }
      await mount(busy: true);
      await tester.enterText(find.byType(TextField), '草稿');
      await enter(sendKey);
      expect(controller.text, '草稿');
      expect(sent, hasLength(usesModifier ? 2 : 1));
    });
  }

  testWidgets('compact sheet grabber cancels short pulls and closes on a long pull', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      host(
        Builder(
          builder: (context) => AideaButton(
            '打开',
            onPressed: () => showAideaSheet<void>(context, title: '设置', builder: (_) => const Text('内容')),
          ),
        ),
      ),
    );
    Future<void> open() async {
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
    }

    await open();
    expect(tester.getCenter(find.byTooltip('关闭')).dx, lessThan(80));
    final handle = tester.getTopLeft(find.byType(AideaGlassSurface)) + const Offset(180, 10);
    await tester.timedDragFrom(handle, const Offset(0, 30), const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('内容'), findsOneWidget);
    await tester.dragFrom(handle, const Offset(0, 150));
    await tester.pumpAndSettle();
    expect(find.text('内容'), findsNothing);
    await open();
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(find.text('内容'), findsNothing);
  });
  testWidgets('anchored menu stays on screen, returns selection and dialog result', (tester) async {
    String? selected;
    bool? confirmed;
    await tester.pumpWidget(
      host(
        Align(
          alignment: Alignment.bottomRight,
          child: Builder(
            builder: (context) => AideaButton(
              '打开',
              onPressed: () async {
                selected = await showAideaMenu<String>(
                  context,
                  items: const [
                    AideaMenuEntry.header('操作'),
                    AideaMenuEntry('移除', value: 'remove', danger: true),
                  ],
                );
                if (context.mounted && selected != null) {
                  confirmed = await showAideaDialog(context, title: '继续？', message: '不会删除文件', confirm: '确定');
                }
              },
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byType(AideaMenu<String>)).right, lessThanOrEqualTo(790));
    await tester.tap(find.text('移除'));
    await tester.pumpAndSettle();
    expect(selected, 'remove');
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(confirmed, isTrue);
  });
  testWidgets('HUD replaces the previous timeout and dismisses', (tester) async {
    final controller = AideaHudController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(host(AideaHudOverlay(controller: controller, child: const SizedBox.expand())));
    controller.show('收到');
    await tester.pump(const Duration(seconds: 2));
    controller.show('已保存', warning: true);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('已保存'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(controller.value, isNull);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('已保存'), findsNothing);
  });
  testWidgets('agent disclosure, approval, sending and stop callbacks', (tester) async {
    var decision = AideaDecision.pending;
    var busy = false;
    String? message;
    await tester.pumpWidget(
      host(
        StatefulBuilder(
          builder: (context, update) => Column(
            children: [
              const AideaMessageBubble('回复', thinking: '正在核对'),
              const AideaTaskCard(
                title: '同步日历',
                status: AideaTaskStatus.done,
                progress: 1,
                steps: [AideaTaskStep('安排', AideaTaskStatus.done)],
              ),
              AideaConfirmCard(
                title: '允许写入？',
                details: const {'日历': '工作'},
                decision: decision,
                onDecision: (v) => update(() => decision = v),
              ),
              AideaComposer(
                busy: busy,
                onSend: (text) => update(() {
                  message = text;
                  busy = true;
                }),
                onStop: () => update(() => busy = false),
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.text('安排'), findsNothing);
    await tester.tap(find.text('思考过程'));
    await tester.tap(find.text('同步日历'));
    await tester.pumpAndSettle();
    expect(find.text('安排'), findsOneWidget);
    expect(find.text('正在核对'), findsOneWidget);
    await tester.tap(find.text('批准'));
    await tester.pumpAndSettle();
    expect(decision, AideaDecision.approved);
    expect(find.text('拒绝'), findsNothing);
    await tester.enterText(find.byType(TextField), '  你好  ');
    await tester.pump();
    await tester.tap(find.byIcon(LucideIcons.arrowUp));
    await tester.pumpAndSettle();
    expect(message, '你好');
    await tester.tap(find.byWidgetPredicate((w) => w is AideaAction && w.label == '停止'));
    await tester.pumpAndSettle();
    expect(busy, isFalse);
  });
}
