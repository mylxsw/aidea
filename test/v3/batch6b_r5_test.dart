import 'dart:io';

import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/agent/projection.dart';
import 'package:askaide/v3/security/secret_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'artifact_review_test.dart' as review;
import 'batch6b_r1_test.dart' as r1;
import 'batch6b_r2_test.dart' as r2;
import 'fixture.dart';
import 'review_r2_test.dart' show io;
import 'review_regression_test.dart' as host;

final header = find.byType(AideaArtifactHeader);
AideaArtifactHeader current(WidgetTester t) =>
    t.widget<AideaArtifactHeader>(header);

Future<File> mount(WidgetTester t, List<String> bodies) async {
  final f = Fixture();
  late File file;
  late Conversation c;
  await io(t, () async {
    await host.start(f, signedIn: false);
    final id = await f.app.agent.create('设备报告');
    c = (await f.app.agent.open(id)).conversation;
    file = File('${f.work.path}/report.md')..writeAsStringSync(bodies.last);
  });
  await host.mount(t, f);
  c.accept({
    'type': 'runStarted',
    'runId': 'r',
    'message': '更新报告\n工作区附件：["report.md"]',
  }, official: true);
  for (final (i, body) in bodies.indexed) {
    c.accept({
      'type': 'modelResponded',
      'runId': 'r',
      'attemptId': 'a$i',
    }, official: true);
    review.write(c, i, body);
  }
  c.accept({
    'type': 'runFinished',
    'status': 'completed',
    'runId': 'r',
    'answer': '已完成',
  }, official: true);
  await t.pumpAndSettle();
  expect(c.versions('report.md').map((v) => v.body), bodies);
  return file;
}

Future<void> open(WidgetTester t, Finder target) async {
  await t.ensureVisible(target);
  await t.pumpAndSettle();
  expect(target.hitTestable(), findsOneWidget);
  await io(t, () async {
    await t.tap(target);
    await t.pump();
  });
  await host.flush(t, () => header.evaluate().isNotEmpty);
}

Finder tab(String s) => find.descendant(of: header, matching: find.text(s));
const source = '# 出差笔记本对比\n\n${r1.laptops}';
const a =
    '# 设备报告 A\n\n| 型号 | 参考价 (¥) |\n| --- | ---: |\n| A-1 | 5299 |\n| A-2 | 7499 |';
const b =
    '# 设备报告 B\n\n| 型号 | 参考价 (¥) |\n| --- | ---: |\n| B-1 | 5999 |\n| B-2 | 6999 |';

void main() {
  final chip = find.widgetWithText(AideaAttachmentChip, 'report.md');
  final card = find.byType(AideaArtifactCard).last;
  for (final live in [false, true]) {
    testWidgets(
      'external B, then ${live ? "attachment" : "pinned card"} -> pinned A',
      (t) async {
        final file = await mount(t, [a]);
        await open(t, live ? chip : card);
        expect(current(t).subtitle, 'v1 · 磁盘内容与记录版本一致');
        file.writeAsStringSync(b, flush: true);
        await open(t, card);
        expect(file.readAsStringSync(), b);
        expect(current(t).title, '设备报告 A');
        final first = (current(t).subtitle, current(t).versions.join(','));

        await open(t, card);
        final second = (current(t).subtitle, current(t).versions.join(','));

        await open(t, chip);
        expect(current(t).title, '设备报告 B');

        await t.pumpWidget(const SizedBox());
        const target = ('v1 · 历史版本 · 与当前磁盘内容不同', 'v1,当前');
        expect([first, second], [target, target]);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  }

  for (final same in [true, false]) {
    testWidgets(
      'external A after opening v2, version strip ${same ? "v2" : "v1"}',
      (t) async {
        final file = await mount(t, [a, b]);
        await open(t, card);
        expect(current(t).subtitle, 'v2 · 磁盘内容与记录版本一致');
        file.writeAsStringSync(a, flush: true);
        await open(t, tab(same ? 'v2' : 'v1'));
        expect(file.readAsStringSync(), a);
        final result = (
          current(t).title,
          current(t).subtitle,
          current(t).versions.join(','),
        );

        await open(t, card);
        await open(t, card);

        await t.pumpWidget(const SizedBox());
        expect(
          result,
          same
              ? ('设备报告 B', 'v2 · 历史版本 · 与当前磁盘内容不同', 'v1,v2,当前')
              : ('设备报告 A', 'v1 · 磁盘内容与记录版本一致', 'v1,v2,当前'),
        );
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  }
  final platform = TargetPlatformVariant.only(TargetPlatform.macOS);
  testWidgets('metric ordering, best row and unchanged copy and exports', (
    t,
  ) async {
    await mount(t, [source]);
    await open(t, find.byType(AideaArtifactCard));
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final copies = <String>[];
    final exports = <String, String>{};
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copies.add(call.arguments['text'] as String);
      }
      return null;
    });
    messenger.setMockMethodCallHandler(MacSecretStore.channel, (call) async {
      if (call.method == 'exportMarkdown') {
        exports[call.arguments['name'] as String] =
            call.arguments['body'] as String;
      }
      return true;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      messenger.setMockMethodCallHandler(MacSecretStore.channel, null);
    });
    await r2.tap(t, find.text('图表'));
    final rows = AideaTableData.fromMarkdown(source)!.rows.skip(1).toList();
    for (final (metric, order, label) in [
      ('续航 (小时)', [0, 1, 4, 2, 3], '18 小时'),
      ('重量 (kg)', [2, 1, 4, 0, 3], '0.98 kg'),
      ('参考价 (¥)', [3, 4, 0, 1, 2], '¥5,299'),
    ]) {
      await r2.tap(t, find.text(metric));
      final positions = order
          .map((i) => t.getTopLeft(find.text(rows[i][0])).dy)
          .toList();
      expect(positions, orderedEquals([...positions]..sort()));
      expect(positions.toSet(), hasLength(5));
      final best = t.widget<Text>(find.text(label));
      expect(best.style!.fontWeight, FontWeight.w700);
      final winners = rows.where(
        (r) =>
            t.widget<Text>(find.text(r[0])).style!.fontWeight ==
            FontWeight.w700,
      );
      expect(winners.single[0], rows[order.first][0]);
    }
    await r2.tap(t, find.byTooltip('复制为 Markdown'));
    for (final fmt in ['CSV', 'Markdown']) {
      await r2.tap(t, find.byTooltip('导出'));
      await r2.tap(t, find.text('导出 $fmt'));
    }
    expect(copies, [source]);
    expect(exports['report.md'], source);
    final rawCsv = [
      '型号,重量 (kg),续航 (小时),接口,参考价 (¥)',
      'MacBook Air 13 M4,1.24,18,2×雷电 4 + MagSafe,7499',
      'ThinkPad X1 Carbon,1.09,15,2×雷电 4 + HDMI + USB-A,7999',
      '华为 MateBook X Pro,0.98,13,2×雷电 4,7999',
      '联想小新 Pro 14,1.46,12,全接口 + SD 读卡,5299',
      '华硕灵耀 14 Air,1.20,14,2×USB-C + HDMI,5999',
      '',
    ].join('\r\n');
    expect(exports['report.csv'], rawCsv);
    await t.pumpWidget(const SizedBox());
  }, variant: platform);

  testWidgets(
    'table recommendation remains stable while changing chart metric (gartTable)',
    (t) async {
      await mount(t, [source]);
      await open(t, find.byType(AideaArtifactCard));
      Set<int> recommendation() =>
          t.widget<AideaDataTable>(find.byType(AideaDataTable)).highlightedRows;
      final before = recommendation();
      expect(before, {0});

      await r2.tap(t, find.text('图表'));
      await r2.tap(t, find.text('参考价 (¥)'));

      await r2.tap(t, find.text('表格'));
      final after = recommendation();

      await r2.tap(t, find.text('图表'));
      expect(find.text('¥5,299'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      expect(after, before);
    },
    variant: platform,
  );
}
