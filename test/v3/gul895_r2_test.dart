// Copy this file alongside test/v3/artifact_review_test.dart and run
// flutter test --no-pub test/v3/gul895_r2_test.dart
import 'package:aidea_design/aidea_design.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'artifact_review_test.dart' as review;

Future<void> previewReply(WidgetTester t) async {
  final more = find.descendant(
    of: find.byType(AideaMessageActions),
    matching: find.byTooltip('更多'),
  );
  await t.tap(more);
  await t.pumpAndSettle();
  await t.tap(find.text('预览回复'));
  await t.pumpAndSettle();
}

void main() {
  testWidgets(
    'return from a plain reply preview shows details and permits reopening',
    (t) async {
      await review.setup(t, [], 'A');
      expect(find.byTooltip('检视面板'), findsNothing);
      await previewReply(t);
      expect(find.byType(AideaArtifactHeader), findsOneWidget);
      await t.tap(find.byTooltip('返回任务详情'));
      await t.pumpAndSettle();
      final details = find.text('任务详情').evaluate().length;
      expect(find.byType(AideaArtifactHeader), findsNothing);
      if (details > 0) {
        await t.tap(find.byTooltip('关闭').last);
        await t.pumpAndSettle();
      }
      await previewReply(t);
      final reopened = find.byType(AideaArtifactHeader).evaluate().length;
      await t.pumpWidget(const SizedBox());
      expect(
        [details, reopened],
        [1, 1],
        reason: 'task details after back, preview after reopening',
      );
    },
  );

  Future<void> selectRange(WidgetTester t, bool preview) async {
    const source = 'first second third';
    await review.setup(t, preview ? [source] : [], source);
    if (preview) await review.openCard(t);
    t.widget<AideaComposer>(find.byType(AideaComposer)).controller!.text = '草稿';
    await t.pumpAndSettle();
    final body = find.byWidgetPredicate(
      (w) => w is AideaMarkdownBody && (!preview || w.source == source),
    );
    final text = find
        .descendant(of: body, matching: find.byType(RichText))
        .first;
    final n = preview ? 5 : 3;
    final p = t.renderObject<RenderParagraph>(text);
    final rect = p
        .getBoxesForSelection(TextSelection(baseOffset: 0, extentOffset: n))
        .first
        .toRect()
        .shift(t.getTopLeft(text));
    final drag = await t.startGesture(
      rect.centerLeft + const Offset(1, 0),
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveTo(rect.centerRight - const Offset(1, 0));
    await t.pump();
    await drag.up();
    await t.pumpAndSettle();
  }

  for (final preview in [false, true]) {
    final location = preview ? 'preview' : 'reply';
    testWidgets('copies only the highlighted text in the $location', (t) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      String? copied;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await selectRange(t, preview);
      await t.tap(
        find.descendant(
          of: find.byType(TextSelectionToolbar),
          matching: find.text('复制'),
        ),
      );
      await t.pumpAndSettle();
      expect(copied, preview ? 'first' : '第一句');
      final composer = t.widget<AideaComposer>(find.byType(AideaComposer));
      expect(composer.controller!.text, '草稿');
      expect(composer.quote, isNull);
      expect(find.byType(TextSelectionToolbar), findsNothing);
      await t.pumpWidget(const SizedBox());
    });
    testWidgets(
      'mouse selection in $location preserves draft and has undecorated actions',
      (t) async {
        await selectRange(t, preview);
        AideaComposer composer() =>
            t.widget<AideaComposer>(find.byType(AideaComposer));
        final styles = <TextStyle>[];
        for (final label in ['引用追问', '复制']) {
          final item = find.descendant(
            of: find.byType(TextSelectionToolbar),
            matching: find.text(label),
          );
          expect(item, findsOneWidget);
          styles.add(t.renderObject<RenderParagraph>(item).text.style!);
        }
        await t.tap(find.text('引用追问'));
        await t.pumpAndSettle();
        expect(composer().quote, preview ? 'first' : '第一句');
        expect(composer().controller!.text, '草稿');
        await t.tap(find.byTooltip('取消引用'));
        await t.pumpAndSettle();
        expect(composer().quote, isNull);
        expect(composer().controller!.text, '草稿');
        await t.pumpWidget(const SizedBox());
        final underlines = [
          for (final s in styles)
            if (s.decoration?.contains(TextDecoration.underline) ?? false)
              [s.decorationStyle, s.decorationColor],
        ];
        expect(
          underlines,
          isEmpty,
          reason: 'no text underlines in the design selection bar',
        );
      },
    );
  }
}
