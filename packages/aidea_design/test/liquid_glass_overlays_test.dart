import 'package:aidea_design/aidea_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('confirmation closes explicitly or with Esc, even over a sheet', (tester) async {
    bool? result = true;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => AideaButton(
              '打开',
              onPressed: () => showAideaSheet<void>(
                context,
                title: '设置',
                builder: (context) => AideaButton(
                  '删除项目',
                  onPressed: () async {
                    result = await showAideaDialog(
                      context,
                      title: '删除项目？',
                      message: '项目将被移除。',
                      confirm: '删除',
                      danger: true,
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    Future<void> confirm() async {
      await tester.tap(find.text('删除项目'));
      await tester.pumpAndSettle();
    }

    await confirm();
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    expect(find.byType(AideaDialog), findsOneWidget);
    expect(result, isTrue);
    final close = find.descendant(of: find.byType(AideaDialog), matching: find.byTooltip('关闭'));
    expect(close, findsOneWidget);
    await tester.tap(close);
    await tester.pumpAndSettle();
    expect(result, isNull);
    expect(find.byType(AideaSheet), findsOneWidget);

    await confirm();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(AideaDialog), findsNothing);
    expect(find.byType(AideaSheet), findsOneWidget);

    await confirm();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(result, isFalse);

    await confirm();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(result, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(AideaSheet), findsNothing);
  });
  for (final density in [AideaDensity.pointer, AideaDensity.touch]) {
    testWidgets('selector metrics and layered dismissal in $density', (tester) async {
      final theme = AideaThemeData(density: density, brightness: Brightness.dark);
      final anchor = GlobalKey();
      int? selection;
      await tester.pumpWidget(
        MaterialApp(
          theme: theme.toMaterialTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(padding: const EdgeInsets.fromLTRB(16, 24, 34, 0)),
            child: child!,
          ),
          home: Scaffold(
            body: Center(
              child: Builder(
                builder: (context) => AideaButton(
                  '设置',
                  onPressed: () => showAideaSheet<void>(
                    context,
                    title: '权限',
                    builder: (_) => Align(
                      alignment: Alignment.centerRight,
                      child: AideaButton(
                        '执行方式',
                        key: anchor,
                        onPressed: () async {
                          selection = await showAideaMenu<int>(
                            anchor.currentContext!,
                            alignRight: true,
                            items: const [
                              AideaMenuEntry.header('执行方式'),
                              AideaMenuEntry('询问', value: 1, icon: Icons.help_outline, checked: true),
                              AideaMenuEntry('自动', value: 2, subtitle: '在项目内', shortcut: '⌘O'),
                              AideaMenuEntry('暂不可用', value: 3, disabled: true),
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('设置'));
      await tester.pumpAndSettle();
      final menu = find.byType(AideaMenu<int>);
      Future<void> open() async {
        await tester.tap(find.byKey(anchor));
        await tester.pumpAndSettle();
        expect(menu, findsOneWidget);
      }

      await open();
      final rect = tester.getRect(menu);
      expect(rect.right, tester.getRect(find.byKey(anchor)).right);
      expect(rect.top, greaterThanOrEqualTo(34));
      final single = find.widgetWithText(AideaButtonListItem, '询问');
      final doubleLine = find.widgetWithText(AideaButtonListItem, '在项目内');
      expect(tester.getSize(single).height, theme.metrics.control);
      expect(tester.getSize(doubleLine).height, closeTo(theme.touch ? 50 : 41.2, 1));
      expect(tester.getSize(find.byIcon(Icons.help_outline)).height, theme.metrics.smallIcon);
      expect(find.text('⌘O'), theme.touch ? findsNothing : findsOneWidget);
      await tester.tap(find.text('暂不可用'), warnIfMissed: false);
      expect(menu, findsOneWidget);

      await tester.tap(find.byKey(anchor), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(menu, findsNothing);
      expect(find.byType(AideaSheet), findsOneWidget);

      await open();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(menu, findsNothing);
      expect(find.byType(AideaSheet), findsOneWidget);

      await open();
      await tester.tap(find.text('自动'));
      await tester.pumpAndSettle();
      expect(menu, findsNothing);
      expect(selection, 2);
      expect(find.byType(AideaSheet), findsOneWidget);

      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(find.byType(AideaSheet), findsNothing);
    });
  }

  testWidgets('system reduced motion skips menu, sheet, and custom dialog transitions', (tester) async {
    final anchor = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        theme: const AideaThemeData(reducedTransparency: true).toMaterialTheme(),
        builder: (context, child) =>
            MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: child!),
        home: Center(child: SizedBox.square(key: anchor, dimension: 30)),
      ),
    );
    final context = anchor.currentContext!;
    for (final (show, type) in <(VoidCallback, Type)>[
      (() => showAideaMenu<int>(context, items: const [AideaMenuEntry('项目', value: 1)]), AideaMenu<int>),
      (() => showAideaSheet<void>(context, title: '设置', builder: (_) => const Text('内容')), AideaSheet),
      (
        () => showAideaGlassDialog<void>(
          context: context,
          builder: (_) => const Dialog(child: AideaOverlaySurface(child: Text('设置'))),
        ),
        Dialog,
      ),
    ]) {
      show();
      await tester.pump();
      final route = ModalRoute.of(tester.element(find.byType(type)))!;
      expect(route.animation!.value, 1);
      expect(find.byType(BackdropFilter), findsNothing);
      Navigator.pop(context);
      await tester.pump();
      expect(find.byType(type), findsNothing);
    }
  });
  testWidgets('content-grown menus honor safe margins, then dismiss if the trigger detaches', (tester) async {
    final visible = ValueNotifier(true);
    addTearDown(visible.dispose);
    Future<int?>? result;
    const label = '一项非常长的菜单选项，需要超过最小宽度才能显示完整的文案';
    await tester.binding.setSurfaceSize(const Size(328, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(padding: const EdgeInsets.only(left: 12, right: 20)),
          child: child!,
        ),
        home: Scaffold(
          body: Center(
            child: ValueListenableBuilder(
              valueListenable: visible,
              builder: (_, show, _) => !show
                  ? const Text('已移除')
                  : Builder(
                      builder: (anchor) => AideaButton(
                        '打开菜单',
                        onPressed: () => result = showAideaMenu<int>(
                          anchor,
                          width: 236,
                          gap: 4,
                          alignRight: false,
                          items: const [AideaMenuEntry(label, value: 1)],
                        ),
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开菜单'));
    await tester.pumpAndSettle();
    final menu = tester.getRect(find.byType(AideaMenu<int>));
    expect(menu.width, 276);
    expect(menu.left, 22);
    expect(menu.right, 298);

    visible.value = false;
    await tester.pumpAndSettle();
    expect(await result, isNull);
    expect(find.byType(AideaMenu<int>), findsNothing);
    expect(find.text('已移除').hitTestable(), findsOneWidget);
  });
}
