import 'dart:io';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:intl/intl.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'schedule_service.dart';

String scheduleSummary(SchedulePlan plan, {DateTime? now}) {
  final at = now ?? DateTime.now();
  final next = plan.enabled ? _nextLabel(plan, at) : '已暂停';
  return _withZone('${plan.rule} · $next', plan, at);
}

String scheduleNextLabel(SchedulePlan plan, {DateTime? now}) {
  if (plan.nextAt == null) return '暂无下次运行';
  final at = now ?? DateTime.now();
  return _withZone(_nextLabel(plan, at), plan, at);
}

DateTime scheduleWallTime(DateTime instant, String? zone) {
  if (zone == null) return instant.toLocal();
  if (!tz.timeZoneDatabase.isInitialized) tzdata.initializeTimeZones();
  return tz.TZDateTime.from(instant, tz.getLocation(zone));
}

String _nextLabel(SchedulePlan plan, DateTime now) {
  final instant = plan.nextAt;
  if (instant == null) return '暂无下次运行';
  final today = scheduleWallTime(now, plan.timeZone);
  final next = scheduleWallTime(instant, plan.timeZone);
  // Use calendar dates so crossing a DST transition still counts as one day.
  final days = DateTime.utc(
    next.year,
    next.month,
    next.day,
  ).difference(DateTime.utc(today.year, today.month, today.day)).inDays;
  final day = switch (days) {
    0 => '今天',
    1 => '明天',
    _ => '${next.month}/${next.day} 周${'一二三四五六日'[next.weekday - 1]}',
  };
  return '下次 $day ${DateFormat('HH:mm').format(next)}';
}

String _withZone(String label, SchedulePlan plan, DateTime now) {
  final zone = plan.timeZone;
  if (zone == null || _matchesSystemZone(zone, now, plan.nextAt)) return label;
  return '$label（$zone）';
}

String? _systemZone() {
  final override = Platform.environment['TZ'];
  if (override != null && override.isNotEmpty) {
    return override.startsWith(':') ? override.substring(1) : override;
  }
  if (!Platform.isMacOS && !Platform.isLinux) return null;
  try {
    final path = Link('/etc/localtime').resolveSymbolicLinksSync();
    const marker = '/zoneinfo/';
    final start = path.lastIndexOf(marker);
    return start < 0 ? null : path.substring(start + marker.length);
  } on FileSystemException {
    return null;
  }
}

bool _matchesSystemZone(String zone, DateTime now, DateTime? nextAt) {
  if (!tz.timeZoneDatabase.isInitialized) tzdata.initializeTimeZones();
  final system = _systemZone();
  if (system == zone) return true;
  if (system != null && tz.timeZoneDatabase.locations.containsKey(system)) {
    final host = tz.getLocation(system);
    final plan = tz.getLocation(zone);
    // IANA aliases share transition and zone data even with different names.
    return listEquals(host.transitionAt, plan.transitionAt) &&
        listEquals(host.transitionZone, plan.transitionZone) &&
        listEquals(host.zones, plan.zones);
  }
  // Some platforms only expose the local offset. Compare both DST seasons
  // as well as the due time, since two zones can share today's offset.
  return [
    now,
    if (nextAt != null) nextAt,
    DateTime.utc(now.year, 1, 15),
    DateTime.utc(now.year, 7, 15),
  ].every(
    (instant) =>
        instant.toLocal().timeZoneOffset ==
        scheduleWallTime(instant, zone).timeZoneOffset,
  );
}
