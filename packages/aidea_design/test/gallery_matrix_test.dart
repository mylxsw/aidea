import 'package:aidea_design/aidea_design.dart';
import 'package:aidea_design/gallery.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('every gallery component provides sample code and API information', (tester) async {
    final ids = AideaDesignGallery.components;
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(1370, 920));
    for (final id in ids) {
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: AideaDesignGallery(
            initialComponent: id,
            initialTheme: AideaThemeData(reducedMotion: true, density: AideaDensity.pointer),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('用法与代码').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      final sample = tester.widget<SelectableText>(find.byType(SelectableText).last).data!;
      expect(sample.trim(), isNotEmpty, reason: id);
      expect(find.text('参数 · API'), findsOneWidget);
    }
  });
}
