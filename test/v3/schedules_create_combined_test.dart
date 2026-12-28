import 'dart:async';
import 'dart:convert';

import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/app/bootstrap.dart' as product;
import 'package:askaide/v3/models/config.dart';
import 'package:askaide/v3/scheduling/local_schedule_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';
import 'fixtures/schedule_conversation_host.dart';
import 'review_r2_test.dart' show io;
import 'review_regression_test.dart' show flush;
import 'schedules_page_test.dart' show count, openSchedulePage;
import 'session_test.dart' show reply;

void main() {
  for (final keyboard in [false, true]) {
    testWidgets('SC-03 real tool through ${keyboard ? 'Enter' : 'Send'}', (
      tester,
    ) async {
      late Fixture fixture;
      late ScheduleConversationHost host;
      final requests = <String>[];
      final now = DateTime.utc(2027, 1, 3, 23);
      const input = '每个工作日 9:00 整理晨报';
      const confirmation =
          '2027-01-04 09:00 Asia/Shanghai. Results stay in this conversation.';
      await io(tester, () async {
        fixture = Fixture(
          disposeTimeout: const Duration(seconds: 6),
          managedChat: true,
          localScheduleTimeZone: 'Asia/Shanghai',
          localScheduleClock: () => now,
          localScheduleHost: (agent, _) =>
              host = ScheduleConversationHost(agent),
        );
        await fixture.start();
        await fixture.app.settings.save(
          workspace: fixture.work.path,
          model: const ModelDescriptor('aidea', 'chat'),
        );
        await fixture.app.models.refreshCatalog();
        fixture.server.listen((request) async {
          requests.add(await utf8.decoder.bind(request).join());
          await reply(
            request.response,
            tool: requests.length == 1 ? scheduleCreateToolName : null,
            args: const {
              'title': 'Morning report',
              'instruction': 'Summarize the morning report',
              'frequency': 'weekdays',
              'hour': 9,
              'minute': 0,
            },
            text: confirmation,
          );
        });
      });
      addTearDown(() {
        product.services = null;
        tester.view.reset();
        host.dispose();
      });
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      product.services = Future.value(fixture.app);
      Future<void> waitUntil(bool Function() predicate) async {
        for (var attempt = 0; attempt < 160 && !predicate(); attempt++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 60));
        }
        expect(predicate(), isTrue);
      }

      try {
        await tester.pumpWidget(const product.AideaApp());
        await flush(
          tester,
          () => find.byType(AideaComposer).evaluate().isNotEmpty,
        );
        await openSchedulePage(tester);
        expect(count(tester), isNull);
        await tester.tap(find.widgetWithText(AideaButton, '新建'));
        await tester.pumpAndSettle();
        final composer = find.descendant(
          of: find.byType(AideaComposer),
          matching: find.byType(EditableText),
        );
        expect(
          tester.widget<EditableText>(composer).controller.text,
          '每个工作日 9:00 ',
        );
        expect(
          tester.widget<EditableText>(composer).focusNode.hasFocus,
          isTrue,
        );
        await tester.enterText(composer, input);
        await tester.pump();
        await io(
          tester,
          () => keyboard
              ? tester.sendKeyEvent(LogicalKeyboardKey.enter)
              : tester.tap(find.bySemanticsLabel('发送').hitTestable()),
        );
        await flush(
          tester,
          () => find.byType(AideaConfirmCard).evaluate().isNotEmpty,
        );
        expect(fixture.app.localSchedules!.list(), isEmpty);
        expect(
          tester.widget<AideaConfirmCard>(find.byType(AideaConfirmCard)).tool,
          '创建本机定时任务',
        );
        await io(
          tester,
          () => tester.tap(find.widgetWithText(AideaButton, '批准')),
        );
        await waitUntil(() {
          final selected = fixture.app.agent.selected;
          return selected != null &&
              fixture.app.agent.loaded(selected)?.busy == false &&
              find.text(confirmation).evaluate().isNotEmpty &&
              count(tester) == '1';
        });
        final local = fixture.app.localSchedules!;
        final plan = local.list().single;
        expect(plan.draft.conversationId, fixture.app.agent.selected);
        expect(plan.target.workspace, fixture.work.resolveSymbolicLinksSync());
        expect(plan.nextAt, DateTime.utc(2027, 1, 4, 1));
        expect(requests.first, contains(input));
        expect(requests.last, contains('结果留在当前对话'));
        expect(host.modelCalls, 0);
        expect(count(tester), '1');
        await io(
          tester,
          () => tester.tap(find.widgetWithText(AideaNavItem, '定时任务')),
        );
        await waitUntil(
          () => find.text('Morning report').hitTestable().evaluate().isNotEmpty,
        );
      } finally {
        await tester.pumpWidget(const SizedBox());
        var disposed = false;
        Object? disposeError;
        await io(tester, () async {
          unawaited(
            fixture.app.dispose().then(
              (_) => disposed = true,
              onError: (Object error) {
                disposeError = error;
                disposed = true;
              },
            ),
          );
        });
        await flush(tester, () => disposed);
        expect(disposeError, isNull);
      }
    });
  }
}
