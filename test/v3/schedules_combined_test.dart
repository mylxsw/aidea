import 'dart:io';

import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/app/bootstrap.dart' as product;
import 'package:askaide/v3/app/services.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:askaide/v3/scheduling/local_schedule_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';

import 'fixture.dart' show Memory;
import 'fixtures/schedule_conversation_host.dart';
import 'review_r2_test.dart' show io;
import 'review_regression_test.dart' show flush;
import 'schedules_page_test.dart' show count, openSchedulePage;

void main() {
  testWidgets('SC-01/02 use the #175 service from the normal product entry', (
    tester,
  ) async {
    late V3AppServices app;
    late ScheduleConversationHost host;
    late LocalSchedulePlan plan;
    late String conversation;
    final root = Directory.systemTemp.createTempSync(
      'aidea-schedule-combined-',
    );
    final work = Directory('${root.path}/work')..createSync();
    final support = Directory('${root.path}/app');
    var now = DateTime.utc(2027, 1, 4);
    var requests = 0;
    await io(tester, () async {
      app = await V3AppServices.bootstrap(
        directory: support,
        home: root,
        secrets: Memory(),
        apiBaseUrl: 'http://127.0.0.1:9',
        client: MockClient((_) async {
          requests++;
          throw StateError('Unexpected network request');
        }),
        localScheduleHost: (agent, _) =>
            host = ScheduleConversationHost(agent, support),
        localScheduleClock: () => now,
      );
      await app.credentialsReady;
      conversation = await app.agent.create(
        '原始定时对话',
        workspace: work,
        model: const ModelDescriptor('fixture-provider', 'fixture-model'),
      );
      plan = await app.localSchedules!.create(
        ScheduleDraft(
          title: '定时汇总',
          conversationId: conversation,
          instruction: '汇总待办',
          rule: ScheduleRule.recurring(
            frequency: ScheduleFrequency.weekdays,
            timeZone: 'Asia/Singapore',
            hour: 9,
            minute: 0,
          ),
        ),
        creationKey: 'product-combined',
      );
    });
    addTearDown(() async {
      product.services = null;
      tester.view.reset();
      await app.dispose();
      host.dispose();
      await root.delete(recursive: true);
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    product.services = Future.value(app);
    // No UI service override: Desktop binds the app's S1 service.
    await tester.pumpWidget(const product.AideaApp());
    await flush(tester, () => find.byType(AideaComposer).evaluate().isNotEmpty);

    await openSchedulePage(tester);
    expect(count(tester), '1');
    await tester.tap(find.textContaining('工作日 09:00 · 下次'));
    await tester.pumpAndSettle();
    expect(find.text('汇总待办'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AideaGroupedSurface),
        matching: find.text('fixture-model'),
      ),
      findsOneWidget,
    );

    await io(tester, () => tester.tap(find.byType(AideaSwitch)));
    await flush(
      tester,
      () => find.text('工作日 09:00 · 已暂停').evaluate().isNotEmpty,
    );
    expect(app.localSchedules!.list().single.enabled, isFalse);
    expect(count(tester), isNull);

    await io(tester, () => tester.tap(find.byType(AideaSwitch)));
    await flush(tester, () => count(tester) == '1');
    await io(tester, () async {
      now = app.localSchedules!.list().single.nextAt!;
      await app.localSchedules!.tick();
      await app.localSchedules!.tick();
    });
    await flush(tester, () => find.text('上次运行 · 已完成').evaluate().isNotEmpty);
    expect(
      app.localSchedules!.runs(plan.id).single.state,
      ScheduleRunState.completed,
    );
    expect(host.modelCalls, 1);
    expect(requests, 0);

    await io(tester, () => tester.tap(find.text('定时汇总')));
    await flush(tester, () => find.text('本机定时验证结果').evaluate().isNotEmpty);
    expect(app.agent.selected, conversation);
    expect(find.widgetWithText(AideaButton, '新建'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
