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
    testWidgets('copy closes the selection toolbar in the $location', (
      t,
    ) async {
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
      for (final label in ['引用追问', '复制']) {
        expect(inside(find.text(label)), findsOneWidget);
      }
      await t.tap(inside(find.text('复制')));
      await t.pumpAndSettle();
      expect(bar, findsNothing);
      await t.pumpWidget(const SizedBox());
    });
  }
}
