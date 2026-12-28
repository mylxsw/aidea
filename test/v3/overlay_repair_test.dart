import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/ui/desktop.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';
import 'review_r2_test.dart' show io;
import 'review_regression_test.dart' as ui;

Future<void> checkOverlayEntrypoints(
  WidgetTester tester,
  Size size, {
  required bool touch,
  bool solid = false,
}) async {
  final fixture = Fixture(mobile: touch);
  await io(tester, () => ui.start(fixture, signedIn: false));
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final theme = AideaThemeData(
    brightness: Brightness.dark,
    density: touch ? AideaDensity.touch : AideaDensity.pointer,
    reducedTransparency: solid,
  );
  await tester.pumpWidget(
    MaterialApp(theme: theme.toMaterialTheme(), home: Desktop(fixture.app)),
  );
  await tester.pumpAndSettle();

  Future<void> esc() async {
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
  }

  final composer = find.byType(AideaComposer);
  final tools = find.descendant(
    of: composer,
    matching: find.byIcon(LucideIcons.wrench),
  );
  await tester.tap(tools);
  await tester.pumpAndSettle();
  final popover = find.byType(AideaPopover);
  expect(popover, findsOneWidget);
  await esc();
  expect(popover, findsNothing);

  await tester.tap(find.byTooltip('添加附件'));
  await tester.pumpAndSettle();
  expect(find.byType(AideaMenu<String>), findsOneWidget);
  await esc();

  if (!touch) {
    await tester.tap(find.byType(AideaWorkspacePill));
    await tester.pumpAndSettle();
    final menu = find.byType(AideaMenu<String>);
    final path = find.descendant(
      of: menu,
      matching: find.byType(SelectableText),
    );
    expect(path, findsOneWidget);
    await esc();
  }

  final settings = find.byTooltip('设置').hitTestable();
  if (settings.evaluate().isEmpty) {
    await tester.tap(find.byTooltip('打开侧栏').hitTestable());
    await tester.pumpAndSettle();
  }
  await tester.tap(settings.first);
  await tester.pumpAndSettle();

  await tester.tap(find.text('工具与审批').hitTestable().first);
  await tester.pumpAndSettle();
  final read = find.widgetWithText(AideaButtonListItem, '读取文件');
  await tester.tap(
    find.descendant(of: read, matching: find.byType(AideaButton)),
  );
  await tester.pumpAndSettle();
  expect(
    find.byWidgetPredicate((widget) => widget is AideaMenu<Object>),
    findsOneWidget,
  );
  await esc();
  expect(find.byType(Dialog), findsOneWidget);
  await esc();
  expect(find.byType(Dialog), findsNothing);

  await tester.pumpWidget(const SizedBox());
}

void main() {
  for (final (size, touch, solid) in [
    (const Size(1280, 800), false, false),
    (const Size(1180, 820), true, false),
    (const Size(820, 1180), true, true),
  ]) {
    testWidgets(
      'Escape closes only the active menu at ${size.width}×${size.height}',
      (tester) async {
        await checkOverlayEntrypoints(tester, size, touch: touch, solid: solid);
      },
      variant: TargetPlatformVariant.only(
        touch ? TargetPlatform.iOS : TargetPlatform.macOS,
      ),
    );
  }
}
