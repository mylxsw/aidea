import 'dart:async';
import 'dart:io';

import 'package:aidea_design/aidea_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';
import 'review_r2_test.dart' show io;
import 'review_regression_test.dart' as ui;
import 'session_test.dart' show reply;

void main() {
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
      final search = find.byWidgetPredicate(
        (w) => w is AideaTextField && w.placeholder == '搜索对话',
      );
      await t.enterText(search, 'unrelated');
      await t.pumpAndSettle();
      expect(find.text('Pending'), findsNothing);
      final other = find.widgetWithText(AideaButtonListItem, 'Unrelated');
      // Intercept the task selection at the temporary write. Both failure and
      // a newer click on the archived row must leave the filters intact.
      for (final supersede in [false, true]) {
        final chooseOther = t.widget<AideaButtonListItem>(other).onPressed!;
        await io(t, () async {
          final parent = Zone.current;
          await IOOverrides.runZoned(
            () => t.tap(find.text('任务')),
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
        expect(t.widget<AideaTextField>(search).controller!.text, 'unrelated');
        expect(
          t
              .widget<AideaNavItem>(find.widgetWithText(AideaNavItem, '已归档'))
              .selected,
          isTrue,
        );
        expect(t.widget<AideaButtonListItem>(other).selected, supersede);
        expect(find.text('Select one'), findsNothing);
      }

      await io(t, () => t.tap(find.text('任务')));
      await t.pumpAndSettle();
      expect(find.text('Pending'), findsOneWidget);
      await io(t, () => t.tap(find.text('Pending')));
      await ui.flush(t, () => find.text('Select one').evaluate().isNotEmpty);
      expect(f.app.agent.selected, id);
      expect(t.widget<AideaTextField>(search).controller!.text, isEmpty);
      final row = find.widgetWithText(AideaButtonListItem, 'Pending');
      expect(t.widget<AideaButtonListItem>(row).selected, isTrue);
      expect(find.text('Unrelated'), findsNothing);
      await t.pumpWidget(const SizedBox());
    },
  );
}
