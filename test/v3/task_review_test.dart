import 'dart:async';
import 'dart:io';

import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/ui/desktop.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';
import 'gul943_touch_test.dart' as phone;
import 'review_r2_test.dart' show io;
import 'review_regression_test.dart' as ui;
import 'session_test.dart' show reply;

void main() {
  test(
    'thread dates distinguish today, yesterday and older dates across a year boundary',
    () {
      final now = DateTime(2026, 1, 1, 10);
      expect(threadDateLabel(DateTime(2026, 1, 1, 9, 5), now: now), '今天 09:05');
      expect(
        threadDateLabel(DateTime(2025, 12, 31, 23, 8), now: now),
        '昨天 23:08',
      );
      expect(threadDateLabel(DateTime(2025, 12, 30, 23, 8), now: now), '12/30');
    },
  );

  testWidgets(
    'phone tasks stay compact, expose secondary actions and do not imply a weekly schedule',
    (t) async {
      final f = Fixture(mobile: true);
      late String id;
      await io(t, () async {
        await phone.startPhone(f);
        f.server.listen((request) async {
          await request.drain<void>();
          await reply(request.response);
        });
        id = await f.app.agent.create('整理周报');
        expect((await f.app.agent.send(id, '提炼本周进展'))?.status, 'completed');
      });
      await phone.mount(t, f, width: 320);
      final messages = find.byWidgetPredicate(
        (w) =>
            w is ListView &&
            w.padding is EdgeInsets &&
            (w.padding as EdgeInsets).left == 18,
      );
      expect(messages, findsOneWidget);
      final padding = t.widget<ListView>(messages).padding! as EdgeInsets;
      final media = MediaQuery.paddingOf(t.element(messages));
      expect(padding.right, 18);
      expect(padding.top, media.top);
      expect(padding.bottom, media.bottom);
      await phone.openDrawer(t);
      await io(t, () => t.tap(find.widgetWithText(AideaNavItem, '任务')));
      await ui.flush(
        t,
        () => find.byType(AideaTaskListItem).evaluate().isNotEmpty,
      );
      expect(find.byType(AideaTaskCard), findsNothing);
      expect(find.text('每周一 09:00 提醒'), findsNothing);
      expect(f.app.agent.sessions.single.weekly, isNull);
      final title = find.byWidgetPredicate(
        (w) => w is Text && w.data == '任务' && w.style?.fontSize == 32,
      );
      expect(title, findsOneWidget);
      expect(t.getTopLeft(title).dy, 112);
      final taskList = find.ancestor(
        of: title,
        matching: find.byType(ListView),
      );
      expect((t.widget<ListView>(taskList).padding! as EdgeInsets).top, 112);
      expect(
        t.getSize(find.byType(AideaSegmentedControl<String>)).width,
        closeTo(288, .1),
      );
      final item = find.byType(AideaTaskListItem);
      expect(t.getSize(item).height, lessThan(140));
      expect(
        t.getCenter(find.text('查看')).dy,
        closeTo(t.getCenter(item).dy, .1),
      );
      await t.tap(find.byTooltip('任务操作'));
      await t.pumpAndSettle();
      expect(find.text('步骤明细'), findsOneWidget);
      expect(find.text('生成回复'), findsOneWidget);
      expect(find.text('每周一 09:00 提醒'), findsOneWidget);
      await io(t, () => t.tap(find.text('每周一 09:00 提醒')));
      await ui.flush(t, () => f.app.agent.sessions.single.weekly != null);
      expect(f.app.agent.selected, id);
      expect(f.app.agent.sessions.single.weekly!.next.weekday, DateTime.monday);
      expect(f.app.agent.sessions.single.weekly!.next.hour, 9);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'full tasks include unopened history after restart, quick tasks show the same completed steps and timings',
    (t) async {
      final f = Fixture();
      late String old, selected;
      await io(t, () async {
        await ui.start(f);
        f.server.listen((request) async {
          await request.drain<void>();
          await reply(request.response);
        });
        old = await f.app.agent.create('Earlier');
        for (final prompt in ['First task', 'Second task']) {
          expect((await f.app.agent.send(old, prompt))?.status, 'completed');
        }
        selected = await f.app.agent.create('Other');
        await f.app.dispose();
        await f.boot();
      });
      await ui.mount(t, f);
      expect(f.app.agent.loaded(old), isNull);
      await t.tap(find.text('新对话'));
      await t.pumpAndSettle();
      expect(find.byTooltip('检视面板'), findsNothing);
      expect(
        find.descendant(
          of: find.byType(AideaFloatingToolbar),
          matching: find.byTooltip('更多'),
        ),
        findsNothing,
      );
      Future<void> navigate(Finder button) async {
        await io(t, () async {
          await t.tap(button);
          await t.pump();
        });
        await ui.flush(t, () => find.text('正在读取任务…').evaluate().isEmpty);
      }

      final searchTrigger = find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.label == '搜索对话',
      );
      await t.tap(searchTrigger);
      await t.pumpAndSettle();
      final search = find.descendant(
        of: find.byType(AideaPopover),
        matching: find.byType(EditableText),
      );
      await t.enterText(search, 'Second');
      await ui.flush(t, () => find.text('Second task').evaluate().isNotEmpty);
      final result = t.widget<AideaButtonListItem>(
        find.descendant(
          of: find.byType(AideaPopover),
          matching: find.widgetWithText(AideaButtonListItem, 'Earlier'),
        ),
      );
      expect(
        (result.subtitleSpan! as TextSpan).children!.whereType<TextSpan>().any(
          (span) =>
              span.text == 'Second' && span.style?.backgroundColor != null,
        ),
        isTrue,
      );
      expect(f.app.agent.loaded(old), isNull);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      await navigate(find.byTooltip('任务'));
      expect(find.text('Second task'), findsOneWidget);
      List<String> summaries() => t
          .widgetList<Text>(find.textContaining('已完成 · 1 步 ·'))
          .map((v) => v.data ?? v.textSpan!.toPlainText())
          .toList();
      final quick = summaries();
      expect(quick, hasLength(2));
      expect(quick.join(), isNot(contains('耗时未记录')));
      expect(find.textContaining('Earlier · 第'), findsNWidgets(2));
      await t.tap(find.text('步骤明细').first);
      await t.pumpAndSettle();
      expect(find.text('生成回复'), findsOneWidget);
      await navigate(find.text('查看全部'));
      expect(find.byType(AideaComposer), findsNothing);
      expect(summaries(), quick);
      expect(find.text('First task'), findsOneWidget);
      expect(find.text('Second task'), findsOneWidget);
      expect(find.text('步骤明细'), findsNWidgets(2));
      await t.tap(find.text('步骤明细').first);
      await t.pumpAndSettle();
      expect(find.text('生成回复'), findsOneWidget);
      await t.tap(find.text('步骤明细').first);
      await t.pumpAndSettle();
      expect(f.app.agent.selected, selected);
      expect(f.app.agent.loaded(old), isNull);
      await t.tap(find.text('需确认'));
      await t.pumpAndSettle();
      expect(find.text('没有符合条件的任务'), findsOneWidget);
      await t.tap(find.text('新对话'));
      await t.pumpAndSettle();
      await navigate(find.widgetWithText(AideaNavItem, '任务'));
      expect(find.text('First task'), findsOneWidget);
      final view = find.widgetWithText(AideaButton, '查看');
      expect(view, findsNWidgets(2));
      await io(t, () => t.tap(view.first));
      await ui.flush(t, () => f.app.agent.selected == old);
      expect(find.byType(AideaComposer), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Choosing a paused task from the archive reveals its selected conversation',
    (t) async {
      final f = Fixture();
      late String id, archivedId;
      await io(t, () async {
        await ui.start(f);
        archivedId = await f.app.agent.create('Unrelated');
        await f.app.agent.edit(archivedId, archived: true);
        id = await f.app.agent.create('Pending');
        f.server.listen((r) async {
          await r.drain<void>();
          await reply(
            r.response,
            tool: 'ask_user',
            args: {
              'question': 'Select one',
              'allowFreeText': false,
              'options': [
                for (final o in ['red', 'blue']) {'id': o, 'label': o},
              ],
            },
          );
        });
        expect((await f.app.agent.send(id, 'choose'))?.status, 'paused');
      });
      await ui.mount(t, f);
      await t.tap(find.text('新对话'));
      await t.pumpAndSettle();
      await t.tap(find.text('已归档'));
      await t.pumpAndSettle();
      expect(find.text('Pending'), findsNothing);
      final other = find.widgetWithText(AideaButtonListItem, 'Unrelated');
      // Intercept the task selection at the temporary write. Both failure and
      // a newer click on the archived row must preserve the archive filter.
      for (final supersede in [false, true]) {
        final chooseOther = t.widget<AideaButtonListItem>(other).onPressed!;
        await io(t, () async {
          final parent = Zone.current;
          await IOOverrides.runZoned(
            () => t.tap(find.byTooltip('任务')),
            createFile: (path) {
              if (path.contains('/index.json.') && path.endsWith('.tmp')) {
                if (!supersede) {
                  throw const FileSystemException('task index write failed');
                }
                parent.run(chooseOther);
              }
              return parent.run(() => File(path));
            },
          );
        });
        await t.pumpAndSettle();
        await io(t, () => t.tap(find.text('Pending')));
        await ui.flush(
          t,
          () => supersede
              ? f.app.agent.selected == archivedId
              : find.text('操作失败，请检查配置与权限').evaluate().isNotEmpty,
        );
        expect(
          t
              .widget<AideaNavItem>(find.widgetWithText(AideaNavItem, '已归档'))
              .selected,
          isTrue,
        );
        expect(t.widget<AideaButtonListItem>(other).selected, supersede);
        expect(find.text('Select one'), findsNothing);
      }

      await io(t, () => t.tap(find.byTooltip('任务')));
      await t.pumpAndSettle();
      expect(find.text('Pending'), findsOneWidget);
      await io(t, () => t.tap(find.text('Pending')));
      await ui.flush(t, () => find.text('Select one').evaluate().isNotEmpty);
      expect(f.app.agent.selected, id);
      final row = find.widgetWithText(AideaButtonListItem, 'Pending');
      expect(t.widget<AideaButtonListItem>(row).selected, isTrue);
      expect(find.text('Unrelated'), findsNothing);
      await t.pumpWidget(const SizedBox());
    },
  );
}
