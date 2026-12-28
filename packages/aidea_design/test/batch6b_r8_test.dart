import 'package:aidea_design/aidea_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final light in [true, false]) {
    testWidgets('Python write preview preserves collapsed and expanded source, light=$light', (t) async {
      const preview = "def parse(value: int):\n    print(value)\n    return 12\n# Preview";
      const source = "$preview\n# Full content\n";
      await t.pumpWidget(
        MaterialApp(
          theme: AideaThemeData(brightness: light ? Brightness.light : Brightness.dark).toMaterialTheme(),
          home: Scaffold(
            body: AideaConfirmCard(
              title: '写入 sample.py',
              details: const {},
              longContent: const {'内容': source},
              highlightPythonContent: true,
              onDecision: (_) {},
            ),
          ),
        ),
      );

      final collapsed = t.widget<Text>(
        find.byWidgetPredicate((w) => w is Text && w.textSpan?.toPlainText() == preview),
      );
      expect(collapsed.textSpan!.toPlainText(), preview);
      await t.tap(find.text('展开全部 6 行'));
      await t.pumpAndSettle();
      final expanded = t.widget<SelectableText>(
        find.byWidgetPredicate((w) => w is SelectableText && w.textSpan?.toPlainText() == source),
      );
      expect(expanded.textSpan!.toPlainText(), source);
    });
  }
}
