// GUL-907 R1 independent review cases and regression checks.
import 'dart:io';

import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/agent/projection.dart';
import 'package:askaide/v3/agent/session.dart';
import 'package:askaide/v3/ui/desktop.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';

import 'artifact_review_test.dart' as review;
import 'fixture.dart';
import 'review_r2_test.dart' show io;
import 'review_regression_test.dart' as ui;
import 'session_test.dart' show reply;

const laptops = '''
| 型号 | 重量 (kg) | 续航 (小时) | 接口 | 参考价 (¥) |
|---|---:|---:|---|---:|
| MacBook Air 13 M4 | 1.24 | 18 | 2×雷电 4 + MagSafe | 7499 |
| ThinkPad X1 Carbon | 1.09 | 15 | 2×雷电 4 + HDMI + USB-A | 7999 |
| 华为 MateBook X Pro | 0.98 | 13 | 2×雷电 4 | 7999 |
| 联想小新 Pro 14 | 1.46 | 12 | 全接口 + SD 读卡 | 5299 |
| 华硕灵耀 14 Air | 1.20 | 14 | 2×USB-C + HDMI | 5999 |
''';

Future<void> preview(WidgetTester t, String src) async {
  await review.setup(t, [src], src);
  await review.openCard(t);
}

void main() {
  test('built-in glob_files gets its own display name', () {
    expect(toolDisplayName('glob_files'), isNot(toolDisplayName(null)));
  });
  testWidgets('skip-only group does not report a user denial', (t) async {
    final f = Fixture();
    late Conversation c;
    await io(t, () async {
      await ui.start(f, signedIn: false);
      final id = await f.app.agent.create('整理照片');
      c = (await f.app.agent.open(id)).conversation;
    });
    await ui.mount(t, f);
    c.accept({
      'type': 'runStarted',
      'runId': 'test',
      'message': '请整理照片',
    }, official: false);
    c.accept({
      'type': 'toolFinished',
      'runId': 'test',
      'name': 'run_command',
      'toolCallId': 'call',
      'result': {'status': 'skipped', 'reason': '没有待处理的照片'},
    }, official: false);
    c.accept({
      'type': 'runFinished',
      'runId': 'test',
      'answer': '没有待处理的照片',
      'status': 'completed',
    }, official: false);
    await t.pumpAndSettle();
    final task = find.byType(AideaTaskCard);
    final card = t.widget<AideaTaskCard>(task);
    expect(card.status, AideaTaskStatus.done);
    expect(
      card.steps.singleWhere((step) => step.tool == 'run_command').status,
      AideaTaskStatus.skipped,
    );
    expect(taskSucceeded(c, 'test'), isFalse);
    await t.tap(find.descendant(of: task, matching: find.text(card.title)));
    await t.pumpAndSettle();
    expect(find.text('已跳过 · 没有待处理的照片'), findsOneWidget);
    final wrong = find.textContaining('已拒绝').evaluate().isNotEmpty;
    await t.pumpWidget(const SizedBox());
    expect(wrong, isFalse);
  });

  testWidgets('the prototype price metric prefers 5299', (t) async {
    await preview(t, laptops);
    expect(
      t.widget<AideaDataTable>(find.byType(AideaDataTable)).highlightedRows,
      {0},
    );
    expect(
      find.descendant(
        of: find.byType(AideaDataTable),
        matching: find.text('推荐'),
      ),
      findsOneWidget,
    );
    await t.tap(find.text('图表'));
    await t.pumpAndSettle();
    expect(
      t.widgetList<Text>(find.byType(Text)).map((w) => w.data),
      containsAllInOrder(['MacBook Air 13 M4', '联想小新 Pro 14']),
    );
    await t.tap(find.text('参考价 (¥)'));
    await t.pumpAndSettle();
    // The chart identifies the winning value only by emphasis.
    final winners = t
        .widgetList<Text>(
          find.byWidgetPredicate(
            (w) =>
                w is Text &&
                w.style?.fontWeight == FontWeight.w700 &&
                {'¥5,299', '¥7,499', '¥7,999', '¥5,999'}.contains(w.data),
          ),
        )
        .map((w) => w.data)
        .toList();
    final min = find.textContaining('· 越低越好').evaluate().isNotEmpty;
    final ranked = [
      '联想小新 Pro 14',
      '华硕灵耀 14 Air',
      'MacBook Air 13 M4',
      'ThinkPad X1 Carbon',
      '华为 MateBook X Pro',
    ];
    final names = t
        .widgetList<Text>(find.byType(Text))
        .map((w) => w.data)
        .where(ranked.contains);
    expect(names, ranked);
    await t.pumpWidget(const SizedBox());
    expect([min, ...winners], [true, '¥5,299']);
  });

  for (final intro in [false, true]) {
    testWidgets('mouse quote on table cell, intro=$intro', (t) async {
      const data =
          '| Model | Sales |\n| --- | --- |\n| first device | 10 |\n| second | 5 |';
      await preview(t, intro ? 'Report\n\n$data' : data);
      AideaComposer editor() =>
          t.widget<AideaComposer>(find.byType(AideaComposer));
      editor().controller!.text = '草稿';
      await t.pumpAndSettle();
      final cell = find.descendant(
        of: find.byType(AideaDataTable),
        matching: find.byWidgetPredicate(
          (w) => w is RichText && w.text.toPlainText() == 'first device',
        ),
      );
      final para = t.renderObject<RenderParagraph>(cell);
      final rect = para
          .getBoxesForSelection(
            const TextSelection(baseOffset: 0, extentOffset: 5),
          )
          .first
          .toRect()
          .shift(t.getTopLeft(cell));
      final drag = await t.startGesture(
        rect.centerLeft + const Offset(1, 0),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveTo(rect.centerRight - const Offset(1, 0));
      await t.pump();
      await drag.up();
      await t.pumpAndSettle();
      final action = find.text('引用追问');
      if (action.evaluate().isNotEmpty) {
        await t.tap(action);
        await t.pumpAndSettle();
      }
      final state = [editor().quote, editor().controller!.text];
      await t.pumpWidget(const SizedBox());
      expect(state, ['first', '草稿']);
    });
  }

  testWidgets('a valid heading after a table stays visible', (t) async {
    await preview(t, '# 设备对比\n\n$laptops\n# 补充说明\n');
    final shown = find.text('补充说明').evaluate().isNotEmpty;
    await t.pumpWidget(const SizedBox());
    expect(shown, isTrue);
  });

  testWidgets('long shell input remains folded in the whole pending card', (
    t,
  ) async {
    final f = Fixture();
    late String id;
    late AgentSession session;
    final command = "printf '%s' '${'demo ' * 240}END_MARKER'";
    await io(t, () async {
      await ui.start(f);
      await f.app.models.refreshCatalog();
      id = await f.app.agent.create('命令预览');
      session = await f.app.agent.open(id);
      var sent = false;
      f.server.listen((r) async {
        await r.drain<void>();
        final first = !sent;
        sent = true;
        await reply(
          r.response,
          tool: first ? 'run_shell' : null,
          args: {'command': command},
        );
      });
    });
    await ui.mount(t, f);
    bool complete = false;
    await io(t, () async {
      HttpOverrides.runWithHttpOverrides(() {
        f.app.agent.send(id, '预览命令').then((_) => complete = true);
      }, ui.LocalHttp());
    });
    final card = find.byType(AideaConfirmCard);
    await ui.flush(
      t,
      () => session.approvals.isNotEmpty && card.evaluate().isNotEmpty,
    );
    final scope = t.widget<AideaConfirmCard>(card).details['本会话放行范围'];
    final toggle = find.text('展开完整命令').evaluate().isNotEmpty;
    expect(
      session.approvals.single.proposal['offeredScope']['command'],
      command,
    );
    final expandScope = find.text('展开完整放行范围');
    await t.ensureVisible(expandScope);
    await t.pumpAndSettle();
    await t.tap(expandScope);
    await t.pumpAndSettle();
    expect(
      find.byWidgetPredicate(
        (w) => w is SelectableText && (w.data?.contains('END_MARKER') ?? false),
      ),
      findsOneWidget,
    );
    session.decide(session.approvals.single, Decision.deny);
    await ui.flush(t, () => complete);
    await t.pumpWidget(const SizedBox());
    expect(toggle, isTrue);
    expect(scope, isNotNull);
    expect(scope!.contains('END_MARKER'), isFalse);
  });

  testWidgets('external workspace link cannot open or export code', (t) async {
    final f = Fixture();
    late Conversation c;
    await io(t, () async {
      await ui.start(f, signedIn: false);
      final id = await f.app.agent.create('代码');
      c = (await f.app.agent.open(id)).conversation;
      final outside = File('${f.root.path}/outside.py')
        ..writeAsStringSync('print(42)');
      Link('${f.work.path}/test.py').createSync(outside.path);
    });
    await ui.mount(t, f);
    c.accept({
      'type': 'runStarted',
      'runId': 'x',
      'message': '查看\n工作区附件：["test.py"]',
    }, official: false);
    c.accept({
      'type': 'runFinished',
      'runId': 'x',
      'status': 'completed',
      'answer': '完成',
    }, official: false);
    await t.pumpAndSettle();
    await io(t, () async {
      await t.tap(find.widgetWithText(AideaAttachmentChip, 'test.py'));
      await t.pump();
    });
    await ui.flush(
      t,
      () => find.byType(AideaArtifactHeader).evaluate().isNotEmpty,
    );
    final header = t.widget<AideaArtifactHeader>(
      find.byType(AideaArtifactHeader),
    );
    expect(header.subtitle, contains('无法打开文件'));
    expect(header.onExport, isNull);
    expect(header.exportFormats, isEmpty);
    expect(header.onCopyMarkdown, isNull);
    expect(find.byType(AideaCodeBlock), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('31 rows can reach the last page after scrolling down', (
    t,
  ) async {
    final rows = List.generate(31, (i) => '| item$i | $i |').join('\n');
    await preview(t, '| Name | Count |\n|---|---:|\n$rows');
    final next = find.byTooltip('下一页');
    await t.ensureVisible(next);
    await t.pumpAndSettle();
    expect(next.hitTestable(), findsOneWidget);
    expect(find.text('1 / 2'), findsOneWidget);
    await t.tap(next);
    await t.pumpAndSettle();
    final table = t.widget<AideaDataTable>(find.byType(AideaDataTable));
    final lastPage = find.text('2 / 2').evaluate().isNotEmpty;
    final lastRow = find.text('item30').evaluate().isNotEmpty;
    await t.tap(find.text('图表'));
    await t.pumpAndSettle();
    expect(find.text('2 / 2'), findsOneWidget);
    await t.tap(find.text('表格'));
    await t.pumpAndSettle();
    expect(t.widget<AideaDataTable>(find.byType(AideaDataTable)).startRow, 30);
    await t.pumpWidget(const SizedBox());
    expect([table.startRow, lastPage, lastRow], [30, true, true]);
  });

  testWidgets('signed extremes, zero and version switch', (t) async {
    const src =
        '| Name | Value | Zero |\n|---|---:|---:|\n| A | -1e308 | 0 |\n| B | 1e308 | 0 |';
    await review.setup(t, [laptops, src], src);
    await review.openCard(t);
    AideaDataTable table() =>
        t.widget<AideaDataTable>(find.byType(AideaDataTable));
    expect(table().data.metrics[1], [-1e308, 1e308]);
    expect(table().highlightedRows, {1});
    await t.tap(find.text('图表'));
    await t.pumpAndSettle();
    await t.tap(find.text('Zero'));
    await t.pumpAndSettle();
    expect(find.text('B'), findsOneWidget);
    expect(t.takeException(), isNull);
    await review.selectVersion(t, 'v1');
    expect(table().startRow, 0);
    expect(table().highlightedRows, {0});
    await t.pumpWidget(const SizedBox());
  });
  test(
    'unit mixing, malformed CSV and numeric overflow do not become valid series',
    () {
      expect(
        parseArtifactTable('a.csv', 'item,n\nx,1e999\ny,2')!.metrics,
        isEmpty,
      );
      expect(
        parseArtifactTable('a.csv', 'item,n\nx,1 kg\ny,2 g')!.metrics,
        isEmpty,
      );
      expect(parseArtifactTable('a.csv', 'item,n\nx,"non-closed'), isNull);
      expect(
        AideaTableData.fromMarkdown('设备对比\n========\n\n$laptops')!.title,
        '设备对比',
      );
      expect(
        parseArtifactTable('a.csv', 'item,n\nx,−2.2%\ny,0.3％')!.metrics[1],
        [-2.2, 0.3],
      );
    },
  );
}
