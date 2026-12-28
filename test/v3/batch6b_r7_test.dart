import 'dart:convert';
import 'dart:io';

import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/agent/projection.dart';
import 'package:askaide/v3/ui/desktop.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'artifact_review_test.dart' as review;
import 'batch6b_r1_test.dart' as r1;
import 'batch6b_r2_test.dart' as r2;
import 'batch6b_r5_test.dart' as r5;
import 'fixture.dart';
import 'review_r2_test.dart' show io;
import 'review_regression_test.dart' as host;

final platform = TargetPlatformVariant.only(TargetPlatform.macOS);

Future<File> start(
  WidgetTester t,
  List<String> versions, {
  bool light = false,
  String path = 'report.md',
}) async {
  final f = Fixture();
  late Conversation c;
  late File file;
  await io(t, () async {
    await host.start(f, signedIn: false);
    final id = await f.app.agent.create('成果物版本复核');
    c = (await f.app.agent.open(id)).conversation;
    file = File('${f.work.path}/$path')..writeAsStringSync(versions.last);
  });
  await t.binding.setSurfaceSize(const Size(1240, 820));
  addTearDown(() => t.binding.setSurfaceSize(null));
  await io(
    t,
    () async => t.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AideaThemeData(
          brightness: light ? Brightness.light : Brightness.dark,
          density: AideaDensity.pointer,
        ).toMaterialTheme(),
        home: Desktop(f.app),
      ),
    ),
  );
  await host.flush(t, () => find.byType(AideaEmptyState).evaluate().isEmpty);
  c.accept({
    'type': 'runStarted',
    'runId': 'r',
    'message': '更新报告\n工作区附件：["$path"]',
  }, official: true);
  for (final (i, body) in versions.indexed) {
    c.accept({
      'type': 'modelResponded',
      'runId': 'r',
      'attemptId': 'a$i',
    }, official: true);
    c.accept({
      'type': 'toolFinished',
      'runId': 'r',
      'toolCallId': 'w$i',
      'name': 'write_file',
      'arguments': {'path': path, 'content': body},
      'result': {
        'status': 'ok',
        'version': sha256.convert(utf8.encode(body)).toString(),
      },
    }, official: true);
  }
  c.accept({
    'type': 'runFinished',
    'runId': 'r',
    'answer': '更新完成',
    'status': 'completed',
  }, official: true);
  await t.pumpAndSettle();
  expect(c.versions(path).map((v) => v.body), versions);
  return file;
}

void main() {
  final live = find.widgetWithText(AideaAttachmentChip, 'report.md');
  final card = find.byType(AideaArtifactCard).last;
  for (final route in ['card', 'tab', 'retap', 'pin-then-live']) {
    testWidgets('unchanged disk B, same displayed v2 via $route', (t) async {
      final a = '# 报告 A\n\n${r2.data("A", 31)}';
      final b = '# 报告 B\n\n${r2.data("B", 31)}';
      final file = await start(t, [a, b]);
      await r5.open(t, route == 'pin-then-live' ? card : live);
      await r2.tap(t, find.byTooltip('下一页'));
      await r2.tap(t, find.text('图表'));
      await r2.tap(t, find.text('参考价 (¥)'));
      expect(find.text('B-31'), findsOneWidget);
      expect(r5.current(t).version, 'v2');

      await r5.open(t, switch (route) {
        'card' => card,
        'tab' => r5.tab('v2'),
        _ => live,
      });
      expect(file.readAsStringSync(), b);
      expect(r5.current(t).version, 'v2');
      expect(r5.current(t).subtitle, 'v2 · 磁盘内容与记录版本一致');

      final result = [
        find.text('2 / 2').evaluate().isNotEmpty,
        find.text('B-31').evaluate().isNotEmpty,
        find.text('参考价 (¥) · 越低越好').evaluate().isNotEmpty,
        find.text('B-1').evaluate().isNotEmpty,
      ];
      expect(result, [true, true, true, false]);
      if (route == 'pin-then-live') {
        file.writeAsStringSync(a, flush: true);
        await r5.open(t, live);
        expect(r5.current(t).version, '当前');
        expect(find.text('A-1'), findsOneWidget);
        expect(find.text('B-31'), findsNothing);
      }
      await t.pumpWidget(const SizedBox());
    }, variant: platform);
  }
  testWidgets('external save then pin v2 and return to current', (t) async {
    final a = '# 报告 A\n\n${r2.data("A", 31)}';
    final b = '# 报告 B\n\n${r2.data("B", 31)}';
    final file = await start(t, [a, b]);
    await r5.open(t, live);
    await r2.tap(t, find.byTooltip('下一页'));
    await r2.tap(t, find.text('图表'));
    await r2.tap(t, find.text('参考价 (¥)'));
    file.writeAsStringSync(a, flush: true);
    await r5.open(t, r5.tab('v2'));
    expect(r5.current(t).version, 'v2');
    expect(find.text('B-31'), findsOneWidget);

    await r5.open(t, r5.tab('当前'));
    expect(r5.current(t).version, '当前');
    expect(find.text('A-1'), findsOneWidget);
    expect(find.text('B-31'), findsNothing);

    await t.pumpWidget(const SizedBox());
  }, variant: platform);
  testWidgets(
    'resizing the inspector preserves price selection and detected metrics',
    (t) async {
      await start(t, ['# 出差笔记本对比\n\n${r1.laptops}']);
      await review.openCard(t);
      await r2.tap(t, find.text('图表'));
      await r2.tap(t, find.text('参考价 (¥)'));
      final handle = find
          .descendant(
            of: find.byType(AideaSplitPane),
            matching: find.byWidgetPredicate(
              (w) => w is GestureDetector && w.onHorizontalDragUpdate != null,
            ),
          )
          .last;
      for (final delta in [0, 200, 160]) {
        if (delta > 0) {
          await t.drag(handle, Offset(delta.toDouble(), 0));
          await t.pumpAndSettle();
        }
        final labels = t
            .widgetList<AideaArtifactMetricChip>(
              find.byType(AideaArtifactMetricChip),
            )
            .map((c) => c.label);
        expect(labels, ['续航 (小时)', '重量 (kg)', '参考价 (¥)']);
        expect(find.text('参考价 (¥) · 越低越好'), findsOneWidget);
        expect(find.text('最低已标出'), findsOneWidget);
        expect(find.textContaining('自动识别出 3 个数值列'), findsOneWidget);
        expect(t.takeException(), isNull);
      }
      await t.pumpWidget(const SizedBox());
    },
    variant: platform,
  );
}
