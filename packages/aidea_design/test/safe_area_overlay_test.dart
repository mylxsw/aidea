import 'package:aidea_design/aidea_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// An iPhone-like viewport with a status bar and a home indicator.
Widget phone(Widget child) => MaterialApp(
  theme: AideaThemeData(density: AideaDensity.touch, reducedMotion: true).toMaterialTheme(),
  builder: (context, app) => MediaQuery(
    data: MediaQuery.of(context).copyWith(padding: const EdgeInsets.only(top: 59, bottom: 34)),
    child: app!,
  ),
  home: child,
);

void main() {
  const size = Size(402, 874);

  testWidgets('drawer scrim covers the status bar and home indicator', (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(size);
    final shell = GlobalKey<AideaAppShellState>();
    await tester.pumpWidget(
      phone(
        AideaAppShell(
          key: shell,
          sidebar: const AideaSidebar(child: Text('侧栏')),
          child: const SizedBox.expand(),
        ),
      ),
    );
    shell.currentState!.showSidebar(true);
    await tester.pumpAndSettle();
    final barrier = tester.getRect(find.byType(ModalBarrier).last);
    expect(barrier.top, 0);
    expect(barrier.bottom, size.height);
    expect(barrier.left, 0);
    expect(barrier.right, size.width);
  });

  testWidgets('a full-bleed dialog can opt out of the safe area', (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(size);
    for (final safe in [true, false]) {
      late BuildContext context;
      await tester.pumpWidget(
        phone(
          Builder(
            builder: (c) {
              context = c;
              return const SizedBox();
            },
          ),
        ),
      );
      showAideaGlassDialog<void>(
        context: context,
        useSafeArea: safe,
        builder: (_) => const SizedBox.expand(key: Key('panel')),
      );
      await tester.pumpAndSettle();
      final panel = tester.getRect(find.byKey(const Key('panel')));
      expect(panel.top, safe ? 59 : 0);
      expect(panel.bottom, safe ? size.height - 34 : size.height);
      Navigator.of(context, rootNavigator: true).pop();
      await tester.pumpAndSettle();
    }
  });
}
