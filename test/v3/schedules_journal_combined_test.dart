import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/app/bootstrap.dart' as product;
import 'package:askaide/v3/models/config.dart';
import 'package:askaide/v3/scheduling/local_schedule_service.dart';
import 'package:askaide/v3/security/secret_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'fixture.dart';
import 'fixtures/schedule_conversation_host.dart';
import 'review_r2_test.dart' show io;
import 'review_regression_test.dart' show flush;
import 'session_test.dart' show reply;

void main() {
  testWidgets('SC-03 runs and recovers in B without displaying B in A', (
    tester,
  ) async {
    late Fixture fixture;
    late ScheduleConversationHost host;
    late String id, a, b;
    final requests = <String>[];
    var now = DateTime.utc(2027, 1, 3, 23);
    const title = 'Workspace B report';
    const conversation = 'Workspace journal chat';
    const result = '本机定时验证结果';
    await io(tester, () async {
      fixture = Fixture(
        disposeTimeout: const Duration(seconds: 6),
        localScheduleTimeZone: 'Asia/Shanghai',
        localScheduleClock: () => now,
        localScheduleHost: (agent, _) => host = ScheduleConversationHost(agent),
      );
      await fixture.start();
      a = fixture.work.resolveSymbolicLinksSync();
      b = (await Directory(
        p.join(fixture.root.path, 'workspace-b'),
      ).create()).resolveSymbolicLinksSync();
      await fixture.app.settings.save(
        workspace: a,
        model: const ModelDescriptor('aidea', 'chat'),
      );
      await fixture.app.models.refreshCatalog();
      id = await fixture.app.agent.create(conversation);
      await fixture.app.agent.open(id);
      fixture.server.listen((request) async {
        requests.add(await utf8.decoder.bind(request).join());
        await reply(
          request.response,
          tool: requests.length == 1 ? scheduleCreateToolName : null,
          args: const {
            'title': title,
            'instruction': 'Read project B',
            'frequency': 'weekdays',
            'hour': 9,
            'minute': 0,
          },
          text: 'Schedule created in this conversation.',
        );
      });
    });
    addTearDown(() {
      product.services = null;
      tester.view.reset();
      host.dispose();
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 1000);
    product.services = Future.value(fixture.app);
    final agent = fixture.app.agent;
    final local = fixture.app.localSchedules!;

    Future<void> until(bool Function() ready) async {
      for (var attempt = 0; attempt < 160 && !ready(); attempt++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 60));
      }
      expect(ready(), isTrue);
    }

    Future<void> tap(Finder target) => io(tester, () => tester.tap(target));

    Future<void> openSchedulePage() async {
      await tap(find.widgetWithText(AideaNavItem, '定时任务'));
      await until(() => find.text(title).hitTestable().evaluate().isNotEmpty);
    }

    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() {
      messenger.setMockMethodCallHandler(MacSecretStore.channel, null);
    });

    Future<void> switchWorkspace(String path) async {
      messenger.setMockMethodCallHandler(MacSecretStore.channel, (call) async {
        return call.method == 'directory' ? path : null;
      });
      await tap(find.byType(AideaWorkspacePill).hitTestable());
      final picker = find.text('选择其他文件夹…').hitTestable();
      await until(() => picker.evaluate().isNotEmpty);
      await tap(picker);
      await until(
        () =>
            agent.info(id).workspace == path &&
            agent.loaded(id)?.workspace.path == path &&
            tester
                    .widget<AideaWorkspacePill>(find.byType(AideaWorkspacePill))
                    .tooltip ==
                path &&
            !tester.widget<AideaComposer>(find.byType(AideaComposer)).busy,
      );
    }

    final conversationRow = find.byWidgetPredicate(
      (widget) =>
          widget is AideaConversationRow && widget.title == conversation,
    );

    Future<void> openConversation() async {
      await until(() => conversationRow.hitTestable().evaluate().isNotEmpty);
      await tap(conversationRow);
      await until(
        () =>
            tester.widget<AideaConversationRow>(conversationRow).selected &&
            find.byType(AideaWorkspacePill).hitTestable().evaluate().isNotEmpty,
      );
    }

    try {
      await tester.pumpWidget(const product.AideaApp());
      await openConversation();
      final rootJournal = agent.journalForWorkspace(id, a);
      await switchWorkspace(b);
      final nested = agent.journalForWorkspace(id, b);
      final childId = p.basename(nested.path);
      expect(childId, isNot(id));
      expect(p.isWithin(rootJournal.path, nested.path), isTrue);
      expect(
        () => agent.journalForWorkspace(id, a, journalId: childId),
        throwsStateError,
      );

      final composer = find.descendant(
        of: find.byType(AideaComposer),
        matching: find.byType(EditableText),
      );
      await tester.enterText(composer, '每个工作日 9:00 整理 B 工作区');
      final send = find.bySemanticsLabel('发送').hitTestable();
      await until(() => send.evaluate().isNotEmpty);
      await tap(send);
      final approve = find.widgetWithText(AideaButton, '批准');
      await until(() => approve.hitTestable().evaluate().isNotEmpty);
      expect(local.list(), isEmpty);
      await tap(approve);
      await until(
        () => local.list().isNotEmpty && agent.loaded(id)?.busy == false,
      );
      final plan = local.list().single;
      expect(plan.draft.conversationId, id);
      expect(plan.target.workspace, b);
      expect(plan.journalId, childId);
      expect(requests.last, contains('结果留在当前对话'));

      await switchWorkspace(a);
      host.loseExecutionReply = true;
      host.receiptReadable = false;
      await io(tester, () async {
        now = plan.nextAt!;
        await local.tick();
      });
      final pending = local.runs(plan.id).single;
      expect(pending.state, ScheduleRunState.reconciling);
      expect(host.modelCalls, 1);
      expect(local.list().single.enabled, isTrue);
      await io(tester, () async {
        host.receiptReadable = true;
        await local.tick();
        await local.tick();
      });
      final completed = local.runs(plan.id).single;
      expect(completed.state, ScheduleRunState.completed);
      expect(completed.requestId, pending.requestId);
      expect(completed.turnId, host.committedTurnId);
      expect(host.modelCalls, 1);
      expect(await tester.runAsync(() => agent.searchMessages(id)), isEmpty);
      expect(agent.loaded(id)?.visibleReply(completed.turnId!), isNull);

      await openSchedulePage();
      await tap(find.text(title).hitTestable());
      await until(() => find.text('这次运行的结果已不可用').evaluate().isNotEmpty);
      expect(agent.info(id).workspace, a);
      expect(find.text(result), findsNothing);
      await openConversation();
      await switchWorkspace(b);
      await openSchedulePage();
      await tap(find.text(title).hitTestable());
      await until(() => find.text(result).hitTestable().evaluate().isNotEmpty);
      expect(agent.selected, id);
      expect(agent.loaded(id)?.visibleReply(completed.turnId!)?.body, result);
    } finally {
      await tester.pumpWidget(const SizedBox());
      var disposed = false;
      Object? failure;
      await io(tester, () async {
        unawaited(
          fixture.app.dispose().then(
            (_) => disposed = true,
            onError: (Object error) {
              failure = error;
              disposed = true;
            },
          ),
        );
      });
      await flush(tester, () => disposed);
      expect(failure, isNull);
    }
  });
}
