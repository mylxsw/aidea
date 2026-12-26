import 'dart:io';

import 'package:askaide/v3/agent/service.dart';
import 'package:askaide/v3/scheduling/local_schedule_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_agent_harness/harness.dart';

/// A controlled host for newly created conversations in a temporary profile.
/// It uses the real conversation journal and a model that emits fixture text.
final class ScheduleConversationHost extends ChangeNotifier
    implements LocalScheduleHost {
  ScheduleConversationHost(this.agent);

  final AgentService agent;
  int modelCalls = 0;
  String? committedTurnId;
  Future<void> Function(ScheduleInvocation)? afterJournalCommit;
  bool loseExecutionReply = false;
  bool receiptReadable = true;
  bool workspaceAuthorized = true;
  final recoveredRequests = <String>[];
  ScheduleAuthority? _authority = (
    ownerId: 'fixture-owner',
    deviceId: 'fixture-desktop',
    epoch: 1,
  );

  @override
  ScheduleAuthority? get authority => _authority;

  void changeAuthority(ScheduleAuthority? value) {
    _authority = value;
    notifyListeners();
  }

  @override
  Future<ScheduleTarget?> resolveTarget(String conversationId) async {
    if (!workspaceAuthorized) return null;
    final session = agent.sessions
        .where((info) => info.id == conversationId)
        .firstOrNull;
    if (session == null || session.archived) return null;
    return (
      workspace: agent.validateWorkspace(Directory(session.workspace)),
      providerId: session.model.provider,
      modelId: session.model.id,
      reasoningId: session.thinking.name,
    );
  }

  FileSessionRepository _journal(LocalSchedulePlan plan) =>
      FileSessionRepository(
        agent.journalForWorkspace(
          plan.draft.conversationId,
          plan.target.workspace,
          journalId: plan.journalId,
        ),
      );

  Future<void> appendTurn(
    LocalSchedulePlan plan,
    String request,
    String text,
  ) async {
    final session = DurableSession.stored(
      _journal(plan),
      suppliedWorkspace: Directory(plan.target.workspace),
    );
    try {
      await session.submit(
        request,
        request,
        null,
        (_) async => false,
        client: _FixtureModel(() {}, text: text),
      );
    } finally {
      await session.close();
    }
  }

  @override
  Future<ScheduleReadiness> check(LocalSchedulePlan plan) async {
    if (!workspaceAuthorized) return ScheduleReadiness.unauthorized;
    final id = plan.draft.conversationId;
    final FileSessionRepository journal;
    try {
      journal = _journal(plan);
    } on StateError {
      return ScheduleReadiness.targetUnavailable;
    } on FileSystemException {
      return ScheduleReadiness.targetUnavailable;
    }
    final history = Transcript.fold(await journal.history());
    if (agent.loaded(id)?.busy == true || history.pause != null) {
      return ScheduleReadiness.busy;
    }
    return ScheduleReadiness.ready;
  }

  @override
  Future<ScheduleResult> execute(ScheduleInvocation invocation) async {
    final plan = invocation.plan;
    if (await check(plan) != ScheduleReadiness.ready) {
      return const ScheduleResult.failed(ScheduleRunFailure.rejected);
    }
    invocation.requireAuthority();
    final session = DurableSession.stored(
      _journal(plan),
      suppliedWorkspace: Directory(plan.target.workspace),
    );
    try {
      invocation.requireAuthority();
      final turn = await session.submit(
        invocation.run.requestId,
        plan.draft.instruction,
        null,
        (_) async => false,
        client: _FixtureModel(() => modelCalls++),
        cancel: invocation.cancellation,
      );
      if (turn.status == 'completed') committedTurnId = turn.turnId;
      await afterJournalCommit?.call(invocation);
      if (loseExecutionReply) {
        throw StateError(
          'Fixture lost the execution reply after journal commit',
        );
      }
      return turn.status == 'completed'
          ? ScheduleResult.completed(turn.turnId)
          : const ScheduleResult.failed(ScheduleRunFailure.rejected);
    } finally {
      await session.close();
    }
  }

  @override
  Future<ScheduleResult?> recover(ScheduleInvocation invocation) async {
    invocation.requireAuthority();
    if (!workspaceAuthorized) {
      throw const ScheduleException(ScheduleError.targetUnavailable);
    }
    recoveredRequests.add(invocation.run.requestId);
    if (!receiptReadable) {
      throw const FileSystemException(
        'Fixture journal is temporarily unreadable',
      );
    }
    final history = Transcript.fold(await _journal(invocation.plan).history());
    final runId =
        history.requests[invocation.run.requestId]?['runId'] as String?;
    return runId != null && history.finishes[runId]?['status'] == 'completed'
        ? ScheduleResult.completed(runId)
        : null;
  }
}

final class _FixtureModel implements ModelClient {
  _FixtureModel(this.started, {this.text = '本机定时验证结果'});
  final VoidCallback started;
  final String text;

  @override
  String get adapter => 'schedule-fixture';

  @override
  Stream<ModelDelta> stream(
    List<Json> history,
    Map<String, Json> schemas,
    Cancellation cancel,
  ) async* {
    if (cancel.cancelled) return;
    started();
    yield TextDelta(text);
    yield AttemptCompleted('endTurn', 'stop');
  }
}
