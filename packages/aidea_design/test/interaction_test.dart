import 'package:aidea_design/aidea_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget host(Widget child) => MaterialApp(
  home: Scaffold(body: Center(child: child)),
);

void main() {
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
    await tester.dragFrom(handle, const Offset(0, 100));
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
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    await tester.pumpAndSettle();
    expect(message, '你好');
    await tester.tap(find.byIcon(Icons.stop_rounded));
    await tester.pumpAndSettle();
    expect(busy, isFalse);
  });
}
