import 'package:flutter/foundation.dart';

/// The schedule page reads committed state from the host's local scheduler.
/// Creation goes through the conversation's schedule.create tool.
abstract interface class SchedulePageService {
  /// Emit after committed plan or execution changes, including changes from
  /// another entry point. The host scopes all reads and writes to its owner.
  Listenable get changes;

  Future<List<SchedulePlan>> list();
  Future<void> setEnabled(
    String id,
    bool enabled, {
    required int expectedRevision,
  });

  /// Return run summaries for this plan, including any current execution.
  Future<List<ScheduleRun>> runs(String id);
}

@immutable
class SchedulePlan {
  const SchedulePlan({
    required this.id,
    required this.name,
    required this.rule,
    required this.instruction,
    required this.model,
    required this.enabled,
    required this.revision,
    this.conversationId,
    this.nextAt,
    this.waitingReason,
    this.timeZone,
  });

  final String id, name, rule, instruction, model;
  final String? conversationId, waitingReason, timeZone;
  final bool enabled;
  final int revision;
  final DateTime? nextAt;
}

enum ScheduleRunStatus {
  queued,
  running,
  reconciling,
  completed,
  failed,
  interrupted,
}

@immutable
class ScheduleRun {
  const ScheduleRun({required this.dueAt, required this.status, this.turnId});
  final DateTime dueAt;
  final ScheduleRunStatus status;
  final String? turnId;
}

/// The host rejected the write because the plan changed. Refresh and let the
/// user make the decision again against the newer plan.
class ScheduleRevisionConflict implements Exception {
  const ScheduleRevisionConflict();
}
