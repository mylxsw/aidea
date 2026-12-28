import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_agent_harness/harness.dart';

import '../account/controller.dart';
import '../agent/projection.dart' show interruptedApprovalRecovery;
import '../agent/reply_redaction.dart';
import '../agent/retry.dart';
import '../agent/service.dart';
import '../agent/session_lock.dart';
import '../models/config.dart';
import '../models/reasoning.dart';
import 'local_schedule_service.dart';

typedef ScheduleDirectoryScope =
    Future<T?> Function<T>(String path, Future<T> Function() action);

/// Desktop schedule host using the application's account, workspace grants,
/// durable conversation journals and model routing.
final class DesktopScheduleHost extends ChangeNotifier
    implements LocalScheduleHost, LocalScheduleAdmission {
  DesktopScheduleHost(this._agent, this._account, this._deviceId, this._scope) {
    _account.addListener(notifyListeners);
  }

  final AgentService _agent;
  final AccountController _account;
  final String _deviceId;
  final ScheduleDirectoryScope _scope;

  @override
  ScheduleAuthority? get authority {
    final user = _account.verifiedUserId;
    if (user == null || user <= 0) return null;
    return (
      ownerId: user.toString(),
      deviceId: _deviceId,
      epoch: _account.sessionEpoch,
    );
  }

  @override
  Future<ScheduleTarget?> resolveTarget(String conversationId) async {
    if (authority == null) return null;
    final info = _agent.info(conversationId);
    if (info.archived || info.model.official) return null;
    return _scope(info.workspace, () async {
      _agent.journalForWorkspace(conversationId, info.workspace);
      _agent.router.requireAvailable(info.model);
      return (
        workspace: info.workspace,
        providerId: info.model.provider,
        modelId: info.model.id,
        reasoningId: info.thinking.name,
      );
    });
  }

  ModelDescriptor _model(LocalSchedulePlan plan) =>
      ModelDescriptor(plan.target.providerId, plan.target.modelId);

  ThinkingLevel _thinking(LocalSchedulePlan plan, ModelDescriptor model) =>
      _agent.router.settings.profile(model).read(plan.target.reasoningId).slot;

  bool _owns(LocalSchedulePlan plan) {
    final current = authority;
    return current?.ownerId == plan.ownerId &&
        current?.deviceId == plan.deviceId;
  }

  FileSessionRepository _journal(LocalSchedulePlan plan) =>
      FileSessionRepository(
        _agent.journalForWorkspace(
          plan.draft.conversationId,
          plan.target.workspace,
          journalId: plan.journalId,
        ),
      );

  @override
  Future<ScheduleReadiness> check(LocalSchedulePlan plan) async {
    if (!_owns(plan)) return ScheduleReadiness.unauthorized;
    return await _scope(plan.target.workspace, () async {
          final FileSessionRepository journal;
          try {
            journal = _journal(plan);
          } on StateError {
            return ScheduleReadiness.targetUnavailable;
          } on FileSystemException {
            return ScheduleReadiness.targetUnavailable;
          }
          return _readiness(plan, journal);
        }) ??
        ScheduleReadiness.unauthorized;
  }

  Future<ScheduleReadiness> _readiness(
    LocalSchedulePlan plan,
    FileSessionRepository journal,
  ) async {
    if (!_owns(plan)) return ScheduleReadiness.unauthorized;
    final model = _model(plan);
    if (model.official) return ScheduleReadiness.targetUnavailable;
    try {
      _agent.router.requireAvailable(model);
    } on StateError {
      return ScheduleReadiness.targetUnavailable;
    }
    final history = Transcript.fold(await journal.history());
    if (_agent.loaded(plan.draft.conversationId)?.busy == true ||
        history.pause != null ||
        history.unresolved.isNotEmpty ||
        interruptedApprovalRecovery(history).isNotEmpty) {
      return ScheduleReadiness.busy;
    }
    // Reading the saved credential does not send a model request.
    // Wait before claiming when the keychain or provider is unavailable.
    try {
      await _agent.router.client(model, _thinking(plan, model));
      if (historyNeedsCredentialSnapshot(history) &&
          !(await _agent.capabilities.replyCredentials(
            Directory(plan.target.workspace),
          )).complete) {
        return ScheduleReadiness.unavailable;
      }
    } catch (_) {
      return ScheduleReadiness.unavailable;
    }
    return ScheduleReadiness.ready;
  }

  @override
  Future<ScheduleReadiness> admit(
    LocalSchedulePlan plan,
    Future<void> Function(ScheduleExecutor) onReady,
  ) async {
    if (!_owns(plan)) return ScheduleReadiness.unauthorized;
    return await _scope(plan.target.workspace, () async {
          var bound = false;
          try {
            return await _agent.withScheduleJournal(plan, (directory) async {
              bound = true;
              final journal = FileSessionRepository(directory);
              final readiness = await _readiness(plan, journal);
              if (readiness == ScheduleReadiness.ready) {
                await onReady((invocation) => _execute(invocation, journal));
              }
              return readiness;
            });
          } on SessionLockBusy {
            if (bound) rethrow;
            return ScheduleReadiness.busy;
          } on StateError {
            if (bound) rethrow;
            return ScheduleReadiness.targetUnavailable;
          }
        }) ??
        ScheduleReadiness.unauthorized;
  }

  @override
  Future<ScheduleResult> execute(ScheduleInvocation invocation) async {
    final plan = invocation.plan;
    final result = await _scope(
      plan.target.workspace,
      () => _agent.withScheduleJournal(
        plan,
        (journal) => _execute(invocation, FileSessionRepository(journal)),
        waiting: invocation.cancellation,
      ),
    );
    if (result == null) {
      throw const ScheduleException(ScheduleError.targetUnavailable);
    }
    return result;
  }

  Future<ScheduleResult> _execute(
    ScheduleInvocation invocation,
    FileSessionRepository journal,
  ) async {
    final plan = invocation.plan;
    invocation.requireAuthority();
    final model = _model(plan);
    if (!_owns(plan) || model.official) {
      throw const ScheduleException(ScheduleError.superseded);
    }
    final history = Transcript.fold(await journal.history());
    if (history.pause != null ||
        history.unresolved.isNotEmpty ||
        interruptedApprovalRecovery(history).isNotEmpty) {
      return const ScheduleResult.failed(ScheduleRunFailure.rejected);
    }
    final router = _agent.router;
    final provider = router.requireAvailable(model);
    final login = _account.api.sessionToken();
    final client = await router.client(model, _thinking(plan, model));
    final root = Directory(plan.target.workspace);
    final capabilities = _agent.capabilities;
    final local = await capabilities.open(root);
    try {
      final redaction = ReplyRedaction(
        client,
        login,
        local.privateValues,
        complete:
            local.credentialsComplete && login == _account.api.sessionToken(),
      );
      if (!redaction.complete && historyNeedsCredentialSnapshot(history)) {
        return const ScheduleResult.failed(ScheduleRunFailure.rejected);
      }

      final session = DurableSession.stored(
        journal,
        suppliedWorkspace: root,
        redactJournal: redaction.known,
      );
      try {
        router.requireAvailable(model, expected: provider);
        _agent.journalForWorkspace(
          plan.draft.conversationId,
          plan.target.workspace,
          journalId: plan.journalId,
        );
        invocation.requireAuthority();
        final turn = await session.submit(
          invocation.run.requestId,
          redaction.known(plan.draft.instruction),
          null,
          (_) async => false,
          client: retryClient(client, history, redaction),
          cancel: invocation.cancellation,
          logDeltas: false,
          disabled: {...capabilities.disabledTools, scheduleCreateToolName},
          policy: capabilities.policy(local, (_) async => 'deny', {
            'provider': model.provider,
            'model': model.id,
          }),
        );
        return turn.status == 'completed'
            ? ScheduleResult.completed(turn.turnId)
            : const ScheduleResult.failed(ScheduleRunFailure.rejected);
      } finally {
        await session.close();
      }
    } finally {
      await capabilities.release(local);
    }
  }

  @override
  Future<ScheduleResult?> recover(ScheduleInvocation invocation) async {
    final plan = invocation.plan;
    final report = await _scope(plan.target.workspace, () async {
      invocation.requireAuthority();
      final history = Transcript.fold(await _journal(plan).history());
      invocation.requireAuthority();
      final run = history.requests[invocation.run.requestId]?['runId'];
      return (
        turn: run is String && history.finishes[run]?['status'] == 'completed'
            ? run
            : null,
      );
    });
    if (report == null) {
      throw const ScheduleException(ScheduleError.targetUnavailable);
    }
    return report.turn == null ? null : ScheduleResult.completed(report.turn!);
  }

  @override
  void dispose() {
    _account.removeListener(notifyListeners);
    super.dispose();
  }
}
