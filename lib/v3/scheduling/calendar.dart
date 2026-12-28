import 'package:timezone/data/latest_all.dart' as data;
import 'package:timezone/timezone.dart' as tz;

enum ScheduleFrequency { once, daily, weekdays, weekly }

/// Recurring rules keep their original IANA time zone across travel and
/// restart. A skipped local time has no occurrence on that calendar day.
final class ScheduleRule {
  ScheduleRule.once({required DateTime at, required this.timeZone})
    : frequency = ScheduleFrequency.once,
      at = at.toUtc(),
      minuteOfDay = null,
      weekday = null {
    _location(timeZone);
  }

  ScheduleRule.recurring({
    required this.frequency,
    required this.timeZone,
    required int hour,
    required int minute,
    this.weekday,
  }) : at = null,
       minuteOfDay = hour * 60 + minute {
    if (hour < 0 ||
        hour > 23 ||
        minute < 0 ||
        minute > 59 ||
        frequency == ScheduleFrequency.once ||
        (frequency == ScheduleFrequency.weekly
            ? weekday == null ||
                  weekday! < DateTime.monday ||
                  weekday! > DateTime.sunday
            : weekday != null)) {
      throw ArgumentError('Invalid recurring schedule');
    }
    _location(timeZone);
  }

  final ScheduleFrequency frequency;
  final String timeZone;
  final DateTime? at;
  final int? minuteOfDay, weekday;

  int? get hour => minuteOfDay == null ? null : minuteOfDay! ~/ 60;
  int? get minute => minuteOfDay == null ? null : minuteOfDay! % 60;

  DateTime localTime(DateTime instant) =>
      tz.TZDateTime.from(instant, _location(timeZone));

  static bool _initialized = false;
  static tz.Location _location(String name) {
    if (!_initialized) {
      data.initializeTimeZones();
      _initialized = true;
    }
    if (name == 'UTC') return tz.UTC;
    try {
      return tz.getLocation(name);
    } on tz.LocationNotFoundException {
      throw ArgumentError('Unknown IANA time zone');
    }
  }

  DateTime? nextAfter(DateTime instant) => _find(instant, forward: true);
  DateTime? latestAtOrBefore(DateTime instant) =>
      _find(instant, forward: false);

  DateTime? _find(DateTime instant, {required bool forward}) {
    bool matches(DateTime date) =>
        forward ? date.isAfter(instant) : !date.isAfter(instant);
    if (at case final once?) return matches(once) ? once : null;

    final zone = _location(timeZone);
    final local = tz.TZDateTime.from(instant, zone);
    var day = DateTime.utc(local.year, local.month, local.day);
    final step = Duration(days: forward ? 1 : -1);
    while (true) {
      final included = switch (frequency) {
        ScheduleFrequency.weekdays => day.weekday <= DateTime.friday,
        ScheduleFrequency.weekly => day.weekday == weekday,
        _ => true,
      };
      if (included) {
        // The timezone database resolves an ambiguous clock reading to a
        // single instant. A nonexistent reading is shifted and then rejected.
        final localTime = tz.TZDateTime(
          zone,
          day.year,
          day.month,
          day.day,
          hour!,
          minute!,
        );
        final occurrence = localTime.toUtc();
        if (localTime.year == day.year &&
            localTime.month == day.month &&
            localTime.day == day.day &&
            localTime.hour == hour &&
            localTime.minute == minute &&
            matches(occurrence)) {
          return occurrence;
        }
      }
      day = day.add(step);
    }
  }

  Map<String, Object> toJson() => {
    'frequency': frequency.name,
    'timeZone': timeZone,
    'at': ?at?.microsecondsSinceEpoch,
    'minuteOfDay': ?minuteOfDay,
    'weekday': ?weekday,
  };

  factory ScheduleRule.fromJson(Map<String, dynamic> row) {
    final frequency = ScheduleFrequency.values.byName(
      row['frequency'] as String,
    );
    final zone = row['timeZone'] as String;
    if (frequency == ScheduleFrequency.once) {
      return ScheduleRule.once(
        at: DateTime.fromMicrosecondsSinceEpoch(row['at'] as int, isUtc: true),
        timeZone: zone,
      );
    }
    final minutes = row['minuteOfDay'] as int;
    return ScheduleRule.recurring(
      frequency: frequency,
      timeZone: zone,
      hour: minutes ~/ 60,
      minute: minutes % 60,
      weekday: row['weekday'] as int?,
    );
  }
}
