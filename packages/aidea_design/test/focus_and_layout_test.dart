import 'dart:ui' show PointerDeviceKind;

import 'package:aidea_design/aidea_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Widget host(
  Widget child, {
  AideaDensity density = AideaDensity.pointer,
  Brightness brightness = Brightness.light,
}) => MaterialApp(
  theme: AideaThemeData(density: density, brightness: brightness, reducedMotion: true).toMaterialTheme(),
  home: Scaffold(body: Center(child: child)),
);

void main() {
  for (final (brightness, scale) in [
    (Brightness.light, 1.0),
    (Brightness.dark, 1.0),
    (Brightness.light, 1.6),
  ]) {
    testWidgets('shared buttons use an inset focus border without a tint in $brightness at ${scale}x', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final presses = <String>[];
      final controls = [
        AideaButton('主按钮', role: AideaButtonRole.primary, onPressed: () => presses.add('primary')),
        AideaButton('次按钮', onPressed: () => presses.add('secondary')),
        AideaIconButton(Icons.search, tooltip: '图标按钮', onPressed: () => presses.add('icon')),
        AideaNavItem('侧栏入口', icon: Icons.list, selected: true, onPressed: () => presses.add('sidebar')),
      ];
      await tester.pumpWidget(
        host(
          Column(mainAxisSize: MainAxisSize.min, children: controls),
          brightness: brightness,
        ),
      );
      final accent = AideaThemeData(brightness: brightness).colors.accent;
      final containers = controls
          .map(
            (control) =>
                find.descendant(of: find.byWidget(control), matching: find.byType(AnimatedContainer)),
          )
          .toList();

      for (final (index, container) in containers.indexed) {
        final idleSize = tester.getSize(container);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        final focused = tester.widget<AnimatedContainer>(container);
        final outline = focused.foregroundDecoration! as BoxDecoration;
        expect(outline.border, Border.all(color: accent, width: 2));
        expect(outline.color, Colors.transparent);
        expect((focused.decoration as BoxDecoration?)?.boxShadow, isNull);
        expect(tester.getSize(container), idleSize);
        if (index > 0) {
          final previous = tester.widget<AnimatedContainer>(containers[index - 1]);
          expect((previous.foregroundDecoration! as BoxDecoration).border, isNull);
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
      }
      expect(presses, ['primary', 'secondary', 'icon', 'sidebar']);
      expect(tester.takeException(), isNull);
    });
  }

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

  testWidgets('split folds before either pane goes below its minimum and remembers drag width', (
    tester,
  ) async {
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
    final body = find.byKey(const Key('body'));
    await resize(400);
    expect(panel, findsNothing);
    expect(tester.getSize(body).width, 400);
    await resize(610);
    expect(tester.getSize(panel).width, 260);
    expect(tester.getSize(body).width, 340);
    await resize(800);
    await tester.drag(find.byType(VerticalDivider), const Offset(350, 0));
    await tester.pumpAndSettle();
    expect(tester.getSize(panel).width, 260);
    await resize(609);
    expect(panel, findsNothing);
    await resize(800);
    expect(tester.getSize(panel).width, 260);
  });

  testWidgets('touch checkboxes and radios use a 44 pt target around an 18 pt glyph', (tester) async {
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
        expect(tester.getSize(target), Size.square(density == AideaDensity.touch ? 44 : 18));
        final glyph = find.descendant(
          of: target,
          matching: find.byWidgetPredicate(
            (w) => w is AnimatedContainer && (w.decoration as BoxDecoration?)?.shape == BoxShape.circle,
          ),
        );
        expect(tester.getSize(glyph), const Size.square(18));
        if (density == AideaDensity.touch) {
          await tester.tapAt(tester.getTopLeft(target) + const Offset(3, 3));
        }
      }
    }
    expect(actions, ['check', 'radio']);
  });
}
