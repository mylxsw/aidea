// Place in test/v3/ and run flutter test --no-pub test/v3/gul895_r4_test.dart.
import 'package:aidea_design/aidea_design.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';

import 'artifact_review_test.dart' as review;
import 'gul895_r2_test.dart' show previewReply;

void main() {
  for (final preview in [false, true]) {
    final location = preview ? 'reply preview' : 'reply';
    testWidgets('selection icons in the $location match the design', (t) async {
      await review.setup(t, [], 'A');
      if (preview) await previewReply(t);
      final bodies = find.byType(AideaMarkdownBody);
      expect(bodies, findsNWidgets(preview ? 2 : 1));
      final body =
          preview && t.getCenter(bodies.last).dx > t.getCenter(bodies.first).dx
          ? bodies.last
          : bodies.first;
      final text = find
          .descendant(of: body, matching: find.byType(RichText))
          .first;
      final box = t
          .renderObject<RenderParagraph>(text)
          .getBoxesForSelection(
            const TextSelection(baseOffset: 0, extentOffset: 3),
          )
          .first
          .toRect()
          .shift(t.getTopLeft(text));
      final drag = await t.startGesture(
        box.centerLeft + const Offset(1, 0),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveTo(box.centerRight - const Offset(1, 0));
      await t.pump();
      await drag.up();
      await t.pumpAndSettle();

      // Scope to the floating toolbar. Both panes already have other copy buttons.
      final bar = find.byType(TextSelectionToolbar);
      expect(bar, findsOneWidget);
      Finder inside(Finder f) => find.descendant(of: bar, matching: f);
      final sizes = <String, List<Size>>{};
      for (final (label, glyph) in [
        ('引用追问', LucideIcons.quote),
        ('复制', LucideIcons.copy),
      ]) {
        final caption = inside(find.text(label));
        expect(caption, findsOneWidget);
        final icons = inside(find.byIcon(glyph));
        sizes[label] = [
          for (var i = 0; i < icons.evaluate().length; i++)
            t.getSize(icons.at(i)),
        ];
        if (sizes[label]!.length == 1) {
          expect(
            t.getTopLeft(caption).dx - t.getTopRight(icons).dx,
            closeTo(6, .01),
          );
          expect(t.getCenter(caption).dy, closeTo(t.getCenter(icons).dy, .01));
        }
      }
      await t.tap(inside(find.text('复制')));
      await t.pumpAndSettle();
      expect(bar, findsNothing);
      await t.pumpWidget(const SizedBox());
      // AIdea-V3-LiquidGlass.html lines 78, 190, 2671 (pointer mode).
      expect(sizes, {
        '引用追问': [const Size.square(15)],
        '复制': [const Size.square(15)],
      });
    });
  }
}
