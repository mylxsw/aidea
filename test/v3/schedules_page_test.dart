import 'dart:async';
import 'dart:convert';

import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/app/bootstrap.dart' as product;
import 'package:askaide/v3/models/config.dart';
import 'package:askaide/v3/settings/store.dart';
import 'package:askaide/v3/ui/schedule_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';
import 'review_r2_test.dart' show io;
import 'review_regression_test.dart' as ui;
import 'session_test.dart' show reply;

class ControlledSchedules extends ChangeNotifier
    implements SchedulePageService {
  final plans = <String, SchedulePlan>{};
  final records = <String, List<ScheduleRun>>{};
  final writes = <(String, bool, int)>[];
  Future<List<SchedulePlan>>? heldRead;
  bool failList = false;

  @override
  Listenable get changes => this;

  @override
  Future<List<SchedulePlan>> list() async {
    if (failList) throw StateError('unavailable');
    return heldRead ?? plans.values.toList();
  }

  void publish() => notifyListeners();

  @override
  Future<List<ScheduleRun>> runs(String id) async => records[id] ?? [];

  @override
  Future<void> setEnabled(
    String id,
    bool enabled, {
    required int expectedRevision,
  }) async {
    writes.add((id, enabled, expectedRevision));
    final before = plans[id]!;
    if (before.revision != expectedRevision) {
      throw const ScheduleRevisionConflict();
    }
    plans[id] = SchedulePlan(
      id: id,
      name: before.name,
      rule: before.rule,
      instruction: before.instruction,
      model: before.model,
      conversationId: before.conversationId,
      waitingReason: before.waitingReason,
      revision: expectedRevision + 1,
      enabled: enabled,
      nextAt: enabled ? DateTime(2027, 1, 4, 9) : null,
    );
    publish();
  }
}

SchedulePlan makePlan({
  String id = 'daily',
  String name = '整理晨报',
  String? conversationId,
  int revision = 3,
  bool enabled = true,
  String? waitingReason,
}) => SchedulePlan(
  id: id,
  name: name,
  rule: '工作日 09:00',
  instruction: '汇总行业新闻，标出处和日期',
  model: '本机测试模型',
  conversationId: conversationId,
  enabled: enabled,
  revision: revision,
  nextAt: enabled ? DateTime(2027, 1, 4, 9) : null,
  waitingReason: waitingReason,
);

Future<Fixture> mountScheduleHost(
  WidgetTester tester,
  ControlledSchedules store, {
  bool mobile = false,
  Size? size,
  bool signedIn = false,
  Future<void> Function(Fixture)? prepare,
  Widget Function(Widget)? wrap,
}) async {
  final fixture = Fixture(
    mobile: mobile,
    disposeTimeout: const Duration(seconds: 5),
  );
  await io(tester, () async {
    await fixture.start(login: signedIn);
    const model = ModelDescriptor('local', 'scheduled-test', name: '本机测试模型');
    final provider = ModelProviderConfig('local', fixture.url);
    await fixture.app.models.credentials(provider, key: '');
    await fixture.app.settings.save(
      model: model,
      appearance: Appearance.light,
      workspace: fixture.work.path,
      providers: [provider],
      customModels: [model],
    );
    await prepare?.call(fixture);
  });
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size ?? const Size(1280, 800);
  if (mobile) {
    tester.view.padding = const FakeViewPadding(top: 54, bottom: 34);
    tester.view.viewPadding = const FakeViewPadding(top: 54, bottom: 34);
  }
  product.services = Future.value(fixture.app);
  addTearDown(() {
    tester.view.reset();
    product.services = null;
    store.dispose();
  });
  final app = product.AideaApp(schedules: store);
  await tester.pumpWidget(wrap?.call(app) ?? app);
  await tester.pumpAndSettle();
  return fixture;
}

Future<void> openSchedulePage(WidgetTester tester, {bool phone = false}) async {
  if (phone) {
    await tester.tap(find.byTooltip('打开侧栏'));
    await tester.pumpAndSettle();
  }
  await tester.tap(find.widgetWithText(AideaNavItem, '定时任务'));
  await tester.pumpAndSettle();
  expect(find.widgetWithText(AideaButton, '新建'), findsOneWidget);
}

String? count(WidgetTester tester) => tester
    .widgetList<Text>(find.byKey(const ValueKey('enabled-schedule-count')))
    .firstOrNull
    ?.data;

void main() {
  testWidgets(
    'SC-01 expansion, current runs and versioned switch share the sidebar snapshot',
    (tester) async {
      final service = ControlledSchedules();
      service.plans['daily'] = makePlan(waitingReason: '等待对话空闲');
      final next = DateTime.utc(2027, 1, 4, 1);
      service.records['daily'] = [
        ScheduleRun(dueAt: next, status: ScheduleRunStatus.queued),
        ScheduleRun(
          dueAt: next.subtract(const Duration(days: 1)),
          status: ScheduleRunStatus.completed,
        ),
      ];
      await mountScheduleHost(tester, service);

      await openSchedulePage(tester);
      expect(count(tester), '1');
      expect(find.text('排队中'), findsOneWidget);
      expect(find.text('等待对话空闲'), findsOneWidget);
      expect(find.text('本机测试模型'), findsNothing);
      await tester.tap(find.text('工作日 09:00 · 下次 1/4 09:00'));
      await tester.pumpAndSettle();
      expect(find.text('本机测试模型'), findsOneWidget);
      expect(find.text('汇总行业新闻，标出处和日期'), findsOneWidget);

      service.records['daily'] = [
        ScheduleRun(dueAt: next, status: ScheduleRunStatus.running),
      ];
      service.publish();
      await tester.pumpAndSettle();
      expect(find.text('执行中'), findsOneWidget);
      expect(find.text('汇总行业新闻，标出处和日期'), findsOneWidget);

      service.plans['daily'] = makePlan(revision: 4);
      await tester.tap(find.byType(AideaSwitch));
      await tester.pumpAndSettle();
      expect(service.writes, [('daily', false, 3)]);
      expect(find.text('计划已变更，请核对后再操作'), findsOneWidget);
      expect(
        tester.widget<AideaSwitch>(find.byType(AideaSwitch)).value,
        isTrue,
      );
      expect(count(tester), '1');

      await tester.tap(find.byType(AideaSwitch));
      await tester.pumpAndSettle();
      expect(service.writes.last, ('daily', false, 4));
      expect(find.text('工作日 09:00 · 已暂停'), findsOneWidget);
      expect(find.text('执行中'), findsOneWidget);
      expect(count(tester), isNull);

      service.records['daily'] = [
        ScheduleRun(dueAt: next, status: ScheduleRunStatus.interrupted),
      ];
      service.publish();
      await tester.pumpAndSettle();
      expect(find.text('上次运行 · 已中断'), findsOneWidget);

      await tester.tap(find.byType(AideaSwitch));
      await tester.pumpAndSettle();
      expect(service.writes.last, ('daily', true, 5));
      expect(count(tester), '1');
      expect(find.text('工作日 09:00 · 下次 1/4 09:00'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'SC-02 linked plans stay in the list until there is a valid receipt',
    (tester) async {
      final service = ControlledSchedules();
      service.plans['daily'] = makePlan();
      late String original;
      final fixture = await mountScheduleHost(
        tester,
        service,
        prepare: (fixture) async {
          original = await fixture.app.agent.create('原始晨报对话');
          service.plans['weekly'] = makePlan(
            id: 'weekly',
            name: '查看每周汇总',
            conversationId: original,
          );
          service.plans['gone'] = makePlan(
            id: 'gone',
            name: '已移除对话的任务',
            conversationId: 'gone',
            enabled: false,
          );
          service.records['gone'] = [
            ScheduleRun(
              dueAt: DateTime(2027, 1, 4, 9),
              status: ScheduleRunStatus.completed,
              turnId: 'gone-turn',
            ),
          ];
        },
      );
      await openSchedulePage(tester);
      final selectionBeforeRun = fixture.app.agent.selected;
      await tester.tap(find.text('整理晨报'));
      await tester.pumpAndSettle();
      expect(find.text('还没有运行过 · 下次 1/4 09:00'), findsOneWidget);
      await tester.tap(find.text('已移除对话的任务'));
      await tester.pumpAndSettle();
      expect(find.text('关联对话已不可用'), findsOneWidget);

      await tester.tap(find.text('查看每周汇总'));
      await tester.pumpAndSettle();
      expect(find.text('还没有运行过 · 下次 1/4 09:00'), findsOneWidget);
      final at = DateTime(2027, 1, 4, 9);
      service.records['weekly'] = [
        ScheduleRun(dueAt: at, status: ScheduleRunStatus.completed),
        ScheduleRun(
          dueAt: at,
          status: ScheduleRunStatus.completed,
          turnId: ' ',
        ),
        ScheduleRun(
          dueAt: at,
          status: ScheduleRunStatus.running,
          turnId: 'busy',
        ),
      ];
      service.publish();
      await tester.pumpAndSettle();
      await tester.tap(find.text('查看每周汇总'));
      await tester.pumpAndSettle();
      expect(find.text('还没有可查看的运行结果 · 下次 1/4 09:00'), findsOneWidget);
      service.records['weekly'] = [
        ScheduleRun(
          dueAt: at,
          status: ScheduleRunStatus.completed,
          turnId: 'missing',
        ),
      ];
      await io(tester, () => tester.tap(find.text('查看每周汇总')));
      await ui.flush(
        tester,
        () => find.text('这次运行的结果已不可用').evaluate().isNotEmpty,
      );
      expect(fixture.app.agent.selected, selectionBeforeRun);
      expect(find.widgetWithText(AideaButton, '新建'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'SC-03 opens a focused prefill and sends through the normal conversation flow',
    (tester) async {
      final service = ControlledSchedules();
      final requests = <String>[];
      final fixture = await mountScheduleHost(
        tester,
        service,
        prepare: (fixture) async {
          fixture.server.listen((request) async {
            requests.add(await utf8.decoder.bind(request).join());
            await reply(request.response);
          });
        },
      );
      final composer = find.descendant(
        of: find.byType(AideaComposer),
        matching: find.byType(EditableText),
      );
      await tester.enterText(composer, '原草稿');
      await openSchedulePage(tester);
      expect(find.text('还没有定时任务'), findsOneWidget);
      await tester.tap(find.widgetWithText(AideaButton, '新建'));
      await tester.pumpAndSettle();
      final editor = tester.widget<EditableText>(composer);
      expect(editor.controller.text, '每个工作日 9:00 ');
      expect(
        editor.controller.selection.baseOffset,
        editor.controller.text.length,
      );
      expect(editor.focusNode.hasFocus, isTrue);
      expect(find.text('切换草稿'), findsOneWidget);
      expect(fixture.app.agent.sessions, isEmpty);
      const input = '每个工作日 9:00 整理晨报';
      await tester.enterText(composer, input);
      await tester.pump();
      await io(
        tester,
        () => tester.tap(find.bySemanticsLabel('发送').hitTestable()),
      );
      await ui.flush(tester, () {
        final id = fixture.app.agent.selected;
        return id != null &&
            fixture.app.agent.loaded(id)?.busy == false &&
            find.text('hello').evaluate().isNotEmpty;
      });
      expect(requests.any((text) => text.contains(input)), isTrue);
      final id = fixture.app.agent.sessions.single.id;
      expect(fixture.app.agent.info(id).title, contains('整理晨报'));
      // Publish what the GUL-14 tool would have committed, using the conversation
      // actually created above. The ordinary chat transport is exercised here.
      service.plans['daily'] = makePlan(conversationId: id);
      service.publish();
      await tester.pumpAndSettle();
      expect(count(tester), '1');
      await openSchedulePage(tester);
      expect(find.text('整理晨报'), findsOneWidget);
      expect(requests.where((text) => text.contains(input)), hasLength(1));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'SC-01 compact touch adjusts the switch hit area and closes the drawer',
    (tester) async {
      final service = ControlledSchedules()..plans['daily'] = makePlan();
      await mountScheduleHost(
        tester,
        service,
        mobile: true,
        size: const Size(393, 852),
      );
      await openSchedulePage(tester, phone: true);
      expect(find.text('整理晨报').hitTestable(), findsOneWidget);
      final visual = tester.getRect(find.byType(AideaSwitch));
      expect(visual.size, const Size(51, 31));
      await tester.tapAt(visual.topCenter - const Offset(0, 5));
      await tester.pumpAndSettle();
      expect(service.writes.single, ('daily', false, 3));
      expect(find.text('工作日 09:00 · 已暂停'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(AideaComposer), findsOneWidget);

      await openSchedulePage(tester, phone: true);
      final button = tester.getRect(find.widgetWithText(AideaButton, '新建'));
      expect(button.height, 34);
      await tester.tapAt(button.topCenter - const Offset(0, 4));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<AideaComposer>(find.byType(AideaComposer))
            .controller!
            .text,
        '每个工作日 9:00 ',
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'schedule read error can retry and an old account response stays hidden',
    (tester) async {
      final service = ControlledSchedules()..failList = true;
      final fixture = await mountScheduleHost(tester, service, signedIn: true);
      await openSchedulePage(tester);
      expect(find.text('无法读取定时任务'), findsOneWidget);
      final oldResponse = Completer<List<SchedulePlan>>();
      service.failList = false;
      service.heldRead = oldResponse.future;
      await tester.tap(find.widgetWithText(AideaButton, '重试'));
      await tester.pumpAndSettle();

      service.heldRead = null;
      await io(tester, fixture.app.account.logout);
      await tester.pumpAndSettle();
      expect(find.text('还没有定时任务'), findsOneWidget);
      oldResponse.complete([makePlan(name: '上一个账户专用')]);
      await tester.pumpAndSettle();
      expect(find.text('上一个账户专用'), findsNothing);
      expect(count(tester), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
