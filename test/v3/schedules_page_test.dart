import 'dart:async';
import 'dart:convert';
import 'dart:io' show ContentType, Directory, File;

import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/app/bootstrap.dart' as product;
import 'package:askaide/v3/models/config.dart';
import 'package:askaide/v3/security/secret_store.dart';
import 'package:askaide/v3/settings/store.dart';
import 'package:askaide/v3/ui/desktop.dart';
import 'package:askaide/v3/ui/schedule_labels.dart';
import 'package:askaide/v3/ui/schedule_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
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
  String? timeZone,
  DateTime? nextAt,
}) => SchedulePlan(
  id: id,
  name: name,
  rule: '工作日 09:00',
  instruction: '汇总行业新闻，标出处和日期',
  model: '本机测试模型',
  conversationId: conversationId,
  enabled: enabled,
  revision: revision,
  nextAt: enabled ? nextAt ?? DateTime(2027, 1, 4, 9) : null,
  waitingReason: waitingReason,
  timeZone: timeZone,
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
    final insets = tester.view.physicalSize.shortestSide < 600
        ? const FakeViewPadding(top: 54, bottom: 34)
        : const FakeViewPadding(top: 24, bottom: 20);
    tester.view.padding = insets;
    tester.view.viewPadding = insets;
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

enum ScheduleFollowAction { send, regenerate, retry }

Future<void> runScheduledFollow(
  WidgetTester tester, {
  required bool phone,
  ScheduleFollowAction action = ScheduleFollowAction.send,
  Widget Function(Widget)? wrap,
  Future<void> Function()? capture,
}) async {
  final store = ControlledSchedules();
  late String id;
  var calls = 0;
  final fixture = await mountScheduleHost(
    tester,
    store,
    mobile: phone,
    wrap: wrap,
    size: phone ? const Size(393, 852) : const Size(1280, 800),
    prepare: (fixture) async {
      fixture.server.listen((request) async {
        await request.drain<void>();
        final response = request.response;
        calls++;
        if (action == ScheduleFollowAction.retry && calls == 2) {
          response.statusCode = 402;
          response.write('{"error":{"message":"quota"}}');
          await response.close();
          return;
        }
        response.headers.contentType = ContentType(
          'text',
          'event-stream',
          charset: 'utf-8',
        );
        final text = calls == 1
            ? '已定位的定时结果'
            : [...List.filled(65, '新回复的一段内容'), '新回复结尾'].join('\n\n');
        response.write(
          'data: ${jsonEncode({
            'choices': [
              {
                'index': 0,
                'delta': {'role': 'assistant', 'content': text},
                'finish_reason': 'stop',
              },
            ],
          })}\n\ndata: [DONE]\n\n',
        );
        await response.close();
      });
      id = await fixture.app.agent.create('对应原对话');
      await fixture.app.agent.send(id, '定时：汇总待办');
      store.plans['daily'] = makePlan(conversationId: id);
      store.records['daily'] = [
        ScheduleRun(
          dueAt: DateTime(2027, 1, 3),
          status: ScheduleRunStatus.completed,
          turnId: fixture.app.agent
              .loaded(id)!
              .conversation
              .messages
              .last
              .runId,
        ),
      ];
      if (action == ScheduleFollowAction.retry) {
        expect((await fixture.app.agent.send(id, '失败的后续请求'))?.status, 'failed');
      }
    },
  );
  await openSchedulePage(tester, phone: phone);
  await io(tester, () => tester.tap(find.text('整理晨报')));
  await ui.flush(
    tester,
    () => find.text('已定位的定时结果').hitTestable().evaluate().isNotEmpty,
  );
  switch (action) {
    case ScheduleFollowAction.send:
      final composer = find.descendant(
        of: find.byType(AideaComposer),
        matching: find.byType(EditableText),
      );
      await tester.enterText(composer, '接着展开说说');
      await tester.pump();
      await io(
        tester,
        () => tester.tap(find.bySemanticsLabel('发送').hitTestable()),
      );
    case ScheduleFollowAction.regenerate:
      await io(
        tester,
        () => tester.tap(find.byTooltip(AideaMessageAction.retry.label)),
      );
    case ScheduleFollowAction.retry:
      final retry = find.widgetWithText(AideaButton, '重试');
      await tester.ensureVisible(retry);
      await tester.pumpAndSettle();
      await io(tester, () => tester.tap(retry));
  }
  final last = find.text('新回复结尾');
  await ui.flush(
    tester,
    () =>
        fixture.app.agent.loaded(id)?.busy == false &&
        last.hitTestable().evaluate().isNotEmpty,
  );
  expect(Scrollable.of(tester.element(last)).position.extentAfter, lessThan(1));
  expect(calls, action == ScheduleFollowAction.retry ? 3 : 2);
  await capture?.call();
  await tester.pumpWidget(const SizedBox());
}

Future<void> runTouchScheduleSpacing(
  WidgetTester tester, {
  required Size size,
  Widget Function(Widget)? wrap,
  Future<void> Function()? capture,
}) async {
  final store = ControlledSchedules()
    ..plans['daily'] = makePlan()
    ..plans['confirming'] = makePlan(id: 'confirming', name: '确认运行的计划')
    ..plans['done'] = makePlan(id: 'done', name: '运行完成的计划')
    ..records['confirming'] = [
      ScheduleRun(
        dueAt: DateTime(2027, 1, 3),
        status: ScheduleRunStatus.reconciling,
      ),
    ]
    ..records['done'] = [
      ScheduleRun(
        dueAt: DateTime(2027, 1, 3),
        status: ScheduleRunStatus.completed,
      ),
    ];
  await mountScheduleHost(tester, store, mobile: true, size: size, wrap: wrap);
  await openSchedulePage(tester, phone: size.width < 1024);
  final plan = store.plans['daily']!;
  final time = find.text(scheduleSummary(plan)).first;
  final button = find.ancestor(of: time, matching: find.byType(TextButton));
  final timeTarget = tester.getRect(button);
  expect(timeTarget.height, greaterThanOrEqualTo(44));
  final bottomOfTarget = Offset(
    tester.getCenter(time).dx,
    timeTarget.bottom - 1,
  );
  await tester.tapAt(bottomOfTarget);
  await tester.pumpAndSettle();
  final group = find.byType(AideaGroupedSurface);
  final dividers = find.descendant(of: group, matching: find.byType(Divider));
  final model = find.descendant(of: group, matching: find.text(plan.model));
  expect(
    tester.getCenter(model).dy - tester.getCenter(time).dy,
    closeTo(30, 2),
  );
  for (final (text, bottom) in [
    (plan.instruction, tester.getTopLeft(dividers.at(0)).dy),
    ('正在确认运行结果', tester.getTopLeft(dividers.at(1)).dy),
    ('上次运行 · 已完成', tester.getBottomLeft(group).dy),
  ]) {
    expect(bottom - tester.getBottomLeft(find.text(text)).dy, closeTo(10, 0.5));
  }
  await capture?.call();
  await tester.tapAt(bottomOfTarget);
  await tester.pumpAndSettle();
  expect(model, findsNothing);
  await tester.pumpWidget(const SizedBox());
}

void main() {
  test(
    'schedule labels use plan dates and relative days across time zones',
    () {
      const zone = 'Pacific/Auckland';
      final plan = makePlan(
        timeZone: zone,
        nextAt: DateTime.utc(2027, 1, 3, 20),
      );
      expect(
        scheduleNextLabel(plan, now: DateTime.utc(2027, 1, 2, 20)),
        startsWith('下次 明天 09:00'),
      );
      expect(
        scheduleNextLabel(plan, now: DateTime.utc(2027, 1, 3, 18)),
        startsWith('下次 今天 09:00'),
      );
      expect(
        scheduleSummary(plan, now: DateTime.utc(2027, 1, 1, 20)),
        startsWith('工作日 09:00 · 下次 1/4 周一 09:00'),
      );
    },
  );

  for (final (platform, size, mobile, pageTop) in const [
    (TargetPlatform.macOS, Size(1280, 800), false, 74.0),
    (TargetPlatform.windows, Size(1280, 800), false, 98.0),
    (TargetPlatform.iOS, Size(820, 1180), true, 90.0),
    (TargetPlatform.iOS, Size(1180, 820), true, 90.0),
    (TargetPlatform.iOS, Size(393, 852), true, 112.0),
  ]) {
    testWidgets('SC-01 schedule layout at $platform ${size.width}', (
      tester,
    ) async {
      final store = ControlledSchedules()..plans['daily'] = makePlan();
      await mountScheduleHost(tester, store, mobile: mobile, size: size);
      await openSchedulePage(tester, phone: mobile && size.width < 1024);
      final page = find.byType(AideaPageContainer);
      final header = find.descendant(of: page, matching: find.text('定时任务'));
      final group = find.descendant(
        of: page,
        matching: find.byType(AideaGroupedSurface),
      );
      final icon = find.descendant(
        of: page,
        matching: find.byType(AideaSettingIcon),
      );
      final title = find.text('整理晨报');
      final time = find.text(scheduleSummary(store.plans['daily']!));
      final delta = tester.getCenter(time).dy - tester.getCenter(title).dy;
      expect(
        tester.getTopLeft(header).dy,
        inInclusiveRange(pageTop, pageTop + 8),
      );
      if (platform == TargetPlatform.macOS) {
        expect(tester.getTopLeft(group).dy, closeTo(128, 2));
        expect(tester.getSize(group).height, closeTo(61, 2));
      }
      expect(delta, closeTo(mobile ? 37 : 22, 2));
      if (mobile) {
        expect(
          tester.getCenter(icon).dy,
          closeTo(tester.getCenter(title).dy, 1),
        );
        for (final label in [title, time]) {
          final button = find.ancestor(
            of: label,
            matching: find.byType(TextButton),
          );
          expect(tester.getSize(button).height, greaterThanOrEqualTo(44));
        }
      }
      await tester.pumpWidget(const SizedBox());
    }, variant: TargetPlatformVariant.only(platform));
  }

  testWidgets('SC-01 empty card and full first-run hint at 1.6x on a phone', (
    tester,
  ) async {
    final store = ControlledSchedules();
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await mountScheduleHost(
      tester,
      store,
      mobile: true,
      size: const Size(393, 852),
    );
    await openSchedulePage(tester, phone: true);
    final card = find.descendant(
      of: find.byType(AideaPageContainer),
      matching: find.byType(AideaCard),
    );
    final icon = find.descendant(
      of: card,
      matching: find.byIcon(LucideIcons.clock),
    );
    expect(tester.getSize(icon), const Size(36, 36));
    expect(
      tester.widget<AideaCard>(card).padding,
      const EdgeInsets.symmetric(vertical: 44, horizontal: 20),
    );
    final plan = makePlan(
      timeZone: 'Pacific/Auckland',
      nextAt: DateTime.utc(2027, 1, 3, 20),
    );
    store.plans[plan.id] = plan;
    store.publish();
    await tester.pumpAndSettle();
    await tester.tap(find.text(plan.name));
    await tester.pumpAndSettle();
    final notice = find.text('还没有运行过 · ${scheduleNextLabel(plan)}');
    final paragraph = tester.renderObject<RenderParagraph>(notice);
    expect(paragraph.didExceedMaxLines, isFalse);
    expect(
      paragraph
          .getBoxesForSelection(
            TextSelection(
              baseOffset: 0,
              extentOffset: paragraph.text.toPlainText().length,
            ),
          )
          .map((box) => box.top)
          .toSet(),
      hasLength(greaterThan(1)),
    );
    store.records[plan.id] = [
      ScheduleRun(
        dueAt: DateTime(2027, 1, 3),
        status: ScheduleRunStatus.failed,
      ),
    ];
    store.publish();
    await tester.pumpAndSettle();
    await tester.tap(find.text(plan.name));
    await tester.pumpAndSettle();
    expect(tester.widget<AideaHud>(find.byType(AideaHud)).warning, isTrue);
    expect(find.text('上次运行失败 · ${scheduleNextLabel(plan)}'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  for (final platform in [TargetPlatform.macOS, TargetPlatform.iOS]) {
    for (final action in ScheduleFollowAction.values) {
      testWidgets(
        'SC-02 ${action.name} from a revealed result follows the reply on $platform',
        (tester) => runScheduledFollow(
          tester,
          phone: platform == TargetPlatform.iOS,
          action: action,
        ),
        variant: TargetPlatformVariant.only(platform),
      );
    }
  }

  for (final size in [
    const Size(393, 852),
    const Size(820, 1180),
    const Size(1180, 820),
  ]) {
    testWidgets(
      'SC-01 touch spacing leaves room for the last line at ${size.width}',
      (tester) => runTouchScheduleSpacing(tester, size: size),
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }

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
      await tester.tap(find.text(scheduleSummary(service.plans['daily']!)));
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
      expect(
        find.text(scheduleSummary(service.plans['daily']!)),
        findsOneWidget,
      );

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
      final next = scheduleNextLabel(service.plans['daily']!);
      await tester.tap(find.text('整理晨报'));
      await tester.pumpAndSettle();
      expect(find.text('还没有运行过 · $next'), findsOneWidget);
      await tester.tap(find.text('已移除对话的任务'));
      await tester.pumpAndSettle();
      expect(find.text('关联对话已不可用'), findsOneWidget);

      await tester.tap(find.text('查看每周汇总'));
      await tester.pumpAndSettle();
      expect(find.text('还没有运行过 · $next'), findsOneWidget);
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
      expect(find.text('还没有可查看的运行结果 · $next'), findsOneWidget);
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
    'SC-02 successful B result does not carry the A workspace warning',
    (tester) async {
      final service = ControlledSchedules();
      late String chat, workspaceB, turn;
      final fixture = await mountScheduleHost(
        tester,
        service,
        prepare: (fixture) async {
          final agent = fixture.app.agent;
          workspaceB = (Directory(
            '${fixture.root.path}/workspace-b',
          )..createSync()).resolveSymbolicLinksSync();
          fixture.server.listen((request) async {
            await request.drain<void>();
            await reply(request.response);
          });
          chat = await agent.create(
            '同一对话的两个工作区',
            workspace: Directory(workspaceB),
          );
          final result = await agent.send(chat, '定时运行 B');
          turn = result!.turnId;
          await agent.changeWorkspace(chat, fixture.work);
          service.plans['daily'] = makePlan(conversationId: chat);
          service.records['daily'] = [
            ScheduleRun(
              dueAt: DateTime(2027, 1, 4, 9),
              status: ScheduleRunStatus.completed,
              turnId: turn,
            ),
          ];
        },
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        MacSecretStore.channel,
        (call) async => call.method == 'directory' ? workspaceB : null,
      );
      addTearDown(
        () => messenger.setMockMethodCallHandler(MacSecretStore.channel, null),
      );

      await openSchedulePage(tester);
      final title = find.text('整理晨报');
      final warning = find.text('这次运行的结果已不可用');
      await io(tester, () => tester.tap(title));
      await ui.flush(tester, () => warning.evaluate().isNotEmpty);
      expect(find.text('hello'), findsNothing);
      // Walk through the sidebar and directory chooser before retrying the title.
      await io(tester, () => tester.tap(find.text('同一对话的两个工作区')));
      await ui.flush(
        tester,
        () => find.byType(AideaWorkspacePill).evaluate().isNotEmpty,
      );
      await tester.tap(find.byType(AideaWorkspacePill));
      await tester.pumpAndSettle();
      await io(tester, () => tester.tap(find.text('选择其他文件夹…')));
      await ui.flush(
        tester,
        () => fixture.app.agent.info(chat).workspace == workspaceB,
      );
      await openSchedulePage(tester);
      await io(tester, () => tester.tap(title));
      await ui.flush(
        tester,
        () =>
            title.evaluate().isEmpty &&
            fixture.app.agent.loaded(chat)?.visibleReply(turn)?.body == 'hello',
      );
      expect(fixture.app.agent.selected, chat);
      expect(warning, findsNothing);
      await tester.pumpWidget(const SizedBox());
      var disposed = false;
      await io(tester, () async {
        unawaited(fixture.app.dispose().then((_) => disposed = true));
      });
      await ui.flush(tester, () => disposed);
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

  testWidgets('SC-03 repeated untouched prefills do not queue drafts', (
    tester,
  ) async {
    await mountScheduleHost(tester, ControlledSchedules());
    final composer = find.descendant(
      of: find.byType(AideaComposer),
      matching: find.byType(EditableText),
    );
    for (var attempt = 0; attempt < 4; attempt++) {
      await openSchedulePage(tester);
      await tester.tap(find.widgetWithText(AideaButton, '新建'));
      await tester.pumpAndSettle();
      final editor = tester.widget<EditableText>(composer);
      expect(editor.controller.text, '每个工作日 9:00 ');
      expect(editor.focusNode.hasPrimaryFocus, isTrue);
      editor.controller.selection = const TextSelection.collapsed(offset: 0);
      await tester.pump();
      expect(find.text('切换草稿'), findsNothing);
    }
    await openSchedulePage(tester);
    await tester.tap(find.widgetWithText(AideaNavItem, '新对话'));
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(composer).controller.text, isEmpty);
    expect(find.text('切换草稿'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  for (final change in ['edited', 'retyped', 'quoted', 'attached']) {
    testWidgets('SC-03 preserves the $change prefill as a draft', (
      tester,
    ) async {
      final fixture = await mountScheduleHost(tester, ControlledSchedules());
      final composer = find.byType(AideaComposer);
      final input = find.descendant(
        of: composer,
        matching: find.byType(EditableText),
      );
      const prefill = '每个工作日 9:00 ';
      const edited =
          '$prefill'
          '整理晨报';
      const excerpt = '报告摘录';
      const attachment = 'report.txt';

      await openSchedulePage(tester);
      await tester.tap(find.widgetWithText(AideaButton, '新建'));
      await tester.pumpAndSettle();
      switch (change) {
        case 'edited':
          await tester.enterText(input, edited);
        case 'retyped':
          await tester.enterText(input, '暂时改写');
          await tester.enterText(input, prefill);
        case 'quoted':
          // The same callback used by the reply and artifact quote actions.
          final dynamic desktop = tester.state(find.byType(Desktop));
          desktop.setQuote(excerpt);
        case 'attached':
          final file = File('${fixture.work.path}/$attachment');
          await io(tester, () async {
            await file.writeAsString('QA report');
          });
          final messenger =
              TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
          messenger.setMockMethodCallHandler(
            MacSecretStore.channel,
            (call) async => call.method == 'file' ? file.path : null,
          );
          addTearDown(
            () => messenger.setMockMethodCallHandler(
              MacSecretStore.channel,
              null,
            ),
          );
          tester.widget<AideaComposer>(composer).onAttach!();
      }
      await tester.pumpAndSettle();

      await openSchedulePage(tester);
      await tester.tap(find.widgetWithText(AideaNavItem, '新对话'));
      await tester.pumpAndSettle();
      final switcher = find.text('切换草稿');
      expect(switcher, findsOneWidget);
      await tester.tap(switcher);
      await tester.pumpAndSettle();
      expect(
        tester.widget<EditableText>(input).controller.text,
        change == 'edited' ? edited : prefill,
      );
      final restored = tester.widget<AideaComposer>(composer);
      expect(restored.quote, change == 'quoted' ? excerpt : null);
      expect(
        restored.attachments,
        change == 'attached' ? [attachment] : isEmpty,
      );
      expect(switcher, findsNothing);
      await tester.pumpWidget(const SizedBox());
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  }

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
