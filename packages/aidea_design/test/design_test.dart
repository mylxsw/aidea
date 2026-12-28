import 'package:aidea_design/aidea_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Widget host(Widget child, {AideaThemeData data = const AideaThemeData(density: AideaDensity.pointer)}) =>
    MaterialApp(
      theme: data.toMaterialTheme(),
      home: Scaffold(body: Center(child: child)),
    );
void main() {
  testWidgets('mouse, keyboard, disabled and loading buttons', (tester) async {
    var count = 0;
    await tester.pumpWidget(
      host(
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AideaButton('新建', onPressed: () => count++),
            AideaButton('禁用', disabled: true, onPressed: () => count++),
            AideaButton('加载', loading: true, onPressed: () => count++),
          ],
        ),
      ),
    );
    for (final label in ['新建', '禁用', '加载']) {
      await tester.tap(find.text(label), warnIfMissed: false);
      await tester.pump();
    }
    expect(count, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(count, 2);
  });
  testWidgets('segmented selection, grouped trailing switch and text input', (tester) async {
    int value = 0;
    bool active = false;
    String text = '';
    await tester.pumpWidget(
      host(
        StatefulBuilder(
          builder: (context, update) => Column(
            children: [
              AideaSegmentedControl<int>(
                items: const {0: '全部', 1: '完成'},
                value: value,
                onChanged: (v) => update(() => value = v),
              ),
              AideaButtonList(
                items: [
                  AideaButtonListItem(
                    '通知',
                    trailing: AideaSwitch(value: active, onChanged: (v) => update(() => active = v)),
                  ),
                  const AideaButtonListItem('模型', subtitle: 'Claude', chevron: true),
                ],
              ),
              AideaTextField(placeholder: '输入', onChanged: (v) => text = v),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.text('完成'));
    await tester.tap(find.byType(AideaSwitch));
    await tester.pumpAndSettle();
    expect(value, 1);
    expect(active, isTrue);
    await tester.enterText(find.byType(TextField), 'hello');
    expect(text, 'hello');
  });
  testWidgets('responsive shell keeps controls reachable and supports both split handles', (tester) async {
    final shell = GlobalKey<AideaAppShellState>();
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final width in [390.0, 800.0, 1280.0]) {
      await tester.binding.setSurfaceSize(Size(width, 760));
      await tester.pumpWidget(
        host(
          AideaResponsiveBuilder(
            builder: (context, view, density) {
              return AideaAppShell(
                key: shell,
                sidebar: const AideaSidebar(child: Text('导航')),
                inspector: const Text('检视'),
                inspectorVisible: true,
                toolbar: const Center(child: Text('标题')),
                child: const Text('主舞台'),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (width < 1024) {
        await tester.tap(find.byTooltip('打开侧栏'));
        await tester.pumpAndSettle();
        expect(find.text('导航').hitTestable(), findsOneWidget);
        await tester.tapAt(Offset(width - 16, 300));
        await tester.pumpAndSettle();
        expect(shell.currentState!.sidebarOpen, isFalse);
      } else {
        final before = tester.getRect(find.byType(AideaSidebar));
        await tester.dragFrom(before.centerRight + const Offset(5, 0), const Offset(50, 0));
        await tester.pumpAndSettle();
        expect(tester.getSize(find.byType(AideaSidebar)).width, greaterThan(before.width));
        final split = tester.getCenter(find.byType(VerticalDivider));
        await tester.dragFrom(split, const Offset(-60, 0));
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.byType(VerticalDivider)).dx, lessThan(split.dx));
        await tester.tap(find.byTooltip('收起侧栏'));
        await tester.pumpAndSettle();
        expect(find.byType(AideaSidebar), findsNothing);
      }
    }
  });
}
