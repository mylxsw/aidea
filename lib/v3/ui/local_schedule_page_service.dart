import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:timezone/timezone.dart' as tz;

import '../models/config.dart';
import '../scheduling/local_schedule_service.dart' as scheduling;
import 'schedule_service.dart';

/// Projects the S1 service's committed state for the scheduled tasks page.
class LocalSchedulePageService implements SchedulePageService {
  const LocalSchedulePageService(this.service, this.models);

  final scheduling.LocalScheduleService service;
  final Iterable<ModelDescriptor> Function() models;

  @override
  Listenable get changes => service;

  @override
  Future<List<SchedulePlan>> list() async {
    final names = {
      for (final model in models())
        (model.provider, model.id): model.name ?? model.id,
    };
    return [
      for (final plan in service.list())
        SchedulePlan(
          id: plan.id,
          name: plan.draft.title,
          rule: _ruleLabel(plan.draft.rule),
          instruction: plan.draft.instruction,
          model:
              names[(plan.target.providerId, plan.target.modelId)] ??
              plan.target.modelId,
          enabled: plan.enabled,
          revision: plan.revision,
          conversationId: plan.draft.conversationId,
          nextAt: plan.nextAt,
          timeZone: plan.draft.rule.timeZone,
          waitingReason: _readiness(plan.readiness),
        ),
    ];
  }

  @override
  Future<void> setEnabled(
    String id,
    bool enabled, {
    required int expectedRevision,
  }) async {
    try {
      await service.setEnabled(id, enabled, expectedRevision: expectedRevision);
    } on scheduling.ScheduleException catch (failure) {
      if (failure.code == scheduling.ScheduleError.conflict) {
        throw const ScheduleRevisionConflict();
      }
      rethrow;
    }
  }

  @override
  Future<List<ScheduleRun>> runs(String id) async => [
    for (final run in service.runs(id))
      ScheduleRun(
        dueAt: run.dueAt,
        turnId: run.turnId,
        status: switch (run.state) {
          scheduling.ScheduleRunState.running => ScheduleRunStatus.running,
          scheduling.ScheduleRunState.reconciling =>
            ScheduleRunStatus.reconciling,
          scheduling.ScheduleRunState.completed => ScheduleRunStatus.completed,
          scheduling.ScheduleRunState.failed => ScheduleRunStatus.failed,
          scheduling.ScheduleRunState.interrupted =>
            ScheduleRunStatus.interrupted,
        },
      ),
  ];

  static String _ruleLabel(scheduling.ScheduleRule rule) {
    if (rule.at case final at?) {
      return '单次 ${scheduleTimeLabel(at, rule.timeZone)}';
    }
    final time =
        '${rule.hour!.toString().padLeft(2, '0')}:${rule.minute!.toString().padLeft(2, '0')}';
    final repeat = switch (rule.frequency) {
      scheduling.ScheduleFrequency.daily => '每天',
      scheduling.ScheduleFrequency.weekdays => '工作日',
      scheduling.ScheduleFrequency.weekly =>
        '每周${'一二三四五六日'[rule.weekday! - 1]}',
      scheduling.ScheduleFrequency.once => '单次',
    };
    return '$repeat $time（${rule.timeZone}）';
  }

  static String? _readiness(scheduling.ScheduleReadiness readiness) =>
      switch (readiness) {
        scheduling.ScheduleReadiness.ready => null,
        scheduling.ScheduleReadiness.busy => '等待对话空闲',
        scheduling.ScheduleReadiness.offline => '等待电脑恢复连接',
        scheduling.ScheduleReadiness.unavailable => '等待定时服务恢复',
        scheduling.ScheduleReadiness.targetUnavailable => '工作区或模型不可用',
        scheduling.ScheduleReadiness.unauthorized => '执行授权已失效',
      };
}

String scheduleTimeLabel(DateTime instant, String? zone) {
  final time = zone == null
      ? instant.toLocal()
      : tz.TZDateTime.from(instant, tz.getLocation(zone));
  final label = DateFormat('M/d HH:mm').format(time);
  return zone == null ? label : '$label（$zone）';
}
