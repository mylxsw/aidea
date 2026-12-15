import 'dart:io';

import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/agent/projection.dart';
import 'package:askaide/v3/agent/session.dart';
import 'package:askaide/v3/security/secret_store.dart';
import 'package:askaide/v3/ui/desktop.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';
import 'review_r2_test.dart' show io;
import 'review_regression_test.dart' as ui;
import 'session_test.dart' show reply;

const dataset = '''
型号,续航,重量
轻巧款,18 小时,1.24 kg
经济款,15 小时,1.09 kg
''';

void main() {
  test('CSV round trips quotes, escaped newlines and numeric units', () {
    const input = '\uFEFF型号,备注,价格\r\n"轻,巧","第一行\n""第二行""","¥8,000"\r\n';
    final table = parseArtifactTable('sample.CSV', input)!;
    expect(table.rows.last, ['轻,巧', '第一行\n"第二行"', '¥8,000']);
    expect(table.metrics, {
      2: [8000.0],
    });
    expect(table.toCsv(), input.substring(1));
    expect(table.toMarkdown(), contains('第一行<br>"第二行"'));
    expect(parseArtifactTable('x.csv', 'a,b\n"未关闭,b'), isNull);
    expect(parseArtifactTable('x.csv', 'a,b\n1'), isNull);
    expect(parseArtifactTable('x.csv', 'a,b\n"x"y,2'), isNull);
    expect(parseArtifactTable('x.csv', 'a,b\nx,1 kg\ny,2 g')!.metrics, isEmpty);
    expect(
      parseArtifactTable('x.md', '前言\n\n| A | B |\n|---|---|\n| x | 2 |'),
      isNull,
    );
  });

  test(
    'intent uses the request and technical names are confined to details',
    () {
      expect(taskIntentSummary('请帮我按拍摄日期重命名京都照片。保持文件扩展名'), '按拍摄日期重命名京都照片');
      expect(taskIntentSummary(' \n? '), '处理请求');
      final entries = [
        TimelineEntry({
          'type': 'approvalRequested',
          'toolCallId': 'call',
          'name': 'run_command',
          'arguments': {'executable': 'python3'},
        }),
        TimelineEntry({
          'type': 'toolFinished',
          'toolCallId': 'call',
          'result': {'status': 'skipped', 'reason': '脚本创建已被拒绝'},
        }),
      ];
      final step = taskSteps(entries, 'completed').single;
      expect(step.tool, 'run_command');
      expect(step.toolLabel, '终端命令');
      expect(step.title, '运行命令');
      expect(step.detail, '已跳过 · 脚本创建已被拒绝');
      expect(step.description, contains('run_command'));
    },
  );

  testWidgets(
    'open real preview paths and export data and source with proper names',
    (t) async {
      final fixture = Fixture();
      late Conversation conversation;
      const source = 'import csv\nprint("照片")\n';
      await io(t, () async {
        await ui.start(fixture, signedIn: false);
        final id = await fixture.app.agent.create('成果预览');
        conversation = (await fixture.app.agent.open(id)).conversation;
        File('${fixture.work.path}/比较.csv').writeAsStringSync(dataset);
        File('${fixture.work.path}/rename.py').writeAsStringSync(source);
      });
      final exports = <Object?>[];
      Object? copied;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      messenger.setMockMethodCallHandler(MacSecretStore.channel, (call) async {
        if (call.method == 'exportMarkdown') exports.add(call.arguments);
        return true;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(MacSecretStore.channel, null),
      );

      await ui.mount(t, fixture);
      conversation.accept({
        'type': 'runStarted',
        'runId': 'one',
        'message': '查看成果\n工作区附件：["比较.csv","rename.py"]',
      }, official: false);
      conversation.accept({
        'type': 'runFinished',
        'runId': 'one',
        'answer': '完成',
        'status': 'completed',
      }, official: false);
      await t.pumpAndSettle();

      Future<void> open(String filename) async {
        final finder = find.widgetWithText(AideaAttachmentChip, filename);
        await t.ensureVisible(finder);
        await io(t, () async {
          await t.tap(finder);
          await t.pump();
        });
        await ui.flush(
          t,
          () => find.byType(AideaArtifactHeader).evaluate().isNotEmpty,
        );
      }

      Future<void> tap(Finder finder) async {
        await t.tap(finder);
        await t.pumpAndSettle();
      }

      await open('比较.csv');
      expect(find.byType(AideaDataTable), findsOneWidget);
      await tap(find.text('图表'));
      expect(find.byType(AideaDataTable), findsNothing);
      expect(find.textContaining('· 越高越好'), findsOneWidget);
      await tap(find.text('重量'));
      expect(find.textContaining('· 越低越好'), findsOneWidget);
      for (final name in ['导出 CSV', '导出 Markdown']) {
        await tap(find.byTooltip('导出'));
        await tap(find.text(name));
      }
      expect(exports.first, {'name': '比较.csv', 'body': dataset});
      expect((exports[1] as Map)['name'], '比较.md');
      expect((exports[1] as Map)['body'], contains('| --- | ---: | ---: |'));
      await tap(find.byTooltip('关闭'));
      await open('rename.py');
      final code = t.widget<AideaCodeBlock>(find.byType(AideaCodeBlock));
      expect(code.lineNumbers, isTrue);
      expect(code.language, 'Python');
      await tap(
        find.descendant(
          of: find.byType(AideaArtifactHeader),
          matching: find.byTooltip('复制'),
        ),
      );
      expect(copied, source);
      await tap(find.byTooltip('导出'));
      expect(exports.last, {'name': 'rename.py', 'body': source});

      await tap(find.byTooltip('关闭'));
      AideaComposer composer() =>
          t.widget<AideaComposer>(find.byType(AideaComposer));
      composer().controller!.text = '草稿';
      await t.pump();
      final more = find.descendant(
        of: find.byType(AideaMessageActions),
        matching: find.byTooltip('更多'),
      );
      final right = t.getTopRight(more).dx;
      await tap(more);
      expect(
        t.getTopRight(find.byWidgetPredicate((w) => w is AideaMenu<String>)).dx,
        closeTo(right, .001),
      );
      await tap(find.text('引用回复'));
      expect(composer().quote, '完成');
      expect(composer().controller!.text, '草稿');
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'checked approval authorizes the proposed write for this session',
    (t) async {
      final fixture = Fixture();
      final source = List.generate(8, (i) => 'print(${i + 1})').join('\n');
      late String id;
      late AgentSession session;
      await io(t, () async {
        await ui.start(fixture);
        await fixture.app.models.refreshCatalog();
        id = await fixture.app.agent.create('照片整理');
        session = await fixture.app.agent.open(id);
        var sent = false;
        fixture.server.listen((r) async {
          await r.drain<void>();
          final offerWrite = !sent;
          sent = true;
          await reply(
            r.response,
            tool: offerWrite ? 'write_file' : null,
            args: {'path': 'rename.py', 'content': source},
          );
        });
      });
      await ui.mount(t, fixture);
      var completed = false;
      await io(t, () async {
        HttpOverrides.runWithHttpOverrides(() {
          fixture.app.agent.send(id, '请帮我按拍摄日期重命名京都照片').then((_) {
            completed = true;
          });
        }, ui.LocalHttp());
      });
      await ui.flush(
        t,
        () =>
            session.approvals.isNotEmpty &&
            find.byType(AideaConfirmCard).evaluate().isNotEmpty,
      );
      expect(find.text('按拍摄日期重命名京都照片'), findsOneWidget);
      final card = find.byType(AideaConfirmCard);
      Finder inCard(String label) =>
          find.descendant(of: card, matching: find.text(label));
      expect(inCard('需要你确认 · 写入文件'), findsOneWidget);
      expect(session.approvals.single.supportsSession, isTrue);

      Future<void> tap(String label) async {
        final finder = inCard(label);
        await t.ensureVisible(finder);
        await t.pumpAndSettle();
        await t.tap(finder);
        await t.pump();
      }

      await tap('展开全部 8 行');
      expect(inCard(source), findsOneWidget);
      await tap('这个对话里，同类操作不再询问');
      await tap('批准');
      await ui.flush(t, () => completed);
      final decision = session.conversation.timeline.singleWhere(
        (e) => e.kind == TimelineKind.approvalDecided,
      );
      expect(decision.data['approved'], isTrue);
      expect(decision.data['grant'], 'session');
      expect(File('${fixture.work.path}/rename.py').readAsStringSync(), source);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );
}
