import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_agent_harness/harness.dart'
    show Cancellation, Json, newId;
import 'package:flutter_agent_harness/harness.dart'
    show CapabilityResource, SideEffect, Tool, ToolFailure, ToolMeta;
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;

import '../agent/session_lock.dart';
import '../settings/store.dart' show AtomicJson;
import 'calendar.dart';

export 'calendar.dart';

part 'models.dart';
part 'create_tool.dart';

/// Local calendar scheduler. The host owns account, conversation and tool
/// authorization. The ledger owns when an occurrence can be submitted.
final class LocalScheduleService extends ChangeNotifier {
  LocalScheduleService(
    Directory directory,
    this._host, {
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now {
    directory.createSync(recursive: true);
    _path = directory.resolveSymbolicLinksSync();
    _store = AtomicJson(File(p.join(_path, 'schedules.json')));
    _store.addListener(notifyListeners);
    _host.addListener(_authorityChanged);
  }

  final LocalScheduleHost _host;
  final DateTime Function() _now;
  late final String _path;
  late final AtomicJson _store;
  final _completed = StreamController<ScheduleRun>.broadcast();
  final _diagnostics = ValueNotifier<ScheduleError?>(null);
  Timer? _timer;
  Future<void>? _ticking, _closing;
  ScheduleInvocation? _active;
  bool _closed = false;

  /// A newly committed completion. Recovery updates the ledger and list
  /// without delivering the same completion notification again.
  Stream<ScheduleRun> get completed => _completed.stream;
  ValueListenable<ScheduleError?> get diagnostics => _diagnostics;

  /// Whether a list is currently readable for an authorized owner.
  bool get hasListAuthority => _authority != null;

  List<LocalSchedulePlan> list() {
    final authority = _authority;
    if (authority == null) return const [];
    return List.unmodifiable(
      _plans(_store.data, authority).map(LocalSchedulePlan._read),
    );
  }

  List<ScheduleRun> runs(String id) {
    final authority = _requireAuthority();
    final row = _ownedPlan(_store.data, id, authority);
    return List.unmodifiable(
      _runs(row).values.map((item) => ScheduleRun._read(id, item)).toList()
        ..sort((a, b) => b.dueAt.compareTo(a.dueAt)),
    );
  }

  /// Commit the draft and capture its execution target before acknowledging
  /// the creation. A resent key may only acknowledge the original draft.
  Future<LocalSchedulePlan> create(
    ScheduleDraft draft, {
    required String creationKey,
  }) async => _create(draft, creationKey, _requireAuthority());

  Future<LocalSchedulePlan> _create(
    ScheduleDraft draft,
    String creationKey,
    ScheduleAuthority authority, {
    bool Function()? permitted,
    ScheduleConversationBinding? binding,
  }) async {
    if ([
      creationKey,
      draft.title,
      draft.conversationId,
      draft.instruction,
    ].any((value) => value.trim().isEmpty)) {
      throw ArgumentError(
        'Schedule creation requires a key, title, conversation and instruction',
      );
    }
    _ensureCurrent(authority);
    if (permitted?.call() == false) {
      throw const ScheduleException(ScheduleError.superseded);
    }
    _store.refresh();
    LocalSchedulePlan existingPlan(Json row) {
      final plan = LocalSchedulePlan._read(row);
      if (binding != null &&
          (plan.target.workspace != binding.workspace ||
              (plan.journalId != null &&
                  plan.journalId != binding.journalId))) {
        throw const ScheduleException(ScheduleError.targetUnavailable);
      }
      return plan;
    }

    final existing = _existingDraft(_store.data, authority, creationKey, draft);
    if (existing != null) {
      _ensureCurrent(authority);
      return existingPlan(existing);
    }
    final target = await _host.resolveTarget(draft.conversationId);
    return _withAuthority(authority, (data) {
      final previous = _existingDraft(data, authority, creationKey, draft);
      if (previous != null) return existingPlan(previous);
      if (target == null ||
          !p.isAbsolute(target.workspace) ||
          (binding != null && target.workspace != binding.workspace) ||
          target.providerId.isEmpty ||
          target.modelId.isEmpty) {
        throw const ScheduleException(ScheduleError.targetUnavailable);
      }
      final next = draft.rule.nextAfter(_now());
      if (next == null) throw const ScheduleException(ScheduleError.pastDue);
      final id = newId();
      final row = {
        'id': id,
        'ownerId': authority.ownerId,
        'deviceId': authority.deviceId,
        'creationKey': creationKey,
        'draft': draft._json(),
        'workspace': target.workspace,
        if (binding != null) 'journalId': binding.journalId,
        'providerId': target.providerId,
        'modelId': target.modelId,
        'reasoningId': target.reasoningId,
        'revision': 1,
        'enabled': true,
        'nextAt': next.microsecondsSinceEpoch,
        'readiness': ScheduleReadiness.ready.name,
      };
      data[id] = row;
      return LocalSchedulePlan._read(row);
    }, permitted: permitted);
  }

  Future<LocalSchedulePlan> setEnabled(
    String id,
    bool enabled, {
    required int expectedRevision,
  }) async {
    final authority = _requireAuthority();
    _store.refresh();
    final snapshot = LocalSchedulePlan._read(
      _ownedPlan(_store.data, id, authority),
    );
    _expectRevision(snapshot, expectedRevision);
    var readiness = ScheduleReadiness.ready;
    if (enabled && !snapshot.enabled) {
      readiness = await _host.check(snapshot);
      if (_mustStop(readiness)) {
        throw const ScheduleException(ScheduleError.targetUnavailable);
      }
    }
    return _withAuthority(authority, (data) {
      final stored = _ownedPlan(data, id, authority);
      final plan = LocalSchedulePlan._read(stored);
      _expectRevision(plan, expectedRevision);
      if (enabled == plan.enabled) return plan;

      final now = _now();
      final lastClaim = _time(stored['lastClaimAt']);
      final resumeAfter = lastClaim != null && lastClaim.isAfter(now)
          ? lastClaim
          : now;
      final next = enabled ? plan.draft.rule.nextAfter(resumeAfter) : null;
      if (enabled && next == null) {
        throw const ScheduleException(ScheduleError.pastDue);
      }
      final row = _copyPlan(data, id);
      row['enabled'] = enabled;
      row['nextAt'] = next?.microsecondsSinceEpoch;
      row['readiness'] = readiness.name;
      row['revision'] = plan.revision + 1;
      return LocalSchedulePlan._read(row);
    });
  }

  /// Poll while this desktop service is alive. Foreground resume may request
  /// an additional tick. A test or alternate desktop host can drive ticks.
  void start({Duration interval = const Duration(seconds: 30)}) {
    if (interval <= Duration.zero) {
      throw ArgumentError.value(interval, 'interval');
    }
    if (_closed || _timer != null) return;
    _timer = Timer.periodic(interval, (_) => wake());
    wake();
  }

  void wake() {
    if (_closed) return;
    unawaited(
      tick().then(
        (_) {
          if (!_closed) _diagnostics.value = null;
        },
        onError: (Object _) {
          if (!_closed) _diagnostics.value = ScheduleError.runtimeUnavailable;
        },
      ),
    );
  }

  Future<void> tick() {
    if (_closed) return Future.value();
    return _ticking ??= _tick().whenComplete(() {
      _ticking = null;
    });
  }

  Future<void> _tick() async {
    final authority = _authority;
    if (authority == null) return;
    // A separate runner lock spans effects and receipt reconciliation. The
    // ledger's write lock stays available to other windows for pause/edit.
    var acquired = false;
    try {
      await SessionLock.run(_path, () async {
        acquired = true;
        if (!_isCurrent(authority)) return;
        _store.refresh();
        await _recover(authority);
        final plans =
            _plans(_store.data, authority)
                .where((row) => !_runs(row).values.any(_awaitsReceipt))
                .map(LocalSchedulePlan._read)
                .where(
                  (plan) =>
                      plan.nextAt != null && !plan.nextAt!.isAfter(_now()),
                )
                .toList()
              ..sort((a, b) => a.nextAt!.compareTo(b.nextAt!));
        for (final plan in plans) {
          if (!_isCurrent(authority)) return;
          await _consider(plan, authority);
        }
      });
    } on StateError {
      if (acquired) rethrow;
      // Another process holds the runner lock. It owns any running receipt.
      if (!_closed) _store.refresh();
    }
  }

  Future<void> _consider(
    LocalSchedulePlan plan,
    ScheduleAuthority authority,
  ) async {
    final host = _host;
    var enteredClaim = false;
    final ScheduleReadiness readiness;
    try {
      if (host case LocalScheduleAdmission admission) {
        readiness = await admission.admit(plan, (execute) {
          enteredClaim = true;
          return _claimAndExecute(plan, authority, execute);
        });
      } else {
        readiness = await host.check(plan);
      }
    } catch (_) {
      if (enteredClaim) rethrow;
      await _wait(plan, authority, ScheduleReadiness.unavailable);
      return;
    }
    if (readiness != ScheduleReadiness.ready) {
      await _wait(plan, authority, readiness);
    } else if (host is! LocalScheduleAdmission) {
      await _claimAndExecute(plan, authority, host.execute);
    }
  }

  Future<void> _claimAndExecute(
    LocalSchedulePlan plan,
    ScheduleAuthority authority,
    ScheduleExecutor execute,
  ) async {
    if (!_isCurrent(authority)) return;
    ScheduleRun? claimed;
    var published = false;
    await _store.update(
      (data) {
        final row = _currentPlan(data, plan, authority);
        final now = _now();
        if (row == null || plan.nextAt!.isAfter(now)) return;
        final due = plan.draft.rule.latestAtOrBefore(now);
        if (due == null || due.isBefore(plan.nextAt!)) return;
        final occurrences = _runs(row);
        final id = 'schedule-${plan.id}-${due.microsecondsSinceEpoch}';
        final next = plan.draft.rule.nextAfter(now);
        row['enabled'] = next != null;
        row['nextAt'] = next?.microsecondsSinceEpoch;
        row['revision'] = plan.revision + 1;
        row['readiness'] = ScheduleReadiness.ready.name;
        if (occurrences.containsKey(id)) return;
        row['lastClaimAt'] = due.microsecondsSinceEpoch;
        final receipt = {
          'requestId': id,
          'dueAt': due.microsecondsSinceEpoch,
          'startedAt': now.microsecondsSinceEpoch,
          'state': ScheduleRunState.running.name,
        };
        occurrences[id] = receipt;
        row['runs'] = occurrences;
        claimed = ScheduleRun._read(plan.id, receipt);
      },
      canCommit: () => _isCurrent(authority),
      onCommitted: () => published = true,
    );
    final run = claimed;
    if (!published || run == null) return;
    await _execute(plan, run, authority, execute);
  }

  Future<void> _wait(
    LocalSchedulePlan plan,
    ScheduleAuthority authority,
    ScheduleReadiness readiness,
  ) async {
    if (!_isCurrent(authority) || plan.readiness == readiness) return;
    await _store.update((data) {
      final row = _currentPlan(data, plan, authority);
      if (row == null) return;
      row['readiness'] = readiness.name;
      row['revision'] = plan.revision + 1;
      if (_mustStop(readiness)) {
        row['enabled'] = false;
        row['nextAt'] = null;
      }
    }, canCommit: () => _isCurrent(authority));
  }

  Future<void> _execute(
    LocalSchedulePlan plan,
    ScheduleRun run,
    ScheduleAuthority authority,
    ScheduleExecutor execute,
  ) async {
    final invocation = _active = _invocation(plan, run, authority);
    ScheduleResult result;
    try {
      invocation.requireAuthority();
      result = await execute(invocation);
    } catch (_) {
      // The executor may already have submitted before it lost its reply.
      result = _isCurrent(authority)
          ? await _receipt(invocation)
          : const ScheduleResult._reconciling();
    } finally {
      _active = null;
    }
    if (_host.authority != authority) {
      result = const ScheduleResult._reconciling(
        ScheduleRunFailure.authorizationChanged,
      );
    } else if (_closed) {
      // Closing cancels the in-flight operation without changing its grant.
      // The next service instance reconciles the same durable request.
      result = const ScheduleResult._reconciling();
    }
    await _finish(plan, run, result, authority: authority, announce: true);
  }

  Future<void> _recover(ScheduleAuthority authority) async {
    final entries = _plans(_store.data, authority).toList();
    for (final row in entries) {
      final plan = LocalSchedulePlan._read(row);
      for (final receipt in _runs(row).values) {
        if (!_awaitsReceipt(receipt)) continue;
        final run = ScheduleRun._read(plan.id, receipt);
        if (!_isCurrent(authority)) return;
        final invocation = _active = _invocation(plan, run, authority);
        final ScheduleResult result;
        try {
          result = await _receipt(invocation);
        } finally {
          _active = null;
        }
        if (!_isCurrent(authority)) return;
        if (run.state == ScheduleRunState.reconciling &&
            result.state == ScheduleRunState.reconciling) {
          continue;
        }
        await _finish(plan, run, result, authority: authority);
      }
    }
  }

  Future<ScheduleResult> _receipt(ScheduleInvocation invocation) async {
    try {
      invocation.requireAuthority();
      final result = await _host.recover(invocation);
      invocation.requireAuthority();
      return result ?? const ScheduleResult.interrupted();
    } catch (_) {
      return const ScheduleResult._reconciling();
    }
  }

  Future<void> _finish(
    LocalSchedulePlan plan,
    ScheduleRun run,
    ScheduleResult result, {
    required ScheduleAuthority authority,
    bool announce = false,
  }) async {
    ScheduleRun? completed;
    await _store.update(
      (data) {
        final stored = data[plan.id] as Json?;
        if (stored == null) return;
        final occurrences = _runs(stored);
        final previous = occurrences[run.requestId];
        if (previous == null ||
            previous['state'] != run.state.name ||
            !_awaitsReceipt(previous)) {
          return;
        }
        final receipt = occurrences[run.requestId] = Json.of(previous);
        receipt['state'] = result.state.name;
        receipt['turnId'] = result.turnId;
        receipt['failure'] = result.failure?.name;
        final pending = result.state == ScheduleRunState.reconciling;
        receipt['endedAt'] = pending ? null : _now().microsecondsSinceEpoch;
        if (result.state == ScheduleRunState.interrupted) {
          receipt['receiptChecked'] = true;
        }
        final row = _copyPlan(data, plan.id)..['runs'] = occurrences;
        final revoked =
            result.failure == ScheduleRunFailure.authorizationChanged;
        if ((revoked || result.state == ScheduleRunState.interrupted) &&
            row['enabled'] == true) {
          row['enabled'] = false;
          row['nextAt'] = null;
          row['revision'] = (row['revision'] as int) + 1;
          if (revoked) row['readiness'] = ScheduleReadiness.unauthorized.name;
        }
        if (result.state == ScheduleRunState.completed) {
          completed = ScheduleRun._read(plan.id, receipt);
        }
      },
      canCommit: () =>
          (announce && result.state == ScheduleRunState.reconciling) ||
          _isCurrent(authority),
    );
    if (announce &&
        _isCurrent(authority) &&
        completed != null &&
        !_completed.isClosed) {
      _completed.add(completed!);
    }
  }

  Map<String, Json> _runs(Json row) =>
      Map<String, Json>.from(row['runs'] as Map? ?? const <String, Json>{});

  // Earlier ledgers used interrupted for both a confirmed absence and a read
  // failure. Recheck those receipts without re-enabling their paused plans.
  bool _awaitsReceipt(Json receipt) =>
      receipt['state'] == ScheduleRunState.running.name ||
      receipt['state'] == ScheduleRunState.reconciling.name ||
      (receipt['state'] == ScheduleRunState.interrupted.name &&
          receipt['failure'] == ScheduleRunFailure.outcomeUnknown.name &&
          receipt['receiptChecked'] != true);

  ScheduleInvocation _invocation(
    LocalSchedulePlan plan,
    ScheduleRun run,
    ScheduleAuthority authority,
  ) => ScheduleInvocation._(plan, run, () => _isCurrent(authority));

  ScheduleAuthority? get _authority => _closed ? null : _host.authority;

  ScheduleAuthority _requireAuthority() =>
      _authority ?? (throw const ScheduleException(ScheduleError.noAuthority));

  bool _isCurrent(ScheduleAuthority authority) => _authority == authority;

  void _ensureCurrent(ScheduleAuthority authority) {
    if (!_isCurrent(authority)) {
      throw const ScheduleException(ScheduleError.superseded);
    }
  }

  void _authorityChanged() {
    final active = _active;
    if (active != null) {
      try {
        active.requireAuthority();
      } on ScheduleException {
        active.cancellation.cancel();
      }
    }
    if (!_closed) {
      notifyListeners();
      if (_timer != null) wake();
    }
  }

  Future<T> _withAuthority<T>(
    ScheduleAuthority authority,
    T Function(Json) update, {
    bool Function()? permitted,
  }) async {
    late T result;
    var committed = false;
    await _store.update(
      (data) {
        _ensureCurrent(authority);
        result = update(data);
      },
      canCommit: () => _isCurrent(authority) && (permitted?.call() ?? true),
      onCommitted: () => committed = true,
    );
    if (!committed) throw const ScheduleException(ScheduleError.superseded);
    _ensureCurrent(authority);
    return result;
  }

  Iterable<Json> _plans(Json data, ScheduleAuthority authority) =>
      data.values.whereType<Json>().where((row) => _belongsTo(row, authority));

  bool _belongsTo(Json row, ScheduleAuthority authority) =>
      row['ownerId'] == authority.ownerId &&
      row['deviceId'] == authority.deviceId;

  Json _ownedPlan(Json data, String id, ScheduleAuthority authority) {
    final row = data[id];
    if (row is Json && _belongsTo(row, authority)) return row;
    throw const ScheduleException(ScheduleError.notFound);
  }

  Json? _existingDraft(
    Json data,
    ScheduleAuthority authority,
    String key,
    ScheduleDraft draft,
  ) {
    final row = _plans(
      data,
      authority,
    ).where((row) => row['creationKey'] == key).firstOrNull;
    if (row != null && jsonEncode(row['draft']) != jsonEncode(draft._json())) {
      throw const ScheduleException(ScheduleError.conflict);
    }
    return row;
  }

  void _expectRevision(LocalSchedulePlan plan, int expected) {
    if (plan.revision != expected) {
      throw const ScheduleException(ScheduleError.conflict);
    }
  }

  Json? _currentPlan(
    Json data,
    LocalSchedulePlan input,
    ScheduleAuthority authority,
  ) {
    final row = _ownedPlan(data, input.id, authority);
    return row['enabled'] == true && row['revision'] == input.revision
        ? _copyPlan(data, input.id)
        : null;
  }

  // AtomicJson's transaction copy is shallow. Keep nested edits detached so
  // a rejected write cannot expose an uncommitted revision or receipt.
  Json _copyPlan(Json data, String id) => data[id] = Json.of(data[id] as Json);

  bool _mustStop(ScheduleReadiness readiness) =>
      readiness == ScheduleReadiness.unauthorized ||
      readiness == ScheduleReadiness.targetUnavailable;

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    _closed = true;
    _timer?.cancel();
    _host.removeListener(_authorityChanged);
    _active?.cancellation.cancel();
    try {
      await _ticking;
    } finally {
      _store.removeListener(notifyListeners);
      await _store.close();
      _diagnostics.dispose();
      unawaited(_completed.close());
      dispose();
    }
  }
}
