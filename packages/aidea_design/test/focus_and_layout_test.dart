import 'dart:ui' show PointerDeviceKind;

import 'package:aidea_design/aidea_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Widget host(Widget child, {AideaDensity density = AideaDensity.pointer}) => MaterialApp(
  theme: AideaThemeData(density: density, reducedMotion: true).toMaterialTheme(),
  home: Scaffold(body: Center(child: child)),
);

void main() {
  testWidgets('Tab and Enter activate each shared button in order', (tester) async {
    final presses = <String>[];
    final controls = [
      AideaButton('主按钮', role: AideaButtonRole.primary, onPressed: () => presses.add('primary')),
      AideaButton('次按钮', onPressed: () => presses.add('secondary')),
      AideaIconButton(Icons.search, tooltip: '图标按钮', onPressed: () => presses.add('icon')),
      AideaNavItem('侧栏入口', icon: Icons.list, selected: true, onPressed: () => presses.add('sidebar')),
    ];
    await tester.pumpWidget(host(Column(mainAxisSize: MainAxisSize.min, children: controls)));

    for (var i = 0; i < controls.length; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(presses, ['primary', 'secondary', 'icon', 'sidebar'].take(i + 1));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('disabled rows block child actions, static rows keep their switch focusable', (tester) async {
    final changes = <String>[];
    await tester.pumpWidget(
      host(
        AideaButtonList(
          items: [
            for (final title in ['禁用行', '静态行'])
              AideaButtonListItem(
                title,
                disabled: title == '禁用行',
                trailing: AideaSwitch(value: false, onChanged: (_) => changes.add(title)),
              ),
          ],
        ),
      ),
    );
    await tester.tap(find.byType(AideaSwitch).first, warnIfMissed: false);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(changes, ['静态行']);
    expect(
      tester.getSemantics(find.byType(AideaButtonListItem).first),
      isSemantics(
        label: '禁用行',
        hasEnabledState: true,
        isEnabled: false,
        hasTapAction: false,
        isFocusable: false,
      ),
    );
    await tester.tap(find.byType(AideaSwitch).last);
    expect(changes, ['静态行', '静态行']);
  });

  testWidgets('loading is announced as a disabled button and cannot be activated', (tester) async {
    var presses = 0;
    final button = find.byType(AideaButton);
    await tester.pumpWidget(host(AideaButton('提交', onPressed: () => presses++)));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(tester.getSemantics(button), isSemantics(isButton: true, isFocused: true));
    await tester.pumpWidget(host(AideaButton('提交', loading: true, onPressed: () => presses++)));
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(button),
      isSemantics(
        label: '提交',
        value: '加载中',
        isButton: true,
        hasEnabledState: true,
        isEnabled: false,
        hasTapAction: false,
      ),
    );
    await tester.tap(button, warnIfMissed: false);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(presses, 0);
  });

  for (final inspector in [false, true]) {
    testWidgets('${inspector ? 'inspector' : 'drawer'} traps focus until Escape and restores the editor', (
      tester,
    ) async {
      final editor = FocusNode();
      addTearDown(editor.dispose);
      final shell = GlobalKey<AideaAppShellState>();
      final panel = AideaButton('面板操作', onPressed: () {});
      await tester.pumpWidget(
        host(
          SizedBox(
            width: 390,
            child: AideaAppShell(
              key: shell,
              sidebar: inspector ? null : AideaSidebar(child: panel),
              inspector: inspector ? panel : null,
              child: TextField(focusNode: editor),
            ),
          ),
        ),
      );
      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();
      expect(editor.hasPrimaryFocus, isTrue);
      await tester.tap(find.byTooltip(inspector ? '检视面板' : '打开侧栏'));
      await tester.pumpAndSettle();
      final scope = FocusScope.of(tester.element(find.text('面板操作')));
      expect(scope.hasFocus, isTrue);
      expect(editor.canRequestFocus, isFalse);
      editor.requestFocus();
      for (var i = 0; i < 4; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        expect(scope.hasFocus, isTrue);
        expect(scope.hasPrimaryFocus, isFalse);
        expect(editor.hasFocus, isFalse);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(inspector ? shell.currentState!.inspectorOpen : shell.currentState!.sidebarOpen, isFalse);
      expect(editor.hasPrimaryFocus, isTrue);
    });
  }

  testWidgets('host-owned inspector header opts out of only the generic overlay close', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(393, 852);
    addTearDown(tester.view.reset);
    final shell = GlobalKey<AideaAppShellState>();
    var closes = 0;
    Widget inspector() => Padding(
      padding: const EdgeInsets.all(20),
      child: AideaArtifactHeader(
        title: 'sample.py',
        subtitle: 'v1 · 磁盘内容与记录版本一致',
        onCopyMarkdown: () {},
        onExport: () {},
        onClose: () {
          closes++;
          shell.currentState!.showInspector(false);
        },
      ),
    );
    // Existing consumers still get the shell-owned dismissal by default.
    await tester.pumpWidget(
      host(
        AideaAppShell(key: shell, inspector: inspector(), child: const Text('对话')),
        density: AideaDensity.touch,
      ),
    );
    shell.currentState!.showInspector(true);
    await tester.pumpAndSettle();
    expect(find.byTooltip('关闭'), findsNWidgets(2));
    await tester.pumpWidget(
      host(
        AideaAppShell(key: shell, inspector: inspector(), inspectorOwnsHeader: true, child: const Text('对话')),
        density: AideaDensity.touch,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('关闭'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(closes, 1);
    expect(shell.currentState!.inspectorOpen, isFalse);
    expect(find.byType(AideaArtifactHeader), findsNothing);
  });

  testWidgets('inspector header ownership leaves desktop split chrome unchanged', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 820);
    addTearDown(tester.view.reset);
    final shell = GlobalKey<AideaAppShellState>();
    for (final ownsHeader in [false, true]) {
      await tester.pumpWidget(
        host(
          AideaAppShell(
            key: shell,
            inspectorOwnsHeader: ownsHeader,
            inspector: AideaArtifactHeader(
              title: '周报',
              subtitle: 'v2',
              onCopyMarkdown: () {},
              onExport: () {},
              onClose: () => shell.currentState!.showInspector(false),
            ),
            child: const Text('对话'),
          ),
        ),
      );
      shell.currentState!.showInspector(true);
      await tester.pumpAndSettle();
      expect(find.byType(AideaSplitPane), findsOneWidget);
      expect(find.byTooltip('关闭'), findsOneWidget);
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
      expect(shell.currentState!.inspectorOpen, isFalse);
      expect(find.byType(AideaSplitPane), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('mouse-opened drawer restores focus after barrier dismissal or desktop resize', (tester) async {
    final editor = FocusNode();
    addTearDown(editor.dispose);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(390, 760));
    await tester.pumpWidget(
      host(
        AideaAppShell(
          sidebar: const AideaSidebar(child: Text('无操作')),
          child: TextField(focusNode: editor),
        ),
      ),
    );
    editor.requestFocus();
    await tester.pumpAndSettle();
    for (final resize in [false, true]) {
      final mouse = await tester.startGesture(
        tester.getCenter(find.byTooltip('打开侧栏')),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(const Duration(milliseconds: 80));
      await mouse.up();
      await tester.pumpAndSettle();
      expect(editor.canRequestFocus, isFalse);
      if (resize) {
        await tester.binding.setSurfaceSize(const Size(1200, 760));
      } else {
        await tester.tapAt(const Offset(380, 200));
      }
      await tester.pumpAndSettle();
      expect(editor.hasPrimaryFocus, isTrue);
      await mouse.removePointer();
    }
  });

  testWidgets('split pane remembers the drag after folding and reopening', (tester) async {
    Future<void> resize(double width) async {
      await tester.pumpWidget(
        host(
          SizedBox(
            width: width,
            child: const AideaSplitPane(
              panel: SizedBox(key: Key('panel')),
              child: SizedBox(key: Key('body')),
            ),
          ),
        ),
      );
    }

    final panel = find.byKey(const Key('panel'));
    await resize(400);
    expect(panel, findsNothing);
    await resize(610);
    expect(panel, findsOneWidget);
    await resize(800);
    final initialWidth = tester.getSize(panel).width;
    await tester.drag(find.byType(VerticalDivider), const Offset(350, 0));
    await tester.pumpAndSettle();
    final draggedWidth = tester.getSize(panel).width;
    expect(draggedWidth, lessThan(initialWidth));
    await resize(609);
    expect(panel, findsNothing);
    await resize(800);
    expect(tester.getSize(panel).width, draggedWidth);
  });

  testWidgets('touch checkboxes and radios accept taps near their edges', (tester) async {
    final actions = <String>[];
    for (final density in [AideaDensity.touch, AideaDensity.pointer]) {
      await tester.pumpWidget(
        host(
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AideaCheckbox(value: false, onChanged: (_) => actions.add('check')),
              AideaRadio(selected: false, onPressed: () => actions.add('radio')),
            ],
          ),
          density: density,
        ),
      );
      await tester.pumpAndSettle();
      for (final target in [find.byType(AideaCheckbox), find.byType(AideaRadio)]) {
        // Touch must also respond outside the visible glyph.
        final glyph = find.descendant(
          of: target,
          matching: find.byWidgetPredicate(
            (w) => w is AnimatedContainer && (w.decoration as BoxDecoration?)?.shape == BoxShape.circle,
          ),
        );
        final rect = tester.getRect(glyph);
        final point = density == AideaDensity.touch ? rect.centerLeft - const Offset(3, 0) : rect.center;
        await tester.tapAt(point);
      }
    }
    expect(actions, ['check', 'radio', 'check', 'radio']);
  });
}
