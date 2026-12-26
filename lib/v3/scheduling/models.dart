part of 'local_schedule_service.dart';

typedef ScheduleAuthority = ({String ownerId, String deviceId, int epoch});

typedef ScheduleTarget = ({
  String workspace,
  String providerId,
  String modelId,
  String? reasoningId,
});

enum ScheduleReadiness {
  ready,
  busy,
  offline,
  unavailable,
  targetUnavailable,
  unauthorized,
}

enum ScheduleError {
  noAuthority,
  superseded,
  conflict,
  notFound,
  targetUnavailable,
  pastDue,
  runtimeUnavailable,
}

class ScheduleException implements Exception {
  const ScheduleException(this.code);
  final ScheduleError code;

  @override
  String toString() => 'Local schedule: ${code.name}';
}

final class ScheduleDraft {
  const ScheduleDraft({
    required this.title,
    required this.conversationId,
    required this.instruction,
    required this.rule,
  });

  final String title, conversationId, instruction;
  final ScheduleRule rule;

  Json _json() => {
    'title': title,
    'conversationId': conversationId,
    'instruction': instruction,
    'rule': rule.toJson(),
  };

  ScheduleDraft._read(Json row)
    : title = row['title'] as String,
      conversationId = row['conversationId'] as String,
      instruction = row['instruction'] as String,
      rule = ScheduleRule.fromJson(row['rule'] as Json);
}

final class LocalSchedulePlan {
  LocalSchedulePlan._read(Json row)
    : id = row['id'] as String,
      ownerId = row['ownerId'] as String,
      deviceId = row['deviceId'] as String,
      draft = ScheduleDraft._read(row['draft'] as Json),
      target = (
        workspace: row['workspace'] as String,
        providerId: row['providerId'] as String,
        modelId: row['modelId'] as String,
        reasoningId: row['reasoningId'] as String?,
      ),
      enabled = row['enabled'] as bool,
      revision = row['revision'] as int,
      nextAt = _time(row['nextAt']),
      readiness = ScheduleReadiness.values.byName(row['readiness'] as String);

  final String id, ownerId, deviceId;
  final ScheduleDraft draft;
  final ScheduleTarget target;
  final bool enabled;
  final int revision;
  final DateTime? nextAt;
  final ScheduleReadiness readiness;
}

DateTime? _time(Object? value) => value == null
    ? null
    : DateTime.fromMicrosecondsSinceEpoch(value as int, isUtc: true);

enum ScheduleRunState { running, completed, failed, interrupted, reconciling }

enum ScheduleRunFailure {
  rejected,
  offline,
  authorizationChanged,
  outcomeUnknown,
}

final class ScheduleResult {
  const ScheduleResult.completed(String this.turnId)
    : state = ScheduleRunState.completed,
      failure = null;

  const ScheduleResult.failed(ScheduleRunFailure this.failure)
    : state = ScheduleRunState.failed,
      turnId = null;

  const ScheduleResult.interrupted()
    : state = ScheduleRunState.interrupted,
      failure = ScheduleRunFailure.outcomeUnknown,
      turnId = null;

  const ScheduleResult._reconciling([this.failure])
    : state = ScheduleRunState.reconciling,
      turnId = null;

  final ScheduleRunState state;
  final String? turnId;
  final ScheduleRunFailure? failure;
}

final class ScheduleRun {
  ScheduleRun._read(this.scheduleId, Json row)
    : requestId = row['requestId'] as String,
      dueAt = _time(row['dueAt'])!,
      startedAt = _time(row['startedAt'])!,
      endedAt = _time(row['endedAt']),
      state = ScheduleRunState.values.byName(row['state'] as String),
      turnId = row['turnId'] as String?,
      failure = row['failure'] == null
          ? null
          : ScheduleRunFailure.values.byName(row['failure'] as String);

  final String scheduleId, requestId;
  final DateTime dueAt, startedAt;
  final DateTime? endedAt;
  final ScheduleRunState state;
  final String? turnId;
  final ScheduleRunFailure? failure;
}

/// The request ID must also be the executor's durable conversation request
/// ID. Check the current grant again immediately before submitting.
final class ScheduleInvocation {
  ScheduleInvocation._(this.plan, this.run, this._isCurrent);

  final LocalSchedulePlan plan;
  final ScheduleRun run;
  final bool Function() _isCurrent;
  final cancellation = Cancellation();

  void requireAuthority() {
    if (cancellation.cancelled || !_isCurrent()) {
      throw const ScheduleException(ScheduleError.superseded);
    }
  }
}

/// The host supplies authoritative user/device identity and session bindings.
/// Signal listeners and increment epoch when authority changes, even if the
/// owner's identifier stays the same.
abstract interface class LocalScheduleHost implements Listenable {
  ScheduleAuthority? get authority;

  /// Resolve the original conversation in the current scope, including its
  /// canonical project and effective model/effort. Return null when inaccessible.
  Future<ScheduleTarget?> resolveTarget(String conversationId);

  /// Check the stored target against current grants, availability and session
  /// state. Busy includes a conversation paused for an answer or approval.
  Future<ScheduleReadiness> check(LocalSchedulePlan plan);

  /// Append to the bound conversation using the supplied request ID. Apply the
  /// existing tool policy, prohibit recursive scheduling and honor cancellation.
  /// Only return a completed result after its conversation receipt is durable.
  Future<ScheduleResult> execute(ScheduleInvocation invocation);

  /// Read the durable receipt by request ID. Return null only after a
  /// successful, authorized lookup confirms that no receipt is available.
  /// Throw when access or the journal is temporarily unavailable. Never submit
  /// or replay during recovery.
  Future<ScheduleResult?> recover(ScheduleInvocation invocation);
}
