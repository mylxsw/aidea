import 'package:aidea_design/aidea_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget host(Widget child, {Brightness brightness = Brightness.light}) => MaterialApp(
  theme: AideaThemeData(brightness: brightness, density: AideaDensity.pointer).toMaterialTheme(),
  home: Scaffold(
    body: Align(
      alignment: Alignment.topLeft,
      child: SizedBox(width: 290, child: SingleChildScrollView(child: child)),
    ),
  ),
);

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('chat table has bounded $brightness scrolling and numeric cells', (t) async {
      await t.pumpWidget(
        host(
          const AideaMarkdownBody('''
| 地点与接口 | 重量 | 价格 | 兼容的扩展与转接设备 |
| --- | --- | --- | --- |
| 便携款 | 1.24 kg | ¥8,000 | 外接显示器和两个雷电接口 |
| 经济款 | 1.32 kg | ¥7,100 | 高清多媒体接口 |
'''),
          brightness: brightness,
        ),
      );
      final table = t.widget<Table>(find.byType(Table));
      final theme = brightness == Brightness.dark;
      expect(
        (table.children.first.decoration! as BoxDecoration).color,
        Color(theme ? 0xFF343437 : 0xFFF3F1ED),
      );
      expect(
        (table.children.last.decoration! as BoxDecoration).color,
        Color(theme ? 0x08FFFFFF : 0x063C3228),
      );
      final number = t.widget<Text>(find.text('1.24 kg'));
      expect(number.textAlign, TextAlign.right);
      expect(number.style!.fontFeatures, AideaTypography.tabularFigures);
      final horizontal = find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.right,
      );
      expect(t.getSize(horizontal).width, 290);
      final scroll = t.state<ScrollableState>(horizontal);
      expect(scroll.position.maxScrollExtent, greaterThan(0));
      scroll.position.jumpTo(scroll.position.maxScrollExtent);
      await t.pump();
      expect(scroll.position.pixels, greaterThan(0));
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('approval folds exact content and an explicit checked grant', (t) async {
    final content = List.generate(8, (i) => 'line ${i + 1}').join('\n');
    final command = 'python3 tool.py ${List.filled(12, 'example argument').join(' ')}';
    final decisions = <String>[];
    Widget approval(String location) => host(
      AideaConfirmCard(
        title: '写入文件',
        details: {'位置': location, '大小': '48 字节'},
        longContent: {'内容': content},
        command: command,
        impact: '修改工作区内容',
        undo: '无自动撤销',
        onApproveSession: () => decisions.add('session'),
        onDecision: (value) => decisions.add(value.name),
      ),
    );
    await t.pumpWidget(approval('tool.py'));
    expect(find.text(content), findsNothing);
    expect(find.text(command), findsOneWidget);
    expect(t.widget<Text>(find.text(command)).overflow, TextOverflow.ellipsis);
    await t.tap(find.text('展开全部 8 行'));
    await t.pumpAndSettle();
    expect(
      t.widget<SelectableText>(find.byWidgetPredicate((w) => w is SelectableText && w.data == content)).data,
      content,
    );
    await t.tap(find.text('收起'));
    await t.pumpAndSettle();
    await t.tap(find.text('展开完整命令'));
    await t.pumpAndSettle();
    expect(
      t.widget<SelectableText>(find.byWidgetPredicate((w) => w is SelectableText && w.data == command)).data,
      command,
    );
    Future<void> tap(String label) async {
      final finder = find.text(label);
      await t.ensureVisible(finder);
      await t.pumpAndSettle();
      await t.tap(finder);
      await t.pumpAndSettle();
    }

    await tap('批准');
    await tap('这个对话里，同类操作不再询问');
    await tap('拒绝');
    await tap('批准');
    // Reusing the card for a different scope requires a fresh explicit grant.
    await t.pumpWidget(approval('another.py'));
    await tap('批准');
    expect(decisions, ['approved', 'rejected', 'session', 'approved']);
    expect(t.takeException(), isNull);
  });

  testWidgets('message menu extends left of its trigger', (t) async {
    String? selected;
    await t.pumpWidget(
      host(
        Padding(
          padding: const EdgeInsets.only(left: 224),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Builder(
              builder: (anchor) => AideaIconButton(
                LucideIcons.ellipsis,
                tooltip: '更多',
                onPressed: () async {
                  selected = await showAideaTrailingMenu(
                    anchor,
                    items: const [AideaMenuEntry('预览回复', value: 'preview')],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
    final trigger = find.byTooltip('更多');
    final triggerRight = t.getTopRight(trigger).dx;
    await t.tap(trigger);
    await t.pumpAndSettle();
    final menu = find.byType(AideaMenu<String>);
    expect(t.getTopRight(menu).dx, closeTo(triggerRight, .001));
    expect(t.getSize(menu).width, 220);
    expect(t.getTopLeft(menu).dy - t.getBottomLeft(trigger).dy, 8);
    await t.tap(find.text('预览回复'));
    await t.pumpAndSettle();
    expect(selected, 'preview');
  });

  testWidgets('model pill leaves the level in the composer', (t) async {
    await t.pumpWidget(
      host(
        AideaModelPickerPill(
          provider: AideaProvider.deepSeek,
          model: 'DeepSeek R1',
          thinking: '思考 中',
          onPressed: () {},
        ),
      ),
    );
    expect(find.text('DeepSeek R1'), findsOneWidget);
    expect(find.text('思考 中'), findsNothing);
  });
}
