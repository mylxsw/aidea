// GUL-911 R3 independent review cases and pinned-view regression.
import 'dart:io';

import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/agent/projection.dart';
import 'package:askaide/v3/capabilities/config.dart';
import 'package:askaide/v3/ui/desktop.dart' show Desktop, taskSteps;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'artifact_review_test.dart' as review;
import 'batch6b_r2_test.dart' as r2;
import 'fixture.dart';
import 'review_r2_test.dart' show io;
import 'review_regression_test.dart' as ui;
import 'session_test.dart' show reply;

void main() {
  testWidgets('a zero price ranks first in the thumbnail and the chart', (
    t,
  ) async {
    const src =
        '| 型号 | 参考价 (¥) |\n| --- | ---: |\n| A | 7999 |\n| B | 5299 |\n| C | 0 |';
    await review.setup(t, [src], src);
    final card = find.byType(AideaArtifactCard);
    final bars = t
        .widgetList<FractionallySizedBox>(
          find.descendant(
            of: card,
            matching: find.byType(FractionallySizedBox),
          ),
        )
        .where((e) => e.widthFactor != null)
        .toList();
    expect(bars.length, 3);
    // The thumbnail represents the ranked values only by their fractions.
    expect(bars.first.widthFactor, greaterThan(0));
    expect(bars.first.widthFactor, lessThan(bars[1].widthFactor!));
    expect(bars[1].widthFactor, lessThan(bars.last.widthFactor!));
    await review.openCard(t);
    // Recommendations use source indices, while the chart sorts by price.
    final table = t.widget<AideaDataTable>(find.byType(AideaDataTable));
    expect(table.highlightedRows, {2});
    expect(find.text('推荐'), findsOneWidget);
    await r2.tap(t, find.text('图表'));
    final prices = t
        .widgetList<Text>(find.byType(Text))
        .map((w) => w.data)
        .whereType<String>()
        .where((s) => s.startsWith('¥'));
    expect(prices, ['¥0', '¥5,299', '¥7,999']);
    expect(find.text('最低已标出'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('an open version must compare against the latest disk write', (
    t,
  ) async {
    final f = Fixture();
    late Conversation c;
    late File file;
    await io(t, () async {
      await ui.start(f, signedIn: false);
      final id = await f.app.agent.create('报告');
      c = (await f.app.agent.open(id)).conversation;
      file = File('${f.work.path}/report.md');
    });
    await ui.mount(t, f, size: const Size(1280, 800));
    c.accept({
      'type': 'runStarted',
      'runId': 'r',
      'message': '生成报告',
    }, official: true);
    void save(int i, String body) {
      file.writeAsStringSync(body);
      c.accept({
        'type': 'modelResponded',
        'runId': 'r',
        'attemptId': 'attempt$i',
      }, official: true);
      review.write(c, i, body);
    }

    save(1, '# 第一版');
    await t.pumpAndSettle();
    await review.openCard(t);
    final header = find.byType(AideaArtifactHeader);
    AideaArtifactHeader current() => t.widget<AideaArtifactHeader>(header);
    expect(current().subtitle, 'v1 · 磁盘内容与记录版本一致');
    await io(t, () async {
      save(2, '# 第二版');
      c.accept({
        'type': 'runFinished',
        'runId': 'r',
        'status': 'completed',
        'answer': '完成',
      }, official: true);
      await t.pump();
    });
    await ui.flush(
      t,
      () => header.evaluate().isNotEmpty && current().versions.contains('v2'),
    );
    expect(file.readAsStringSync(), '# 第二版');
    expect(current().version, 'v1');
    expect(find.text('第一版'), findsWidgets);
    final v1 = current().subtitle;
    final options = current().versions;
    await review.selectVersion(t, 'v2');
    final v2 = current().subtitle;
    expect(current().version, 'v2');
    await t.pumpWidget(const SizedBox());
    expect(
      [v1, v2, options],
      [
        'v1 · 历史版本 · 与当前磁盘内容不同',
        'v2 · 磁盘内容与记录版本一致',
        ['v1', 'v2'],
      ],
    );
  });
  testWidgets('the second write_file changes which version matches disk', (
    t,
  ) async {
    final f = Fixture();
    late String id;
    late File report;
    var requests = 0;
    await io(t, () async {
      await ui.start(f);
      await f.app.settings.save(approval: ApprovalMode.auto);
      id = await f.app.agent.create('版本确认');
      report = File('${f.work.path}/report.md');
      final session = await f.app.agent.open(id);
      f.server.listen((req) async {
        await req.drain<void>();
        final i = ++requests;
        await reply(
          req.response,
          tool: i.isOdd ? 'write_file' : null,
          args: {
            'path': 'report.md',
            'content': i == 1 ? '# First' : '# Second',
            if (i == 3)
              'expectedVersion': session.conversation
                  .versions('report.md')
                  .first
                  .hash,
          },
        );
      });
      expect((await f.app.agent.send(id, '生成报告'))?.status, 'completed');
      expect(report.readAsStringSync(), '# First');
    });
    await ui.mount(t, f, size: const Size(1280, 800));
    await review.openCard(t);
    final header = find.byType(AideaArtifactHeader);
    AideaArtifactHeader current() => t.widget<AideaArtifactHeader>(header);
    expect(current().subtitle, 'v1 · 磁盘内容与记录版本一致');
    await io(t, () async {
      expect((await f.app.agent.send(id, '更新报告'))?.status, 'completed');
      await t.pump();
    });
    expect(requests, 4);
    expect(report.readAsStringSync(), '# Second');
    await ui.flush(
      t,
      () => header.evaluate().isNotEmpty && current().versions.contains('v2'),
    );
    final v1 = current().subtitle;
    final options = current().versions;
    await review.selectVersion(t, 'v2');
    final v2 = current().subtitle;
    expect(current().version, 'v2');
    await t.pumpWidget(const SizedBox());
    expect(
      [v1, v2, options],
      [
        'v1 · 历史版本 · 与当前磁盘内容不同',
        'v2 · 磁盘内容与记录版本一致',
        ['v1', 'v2'],
      ],
    );
  });
  testWidgets('live attachment resets on v1 to v2, not on a panel toggle', (
    t,
  ) async {
    final f = Fixture();
    late Conversation c;
    late File file;
    await io(t, () async {
      await ui.start(f, signedIn: false);
      final id = await f.app.agent.create('报告');
      c = (await f.app.agent.open(id)).conversation;
      file = File('${f.work.path}/report.md');
    });
    await ui.mount(t, f, size: const Size(1280, 800));
    c.accept({
      'type': 'runStarted',
      'runId': 'r',
      'message': '更新\n工作区附件：["report.md"]',
    }, official: true);
    void save(int n, String name) {
      final body = r2.data(name, 31);
      file.writeAsStringSync(body);
      c.accept({
        'type': 'modelResponded',
        'runId': 'r',
        'attemptId': 'attempt$n',
      }, official: true);
      review.write(c, n, body);
    }

    save(1, 'A');
    await t.pumpAndSettle();
    final chip = find.widgetWithText(AideaAttachmentChip, 'report.md');
    await t.ensureVisible(chip);
    await t.pumpAndSettle();
    await io(t, () async {
      await t.tap(chip);
      await t.pump();
    });
    final header = find.byType(AideaArtifactHeader);
    AideaArtifactHeader current() => t.widget<AideaArtifactHeader>(header);
    await ui.flush(t, () => header.evaluate().isNotEmpty);
    expect(current().version, 'v1');
    await r2.pageTwo(t);
    final toggle = find.byTooltip('检视面板');
    await r2.tap(t, toggle);
    expect(header, findsNothing);
    await io(t, () async {
      await t.tap(toggle);
      await t.pump();
    });
    await ui.flush(t, () => header.evaluate().isNotEmpty);
    expect(current().version, 'v1');
    expect(find.text('2 / 2'), findsOneWidget);
    expect(find.textContaining('· 越低越好'), findsOneWidget);

    await io(t, () async {
      save(2, 'B');
      c.accept({
        'type': 'runFinished',
        'runId': 'r',
        'status': 'completed',
        'answer': '完成',
      }, official: true);
      await t.pump();
    });
    await ui.flush(
      t,
      () => header.evaluate().isNotEmpty && current().version == 'v2',
    );
    expect(current().subtitle, 'v2 · 磁盘内容与记录版本一致');
    final state = [
      t
          .widgetList<AideaDataTable>(find.byType(AideaDataTable))
          .firstOrNull
          ?.startRow,
      find.text('B-1').evaluate().length,
      find.text('B-31').evaluate().length,
      find.text('2 / 2').evaluate().length,
      find.textContaining('· 越低越好').evaluate().length,
    ];
    await t.pumpWidget(const SizedBox());
    expect(state, [0, 1, 0, 0, 0]);
  });

  testWidgets('repeat the selected card after hiding, then switch versions', (
    t,
  ) async {
    final body = r2.data('A', 31);
    await review.setup(t, [r2.data('older', 31), body], body);
    await review.openCard(t);
    await r2.pageTwo(t);
    await r2.tap(t, find.byTooltip('检视面板'));
    await review.openCard(t);
    expect(find.text('2 / 2'), findsOneWidget);
    expect(find.text('A-31'), findsOneWidget);
    expect(find.textContaining('· 越低越好'), findsOneWidget);
    await review.selectVersion(t, 'v1');
    expect(find.text('older-1'), findsOneWidget);
    expect(find.text('1 / 2'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('CRLF Markdown preserves indentation and copies code', (t) async {
    const src = '# Heading\r\n\r\n    one\r\n        two\r\n';
    await review.setup(t, [src], src);
    await review.openCard(t);
    final channel =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    String? value;
    channel.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') value = call.arguments['text'];
      return null;
    });
    addTearDown(
      () => channel.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await r2.tap(
      t,
      find.descendant(
        of: find.byType(AideaCodeBlock),
        matching: find.text('复制'),
      ),
    );
    expect(value, 'one\n    two');
    await t.pumpWidget(const SizedBox());
  });

  testWidgets(
    'ask_user keeps its ID, only the Chinese badge is shown before disclosure',
    (t) async {
      final step = taskSteps([
        TimelineEntry({
          'name': 'ask_user',
          'type': 'toolFinished',
          'toolCallId': 'a',
          'result': {'status': 'answered'},
        }),
      ], 'completed').single;
      expect(step.tool, 'ask_user');
      expect(step.toolLabel, '询问用户');
      expect(step.status, AideaTaskStatus.done);
      expect(step.description, contains('ask_user'));
      await t.pumpWidget(
        MaterialApp(
          theme: const AideaThemeData(
            density: AideaDensity.pointer,
          ).toMaterialTheme(),
          home: Scaffold(
            body: AideaTaskCard(
              title: '确认偏好',
              status: step.status,
              steps: [step],
              progress: 1,
              initiallyExpanded: true,
            ),
          ),
        ),
      );
      expect(find.textContaining('ask_user'), findsNothing);
      expect(find.text('询问用户'), findsNWidgets(2));
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'a pinned chart survives a disk revision and resets when v2 is selected',
    (t) async {
      final a = r2.data('A', 31);
      final b = r2.data('B', 31);
      final file = await review.setup(t, [a], a);
      await review.openCard(t);
      await r2.pageTwo(t);

      final desktop = t.widget<Desktop>(find.byType(Desktop));
      final agent = desktop.app.agent;
      await io(t, () async {
        final c = (await agent.open(agent.selected!)).conversation;
        file.writeAsStringSync(b);
        review.write(c, 1, b);
        await t.pump();
      });
      final header = find.byType(AideaArtifactHeader);
      AideaArtifactHeader current() => t.widget<AideaArtifactHeader>(header);
      await ui.flush(
        t,
        () =>
            header.evaluate().isNotEmpty &&
            current().subtitle == 'v1 · 历史版本 · 与当前磁盘内容不同',
      );
      expect(current().versions, ['v1', 'v2']);
      expect(find.text('A-31'), findsOneWidget);
      expect(find.text('2 / 2'), findsOneWidget);
      expect(find.textContaining('· 越低越好'), findsOneWidget);

      await review.selectVersion(t, 'v2');
      expect(current().subtitle, 'v2 · 磁盘内容与记录版本一致');
      expect(t.widget<AideaDataTable>(find.byType(AideaDataTable)).startRow, 0);
      expect(find.text('B-1'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );
}
