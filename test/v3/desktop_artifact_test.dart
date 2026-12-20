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
import 'fixture.dart';
import 'review_r2_test.dart' show io;
import 'review_regression_test.dart' as ui;

const report = '''# 周报

| 日期 | 崩溃率 |
|---|---:|
| 周一 | 0.21% |
| 周五 | 0.13% |''';
final revised = report.replaceFirst('0.13', '0.12');

void record(
  Conversation c,
  String name,
  Map<String, dynamic> args,
  String content,
) => c.accept({
  'type': 'toolFinished',
  'name': name,
  'arguments': {'path': 'weekly.md', ...args},
  'result': {
    'status': 'ok',
    'version': sha256.convert(utf8.encode(content)).toString(),
  },
  'runId': 'one',
  'toolCallId': name,
}, official: true);
void main() {
  test(
    'derive reports only from complete numeric tables with consistent units',
    () {
      final series = ReportSeries.parse(report)!;
      expect(series.points, [('周一', 0.21), ('周五', 0.13)]);
      expect(series.format(.12), '0.12%');
      for (final data in [report, revised]) {
        final weekly = ReportSeries.parse(data)!.chart() as AideaLineChart;
        expect(weekly.ticks.map(weekly.formatValue!), [
          '0.12%',
          '0.16%',
          '0.20%',
        ]);
        expect(weekly.minimum, closeTo(.10, 1e-9));
        expect(weekly.maximum, closeTo(.22, 1e-9));
      }
      for (final text in [
        'plain',
        '```\n$report\n```',
        report.replaceFirst('0.13%', '0.13'),
        report.replaceFirst('0.13%', '—'),
        '$report\n| malformed |',
      ]) {
        expect(ReportSeries.parse(text), isNull);
      }
    },
  );
  test(
    'only retain exact successful versions, never guess a redacted edit',
    () {
      final c = Conversation();
      addTearDown(c.dispose);
      record(c, 'write_file', {'content': report}, report);
      record(c, 'edit_file', {'oldText': '0.13', 'newText': '0.12'}, revised);
      record(c, 'write_file', {'content': '[redacted]'}, 'unavailable');
      record(c, 'edit_file', {'oldText': '日期', 'newText': '月份'}, 'other');
      final large = 'x' * (previewLimit + 1);
      record(c, 'write_file', {'content': large}, large);
      expect(c.versions('weekly.md').map((v) => v.body), [report, revised]);
    },
  );
  test(
    'approval is an active step before tool start and denial is processed once',
    () {
      final entries = <TimelineEntry>[];
      void event(String kind, [Map<String, dynamic> data = const {}]) =>
          entries.add(
            TimelineEntry({
              'type': kind,
              'toolCallId': 'a',
              'name': 'write_file',
              ...data,
            }),
          );
      event('approvalRequested');
      expect(
        taskSteps(entries, 'running').single.status,
        AideaTaskStatus.waitingConfirm,
      );
      event('approvalDecided', {'approved': false});
      event('toolFinished', {
        'result': {'status': 'denied'},
      });
      final steps = taskSteps(entries, 'completed');
      expect(steps.single.status, AideaTaskStatus.denied);
      expect(AideaTaskStep.overallProgress(steps), 1);
    },
  );
  testWidgets(
    'open a message attachment, choose historical content and export only the selection',
    (t) async {
      final f = Fixture();
      late Conversation c;
      await io(t, () async {
        await ui.start(f, signedIn: false);
        final id = await f.app.agent.create('报告');
        c = (await f.app.agent.open(id)).conversation;
        File('${f.work.path}/weekly.md').writeAsStringSync(revised);
      });
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      Object? exported;
      messenger.setMockMethodCallHandler(MacSecretStore.channel, (call) async {
        if (call.method == 'exportMarkdown') exported = call.arguments;
        return true;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(MacSecretStore.channel, null),
      );
      await ui.mount(t, f);
      void event(String type, Map<String, dynamic> data) => c.accept(
        {'type': type, 'runId': 'one', ...data},
        official: false,
        level: AideaReasoning.high,
      );
      event('runStarted', {'message': '修改数据\n工作区附件：["weekly.md"]'});
      record(c, 'write_file', {'content': report}, report);
      record(c, 'edit_file', {'oldText': '0.13', 'newText': '0.12'}, revised);
      event('modelResponded', {
        'attemptId': 'answer',
        'model': {'provider': 'openai', 'model': 'gpt-5'},
      });
      event('runFinished', {'answer': '更新完成', 'status': 'completed'});
      await t.pumpAndSettle();
      expect(find.byType(AideaSplitPane), findsNothing);
      expect(find.text('gpt-5 · 自有 Key'), findsOneWidget);
      expect(find.textContaining('思考 高'), findsNothing);
      await t.tap(find.text('提炼关键要点'));
      await t.pump();
      expect(
        t.widget<AideaComposer>(find.byType(AideaComposer)).controller!.text,
        '提炼关键要点',
      );
      Future<void> open(Finder finder) async {
        await t.ensureVisible(finder);
        await t.pumpAndSettle();
        await io(t, () async {
          await t.tap(finder);
          await t.pump();
        });
        await ui.flush(
          t,
          () => find.byType(AideaArtifactHeader).evaluate().isNotEmpty,
        );
      }

      await open(find.byType(AideaAttachmentChip));
      expect(find.byType(AideaKpiCard), findsNWidgets(2));
      await review.selectVersion(t, 'v1');
      await t.tap(find.byTooltip('导出'));
      await t.pumpAndSettle();
      expect(exported, {'name': 'weekly.md', 'body': report});
      await t.tap(find.byTooltip('关闭'));
      await t.pumpAndSettle();
      expect(find.byType(AideaSplitPane), findsNothing);
      await open(find.byType(AideaArtifactCard).last);
      expect(
        t.widget<AideaArtifactHeader>(find.byType(AideaArtifactHeader)).version,
        'v2',
      );
      await t.tap(find.text('新对话'));
      await t.pumpAndSettle();
      expect(find.byType(AideaSplitPane), findsNothing);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'phone preview owns one close and keeps historical copy, export and metadata',
    (t) async {
      final f = Fixture(mobile: true);
      late Conversation c;
      final bodies = ['# 初稿\n\n内容 A', '# 修订\n\n内容 B', '# 定稿\n\n内容 C'];
      await io(t, () async {
        await ui.start(f, signedIn: false);
        final id = await f.app.agent.create('手机成果物');
        c = (await f.app.agent.open(id)).conversation;
        File('${f.work.path}/weekly.md').writeAsStringSync(bodies.last);
      });
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 852);
      addTearDown(t.view.reset);
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final copied = <String>[];
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add(call.arguments['text'] as String);
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await io(
        t,
        () => t.pumpWidget(
          MaterialApp(
            theme: const AideaThemeData(
              density: AideaDensity.touch,
              reducedMotion: true,
            ).toMaterialTheme(),
            home: Desktop(f.app),
          ),
        ),
      );
      await ui.flush(t, () => find.byType(AideaEmptyState).evaluate().isEmpty);
      c.accept({
        'type': 'runStarted',
        'runId': 'one',
        'message': '生成报告',
      }, official: true);
      for (final (i, body) in bodies.indexed) {
        c.accept({
          'type': 'toolFinished',
          'runId': 'one',
          'name': 'write_file',
          'toolCallId': 'write$i',
          'arguments': {'path': 'weekly.md', 'content': body},
          'result': {
            'status': 'ok',
            'version': sha256.convert(utf8.encode(body)).toString(),
          },
        }, official: true);
      }
      c.accept({
        'type': 'runFinished',
        'runId': 'one',
        'status': 'completed',
        'answer': '报告完成',
      }, official: true);
      await t.pumpAndSettle();
      await review.openCard(t);
      final header = find.byType(AideaArtifactHeader);
      expect(
        t.widget<AideaAppShell>(find.byType(AideaAppShell)).inspectorOwnsHeader,
        isTrue,
      );
      expect(find.byTooltip('关闭'), findsOneWidget);
      expect(t.widget<AideaArtifactHeader>(header).versions, [
        'v1',
        'v2',
        'v3',
      ]);
      expect(find.byType(AideaSplitPane), findsNothing);
      await review.selectVersion(t, 'v1');
      expect(find.byTooltip('关闭'), findsOneWidget);
      expect(
        t.widget<AideaArtifactHeader>(header).subtitle,
        'v1 · 历史版本 · 与当前磁盘内容不同',
      );
      final title = find.descendant(
        of: header,
        matching: find.text('weekly.md'),
      );
      expect(t.getCenter(title).dx, closeTo(t.getCenter(header).dx, .1));
      expect(
        t.getCenter(title).dy,
        closeTo(t.getCenter(find.byTooltip('关闭')).dy, .1),
      );
      expect(
        t.getCenter(title).dy,
        closeTo(t.getCenter(find.byTooltip('导出')).dy, .1),
      );
      await t.tap(find.byTooltip('复制为 Markdown'));
      await t.pumpAndSettle();
      expect(copied, [bodies.first]);
      await t.tap(find.byTooltip('导出'));
      await t.pumpAndSettle();
      await t.tap(find.text('复制内容'));
      await t.pumpAndSettle();
      expect(copied, [bodies.first, bodies.first]);
      final hash = c.versions('weekly.md').first.hash;
      final metadata = find.byTooltip('weekly.md\n记录版本 · $hash');
      expect(
        find.textContaining('记录版本 · ${hash.substring(0, 12)}…'),
        findsOneWidget,
      );
      await t.ensureVisible(metadata);
      await t.pumpAndSettle();
      expect(metadata, findsOneWidget);
      await t.tap(find.byTooltip('关闭'));
      await t.pumpAndSettle();
      expect(header, findsNothing);
      expect(
        t.state<AideaAppShellState>(find.byType(AideaAppShell)).inspectorOpen,
        isFalse,
      );
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'composer exposes tool switches and routes voice to the focused editor',
    (t) async {
      final f = Fixture();
      await io(t, () => ui.start(f, signedIn: false));
      await ui.mount(t, f);
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      String? called;
      messenger.setMockMethodCallHandler(MacSecretStore.channel, (call) async {
        called = call.method;
        return true;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(MacSecretStore.channel, null),
      );
      await t.tap(find.byTooltip('语音输入'));
      await t.pumpAndSettle();
      expect(called, 'dictate');
      expect(
        t.widget<AideaComposer>(find.byType(AideaComposer)).focusNode!.hasFocus,
        true,
      );
      await t.tap(find.text('工具'));
      await t.pumpAndSettle();
      final panel = find.byType(AideaToolsPanel);
      expect(panel, findsOneWidget);
      final read = find.ancestor(
        of: find.descendant(of: panel, matching: find.text('读取文件')),
        matching: find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.toggled != null,
        ),
      );
      final readSwitch = find.descendant(
        of: read,
        matching: find.byType(AideaSwitch),
      );
      expect(
        find.descendant(of: read, matching: find.text('只读查看工作区里的文件')),
        findsOneWidget,
      );
      expect(t.widget<AideaSwitch>(readSwitch).value, isTrue);
      // The complete label-and-description row owns the switch interaction.
      await io(t, () => t.tap(read));
      await ui.flush(
        t,
        () => f.app.settings.disabledTools.contains('read_file'),
      );
      expect(t.widget<AideaSwitch>(readSwitch).value, isFalse);
      expect(t.widget<AideaComposer>(find.byType(AideaComposer)).toolCount, 9);
      final settingsLink = find.text('工具与审批设置');
      await t.ensureVisible(settingsLink);
      await t.pumpAndSettle();
      await io(t, () => t.tap(settingsLink));
      await ui.flush(
        t,
        () => find
            .byKey(const ValueKey('preference-detail'))
            .evaluate()
            .isNotEmpty,
      );
      expect(panel, findsNothing);
      expect(
        t
            .widget<AideaNavItem>(find.widgetWithText(AideaNavItem, '工具与审批'))
            .selected,
        isTrue,
      );
      await t.pumpWidget(const SizedBox());
      await io(t, () async {
        await f.app.dispose();
        await f.boot();
      });
      expect(f.app.settings.disabledTools, contains('read_file'));
    },
  );
}
