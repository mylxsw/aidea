import 'package:aidea_design/aidea_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('search mark starts at a rounded edge for a line-initial match', (t) async {
    const title = '京都旧计划';
    await t.pumpWidget(
      MaterialApp(
        theme: const AideaThemeData().toMaterialTheme(),
        home: AideaSearchResult(title: title, icon: LucideIcons.search, onPressed: () {}, match: '京都'),
      ),
    );

    final label = find.text(title);
    final paragraph = t.renderObject<RenderParagraph>(label);
    final match = paragraph.getBoxesForSelection(const TextSelection(baseOffset: 0, extentOffset: 2)).single;
    final paintLayer = t.widget<CustomPaint>(
      find.ancestor(
        of: label,
        matching: find.byWidgetPredicate((w) => w is CustomPaint && w.painter != null && w.child is Text),
      ),
    );
    final expected = RRect.fromLTRBR(0, match.top, match.right + 1, match.bottom, const Radius.circular(3));
    expect(
      (Canvas canvas) => paintLayer.painter!.paint(canvas, paragraph.size),
      paints..rrect(rrect: expected, color: t.element(label).colors.accent.withValues(alpha: .22)),
    );
  });
}
