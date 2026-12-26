import 'dart:async';
import 'dart:io';

import 'package:aidea_design/aidea_design.dart';
import 'package:aidea_design/action.dart' show AideaAction;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_agent_harness/harness.dart' show FileSessionRepository;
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
  matching: find.widgetWithText(AideaSearchResult, title),
);

class _GatedJournal implements File {
  _GatedJournal(this.file, this.ready);

  final File file;
  final Future<void> ready;

  @override
  Future<Uint8List> readAsBytes() async {
    await ready;
    return file.readAsBytes();
  }

  @override
  Uint8List readAsBytesSync() => file.readAsBytesSync();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _openWithKey(
  WidgetTester t,
  TargetPlatform platform, {
  Completer<void>? journalGate,
}) async {
  final modifier = platform == TargetPlatform.windows
      ? LogicalKeyboardKey.controlLeft
      : LogicalKeyboardKey.metaLeft;
  await io(t, () async {
    final parent = Zone.current;
    await IOOverrides.runZoned(
      () async {
        await t.sendKeyDownEvent(modifier);
        await t.sendKeyEvent(LogicalKeyboardKey.keyK);
        await t.sendKeyUpEvent(modifier);
        await t.pump();
      },
      createFile: (path) {
        final file = parent.run(() => File(path));
        return journalGate != null &&
                !journalGate.isCompleted &&
                path.endsWith('/events.jsonl')
            ? _GatedJournal(file, journalGate.future)
            : file;
      },
    );
  });
  await t.pumpAndSettle();
}

Future<void> _seedSearchBody(Fixture fixture, String id) async {
  final journal = await FileSessionRepository(
    Directory('${fixture.support.path}/sessions/$id'),
  ).open();
  try {
    journal.record({'type': 'runStarted', 'runId': id, 'message': '旅行路线'});
    journal.record({
      'type': 'runFinished',
      'runId': id,
      'answer': '京都车站',
      'status': 'completed',
    });
  } finally {
    journal.close();
  }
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
              'titles: ${t.widgetList<AideaSearchResult>(find.descendant(of: _popover, matching: find.byType(AideaSearchResult))).map((row) => row.title)}',
        );
        expect(
          t.widget<AideaSearchResult>(_result('京都计划 22')).selected,
          isTrue,
        );
        t.testTextInput.updateEditingValue(
          const TextEditingValue(
            text: '京都',
            selection: TextSelection.collapsed(offset: 2),
            composing: TextRange(start: 0, end: 2),
          ),
        );
        await t.pump();
        await t.sendKeyEvent(LogicalKeyboardKey.enter);
        await t.pumpAndSettle();
        expect(_popover, findsOneWidget);
        expect(f.app.agent.selected, previous);
        await t.enterText(_editor, '京都');
        await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await t.pumpAndSettle();
        expect(_result('京都计划 01').hitTestable(), findsOneWidget);
        expect(
          t.widget<AideaSearchResult>(_result('京都计划 01')).selected,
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
          t.widget<AideaSearchResult>(_result('京都计划 21')).selected,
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

  for (final platform in [TargetPlatform.macOS, TargetPlatform.windows]) {
    testWidgets(
      'HS-02 global shortcut at startup, after blank click and after result navigation on $platform',
      (t) async {
        final f = Fixture(disposeTimeout: const Duration(seconds: 8));
        late String matchId;
        await io(t, () async {
          await ui.start(f, signedIn: false);
          matchId = await f.app.agent.create('旧对话');
          await f.app.agent.create('当前对话');
        });
        await ui.mount(t, f);
        Future<void> close() async {
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
          await t.pumpAndSettle();
          expect(_popover, findsNothing);
        }

        await _openWithKey(t, platform);
        expect(_editor, findsOneWidget);
        await close();
        await t.tapAt(const Offset(710, 200));
        await _openWithKey(t, platform);
        expect(_editor, findsOneWidget);
        await close();
        final sidebarRow = find.descendant(
          of: find.byType(AideaSidebar),
          matching: find.text('旧对话'),
        );
        await io(t, () => t.tap(sidebarRow));
        await ui.flush(t, () => f.app.agent.selected == matchId);
        await _openWithKey(t, platform);
        expect(_editor, findsOneWidget);
        await t.enterText(_editor, '当前');
        await io(t, () => t.tap(_result('当前对话')));
        await ui.flush(t, () => f.app.agent.selected != matchId);
        await _openWithKey(t, platform);
        expect(t.widget<EditableText>(_editor).controller.text, '当前');
        await close();
        await t.pumpWidget(const SizedBox());
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }

  for (final mode in ['default', 'moved', 'early Enter']) {
    testWidgets(
      'HS-02 retained query resolves the correct selection after body loading ($mode)',
      (t) async {
        const platform = TargetPlatform.macOS;
        final f = Fixture(disposeTimeout: const Duration(seconds: 8));
        const firstTitle = '京都旧计划';
        const secondTitle = '京都备选';
        const bodyTitle = '新路线';
        late String oldId, bodyId, current;
        final retainFilter = mode == 'moved';
        final gate = Completer<void>();
        addTearDown(() {
          if (!gate.isCompleted) gate.complete();
        });
        await io(t, () async {
          await ui.start(f, signedIn: false);
          oldId = await f.app.agent.create(secondTitle);
          final titleId = await f.app.agent.create(firstTitle);
          bodyId = await f.app.agent.create(bodyTitle);
          await _seedSearchBody(f, bodyId);
          if (retainFilter) {
            for (final id in [oldId, titleId, bodyId]) {
              await f.app.agent.edit(id, pinned: true);
            }
            await f.app.agent.create('京都未置顶');
          }
          current = await f.app.agent.create('当前对话');
        });
        await ui.mount(t, f);
        await _openWithKey(t, platform);
        if (retainFilter) await t.tap(find.widgetWithText(AideaChip, '置顶'));
        await t.enterText(_editor, '京都');
        await ui.flush(t, () => find.text('3 个对话').evaluate().isNotEmpty);
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pumpAndSettle();

        await _openWithKey(t, platform, journalGate: gate);
        expect(t.widget<EditableText>(_editor).controller.text, '京都');
        if (retainFilter) {
          expect(
            t.widget<AideaChip>(find.widgetWithText(AideaChip, '置顶')).selected,
            isTrue,
          );
          expect(_result('京都未置顶'), findsNothing);
        }
        expect(find.text('正在搜索…'), findsOneWidget);
        expect(_result(bodyTitle), findsNothing);
        expect(
          t.widget<AideaSearchResult>(_result(firstTitle)).selected,
          isTrue,
        );

        if (mode == 'moved') {
          await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await t.pump();
          expect(
            t.widget<AideaSearchResult>(_result(secondTitle)).selected,
            isTrue,
          );
        } else if (mode == 'early Enter') {
          await io(t, () => t.sendKeyEvent(LogicalKeyboardKey.enter));
          await t.pump();
          expect(_popover, findsOneWidget);
          expect(f.app.agent.selected, current);
        }

        await io(t, () async => gate.complete());
        final target = mode == 'moved' ? oldId : bodyId;
        if (mode != 'early Enter') {
          await ui.flush(t, () => find.text('3 个对话').evaluate().isNotEmpty);
          final selected = _result(mode == 'moved' ? secondTitle : bodyTitle);
          expect(t.widget<AideaSearchResult>(selected).selected, isTrue);
          await io(t, () => t.sendKeyEvent(LogicalKeyboardKey.enter));
        }
        await ui.flush(t, () => f.app.agent.selected == target);
        expect(_popover, findsNothing);
        await t.pumpWidget(const SizedBox());
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  }

  testWidgets(
    'HS-02 pointer dismissal restores composer and Tab can activate the sidebar search',
    (t) async {
      final f = Fixture();
      await io(t, () => ui.start(f, signedIn: false));
      await ui.mount(t, f);
      final editor = find
          .descendant(
            of: find.byType(AideaComposer),
            matching: find.byType(EditableText),
          )
          .first;
      await t.tap(editor);
      await t.pumpAndSettle();
      final previous = t.widget<EditableText>(editor).focusNode;
      expect(previous.hasPrimaryFocus, isTrue);
      for (final escape in [true, false]) {
        await t.tap(_trigger);
        await t.pumpAndSettle();
        expect(_editor, findsOneWidget);
        if (escape) {
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
        } else {
          await t.tapAt(const Offset(700, 200));
        }
        await t.pumpAndSettle();
        expect(_popover, findsNothing);
        expect(previous.hasPrimaryFocus, isTrue);
      }

      bool focusedTrigger() =>
          FocusManager.instance.primaryFocus?.context
              ?.findAncestorWidgetOfExactType<AideaAction>()
              ?.label ==
          '搜索对话';
      for (var i = 0; i < 25 && !focusedTrigger(); i++) {
        await t.sendKeyEvent(LogicalKeyboardKey.tab);
        await t.pumpAndSettle();
      }
      expect(focusedTrigger(), isTrue);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pumpAndSettle();
      expect(_editor, findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'HS-01 resizing a narrow desktop keeps the query and editor focused',
    (t) async {
      final f = Fixture();
      await io(t, () => ui.start(f, signedIn: false));
      await ui.mount(t, f, size: const Size(810, 730));
      await _openWithKey(t, TargetPlatform.macOS);
      await t.enterText(_editor, '保留查询');
      await t.binding.setSurfaceSize(const Size(1240, 820));
      await t.pumpAndSettle();
      final field = t.widget<EditableText>(_editor);
      expect(field.controller.text, '保留查询');
      expect(field.focusNode.hasFocus, isTrue);
      expect(t.takeException(), isNull);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(_popover, findsNothing);
      await t.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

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
      final hit = t.widget<AideaSearchResult>(_result('京都散步'));
      expect(hit.match?.allMatches(hit.title).single.group(0), '京都');
      expect(find.text('esc'), findsOneWidget);
      final title = find.descendant(
        of: _result('京都散步'),
        matching: find.text('京都散步'),
      );
      expect(t.widget<Text>(title).style?.fontWeight, FontWeight.w600);
      expect(t.widget<Text>(title).style?.color, t.element(title).colors.label);
      for (final label in ['全部', '任务', '成果物', '置顶']) {
        expect(find.widgetWithText(AideaChip, label), findsOneWidget);
      }
      await t.tap(find.widgetWithText(AideaChip, '置顶'));
      await t.pumpAndSettle();
      expect(_result('京都晚餐'), findsNothing);
      expect(_result('京都散步'), findsOneWidget);
      await t.enterText(_editor, '无匹配项');
      await t.pumpAndSettle();
      final empty = find.text('没有找到“无匹配项”');
      expect(empty, findsOneWidget);
      expect(
        t.widget<Text>(empty).style?.color,
        t.element(empty).colors.labelTertiary,
      );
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
      expect(t.widget<EditableText>(_editor).focusNode.hasFocus, isTrue);
      await t.enterText(_editor, '京都');
      t.view.physicalSize = const Size(1180, 820);
      await t.pumpAndSettle();
      expect(t.widget<EditableText>(_editor).controller.text, '京都');
      expect(t.widget<EditableText>(_editor).focusNode.hasFocus, isTrue);
      expect(t.takeException(), isNull);
      // Returning to portrait keeps the same route and enables the drawer
      // dismissal assertion below.
      t.view.physicalSize = const Size(820, 1180);
      await t.pumpAndSettle();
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
