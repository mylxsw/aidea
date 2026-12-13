import 'package:aidea_design/gallery.dart';
import 'package:aidea_design/aidea_design.dart';
import 'package:aidea_design_example/main.dart' as example;
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('example opens the embedded design gallery', (tester) async {
    example.main();
    await tester.pumpAndSettle();
    expect(find.byType(AideaDesignGallery), findsOneWidget);
    expect(find.byType(AideaAppShell), findsOneWidget);
    expect(find.text('AideaGlassSurface'), findsOneWidget);
  });
}
