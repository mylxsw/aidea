import 'dart:async';
import 'dart:io';

import 'package:aidea_design/aidea_design.dart';
import 'package:aidea_design/src/foundation/action.dart' show AideaAction;
import 'package:askaide/v3/agent/projection.dart' show Conversation;
import 'package:askaide/v3/agent/session.dart';
import 'package:askaide/v3/security/secret_store.dart';
import 'package:askaide/v3/ui/desktop.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'batch6b_artifact_task_test.dart' show dataset;
import 'fixture.dart';
import 'review_r2_test.dart' show io;
import 'review_regression_test.dart' as ui;
import 'session_test.dart' show reply;

Future<void> startPhone(Fixture f, {bool login = true}) async {
  await f.start(login: login);
  await f.app.settings.save(model: ui.chat, catalog: [ui.chat]);
}

Future<void> openDrawer(WidgetTester t) async {
  await t.tap(find.byTooltip('打开侧栏'));
  await t.pump();
  await t.pump(const Duration(milliseconds: 600));
}

Future<void> mount(
  WidgetTester t,
  Fixture f, {
  double width = 375,
  Brightness brightness = Brightness.light,
}) async {
  // The phone toolbar also checks MediaQuery.shortestSide.
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = Size(width, 812);
  addTearDown(t.view.reset);
  await io(t, () async {
    await t.pumpWidget(
      MaterialApp(
        theme: AideaThemeData(
          density: AideaDensity.touch,
          brightness: brightness,
        ).toMaterialTheme(),
        home: Desktop(f.app),
      ),
    );
  });
  await ui.flush(t, () => find.byType(AideaEmptyState).evaluate().isEmpty);
}

Future<void> openPreview(WidgetTester t, Finder finder) async {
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

void main() {
  testWidgets(
    'unopened approval recovers through drawer and requires a fresh decision',
    (t) async {
      final f = Fixture(mobile: true);
      late String id;
      late File journal, artifact;
      late List<int> checkpoint;
      var calls = 0;
      await io(t, () async {
        await startPhone(f);
        final agent = f.app.agent;
        await f.app.settings.save(completionAlerts: true);
        id = await agent.create('待恢复');
        final session = await agent.open(id);
        artifact = File('${session.workspace.path}/once.txt');
        journal = File('${f.support.path}/sessions/$id/events.jsonl');
        final pending = Completer<void>();
        session.addListener(() {
          if (!pending.isCompleted && session.approvals.isNotEmpty) {
            pending.complete();
          }
        });
        f.server.listen((r) async {
          await r.drain<void>();
          await reply(
            r.response,
            tool: ++calls == 1 ? 'write_file' : null,
            args: {'path': 'once.txt', 'content': 'once'},
          );
        });
        final sending = agent.send(id, '保存文件');
        await pending.future.timeout(const Duration(seconds: 10));
        // Reboot a disposable journal at the exact pre-decision boundary.
        checkpoint = journal.readAsBytesSync();
        await session.cancelAsync();
        await sending;
        await agent.create('其他对话');
        await f.app.dispose();
        journal.writeAsBytesSync(checkpoint);
        await f.boot();
        expect(
          (await f.app.agent.taskEvents(id)).last['reason'],
          'awaitingApproval',
        );
        expect(journal.readAsBytesSync(), checkpoint);
        expect(f.app.agent.loaded(id), isNull);
      });
      await mount(t, f);
      await openDrawer(t);
      await io(t, () async {
        await t.tap(find.widgetWithText(AideaNavItem, '任务'));
        await t.pump();
      });
      await ui.flush(t, () => find.text('去恢复').evaluate().isNotEmpty);
      expect(find.text('取消任务'), findsNothing);
      expect(f.app.agent.loaded(id), isNull);
      expect(find.text('失败'), findsOneWidget);
      await t.tap(find.byTooltip('任务操作'));
      await t.pumpAndSettle();
      expect(find.text('取消任务'), findsOneWidget);
      expect(journal.readAsBytesSync(), checkpoint);
      await t.tap(find.byTooltip('关闭').last);
      await t.pumpAndSettle();
      await io(t, () => t.tap(find.text('去恢复')));
      await ui.flush(t, () => find.text('继续任务').evaluate().isNotEmpty);
      expect(find.text('取消任务'), findsOneWidget);
      expect(find.text('已中断'), findsNothing);
      expect(artifact.existsSync(), isFalse);
      expect(calls, 1);
      await io(t, () => t.tap(find.text('继续任务')));
      await ui.flush(
        t,
        () => find.byType(AideaConfirmCard).evaluate().isNotEmpty,
      );
      expect(artifact.existsSync(), isFalse);
      await t.ensureVisible(find.text('批准'));
      await t.pumpAndSettle();
      final hud = t
          .widget<AideaHudOverlay>(find.byType(AideaHudOverlay))
          .controller;
      var alerts = 0;
      hud.addListener(() {
        if (hud.value?.message == '任务已完成') alerts++;
      });
      await io(t, () => t.tap(find.text('批准')));
      await ui.flush(
        t,
        () => f.app.agent.loaded(id)?.busy == false && alerts > 0,
      );
      expect(artifact.readAsStringSync(), 'once');
      // The HUD times out while flush pumps under load, so count it instead.
      expect(alerts, 1);
      final events = f.app.agent.loaded(id)!.conversation.timeline;
      expect(events.where((e) => e.type == 'runStarted'), hasLength(1));
      expect(events.where((e) => e.type == 'approvalRequested'), hasLength(2));
      expect(events.where((e) => e.type == 'toolFinished'), hasLength(1));
      expect(calls, 2);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets('failed task opens the original thread for retry', (t) async {
    final f = Fixture(mobile: true);
    late AgentSession session;
    var attempts = 0;
    await io(t, () async {
      await startPhone(f);
      await f.app.settings.save(completionAlerts: true);
      final id = await f.app.agent.create('失败恢复');
      session = await f.app.agent.open(id);
      f.server.listen((r) async {
        await r.drain<void>();
        if (++attempts == 1) {
          r.response.statusCode = 402;
          r.response.write('{"error":{"message":"quota"}}');
          await r.response.close();
        } else {
          await reply(r.response);
        }
      });
      expect((await f.app.agent.send(id, 'first'))?.status, 'failed');
    });
    await mount(t, f);
    await openDrawer(t);
    await t.tap(find.widgetWithText(AideaNavItem, '任务'));
    await t.pumpAndSettle();
    expect(find.text('失败'), findsWidgets);
    final failed = find.descendant(
      of: find.byType(AideaSegmentedControl<String>),
      matching: find.text('失败'),
    );
    await t.ensureVisible(failed);
    await t.pumpAndSettle();
    await t.tap(failed);
    await t.pumpAndSettle();
    await io(t, () => t.tap(find.widgetWithText(AideaButton, '查看')));
    await ui.flush(t, () => find.text('重试').evaluate().isNotEmpty);
    await t.ensureVisible(find.text('重试'));
    await t.pumpAndSettle();
    await io(t, () => t.tap(find.text('重试')));
    // completedTurns delivers the transient HUD separately from the busy flag.
    final notice = find.text('任务已完成');
    await ui.flush(t, () => notice.evaluate().isNotEmpty);
    expect(notice, findsOneWidget);
    await ui.flush(
      t,
      () => session.conversation.status == 'completed' && !session.busy,
    );
    expect(session.failedRequestId, isNull);
    expect(attempts, 2);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('touch pause, schedule and resume keep one provider request', (
    t,
  ) async {
    final f = Fixture(mobile: true);
    late Completer<void> received, release;
    late String id;
    late AgentSession session;
    var requests = 0, finished = false;
    await io(t, () async {
      await startPhone(f);
      received = Completer<void>();
      release = Completer<void>();
      await f.app.models.refreshCatalog();
      id = await f.app.agent.create('定时任务');
      session = await f.app.agent.open(id);
      f.server.listen((r) async {
        requests++;
        await r.drain<void>();
        if (!received.isCompleted) received.complete();
        await release.future;
        await reply(r.response);
      });
    });
    await mount(t, f, width: 320);
    await io(t, () async {
      HttpOverrides.runWithHttpOverrides(() {
        f.app.agent.send(id, 'test pause').then((_) => finished = true);
      }, ui.LocalHttp());
      await received.future.timeout(const Duration(seconds: 5));
    });
    Future<void> tap(Finder target) async {
      await io(t, () => t.tap(target));
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
    }

    await openDrawer(t);
    await tap(find.widgetWithText(AideaNavItem, '任务'));
    await tap(find.widgetWithText(AideaButton, '暂停'));
    expect(session.held, isTrue);
    await tap(find.byTooltip('任务操作'));
    await tap(find.byTooltip('定时继续'));
    expect(find.textContaining('后台可能暂停'), findsOneWidget);
    await tap(find.text('5 分钟后继续'));
    await ui.flush(t, () => f.app.agent.info(id).plan != null);
    await tap(find.byTooltip('任务操作'));
    await tap(find.text('暂停计划'));
    await ui.flush(t, () => f.app.agent.info(id).plan?.paused == true);
    release.complete();
    await tap(find.byTooltip('任务操作'));
    await tap(find.text('恢复计划'));
    await ui.flush(t, () => f.app.agent.info(id).plan?.paused == false);
    await tap(find.text('立即继续'));
    await ui.flush(t, () => finished && f.app.agent.info(id).plan == null);
    expect(requests, 1);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('touch quick and full tasks share cold history and selection', (
    t,
  ) async {
    final f = Fixture(mobile: true);
    late String old;
    await io(t, () async {
      await startPhone(f);
      f.server.listen((r) async {
        await r.drain<void>();
        await reply(r.response);
      });
      old = await f.app.agent.create('Earlier');
      await f.app.agent.send(old, 'First task');
      await f.app.agent.create('Other');
      await f.app.dispose();
      await f.boot();
    });
    await mount(t, f);
    Future<void> navigate(Finder finder) async {
      await io(t, () async {
        await t.tap(finder);
        await t.pump();
      });
      await ui.flush(t, () => find.text('正在读取任务…').evaluate().isEmpty);
    }

    await openDrawer(t);
    await navigate(find.widgetWithText(AideaNavItem, '任务'));
    expect(find.text('First task'), findsOneWidget);
    expect(find.text('失败'), findsOneWidget);
    await io(t, () => t.tap(find.widgetWithText(AideaButton, '查看')));
    await ui.flush(t, () => f.app.agent.selected == old);
    expect(find.byType(AideaComposer), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets(
    'touch chart and source export require explicit clipboard consent',
    (t) async {
      final fixture = Fixture(mobile: true);
      late Conversation conversation;
      const source = 'import csv\nprint("照片")\n';
      await io(t, () async {
        await startPhone(fixture, login: false);
        final id = await fixture.app.agent.create('成果预览');
        conversation = (await fixture.app.agent.open(id)).conversation;
        File('${fixture.app.capabilities.home.path}/比较.md').writeAsStringSync(
          '| 型号 | 续航 | 重量 | 价格 | 扩展接口与兼容设备 |\n'
          '| --- | --- | --- | --- | --- |\n'
          '| 轻巧款 | 18 小时 | 1.24 kg | ¥8000 | 外接显示器和两个雷电接口 |',
        );
        final outside = File('${fixture.root.path}/outside.md')
          ..writeAsStringSync('outside workspace');
        Link(
          '${fixture.app.capabilities.home.path}/link.md',
        ).createSync(outside.path);
        File(
          '${fixture.app.capabilities.home.path}/比较.csv',
        ).writeAsStringSync(dataset);
        File(
          '${fixture.app.capabilities.home.path}/rename.py',
        ).writeAsStringSync(source);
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

      await mount(t, fixture, width: 375, brightness: Brightness.dark);
      conversation.accept({
        'type': 'runStarted',
        'runId': 'one',
        'message': '查看成果\n工作区附件：["比较.csv","rename.py","比较.md","link.md"]',
      }, official: false);
      conversation.accept({
        'type': 'runFinished',
        'runId': 'one',
        'answer': '完成',
        'status': 'completed',
      }, official: false);
      await t.pumpAndSettle();

      Future<void> open(String filename) =>
          openPreview(t, find.widgetWithText(AideaAttachmentChip, filename));
      final close = find.descendant(
        of: find.byType(AideaArtifactHeader),
        matching: find.byTooltip('关闭'),
      );

      Future<void> tap(Finder finder) async {
        await t.tap(finder);
        await t.pumpAndSettle();
      }

      await open('比较.csv');
      final table = find.byType(AideaDataTable);
      final last = find.descendant(of: table, matching: find.text('重量'));
      await t.drag(table, Offset(-t.getSize(table).width, 0));
      await t.pumpAndSettle();
      expect(t.getRect(table).contains(t.getCenter(last)), isTrue);
      expect(t.getRect(last).right, lessThanOrEqualTo(t.getRect(table).right));
      await tap(find.text('图表'));
      for (final size in [const Size(812, 375), const Size(375, 812)]) {
        t.view.physicalSize = size;
        await t.pumpAndSettle();
        expect(find.byType(AideaArtifactHeader), findsOneWidget);
        expect(find.textContaining('· 越高越好'), findsOneWidget);
      }
      expect(find.byType(AideaDataTable), findsNothing);
      expect(find.textContaining('· 越高越好'), findsOneWidget);
      await tap(find.text('重量'));
      expect(find.textContaining('· 越低越好'), findsOneWidget);
      await tap(find.byTooltip('导出'));
      await tap(find.text('导出 CSV'));
      await tap(find.text('取消'));
      expect(copied, isNull);
      await tap(find.byTooltip('导出'));
      await tap(find.text('导出 CSV'));
      await tap(find.text('复制内容'));
      expect(copied, dataset);
      await tap(find.byTooltip('导出'));
      await tap(find.text('导出 Markdown'));
      await tap(find.text('复制内容'));
      expect(copied, contains('| --- | ---: | ---: |'));
      expect(find.byTooltip('在访达中显示'), findsNothing);
      await tap(close);
      await open('rename.py');
      await tap(find.byTooltip('导出'));
      await tap(find.text('复制内容'));
      expect(copied, source);
      await tap(close);
      await open('比较.md');
      final tail = find.descendant(of: table, matching: find.text('扩展接口与兼容设备'));
      final viewport = t.getRect(table);
      expect(t.getRect(tail).right, greaterThan(viewport.right));
      final content = find.descendant(of: table, matching: find.byType(Table));
      await t.drag(table, Offset(-t.getSize(content).width, 0));
      await t.pumpAndSettle();
      expect(viewport.contains(t.getCenter(tail)), isTrue);
      expect(t.getRect(tail).right, lessThanOrEqualTo(viewport.right));
      await tap(close);
      await open('link.md');
      expect(find.text('无法打开文件，请检查路径与权限'), findsWidgets);
      expect(find.textContaining('outside workspace'), findsNothing);
      final header = t.widget<AideaArtifactHeader>(
        find.byType(AideaArtifactHeader),
      );
      expect(header.onCopyMarkdown, isNull);
      expect(header.onExport, isNull);
      expect(header.exportFormats, isEmpty);
      expect(exports, isEmpty);
      await t.pumpWidget(const SizedBox());
    },
  );
  for (final decisionLabel in ['批准', '拒绝', '停止']) {
    testWidgets(
      'touch task approval shares the live proposal: $decisionLabel',
      (t) async {
        final fixture = Fixture(mobile: true);
        final source = List.generate(8, (i) => 'print(${i + 1})').join('\n');
        late String id;
        late AgentSession session;
        await io(t, () async {
          await startPhone(fixture);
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
        await mount(t, fixture);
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
        await openDrawer(t);
        await t.tap(find.widgetWithText(AideaNavItem, '任务'));
        await t.pumpAndSettle();
        await io(t, () => t.tap(find.text('去确认')));
        await ui.flush(
          t,
          () => find.byType(AideaComposer).evaluate().isNotEmpty,
        );
        await t.pumpAndSettle();
        if (decisionLabel == '停止') {
          final stop = find.descendant(
            of: find.byType(AideaComposer),
            matching: find.byWidgetPredicate(
              (w) => w is AideaAction && w.label == '停止',
            ),
          );
          await t.tap(stop);
        } else {
          await tap(decisionLabel);
        }
        await ui.flush(t, () => completed);
        expect(session.approvals, isEmpty);
        final file = File('${fixture.app.capabilities.home.path}/rename.py');
        expect(file.existsSync(), decisionLabel == '批准');
        if (decisionLabel == '批准') {
          expect(file.readAsStringSync(), source);
          await openPreview(t, find.byType(AideaArtifactCard));
          final code = t.widget<AideaCodeBlock>(find.byType(AideaCodeBlock));
          expect(code.language, 'Python');
          await t.tap(find.byTooltip('导出'));
          await t.pumpAndSettle();
          expect(find.text('复制内容'), findsOneWidget);
          await t.binding.handlePopRoute();
          await t.pumpAndSettle();
          expect(find.text('复制内容'), findsNothing);
          expect(find.byType(AideaArtifactHeader), findsOneWidget);
        } else {
          expect(find.byType(AideaArtifactCard), findsNothing);
          final label = decisionLabel == '停止' ? '已取消' : '已拒绝';
          await openDrawer(t);
          await t.tap(find.widgetWithText(AideaNavItem, '任务'));
          await t.pumpAndSettle();
          expect(find.text(label), findsWidgets);
          expect(find.text('失败'), findsOneWidget); // filter only
          await io(t, () => t.tap(find.widgetWithText(AideaButton, '查看')));
          await ui.flush(
            t,
            () => find.byType(AideaComposer).evaluate().isNotEmpty,
          );
          expect(find.text('已中断'), findsNothing);
          expect(find.text('重试'), findsNothing);
          expect(find.textContaining(label), findsWidgets);
        }
        await t.pumpWidget(const SizedBox());
      },
    );
  }
}
