import 'dart:async';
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

void main() => testWidgets(
  'SC-01/02 open the scheduled result from the normal product entry',
  runScheduleCombination,
);

Future<void> runScheduleCombination(
  WidgetTester tester, {
  Future<void> Function(String scene)? capture,
  Widget Function(Widget)? wrap,
}) async {
  late V3AppServices app;
  late ScheduleConversationHost host;
  late LocalSchedulePlan plan;
  late String conversation;
  final root = Directory.systemTemp.createTempSync('aidea-schedule-combined-');
  final work = Directory('${root.path}/work')..createSync();
  final support = Directory('${root.path}/app');
  var now = DateTime.utc(2027, 1, 4);
  var requests = 0;
  Future<void> bootstrap({bool receiptReadable = true}) async {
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
          host = ScheduleConversationHost(agent, support)
            ..receiptReadable = receiptReadable,
      localScheduleClock: () => now,
    );
    await app.credentialsReady;
  }

  Future<void> mount() async {
    product.services = Future.value(app);
    // No UI service override: Desktop binds the app's S1 service.
    const entry = product.AideaApp();
    await tester.pumpWidget(wrap?.call(entry) ?? entry);
    await flush(tester, () => find.byType(AideaComposer).evaluate().isNotEmpty);
    await openSchedulePage(tester);
  }

  await io(tester, () async {
    await bootstrap();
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
    await host.appendTurn(
      plan,
      'earlier',
      List.filled(35, '更早的对话内容').join('\n\n'),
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
  await mount();
  expect(count(tester), '1');
  const rule = '工作日 09:00';
  final summary = find.textContaining('$rule · 下次 ');
  expect(plan.nextAt, DateTime.utc(2027, 1, 4, 1));
  if (Platform.environment['GUL13_EXPECT_DIFFERENT_ZONE'] == '1') {
    final local = plan.nextAt!.toLocal();
    expect(local.weekday, DateTime.sunday);
    expect(local.hour, 17);
    expect(
      tester.widget<Text>(summary).data,
      endsWith('09:00（Asia/Singapore）'),
    );
    expect(
      RegExp('Asia/Singapore').allMatches(tester.widget<Text>(summary).data!),
      hasLength(1),
    );
  }
  if (Platform.environment['TZ'] == 'Asia/Singapore') {
    expect(tester.widget<Text>(summary).data, endsWith('09:00'));
  }
  final next = tester.widget<Text>(summary).data!.substring('$rule · '.length);
  await tester.tap(summary);
  await tester.pumpAndSettle();
  expect(find.text('汇总待办'), findsOneWidget);
  expect(
    find.descendant(
      of: find.byType(AideaGroupedSurface),
      matching: find.text('fixture-model'),
    ),
    findsOneWidget,
  );

  final selectionBeforeRun = app.agent.selected;
  await tester.tap(find.text('定时汇总'));
  await tester.pumpAndSettle();
  expect(find.text('还没有运行过 · $next'), findsOneWidget);
  expect(app.agent.selected, selectionBeforeRun);
  expect(find.widgetWithText(AideaButton, '新建'), findsOneWidget);
  expect(app.localSchedules!.runs(plan.id), isEmpty);
  await capture?.call('SC-02-before-first-run');

  await io(tester, () => tester.tap(find.byType(AideaSwitch)));
  await flush(
    tester,
    () =>
        find.textContaining('$rule · 已暂停').evaluate().isNotEmpty &&
        tester.widget<AideaSwitch>(find.byType(AideaSwitch)).onChanged != null,
  );
  expect(app.localSchedules!.list().single.enabled, isFalse);
  expect(count(tester), isNull);

  await io(tester, () => tester.tap(find.byType(AideaSwitch)));
  await flush(tester, () => count(tester) == '1');
  await io(tester, () async {
    host.loseExecutionReply = true;
    host.receiptReadable = false;
    now = app.localSchedules!.list().single.nextAt!;
    await app.localSchedules!.tick();
    await app.localSchedules!.tick();
  });
  await flush(tester, () => find.text('正在确认运行结果').evaluate().isNotEmpty);
  final pending = app.localSchedules!.runs(plan.id).single;
  expect(pending.state, ScheduleRunState.reconciling);
  expect(pending.turnId, isNull);
  final turnId = host.committedTurnId;
  expect(turnId, isNotEmpty);
  expect(host.modelCalls, 1);
  expect(host.recoveredRequests.toSet(), {pending.requestId});
  expect(count(tester), '1');
  await io(tester, () => tester.tap(find.text('定时汇总')));
  await flush(
    tester,
    () => find.textContaining('正在确认运行结果 · 下次 ').evaluate().isNotEmpty,
  );
  expect(app.agent.selected, selectionBeforeRun);
  expect(find.widgetWithText(AideaButton, '新建'), findsOneWidget);
  await capture?.call('SC-02-receipt-unavailable');
  await io(
    tester,
    () => host.appendTurn(
      plan,
      'later',
      List.filled(35, '后续普通对话内容').join('\n\n'),
    ),
  );

  Future<void> openResult(String scene) async {
    await io(tester, () => tester.tap(find.text('定时汇总')));
    final result = find.text('本机定时验证结果');
    await flush(tester, () => result.hitTestable().evaluate().isNotEmpty);
    expect(app.agent.selected, conversation);
    expect(
      app.agent.loaded(conversation)!.visibleReply(turnId!)?.body,
      '本机定时验证结果',
    );
    expect(find.widgetWithText(AideaButton, '新建'), findsNothing);
    await capture?.call(scene);
  }

  await tester.pumpWidget(const SizedBox());
  var disposed = false;
  Object? disposeError;
  await io(tester, () async {
    // The old UI may have started journal work in the widget test zone.
    // Keep pumping that zone while the app closes its real files.
    unawaited(
      app.dispose().then(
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
  await io(tester, () async {
    host.dispose();
    await bootstrap(receiptReadable: false);
  });
  await mount();
  expect(count(tester), '1');
  await flush(tester, () => find.text('正在确认运行结果').evaluate().isNotEmpty);
  await io(tester, () async {
    host.receiptReadable = true;
    await app.localSchedules!.tick();
  });
  await flush(tester, () => find.text('上次运行 · 已完成').evaluate().isNotEmpty);
  final recovered = app.localSchedules!.runs(plan.id).single;
  expect(recovered.state, ScheduleRunState.completed);
  expect(recovered.requestId, pending.requestId);
  expect(recovered.turnId, turnId);
  expect(host.recoveredRequests.toSet(), {pending.requestId});
  expect(count(tester), '1');
  await capture?.call('SC-02-reconnected-list');
  await openResult('SC-02-exact-result');
  await openSchedulePage(tester);
  expect(count(tester), '1');
  expect(find.text('上次运行 · 已完成'), findsOneWidget);
  expect(host.modelCalls, 0);
  expect(requests, 0);
  await tester.pumpWidget(const SizedBox());
}
