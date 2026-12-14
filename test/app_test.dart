import 'package:aidea_design/aidea_design.dart';
import 'package:aidea_design/gallery.dart';
import 'package:askaide/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('desktop entry mounts the gallery and opens a reply', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1240, 820));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const AideaApp());
    await tester.pumpAndSettle();
    expect(find.byType(AideaDesignGallery), findsOneWidget);
    expect(AideaDesignGallery.components.length, greaterThanOrEqualTo(49));
    await tester.tap(find.textContaining('已思考 8 秒').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('地理位置').first, findsOneWidget);
    expect(find.byType(AideaThinkingBlock), findsOneWidget);
  });
}
