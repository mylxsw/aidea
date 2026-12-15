import 'package:aidea_design/aidea_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('collapsed controls clear the native buttons and only toolbar gaps start a drag', (
    tester,
  ) async {
    final calls = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: const AideaThemeData().toMaterialTheme().copyWith(platform: TargetPlatform.macOS),
        home: AideaAppShell(
          sidebarHasToggle: true,
          sidebarVisible: false,
          sidebar: const AideaSidebar(child: SizedBox()),
          wrapToolbar: false,
          toolbar: Row(
            children: [
              AideaModelPickerPill(
                provider: AideaProvider.custom,
                model: 'Model',
                onPressed: () => calls.add('model'),
              ),
              AideaWorkspacePill('Work', tooltip: '/Work', onPressed: () => calls.add('folder')),
            ],
          ),
          onWindowDrag: (point) {
            expect(point, const Offset(600, 28));
            calls.add('drag');
          },
          onTasks: () => calls.add('tasks'),
          child: const SizedBox(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byType(AideaFloatingToolbar).first).dx, 100);
    await tester.tap(find.byType(AideaModelPickerPill));
    await tester.tap(find.byType(AideaWorkspacePill));
    await tester.tap(find.byTooltip('任务'));
    await tester.tapAt(const Offset(600, 28));
    await tester.tapAt(const Offset(600, 200));
    expect(calls, ['model', 'folder', 'tasks', 'drag']);
  });

  testWidgets('macOS samples the backdrop outside the fading foreground on entry and exit', (tester) async {
    final hud = AideaHudController();
    addTearDown(hud.dispose);
    final anchor = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        theme: const AideaThemeData().toMaterialTheme().copyWith(platform: TargetPlatform.macOS),
        home: AideaHudOverlay(
          controller: hud,
          child: Center(child: SizedBox.square(key: anchor, dimension: 30)),
        ),
      ),
    );
    final context = anchor.currentContext!;
    const content = Text('preview');

    void checkFrame() {
      final filter = find.byType(BackdropFilter);
      expect(filter, findsOneWidget);
      expect(find.ancestor(of: filter, matching: find.byType(FadeTransition)), findsNothing);
      final fades = find.ancestor(of: find.text('preview'), matching: find.byType(FadeTransition));
      expect(tester.widget<FadeTransition>(fades).opacity.value, inExclusiveRange(0, 1));
      expect(tester.getSize(filter), tester.getSize(find.byType(AideaGlassSurface)));
    }

    for (final open in <VoidCallback>[
      () => showAideaPopover<void>(context, builder: (_) => content),
      () => showAideaMenu<int>(context, items: [AideaMenuEntry('preview', value: 1)]),
      () => showAideaSheet<void>(context, title: 'sheet', builder: (_) => content),
      () => showAideaDialog(context, title: 'title', message: 'preview'),
      () => showAideaGlassDialog<void>(
        context: context,
        builder: (_) => const Dialog(child: AideaGlassSurface(child: content)),
      ),
    ]) {
      open();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 70));
      checkFrame();
      await tester.pumpAndSettle();
      Navigator.pop(context);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 70));
      checkFrame();
      await tester.pumpAndSettle();
      expect(find.byType(BackdropFilter), findsNothing);
    }
    hud.show('preview');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 70));
    checkFrame();
    await tester.pumpAndSettle();
    hud.dismiss();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 70));
    checkFrame();
    await tester.pumpAndSettle();
  });

  testWidgets('workspace pill keeps the full hit area, typography and path hint in both themes', (
    tester,
  ) async {
    const name = 'a very long directory name which does not fit in the available toolbar';
    var taps = 0;
    for (final brightness in Brightness.values) {
      final theme = AideaThemeData(brightness: brightness, density: AideaDensity.pointer);
      for (final width in [150.0, 60.0]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme.toMaterialTheme(),
            home: Center(
              child: SizedBox(
                width: width,
                child: AideaWorkspacePill(name, tooltip: '~/projects/$name', onPressed: () => taps++),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final rect = tester.getRect(find.byType(AideaWorkspacePill));
        expect(rect.height, 36);
        expect(tester.getRect(find.byType(BackdropFilter)), rect);
        expect(find.byTooltip('~/projects/$name'), findsOneWidget);
        expect(tester.getSize(find.byIcon(LucideIcons.folder)), const Size.square(20));
        if (width > 100) {
          final label = tester.widget<Text>(find.text(name));
          expect(label.style, theme.typography.control);
          expect(label.overflow, TextOverflow.ellipsis);
          expect(label.maxLines, 1);
        } else {
          expect(find.text(name), findsNothing);
        }
        await tester.tapAt(rect.topCenter + const Offset(0, 1));
      }
    }
    expect(taps, 4);
  });
}
