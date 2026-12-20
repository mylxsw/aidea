import 'dart:io';

import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/capabilities/config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';
import 'independent_905_review_test.dart' show open, tap;
import 'review_r2_test.dart' show io, press;
import 'review_regression_test.dart' as ui;

SkillDraft _document(List<String> tags) => SkillDraft(
  'review',
  tags,
  ['阅读条款', '列出风险：付款、续约'],
  {'read_file'},
  summary: '说明与短语分别保存',
);

Future<void> _view(WidgetTester t, String name) async {
  final row = find.widgetWithText(AideaButtonListItem, name);
  await ui.flush(t, () => row.evaluate().isNotEmpty);
  await t.ensureVisible(row);
  await t.pumpAndSettle();
  await t.tap(row);
  await t.pumpAndSettle();
  await ui.flush(
    t,
    () =>
        find.text('编辑 Skill').evaluate().isNotEmpty ||
        find.text('复制并修改').evaluate().isNotEmpty,
  );
}

Future<void> _pending(WidgetTester t, String value) async {
  await t.enterText(
    find.byWidgetPredicate(
      (w) => w is AideaTextField && w.placeholder == '输入说法，回车添加',
    ),
    value,
  );
  await t.pumpAndSettle();
}

void main() {
  for (final editing in [false, true]) {
    testWidgets(
      'preview and saved triggers have first occurrence order, editing=$editing',
      (t) async {
        final f = Fixture();
        await io(t, () => ui.start(f, signedIn: false));
        await open(t, f, 'Skills');
        await tap(t, '新建 Skill');
        await tap(t, '读论文模板');
        if (editing) {
          await press(t, '保存');
          await _view(t, 'read-paper');
        }
        await _pending(t, ' 另一种说法 ');
        await t.testTextInput.receiveAction(TextInputAction.done);
        await t.pumpAndSettle();
        await _pending(t, ' 帮我读这篇论文 ');
        await tap(t, 'SKILL.md');
        final preview = t
            .widget<SelectableText>(find.byType(SelectableText).last)
            .data!;
        expect(preview, contains('triggers: ["帮我读这篇论文","另一种说法"]'));
        await press(t, '保存');
        await _view(t, 'read-paper');
        expect(find.text('编辑 Skill'), findsOneWidget);
        await io(t, () async {
          final file = File(
            '${f.work.path}/.agents/skills/read-paper/SKILL.md',
          );
          expect(await file.readAsString(), preview);
        });
        await t.pumpWidget(const SizedBox());
      },
    );
  }
  for (final mode in ['recover', 'concurrent', 'external', 'unrecognized']) {
    testWidgets('duplicate trigger recovery respects $mode document', (
      t,
    ) async {
      final f = Fixture();
      late File file;
      final initial =
          _document(['乙', '甲、丙', '乙']).markdown +
          (mode == 'unrecognized' ? '## 附加正文\n' : '');
      await io(t, () async {
        await ui.start(f, signedIn: false);
        final root = mode == 'external' ? f.root : f.work;
        file = File('${root.path}/.agents/skills/review/SKILL.md');
        await file.parent.create(recursive: true);
        await file.writeAsString(initial);
      });
      await open(t, f, 'Skills');
      await _view(t, 'review');
      if (mode == 'external' || mode == 'unrecognized') {
        expect(find.text('保存'), findsNothing);
        await tap(t, '复制并修改');
        expect(find.text('保存'), findsOneWidget);
        await tap(t, '取消');
        expect(file.readAsStringSync(), initial);
      } else {
        expect(find.text('编辑 Skill'), findsOneWidget);
        await tap(t, '取消');
        expect(file.readAsStringSync(), initial);
        await _view(t, 'review');
        if (mode == 'concurrent') {
          final changed = '$initial并发补充\n';
          await io(t, () async {
            await file.writeAsString(changed);
          });
          await press(t, '保存');
          await ui.flush(
            t,
            () => find.text('文件已变化，请重新打开').evaluate().isNotEmpty,
          );
          expect(file.readAsStringSync(), changed);
        } else {
          await press(t, '保存');
          await _view(t, 'review');
          expect(file.readAsStringSync(), _document(['乙', '甲、丙']).markdown);
          expect(find.text('编辑 Skill'), findsOneWidget);
        }
      }
      await t.pumpWidget(const SizedBox());
    });
  }
}
