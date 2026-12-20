import 'dart:async';
import 'dart:io';
import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/agent/session.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:askaide/v3/ui/desktop.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart';
import 'session_test.dart' show reply;

class _LocalHttp extends HttpOverrides {}

void main() {
  testWidgets('select, stream, approve a local write and delete the session', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1280, 840));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final f = Fixture();
    late AgentSession session;
    late String id;
    await tester.runAsync(() async {
      await f.start();
      await f.app.settings.save(
        workspace: f.work.path,
        model: const ModelDescriptor('aidea', 'chat'),
      );
      await f.app.models.refreshCatalog();
      id = await f.app.agent.create('旧标题');
      await f.app.agent.edit(id, title: '文件任务', pinned: true);
      session = await f.app.agent.open(id);
      var count = 0;
      f.server.listen((r) async {
        await r.drain<void>();
        await reply(
          r.response,
          tool: ++count == 1 ? 'write_file' : null,
          args: {'path': 'report.txt', 'content': 'OK'},
        );
      });
    });
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          theme: const AideaThemeData(
            density: AideaDensity.pointer,
          ).toMaterialTheme(),
          home: Desktop(f.app),
        ),
      );
    });
    Future<void> waitFor(bool Function() ready) async {
      for (var i = 0; i < 200 && !ready(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(ready(), isTrue);
    }

    await waitFor(() => find.byType(AideaEmptyState).evaluate().isEmpty);
    await tester.pumpAndSettle();
    expect(find.byType(AideaSplitPane), findsNothing);
    expect(find.byTooltip('检视面板'), findsNothing);
    expect(find.text('文件任务'), findsOneWidget);
    await tester.tap(find.byType(AideaModelPickerPill));
    await tester.pumpAndSettle();
    expect(find.text('Chat · 该模型不支持思考'), findsOneWidget);
    expect(find.text('智慧果'), findsOneWidget);
    await tester.runAsync(
      () => tester.tap(
        find.descendant(
          of: find.byType(AideaPopover),
          matching: find.text('Chat'),
        ),
      ),
    );
    await waitFor(() => f.app.agent.info(id).model.name == 'Chat');
    await tester.pumpAndSettle();
    expect(find.byType(AideaPopover), findsNothing);
    expect(
      tester
          .widget<AideaModelPickerPill>(find.byType(AideaModelPickerPill))
          .model,
      'Chat',
    );
    for (final type in ['thinkingDelta', 'textDelta']) {
      session.conversation.accept({
        'type': type,
        'text': type,
        'attemptId': 'one',
      }, official: true);
    }
    await tester.pump();
    expect(
      tester.widget<AideaThinkingBlock>(find.byType(AideaThinkingBlock)).text,
      'thinkingDelta',
    );
    expect(
      tester.widget<AideaMarkdownBody>(find.byType(AideaMarkdownBody)).source,
      'textDelta',
    );
    session.conversation.accept({
      'type': 'modelAttemptAborted',
      'attemptId': 'one',
    }, official: true);
    await tester.pump();
    expect(find.byType(AideaThinkingBlock), findsNothing);
    final done = Completer<void>();
    await tester.runAsync(() async {
      HttpOverrides.runWithHttpOverrides(() {
        f.app.agent.send(id, '请写入文件').then((_) => done.complete());
      }, _LocalHttp());
    });
    await waitFor(() => session.approvals.isNotEmpty);
    await tester.pump();
    expect(
      find.text('这个对话里，同类操作不再询问'),
      session.approvals.single.supportsSession ? findsOneWidget : findsNothing,
    );
    expect(find.byIcon(LucideIcons.shieldAlert), findsOneWidget);
    final row = find.widgetWithText(AideaButtonListItem, '文件任务');
    final badge = find.descendant(
      of: row,
      matching: find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.label == '等你确认',
      ),
    );
    expect(badge, findsOneWidget);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    await mouse.moveTo(tester.getCenter(row));
    await tester.pump();
    expect(badge, findsNothing);
    final more = find.byTooltip('对话操作');
    await tester.tap(more);
    await tester.pump(const Duration(milliseconds: 350));
    await mouse.moveTo(const Offset(4, 4));
    await tester.pump();
    expect(find.text('取消置顶'), findsOneWidget);
    expect(badge, findsNothing);
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    await mouse.removePointer();
    await tester.pump();
    expect(badge, findsOneWidget);
    final buttonFocus = Focus.of(
      tester.element(
        find.descendant(of: more, matching: find.byIcon(LucideIcons.ellipsis)),
      ),
    );
    buttonFocus.requestFocus();
    await tester.pumpAndSettle();
    expect(buttonFocus.hasPrimaryFocus, isTrue);
    expect(badge, findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('取消置顶'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(AideaConfirmCard),
        matching: find.text('写入文件 report.txt'),
      ),
      findsOneWidget,
    );
    expect(
      tester.widget<AideaTaskCard>(find.byType(AideaTaskCard)).status,
      AideaTaskStatus.waitingConfirm,
    );
    await tester.tap(find.byTooltip('任务'));
    await tester.pumpAndSettle();
    final confirm = find.widgetWithText(AideaButton, '去确认');
    expect(tester.widget<AideaButton>(confirm).role, AideaButtonRole.primary);
    await tester.tap(find.text('查看全部'));
    await tester.pumpAndSettle();
    expect(tester.widget<AideaButton>(confirm).role, AideaButtonRole.primary);
    await tester.runAsync(() => tester.tap(confirm));
    await waitFor(() => find.byType(AideaConfirmCard).evaluate().isNotEmpty);
    expect(session.approvals, hasLength(1));
    final actions = find
        .ancestor(
          of: find.widgetWithText(AideaButton, '批准'),
          matching: find.byType(Row),
        )
        .first;
    final footer = find.ancestor(of: actions, matching: find.byType(Row)).first;
    expect(
      tester.getRect(actions).right,
      closeTo(tester.getRect(footer).right, 0.1),
    );
    await tester.ensureVisible(find.text('批准'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('批准'));
    await waitFor(() => done.isCompleted);
    await tester.pumpAndSettle();
    expect(session.conversation.artifacts, contains('report.txt'));
    await tester.tap(find.byTooltip('检视面板'));
    await tester.pumpAndSettle();
    expect(find.byType(AideaSplitPane), findsOneWidget);
    // Each of the two model responses repeats its usage in modelResponded.
    expect(find.text('输入  22     输出  6'), findsOneWidget);
    expect(find.textContaining('已思考'), findsWidgets);
    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(AideaButtonListItem, 'report.txt'));
      await tester.pump();
    });
    await waitFor(() => find.text('OK').evaluate().isNotEmpty);
    await tester.tap(find.byTooltip('返回任务详情'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新对话'));
    await tester.pumpAndSettle();
    expect(find.byType(AideaEmptyState), findsOneWidget);
    await tester.runAsync(() async {
      tester
          .widget<AideaIconButton>(
            find.byWidgetPredicate(
              (w) => w is AideaIconButton && w.tooltip == '对话操作',
            ),
          )
          .onPressed!();
    });
    await tester.pumpAndSettle();
    await tester.tap(find.text('重命名'));
    await waitFor(() => find.text('保存').evaluate().isNotEmpty);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(AideaTextField).last, '最终标题');
    await tester.tap(find.text('保存'));
    await waitFor(() => f.app.agent.info(id).title == '最终标题');
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      tester
          .widget<AideaButtonListItem>(
            find.widgetWithText(AideaButtonListItem, '最终标题'),
          )
          .onPressed!();
    });
    await waitFor(() => find.byType(AideaEmptyState).evaluate().isEmpty);
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      tester
          .widget<AideaIconButton>(
            find.byWidgetPredicate(
              (w) => w is AideaIconButton && w.tooltip == '对话操作',
            ),
          )
          .onPressed!();
    });
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await waitFor(() => find.byType(AideaDialog).evaluate().isNotEmpty);
    await tester.pumpAndSettle();
    expect(f.app.agent.sessions, hasLength(1));
    await tester.tap(find.text('删除').last);
    await waitFor(() => f.app.agent.sessions.isEmpty);
    await tester.pumpAndSettle();
    expect(find.text('最终标题'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => f.app.dispose());
  }, timeout: const Timeout(Duration(minutes: 3)));
}
