import 'package:aidea_design/aidea_design.dart';
import 'package:aidea_design/gallery.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('preview, code, states for all categories at compact, medium and expanded widths', (
    tester,
  ) async {
    final ids = AideaDesignGallery.components;
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final width in [320.0, 390.0, 820.0, 1370.0]) {
      await tester.binding.setSurfaceSize(Size(width, 920));
      for (final id in ids) {
        await tester.pumpWidget(
          MaterialApp(
            key: UniqueKey(),
            home: AideaDesignGallery(
              initialComponent: id,
              initialTheme: AideaThemeData(
                reducedMotion: true,
                density: width < 1024 ? AideaDensity.touch : AideaDensity.pointer,
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text(id), findsOneWidget, reason: '$id at $width pt');
        expect(tester.takeException(), isNull, reason: '$id at $width pt');
        await tester.tap(find.text('用法与代码').first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        final sample = tester.widget<SelectableText>(find.byType(SelectableText).last).data!;
        expect(sample.trim(), isNotEmpty, reason: id);
        expect(find.text('参数 · API'), findsOneWidget);
        await tester.tap(find.text('状态').first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(tester.takeException(), isNull, reason: '$id at $width pt');
      }
    }
  });
}
