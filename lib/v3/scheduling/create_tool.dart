part of 'local_schedule_service.dart';

/// Model APIs commonly restrict function names to ASCII letters, digits and
/// underscores. This is the wire name of the local schedule.create action.
const scheduleCreateToolName = 'schedule_create';

extension ScheduleCreation on LocalScheduleService {
  Tool? creationTool(
    ScheduleConversationBinding binding, {
    String? defaultTimeZone,
    bool Function()? allowed,
  }) {
    final conversationId = binding.conversationId;
    final authority = _authority;
    if (authority == null ||
        _isExecuting(conversationId) ||
        allowed?.call() == false) {
      return null;
    }
    final description =
        'Create a local schedule in the current conversation. '
        'Only call this for an explicit scheduling request with a clear time. '
        'Ask the user to clarify missing or ambiguous dates or times. '
        '${defaultTimeZone == null ? 'Ask for an IANA time zone if unspecified.' : 'Use $defaultTimeZone when the user gives no time zone.'} '
        'For a one-time schedule use a full ISO 8601 timestamp with offset. '
        'After creation, report the returned next execution time and result destination.';
    return Tool(
      (_) => throw ToolFailure('requiresConversation'),
      meta: const ToolMeta(
        'schedule.create',
        '1.0.0',
        SideEffect.write,
        idempotent: true,
      ),
      schema: {
        'description': description,
        'type': 'object',
        'properties': {
          'title': {'type': 'string', 'description': 'Short schedule title'},
          'instruction': {
            'type': 'string',
            'description': 'Task to send when due; omit scheduling phrasing',
          },
          'frequency': {
            'type': 'string',
            'enum': ['once', 'daily', 'weekdays', 'weekly'],
          },
          'timeZone': {
            'type': 'string',
            'description': 'IANA time zone, such as Asia/Shanghai',
          },
          'at': {
            'type': 'string',
            'description': 'For once only, ISO 8601 with Z or a numeric offset',
          },
          'hour': {'type': 'integer', 'minimum': 0, 'maximum': 23},
          'minute': {'type': 'integer', 'minimum': 0, 'maximum': 59},
          'weekday': {
            'type': 'integer',
            'minimum': 1,
            'maximum': 7,
            'description': 'Weekly only, 1 = Monday',
          },
        },
        'required': [
          'title',
          'instruction',
          'frequency',
          if (defaultTimeZone == null) 'timeZone',
        ],
        'additionalProperties': false,
      },
      discoveryRoles: const {'coding'},
      resolveCapability: (args) {
        if (!_isCurrent(authority) ||
            _isExecuting(conversationId) ||
            allowed?.call() == false) {
          throw ToolFailure('scheduleAuthorizationChanged');
        }
        final draft = _scheduleDraft(args, conversationId, defaultTimeZone);
        final next = draft.rule.nextAfter(_now());
        return CapabilityResource(
          'local:schedule-create:$conversationId:${binding.journalId}',
          authority.epoch.toString(),
          requiresApproval: true,
          launchPreview: {
            '计划': draft.title,
            '指令': draft.instruction,
            '时区': draft.rule.timeZone,
            if (next != null)
              '下次执行': DateFormat(
                'yyyy-MM-dd HH:mm',
              ).format(draft.rule.localTime(next)),
            '结果去向': '当前对话',
          },
        );
      },
      start: (args, context) async {
        final invocation = context.invocation;
        if (invocation == null ||
            invocation.sessionId != binding.journalId ||
            invocation.workspace != binding.workspace) {
          throw ToolFailure('requiresConversation');
        }
        bool permitted() =>
            !context.cancellation.cancelled &&
            !_isExecuting(conversationId) &&
            (allowed?.call() ?? true);
        try {
          final plan = await _create(
            _scheduleDraft(args, conversationId, defaultTimeZone),
            jsonEncode([
              'schedule.create',
              conversationId,
              invocation.runId,
              invocation.toolCallId,
            ]),
            authority,
            permitted: permitted,
            binding: binding,
          );
          final next = plan.nextAt;
          final rule = plan.draft.rule;
          final time = next == null
              ? null
              : DateFormat('yyyy-MM-dd HH:mm').format(rule.localTime(next));
          return {
            'status': 'ok',
            'scheduleId': plan.id,
            'conversationId': conversationId,
            'nextAt': next?.toIso8601String(),
            'timeZone': rule.timeZone,
            'message': time == null
                ? '计划已保存，结果留在当前对话。'
                : '已保存。下次执行 $time（${rule.timeZone}），结果留在当前对话。',
          };
        } on ScheduleException catch (error) {
          throw ToolFailure('schedule_${error.code.name}');
        }
      },
    );
  }

  bool _isExecuting(String conversationId) =>
      _active?.plan.draft.conversationId == conversationId;
}

ScheduleDraft _scheduleDraft(
  Json args,
  String conversationId,
  String? defaultZone,
) {
  final title = args['title'];
  final instruction = args['instruction'];
  final zone = args['timeZone'] ?? defaultZone;
  final frequency = ScheduleFrequency.values
      .where((value) => value.name == args['frequency'])
      .firstOrNull;
  if (title is! String ||
      title.trim().isEmpty ||
      instruction is! String ||
      instruction.trim().isEmpty ||
      zone is! String ||
      frequency == null ||
      args.keys.any(
        (key) => !const {
          'title',
          'instruction',
          'timeZone',
          'frequency',
          'at',
          'hour',
          'minute',
          'weekday',
        }.contains(key),
      )) {
    throw ToolFailure('clarifySchedule');
  }
  try {
    final ScheduleRule rule;
    if (frequency == ScheduleFrequency.once) {
      final at = args['at'];
      if (at is! String ||
          args.containsKey('hour') ||
          args.containsKey('minute') ||
          args.containsKey('weekday')) {
        throw ToolFailure('clarifyScheduleTime');
      }
      rule = ScheduleRule.once(at: _parseExplicitInstant(at), timeZone: zone);
    } else {
      final hour = args['hour'];
      final minute = args['minute'];
      final weekday = args['weekday'];
      if (args.containsKey('at') ||
          hour is! int ||
          minute is! int ||
          (args.containsKey('weekday') && weekday is! int)) {
        throw ToolFailure('clarifyScheduleTime');
      }
      rule = ScheduleRule.recurring(
        frequency: frequency,
        timeZone: zone,
        hour: hour,
        minute: minute,
        weekday: weekday as int?,
      );
    }
    return ScheduleDraft(
      title: title.trim(),
      instruction: instruction.trim(),
      conversationId: conversationId,
      rule: rule,
    );
  } on ArgumentError {
    throw ToolFailure('clarifyScheduleTime');
  } on FormatException {
    throw ToolFailure('clarifyScheduleTime');
  }
}

DateTime _parseExplicitInstant(String value) {
  final match = RegExp(
    r'^(\d{4})-(\d{2})-(\d{2})T([01]\d|2[0-3]):([0-5]\d)(?::[0-5]\d)?(?:Z|[+-](?:0\d|1[0-4]):[0-5]\d)$',
  ).firstMatch(value);
  if (match == null) {
    throw const FormatException('A date and time offset are required');
  }
  final year = int.parse(match[1]!);
  final month = int.parse(match[2]!);
  final day = int.parse(match[3]!);
  final date = DateTime.utc(year, month, day);
  if (date.year != year || date.month != month || date.day != day) {
    throw const FormatException('Invalid calendar date');
  }
  return DateTime.parse(value);
}
