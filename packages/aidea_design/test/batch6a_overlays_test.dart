import 'package:aidea_design/aidea_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final right in [false, true]) {
    testWidgets('menu pins its ${right ? "right" : "left"} edge and dismisses only itself', (t) async {
      final anchor = GlobalKey();
      int? picked;
      await t.pumpWidget(
        MaterialApp(
          theme: const AideaThemeData(
            brightness: Brightness.dark,
            density: AideaDensity.pointer,
          ).toMaterialTheme(),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showAideaGlassDialog<void>(
                  context: context,
                  builder: (_) => Dialog(
                    child: SizedBox(
                      width: 500,
                      height: 360,
                      child: Align(
                        alignment: right ? Alignment.topRight : Alignment.topLeft,
                        child: TextButton(
                          key: anchor,
                          onPressed: () async {
                            picked = await showAideaMenu<int>(
                              anchor.currentContext!,
                              items: const [
                                AideaMenuEntry.header(
                                  '工作区',
                                  subtitle: '/workspace',
                                  icon: LucideIcons.folder,
                                ),
                                AideaMenuEntry(
                                  '项目',
                                  subtitle: '~/项目',
                                  value: 1,
                                  checked: true,
                                  icon: LucideIcons.folder,
                                ),
                              ],
                            );
                          },
                          child: const Text('设置选项'),
                        ),
                      ),
                    ),
                  ),
                ),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('打开'));
      await t.pumpAndSettle();
      for (final action in ['escape', 'outside', 'select']) {
        await t.tap(find.text('设置选项'));
        await t.pumpAndSettle();
        final button = t.getRect(find.byKey(anchor));
        final menu = t.getRect(find.byType(AideaMenu<int>));
        expect(right ? menu.right : menu.left, right ? button.right : button.left);
        expect(find.byType(SelectableText), findsOneWidget);
        expect(find.byIcon(LucideIcons.check), findsOneWidget);
        switch (action) {
          case 'escape':
            await t.sendKeyEvent(LogicalKeyboardKey.escape);
          case 'outside':
            await t.tapAt(const Offset(5, 5));
          case 'select':
            await t.tap(find.text('项目'));
        }
        await t.pumpAndSettle();
        expect(find.text('设置选项'), findsOneWidget);
        expect(find.text('项目'), findsNothing);
        expect(picked, action == 'select' ? 1 : null);
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  }
  testWidgets('nested HUD fades in and out without a second backdrop', (t) async {
    final hud = AideaHudController();
    addTearDown(hud.dispose);
    await t.pumpWidget(
      MaterialApp(
        theme: const AideaThemeData().toMaterialTheme(),
        home: Scaffold(
          body: AideaGlassSurface(
            child: AideaHudOverlay(controller: hud, child: const SizedBox.expand()),
          ),
        ),
      ),
    );
    hud.show('已切换');
    for (final showing in [true, false]) {
      if (!showing) hud.dismiss();
      await t.pump();
      await t.pump(const Duration(milliseconds: 80));
      final fade = find.ancestor(of: find.text('已切换'), matching: find.byType(FadeTransition)).first;
      expect(t.widget<FadeTransition>(fade).opacity.value, inExclusiveRange(0, 1));
      expect(find.byType(BackdropFilter), findsOneWidget);
      await t.pumpAndSettle();
    }
    expect(find.text('已切换'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
