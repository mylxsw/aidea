import 'package:aidea_design/aidea_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';
import 'gul943_touch_test.dart' as touch;
import 'review_r2_test.dart' show io;
import 'review_regression_test.dart' as ui;

Finder get _trigger => find.byWidgetPredicate(
  (w) => w is Semantics && w.properties.label == '搜索对话',
);
Finder get _popover => find.byType(AideaPopover);
Finder get _editor =>
    find.descendant(of: _popover, matching: find.byType(EditableText));
Finder _result(String title) => find.descendant(
  of: _popover,
  matching: find.widgetWithText(AideaButtonListItem, title),
);

Future<void> _openWithKey(WidgetTester t, TargetPlatform platform) async {
  final modifier = platform == TargetPlatform.windows
      ? LogicalKeyboardKey.controlLeft
      : LogicalKeyboardKey.metaLeft;
  await io(t, () async {
    await t.sendKeyDownEvent(modifier);
    await t.sendKeyEvent(LogicalKeyboardKey.keyK);
    await t.sendKeyUpEvent(modifier);
    await t.pump();
  });
  await t.pumpAndSettle();
}

void main() {
  for (final platform in [TargetPlatform.macOS, TargetPlatform.windows]) {
    testWidgets(
      'HS-02 shortcut from composer, keyboard selection and Esc on $platform',
      (t) async {
        final f = Fixture();
        late String previous;
        final ids = <String, String>{};
        await io(t, () async {
          await ui.start(f, signedIn: false);
          for (var i = 1; i <= 22; i++) {
            final title = '京都计划 ${i.toString().padLeft(2, '0')}';
            ids[title] = await f.app.agent.create(title);
          }
          previous = await f.app.agent.create('当前对话');
        });
        await ui.mount(t, f);
        await t.tap(find.byType(AideaComposer));
        await t.pumpAndSettle();
        final composer = t.widget<AideaComposer>(find.byType(AideaComposer));
        expect(composer.focusNode?.hasFocus, isTrue);

        await _openWithKey(t, platform);
        expect(_editor, findsOneWidget);
        expect(t.widget<EditableText>(_editor).focusNode.hasFocus, isTrue);
        await t.enterText(_editor, '京都');
        await ui.flush(t, () => find.text('正在搜索…').evaluate().isEmpty);
        expect(
          find.text('22 个对话'),
          findsOneWidget,
          reason:
              'Search results for ${t.widget<EditableText>(_editor).controller.text}; '
              'titles: ${t.widgetList<AideaButtonListItem>(find.descendant(of: _popover, matching: find.byType(AideaButtonListItem))).map((row) => row.title)}',
        );
        expect(
          t.widget<AideaButtonListItem>(_result('京都计划 22')).selected,
          isTrue,
        );
        await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await t.pumpAndSettle();
        expect(_result('京都计划 01').hitTestable(), findsOneWidget);
        expect(
          t.widget<AideaButtonListItem>(_result('京都计划 01')).selected,
          isTrue,
        );
        await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await t.pumpAndSettle();
        expect(_result('京都计划 22').hitTestable(), findsOneWidget);

        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pumpAndSettle();
        expect(_popover, findsNothing);
        expect(f.app.agent.selected, previous);
        expect(composer.focusNode?.hasFocus, isTrue);

        await _openWithKey(t, platform);
        await t.enterText(_editor, '京都');
        await ui.flush(t, () => find.text('22 个对话').evaluate().isNotEmpty);
        await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await t.pumpAndSettle();
        expect(
          t.widget<AideaButtonListItem>(_result('京都计划 21')).selected,
          isTrue,
        );
        await io(t, () => t.sendKeyEvent(LogicalKeyboardKey.enter));
        await ui.flush(t, () => f.app.agent.selected == ids['京都计划 21']);
        expect(_popover, findsNothing);
        await t.pumpWidget(const SizedBox());
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }

  testWidgets(
    'HS-01 sidebar opens filtered search with highlights and empty results',
    (t) async {
      final f = Fixture();
      await io(t, () async {
        await ui.start(f, signedIn: false);
        final trip = await f.app.agent.create('京都散步');
        await f.app.agent.edit(trip, pinned: true);
        await f.app.agent.create('京都晚餐');
        await f.app.agent.create('其他会话');
      });
      await ui.mount(t, f);
      await t.tap(_trigger);
      await t.pumpAndSettle();
      expect(_editor, findsOneWidget);
      await t.enterText(_editor, '京都');
      await ui.flush(t, () => find.text('2 个对话').evaluate().isNotEmpty);
      final hit = t.widget<AideaButtonListItem>(_result('京都散步'));
      expect(
        (hit.titleSpan! as TextSpan).children!.whereType<TextSpan>().any(
          (span) => span.text == '京都' && span.style?.backgroundColor != null,
        ),
        isTrue,
      );
      for (final label in ['全部', '任务', '成果物', '置顶']) {
        expect(find.widgetWithText(AideaChip, label), findsOneWidget);
      }
      await t.tap(find.widgetWithText(AideaChip, '置顶'));
      await t.pumpAndSettle();
      expect(_result('京都晚餐'), findsNothing);
      expect(_result('京都散步'), findsOneWidget);
      await t.enterText(_editor, '无匹配项');
      await t.pumpAndSettle();
      expect(find.text('没有找到“无匹配项”'), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pumpAndSettle();
      expect(_popover, findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'HS-01 tablet drawer opens search and dismisses when a conversation is picked',
    (t) async {
      final f = Fixture(
        mobile: true,
        disposeTimeout: const Duration(seconds: 5),
      );
      late String id;
      await io(t, () async {
        await ui.start(f, signedIn: false);
        id = await f.app.agent.create('京都旅行');
        await f.app.agent.create('当前对话');
      });
      await touch.mount(t, f, width: 820);
      await t.tap(find.byTooltip('打开侧栏'));
      await t.pumpAndSettle();
      await io(t, () async {
        await t.tap(_trigger);
        await t.pump();
      });
      await ui.flush(t, () => _editor.evaluate().isNotEmpty);
      expect(t.testTextInput.isVisible, isFalse);
      await t.enterText(_editor, '京都');
      final result = _result('京都旅行');
      await ui.flush(t, () => result.evaluate().isNotEmpty);
      await io(t, () async {
        await t.tap(result);
        await t.pump();
      });
      await ui.flush(t, () => f.app.agent.selected == id);
      expect(_popover, findsNothing);
      expect(
        t.state<AideaAppShellState>(find.byType(AideaAppShell)).sidebarOpen,
        isFalse,
      );
      await t.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
}
