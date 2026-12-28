import 'dart:convert';
import 'dart:io';

import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/agent/projection.dart';
import 'package:askaide/v3/security/secret_store.dart';
import 'package:askaide/v3/ui/desktop.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
  for (final route in ['card', 'live', 'live-then-card', 'live-retap']) {
    testWidgets('v2 selection after external save via $route', (t) async {
      final a = '# 报告 A\n\n${r2.data("A", 31)}';
      final b = '# 报告 B\n\n${r2.data("B", 31)}';
      final file = await start(t, [a, b]);
      await r5.open(t, route == 'card' ? card : live);
      expect(r5.current(t).version, 'v2');
      await r2.tap(t, find.byTooltip('下一页'));
      await r2.tap(t, find.text('图表'));
      await r2.tap(t, find.text('参考价 (¥)'));
      expect(find.text('B-31'), findsOneWidget);
      file.writeAsStringSync(a, flush: true);
      await r5.open(t, switch (route) {
        'live-then-card' => card,
        'live-retap' => live,
        _ => r5.tab('v2'),
      });
      final h = r5.current(t);
      expect(file.readAsStringSync(), a);
      String? copy, export;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copy = call.arguments['text'] as String;
        }
        return null;
      });
      messenger.setMockMethodCallHandler(MacSecretStore.channel, (call) async {
        if (call.method == 'exportMarkdown') {
          export = call.arguments['body'] as String;
        }
        return true;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
        messenger.setMockMethodCallHandler(MacSecretStore.channel, null);
      });
      await r2.tap(t, find.byTooltip('复制为 Markdown'));
      await r2.tap(t, find.byTooltip('导出'));
      await r2.tap(t, find.text('导出 Markdown'));
      String src(String? v) => v == b
          ? 'B'
          : v == a
          ? 'A'
          : '?';
      final result = [
        h.version,
        h.title,
        h.subtitle,
        src(copy),
        src(export),
        find.text('2 / 2').evaluate().isNotEmpty,
        find.text('B-31').evaluate().isNotEmpty,
        find.textContaining('· 越低越好').evaluate().isNotEmpty,
      ];
      if (route == 'live') {
        await r5.open(t, r5.tab('当前'));
        expect(r5.current(t).title, '报告 A');
        expect(find.text('A-1'), findsOneWidget);
        expect(find.text('B-31'), findsNothing);
      }
      await t.pumpWidget(const SizedBox());
      if (route == 'live-retap') {
        expect(result, [
          '当前',
          '报告 A',
          '当前 · 文件已在磁盘上更改，以下为当前内容',
          'A',
          'A',
          false,
          false,
          false,
        ]);
      } else {
        expect(result.take(5), [
          'v2',
          '报告 B',
          'v2 · 历史版本 · 与当前磁盘内容不同',
          'B',
          'B',
        ]);
        if (route != 'live-then-card') {
          expect(result.skip(5), [true, true, true]);
        }
      }
    }, variant: platform);
  }
  for (final light in [false, true]) {
    testWidgets(
      'switching chart metrics preserves the table recommendation light=$light',
      (t) async {
        await start(t, ['# 出差笔记本对比\n\n${r1.laptops}'], light: light);
        await review.openCard(t);
        expect(find.text('5 行 · 5 列'), findsOneWidget);
        await r2.tap(t, find.text('图表'));
        await r2.tap(t, find.text('参考价 (¥)'));
        final chips = find.byType(AideaArtifactMetricChip);
        expect(chips, findsNWidgets(3));
        final last = chips.last;
        expect(t.widget<AideaArtifactMetricChip>(last).selected, isTrue);
        expect(find.text('参考价 (¥) · 越低越好'), findsOneWidget);
        expect(find.text('最低已标出'), findsOneWidget);
        await r2.tap(t, find.text('表格'));
        expect(
          t.widget<AideaDataTable>(find.byType(AideaDataTable)).highlightedRows,
          {0},
        );
        await r2.tap(t, find.text('图表'));
        expect(t.widget<AideaArtifactMetricChip>(last).selected, true);
        await t.pumpWidget(const SizedBox());
      },
      variant: platform,
    );
  }
  testWidgets('source preview reports its file name, language and line count', (
    t,
  ) async {
    final html = File('design/AIdea-V3-LiquidGlass.html').readAsStringSync();
    final src = html.split('const RENAME_PY=`')[1].split('`;').first;
    await start(t, [src], light: true, path: 'rename_photos.py');
    await review.openCard(t);
    final block = find.byType(AideaCodeBlock);
    final fn = find.descendant(
      of: block,
      matching: find.text('rename_photos.py'),
    );
    expect(fn, findsOneWidget);
    expect(find.text('Python · 52 行'), findsOneWidget);
    expect(t.widget<AideaCodeBlock>(block).source, src);
    await t.pumpWidget(const SizedBox());
  }, variant: platform);
}
