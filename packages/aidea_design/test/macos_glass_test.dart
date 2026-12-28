import 'package:aidea_design/aidea_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('only toolbar gaps start a window drag', (tester) async {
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
    await tester.tap(find.byType(AideaModelPickerPill));
    await tester.tap(find.byType(AideaWorkspacePill));
    await tester.tap(find.byTooltip('任务'));
    await tester.tapAt(const Offset(600, 28));
    await tester.tapAt(const Offset(600, 200));
    expect(calls, ['model', 'folder', 'tasks', 'drag']);
  });

  testWidgets('workspace path hint and tap callback work in both themes', (tester) async {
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
        expect(find.byTooltip('~/projects/$name'), findsOneWidget);
        await tester.tapAt(rect.topCenter + const Offset(0, 1));
      }
    }
    expect(taps, 4);
  });
}
