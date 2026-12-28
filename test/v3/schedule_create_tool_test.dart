import 'dart:async';
import 'dart:convert';

import 'package:askaide/v3/agent/session.dart';
import 'package:askaide/v3/capabilities/config.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:askaide/v3/scheduling/local_schedule_service.dart';
import 'package:flutter_agent_harness/harness.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';
import 'fixtures/schedule_conversation_host.dart';
import 'session_test.dart' show reply;

const scheduleArguments = {
  'title': 'Workday report',
  'instruction': 'Summarize tasks',
  'frequency': 'weekdays',
  'hour': 9,
  'minute': 0,
};

void main() {
  late Fixture fixture;
  late ScheduleConversationHost host;
  late String conversation;
  late AgentSession session;
  late LocalScheduleService service;
  final now = DateTime.utc(2027, 1, 3, 23);

  setUp(() async {
    fixture = Fixture(
      localScheduleClock: () => now,
      localScheduleTimeZone: 'Asia/Shanghai',
      localScheduleHost: (agent, _) => host = ScheduleConversationHost(agent),
    );
    await fixture.start();
    await fixture.app.settings.save(
      workspace: fixture.work.path,
      model: const ModelDescriptor('aidea', 'chat'),
      approval: ApprovalMode.auto,
    );
    await fixture.app.models.refreshCatalog();
    conversation = await fixture.app.agent.create('每个工作日 9:00 汇总待办');
    session = await fixture.app.agent.open(conversation);
    service = fixture.app.localSchedules!;
  });
  tearDown(() => host.dispose());

  Future<Approval> awaitApproval() async {
    final ready = Completer<Approval>();
    void check() {
      if (session.approvals.isNotEmpty && !ready.isCompleted) {
        ready.complete(session.approvals.single);
      }
    }

    session.addListener(check);
    check();
    try {
      return await ready.future.timeout(const Duration(seconds: 5));
    } finally {
      session.removeListener(check);
    }
  }

  void replyWithSchedule(List<Json> calls, Json args) {
    fixture.server.listen((request) async {
      final body = jsonDecode(await utf8.decoder.bind(request).join()) as Json;
      calls.add(body);
      await reply(
        request.response,
        tool: calls.length == 1 ? scheduleCreateToolName : null,
        args: args,
        text: args.containsKey('hour')
            ? 'Schedule saved.'
            : 'What day and time should this run?',
      );
    });
  }

  test(
    'normal conversation proposes, confirms and persists schedule.create',
    () async {
      final requests = <Json>[];
      replyWithSchedule(requests, scheduleArguments);
      final pending = awaitApproval();
      final sent = fixture.app.agent.send(conversation, '每个工作日 9:00 汇总待办');
      final approval = await pending;
      expect(approval.supportsSession, isFalse);
      expect(service.list(), isEmpty);
      session.decide(approval, Decision.once);
      expect(
        (await sent.timeout(const Duration(seconds: 5)))?.status,
        'completed',
      );
      final plan = service.list().single;
      expect(plan.draft.conversationId, conversation);
      expect(plan.journalId, conversation);
      expect(plan.draft.instruction, 'Summarize tasks');
      expect(plan.draft.rule.timeZone, 'Asia/Shanghai');
      expect(plan.nextAt, DateTime.utc(2027, 1, 4, 1));
      final schemas = requests.first['tools'] as List;
      expect(
        schemas.any(
          (tool) => tool['function']['name'] == scheduleCreateToolName,
        ),
        isTrue,
      );
      expect(jsonEncode(requests.last), contains('结果留在当前对话'));
      expect(requests, hasLength(2));
      expect(host.modelCalls, 0);
    },
  );

  test(
    'tool retries use the durable call id and reject a foreign conversation',
    () async {
      final workspace = fixture.work.resolveSymbolicLinksSync();
      final tool = service.creationTool((
        conversationId: conversation,
        workspace: workspace,
        journalId: conversation,
      ), defaultTimeZone: 'Asia/Shanghai')!;
      ToolContext context(String id, {String? workspace}) =>
          ToolContext(Cancellation(), (_, _) {}, null, null, (
            sessionId: id,
            runId: 'turn-1',
            toolCallId: 'call-1',
            workspace: workspace ?? fixture.work.resolveSymbolicLinksSync(),
            role: 'coding',
          ));
      await expectLater(
        tool.start!(scheduleArguments, context('other-conversation')),
        throwsA(isA<ToolFailure>()),
      );
      await expectLater(
        tool.start!(
          scheduleArguments,
          context(conversation, workspace: fixture.root.path),
        ),
        throwsA(isA<ToolFailure>()),
      );
      final first = await tool.start!(scheduleArguments, context(conversation));
      final retry = await tool.start!(scheduleArguments, context(conversation));
      expect(first['scheduleId'], retry['scheduleId']);
      expect(service.list(), hasLength(1));
      await expectLater(
        tool.start!({...scheduleArguments, 'hour': 10}, context(conversation)),
        throwsA(isA<ToolFailure>()),
      );
      expect(service.list().single.draft.rule.hour, 9);
    },
  );

  test('an unclear time records no schedule and needs no approval', () async {
    final requests = <Json>[];
    replyWithSchedule(requests, {
      'title': 'Weekly report',
      'instruction': 'Summarize tasks',
      'frequency': 'weekly',
    });
    await fixture.app.agent
        .send(conversation, '每周找一天汇报')
        .timeout(const Duration(seconds: 5));
    expect(session.approvals, isEmpty);
    expect(service.list(), isEmpty);
    expect(jsonEncode(requests.last), contains('clarifyScheduleTime'));
    expect(
      await fixture.app.agent.searchMessages(conversation),
      contains('What day and time should this run?'),
    );
  });

  test(
    'a late approval after an authority change cannot create a plan',
    () async {
      final requests = <Json>[];
      replyWithSchedule(requests, scheduleArguments);
      final pending = awaitApproval();
      final sent = fixture.app.agent.send(conversation, '每个工作日 9:00 汇总待办');
      final approval = await pending;
      final initial = host.authority!;
      host.changeAuthority((
        ownerId: 'new-owner',
        deviceId: initial.deviceId,
        epoch: initial.epoch + 1,
      ));
      session.decide(approval, Decision.once);
      await sent.timeout(const Duration(seconds: 5));
      expect(service.list(), isEmpty);
      host.changeAuthority((
        ownerId: initial.ownerId,
        deviceId: initial.deviceId,
        epoch: initial.epoch + 2,
      ));
      expect(service.list(), isEmpty);
    },
  );
}
