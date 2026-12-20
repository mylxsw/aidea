part of 'desktop.dart';

typedef _Task = ({
  List<TimelineEntry> tools,
  String? request,
  String? runId,
  String prompt,
  bool awaitingApproval,
  AideaTaskStatus status,
});

List<_Task> _runs(Iterable<Map<String, dynamic>> events) {
  final tasks = <String, _Task>{};
  for (final e in events) {
    final id = e['runId'];
    if (id is! String) continue;
    if (e['type'] == 'modelResponded') {
      final calls = e['calls'];
      if (calls is List && calls.isNotEmpty) {
        tasks[id]?.tools.add(
          TimelineEntry({'type': 'modelResponded', 'callCount': calls.length}),
        );
      }
      continue;
    }
    if (e['toolCallId'] is String) {
      tasks[id]?.tools.add(TimelineEntry(e));
      continue;
    }
    final status = switch (e['type']) {
      'runStarted' || 'runResumed' => AideaTaskStatus.running,
      'runPaused' => AideaTaskStatus.paused,
      'runFinished' => switch (e['status']) {
        'completed' => AideaTaskStatus.done,
        'cancelled' => AideaTaskStatus.cancelled,
        'interrupted' => AideaTaskStatus.interrupted,
        _ => AideaTaskStatus.failed,
      },
      _ => null,
    };
    if (status == null) continue;
    final message = e['message'];
    final prompt = message is String
        ? _attachmentMessage(message)?.text ?? message
        : '';
    tasks[id] = (
      runId: id,
      awaitingApproval:
          e['type'] == 'runPaused' && e['reason'] == 'awaitingApproval',
      tools: tasks[id]?.tools ?? [],
      request: tasks[id]?.request ?? e['requestId'] as String?,
      prompt: tasks[id]?.prompt ?? prompt,
      status: status,
    );
  }
  return tasks.values.toList();
}

// A model can finish an answer after a denied or conflicting write.
// Completion of the reply must not turn that action into a success.
AideaTaskStatus _taskOutcome(AideaTaskStatus run, List<AideaTaskStep> steps) {
  if (run != AideaTaskStatus.done || steps.isEmpty) return run;
  final status = _stepStatus(steps);
  return switch (status) {
    AideaTaskStatus.denied ||
    AideaTaskStatus.failed ||
    AideaTaskStatus.cancelled ||
    AideaTaskStatus.interrupted => status,
    _ => run,
  };
}

// Match the submit receipt, not whichever conversation is now visible.
bool taskSucceeded(Conversation conversation, String runId) {
  final run = _runs(
    conversation.timeline.where((e) => e.runId == runId).map((e) => e.data),
  ).lastOrNull;
  if (run == null || run.status != AideaTaskStatus.done) return false;
  final steps = taskSteps(run.tools, run.status.name);
  return _taskOutcome(run.status, steps) == AideaTaskStatus.done &&
      steps.every((step) => step.status == AideaTaskStatus.done);
}

String _timelineStatus(AgentSession session) {
  final active = taskStatus(session);
  if (active != null) return active.label;
  final last = _runs(
    session.conversation.timeline.map((e) => e.data),
  ).lastOrNull;
  if (last == null) return '';
  if (session.conversation.status == 'interrupted') {
    return AideaTaskStatus.interrupted.label;
  }
  return _taskOutcome(
    last.status,
    taskSteps(last.tools, last.status.name),
  ).label;
}

class _Tasks extends StatefulWidget {
  const _Tasks(this.agent, this.select, {this.onViewAll});
  final AgentService agent;
  final ValueChanged<String> select;
  final VoidCallback? onViewAll;
  @override
  State<_Tasks> createState() => _TasksState();
}

class _TasksState extends State<_Tasks> {
  final history = <String, List<_Task>>{};
  String filter = '全部';
  bool loading = true;
  int unavailable = 0;
  Timer? expiry;

  // A disconnected plan has no stream timer to repaint its due state.
  void watchDeadlines() {
    expiry?.cancel();
    final now = DateTime.now();
    final deadlines = [
      for (final s in widget.agent.sessions) ...[
        if (s.plan case final p? when !p.paused && p.next.isAfter(now)) p.next,
        if (s.weekly case final w? when !w.paused && w.next.isAfter(now))
          w.next,
      ],
    ]..sort();
    if (deadlines.isNotEmpty) {
      expiry = Timer(deadlines.first.difference(now), () {
        if (mounted) {
          setState(() {});
          watchDeadlines();
        }
      });
    }
  }

  @override
  void dispose() {
    expiry?.cancel();
    widget.agent.removeListener(watchDeadlines);
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    widget.agent.addListener(watchDeadlines);
    watchDeadlines();
    load();
  }

  Future<void> load() async {
    final agent = widget.agent;
    for (final info in agent.sessions.reversed.toList()) {
      if (!mounted) return;
      if (agent.loaded(info.id) != null) continue;
      try {
        history[info.id] = _runs(await agent.taskEvents(info.id));
      } catch (_) {
        // An unavailable journal should not hide the other tasks.
        unavailable++;
      }
    }
    if (mounted) setState(() => loading = false);
  }

  bool matches(AideaTaskStatus status) => switch (filter) {
    '全部' => true,
    '进行中' =>
      status == AideaTaskStatus.running || status == AideaTaskStatus.paused,
    '定时' => status == AideaTaskStatus.queued,
    '需确认' => status == AideaTaskStatus.waitingConfirm,
    _ => status.label == filter,
  };

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.agent,
    builder: (context, _) {
      final compact = widget.onViewAll != null;
      final touch = context.aidea.touch;
      final phone = touch && MediaQuery.sizeOf(context).width < 640;
      Widget menuAction(BuildContext menu, Widget action) {
        VoidCallback? closeThen(VoidCallback? callback) => callback == null
            ? null
            : () {
                Navigator.pop(menu);
                callback();
              };
        if (action is AideaButton) {
          return AideaButton(
            action.label,
            onPressed: closeThen(action.onPressed),
            role: action.role,
            size: action.size,
            leading: action.leading,
            trailing: action.trailing,
            loading: action.loading,
            disabled: action.disabled,
            expanded: action.expanded,
          );
        }
        if (action is AideaIconButton) {
          return AideaIconButton(
            action.icon,
            onPressed: closeThen(action.onPressed),
            tooltip: action.tooltip,
            style: action.style,
            iconSize: action.iconSize,
            color: action.color,
            active: action.active,
            size: action.size,
          );
        }
        return action;
      }

      Widget taskRow(
        String title, {
        required Widget leading,
        required String subtitle,
        required List<Widget> actions,
        required VoidCallback onPressed,
        AideaTaskStatus status = AideaTaskStatus.queued,
        Widget? source,
        List<Widget> secondary = const [],
      }) {
        if (!phone) {
          return AideaButtonListItem(
            title,
            leading: leading,
            subtitle: subtitle,
            trailing: Row(mainAxisSize: MainAxisSize.min, children: actions),
            onPressed: onPressed,
          );
        }
        return AideaTaskListItem(
          title: title,
          leading: leading,
          subtitle: subtitle,
          status: status,
          source: source,
          action: actions.last,
          onPressed: onPressed,
          onMore: actions.length < 2 && secondary.isEmpty
              ? null
              : () => modal<void>(
                  context,
                  SingleChildScrollView(
                    child: Builder(
                      builder: (menu) => Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: gap,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '任务操作',
                                  style: context.type.heading,
                                ),
                              ),
                              AideaIconButton.close(
                                onPressed: () => Navigator.pop(menu),
                              ),
                            ],
                          ),
                          Text(title, style: context.type.body),
                          for (final action in actions.take(actions.length - 1))
                            menuAction(menu, action),
                          for (final action in secondary)
                            menuAction(menu, action),
                        ],
                      ),
                    ),
                  ),
                ),
        );
      }

      Widget taskSource(ModelDescriptor model, String source) => Row(
        spacing: 4,
        children: [
          AideaProviderMark(modelMark(model), size: 14),
          Expanded(
            child: Text(
              '会话 · $source',
              style: context.type.caption.copyWith(fontSize: 12),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      );
      final groups = <AideaTaskStatus, List<Widget>>{};
      final sessions = widget.agent.sessions.reversed.toList();
      final names = <String, int>{};
      for (final session in sessions) {
        names.update(session.title, (n) => n + 1, ifAbsent: () => 1);
      }
      for (final (position, info) in sessions.indexed) {
        final live = widget.agent.loaded(info.id);
        final runs = live == null
            ? history[info.id] ?? const <_Task>[]
            : _runs(live.conversation.timeline.map((e) => e.data));
        final active = taskStatus(live);
        if (active != null &&
            (runs.isEmpty ||
                runs.last.status != AideaTaskStatus.running &&
                    runs.last.status != AideaTaskStatus.paused)) {
          runs.add((
            runId: null,
            awaitingApproval: false,
            tools: [],
            request: live?.requestId,
            prompt: '',
            status: active,
          ));
        }
        final weekly = info.weekly;
        if (weekly != null && matches(AideaTaskStatus.queued)) {
          final due = !weekly.next.isAfter(DateTime.now());
          void update(WeeklyReview? next) => guard(
            context,
            () => widget.agent.setWeekly(info.id, weekly, next),
          );
          (groups[AideaTaskStatus.queued] ??= []).add(
            phone
                ? taskRow(
                    info.title,
                    leading: const Icon(LucideIcons.calendar),
                    status: weekly.paused
                        ? AideaTaskStatus.paused
                        : AideaTaskStatus.queued,
                    subtitle:
                        '每周一 09:00 · ${weekly.paused
                            ? '已暂停'
                            : due
                            ? '已到期'
                            : '下次 ${DateFormat('M/d HH:mm').format(weekly.next)}'}',
                    source: taskSource(info.model, info.title),
                    onPressed: () => widget.select(info.id),
                    secondary: const [Text('仅在任务列表提醒，不自动发消息')],
                    actions: [
                      AideaButton(
                        '移除周期',
                        size: AideaSize.small,
                        onPressed: () => update(null),
                      ),
                      if (due && !weekly.paused)
                        AideaButton(
                          '完成本次',
                          size: AideaSize.small,
                          onPressed: () =>
                              update(WeeklyReview.following(DateTime.now())),
                        ),
                      AideaButton(
                        weekly.paused ? '继续' : '暂停',
                        size: AideaSize.small,
                        onPressed: () => update(
                          weekly.paused
                              ? WeeklyReview.following(DateTime.now())
                              : WeeklyReview(weekly.next, paused: true),
                        ),
                      ),
                    ],
                  )
                : Column(
                    children: [
                      AideaButtonListItem(
                        info.title,
                        leading: const Icon(LucideIcons.calendar),
                        subtitle:
                            '每周一 09:00 · ${weekly.paused
                                ? "已暂停"
                                : due
                                ? "已到期"
                                : "下次 ${DateFormat('MM-dd HH:mm').format(weekly.next)}"}',
                        onPressed: () => widget.select(info.id),
                      ),
                      const Text('仅在任务列表提醒，不自动发消息'),
                      Wrap(
                        spacing: gap,
                        children: [
                          AideaButton(
                            weekly.paused ? '恢复周期' : '暂停周期',
                            size: AideaSize.small,
                            onPressed: () => update(
                              weekly.paused
                                  ? WeeklyReview.following(DateTime.now())
                                  : WeeklyReview(weekly.next, paused: true),
                            ),
                          ),
                          if (due && !weekly.paused)
                            AideaButton(
                              '完成本次',
                              size: AideaSize.small,
                              onPressed: () => update(
                                WeeklyReview.following(DateTime.now()),
                              ),
                            ),
                          AideaButton(
                            '移除周期',
                            size: AideaSize.small,
                            onPressed: () => update(null),
                          ),
                        ],
                      ),
                      const SizedBox(height: gap),
                    ],
                  ),
          );
        }
        final plan = info.plan;
        final attached =
            plan != null &&
            live != null &&
            live.held &&
            live.requestId == plan.request;
        if (plan != null && matches(AideaTaskStatus.queued)) {
          final expired = !plan.paused && !plan.next.isAfter(DateTime.now());
          final when = plan.paused
              ? '已暂停 · 剩余 ${(plan.remaining!.inSeconds / 60).ceil()} 分钟'
              : expired
              ? '已到期'
              : '下次 ${DateFormat("MM-dd HH:mm").format(plan.next)}';
          final scheduled = runs
              .where((r) => r.request == plan.request)
              .lastOrNull;
          final steps = taskSteps(scheduled?.tools ?? const [], 'paused');
          (groups[AideaTaskStatus.queued] ??= []).add(
            Column(
              children: [
                taskRow(
                  info.title,
                  leading: const Icon(LucideIcons.clock),
                  status: plan.paused
                      ? AideaTaskStatus.paused
                      : AideaTaskStatus.queued,
                  source: taskSource(info.model, info.title),
                  secondary: [
                    if (touch && attached) const Text('后台可能暂停，退出后不自动重发'),
                    if (steps.isNotEmpty)
                      AideaTaskCard(
                        title: '步骤明细',
                        status: AideaTaskStatus.paused,
                        steps: [
                          ...steps,
                          AideaTaskStep(
                            attached ? '定时继续' : '已断连，不重发',
                            AideaTaskStatus.paused,
                          ),
                        ],
                        initiallyExpanded: true,
                        progress: attached ? taskProgress(live) : 0,
                      ),
                  ],
                  subtitle: attached
                      ? '$when · 继续响应'
                      : '已断连，不重发 · ${expired
                            ? "已到期"
                            : plan.paused
                            ? "原计划已暂停"
                            : "${DateFormat('HH:mm').format(plan.next)} 到期"}',
                  actions: [
                    if (attached && !expired)
                      AideaButton(
                        plan.paused ? '恢复计划' : '暂停计划',
                        size: AideaSize.small,
                        onPressed: () => guard(
                          context,
                          () => widget.agent.togglePlan(info.id, plan),
                        ),
                      ),
                    AideaButton(
                      attached ? '立即继续' : '移除计划',
                      size: AideaSize.small,
                      onPressed: () => guard(context, () async {
                        if (attached && live.requestId == plan.request) {
                          live.continueTurn();
                        } else {
                          await widget.agent.clearPlan(info.id, plan);
                        }
                      }),
                    ),
                  ],
                  onPressed: () => widget.select(info.id),
                ),
                if (!phone && touch && attached)
                  Text('后台可能暂停，退出后不自动重发', style: context.type.caption),
                if (!phone && steps.isNotEmpty)
                  AideaTaskCard(
                    title: '步骤明细',
                    status: AideaTaskStatus.paused,
                    steps: [
                      ...steps,
                      AideaTaskStep(
                        attached ? '定时继续' : '已断连，不重发',
                        AideaTaskStatus.paused,
                      ),
                    ],
                    initiallyExpanded: false,
                    progress: attached ? taskProgress(live) : 0,
                  ),
              ],
            ),
          );
        }
        for (final (i, run) in runs.reversed.indexed) {
          if (plan != null &&
              (run.request == plan.request || i == 0 && attached)) {
            continue;
          }
          final current = i == 0 && live != null && active != null;
          final runStatus = current
              ? active
              : run.status == AideaTaskStatus.running &&
                    (live == null || live.conversation.status == 'interrupted')
              ? AideaTaskStatus.interrupted
              : run.status;
          final steps = taskSteps(
            run.tools,
            current ? live.conversation.status : runStatus.name,
          );
          final status = _taskOutcome(runStatus, steps);
          if (!matches(status)) continue;
          if (compact) {
            if (!touch && status == AideaTaskStatus.failed) continue;
            if (!current &&
                status != AideaTaskStatus.paused &&
                (groups[status]?.length ?? 0) >= 3) {
              continue;
            }
          }
          void openTask() => widget.select(info.id);
          final confirm = status == AideaTaskStatus.waitingConfirm;
          final measured = info.measurements[run.runId];
          final model = switch (measured) {
            {'provider': String provider, 'id': String id} => ModelDescriptor(
              provider,
              id,
            ),
            _ => info.model,
          };
          final elapsed = switch (measured) {
            {'ms': int ms} when ms >= 1000 =>
              '${(ms / 1000).toStringAsFixed(1)} 秒',
            {'ms': int ms} when ms >= 0 => '$ms 毫秒',
            _ => '耗时未记录',
          };
          final source = names[info.title]! > 1
              ? '${info.title} · 会话 ${sessions.length - position}'
              : info.title;
          final brand = model.official
              ? 'AIdea'
              : widget.agent.router.settings.providers
                        .where((p) => p.id == model.provider)
                        .firstOrNull
                        ?.displayName ??
                    model.provider;

          final progress = current ? taskProgress(live) : null;
          final step = steps.lastOrNull?.status == AideaTaskStatus.running
              ? steps.last.title
              : '生成回复';
          final resumeApproval =
              status == AideaTaskStatus.paused && run.awaitingApproval;
          final detail = switch (status) {
            AideaTaskStatus.waitingConfirm => toolSummary(
              live!.approvals.first.proposal,
            ),
            AideaTaskStatus.queued =>
              '${DateFormat("HH:mm").format(live!.scheduled!)} 继续 · 限本次运行',
            AideaTaskStatus.running =>
              step == '生成回复'
                  ? step
                  : '$step · ${((progress ?? 0) * 100).round()}%',
            AideaTaskStatus.paused =>
              resumeApproval
                  ? '继续后重新确认'
                  : live?.pendingQuestion != null
                  ? '等待回答'
                  : step,
            AideaTaskStatus.interrupted when steps.isNotEmpty =>
              steps.last.title,
            _ => model.name ?? model.id,
          };
          final running =
              current && status == AideaTaskStatus.running && live.canHold;
          final paused =
              status == AideaTaskStatus.paused ||
              status == AideaTaskStatus.queued;
          final details = [
            ...steps,
            if (steps.isEmpty || steps.last.status == AideaTaskStatus.done)
              AideaTaskStep(detail == '等待回答' ? '等待回答' : '生成回复', status),
          ];
          final stepDetails = AideaTaskCard(
            title: '步骤明细',
            status: status,
            steps: details,
            initiallyExpanded: phone,
            progress: progress ?? AideaTaskStep.overallProgress(details),
          );
          final reminder = i == 0 && weekly == null
              ? AideaButton(
                  '每周一 09:00 提醒',
                  role: AideaButtonRole.text,
                  size: AideaSize.small,
                  onPressed: () => guard(
                    context,
                    () => widget.agent.setWeekly(
                      info.id,
                      null,
                      WeeklyReview.following(DateTime.now()),
                    ),
                  ),
                )
              : null;
          (groups[status] ??= []).add(
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                taskRow(
                  (compact && status != AideaTaskStatus.done) ||
                          run.prompt.isEmpty
                      ? info.title
                      : taskIntentSummary(run.prompt),
                  leading: !phone
                      ? AideaTaskStatusGlyph(status, progress: progress)
                      : switch (status) {
                          AideaTaskStatus.waitingConfirm => const Icon(
                            LucideIcons.shield,
                          ),
                          AideaTaskStatus.done => const Icon(LucideIcons.check),
                          AideaTaskStatus.paused => const Icon(
                            LucideIcons.pause,
                          ),
                          AideaTaskStatus.running => AideaProgressRing(
                            size: 22,
                            value: progress == 0 ? null : progress,
                          ),
                          _ => AideaTaskStatusGlyph(status, progress: progress),
                        },
                  status: status,
                  source: compact ? null : taskSource(model, source),
                  secondary: [
                    stepDetails,
                    ?reminder,
                    Text(
                      '$brand · ${model.name ?? model.id} · 第 ${runs.length - i} 次 · $elapsed',
                      style: context.type.caption,
                    ),
                    Text(
                      '工作区 · ${displayPath(info.workspace)}',
                      style: context.type.caption,
                    ),
                  ],
                  subtitle: status == AideaTaskStatus.done
                      ? '已完成 · ${details.length} 步 · $elapsed'
                      : status == AideaTaskStatus.running
                      ? '第 ${details.length} 步 · $detail'
                      : phone
                      ? '${status.label} · $detail'
                      : '$detail · ${p.basename(info.workspace)}',
                  actions: [
                    if (running || live?.held == true && i == 0)
                      AideaIconButton(
                        LucideIcons.clock,
                        tooltip: '定时继续',
                        onPressed: () async {
                          final request = live!.requestId;
                          final delay = await modal<int>(
                            context,
                            SingleChildScrollView(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                spacing: gap,
                                children: [
                                  const Text('暂停接收模型输出并定时继续'),
                                  Text(
                                    touch
                                        ? '仅在应用运行时继续。后台可能暂停，退出后不重发。已启动的工具会继续执行。'
                                        : '退出后仅保留计划，不重发请求。已启动的工具会继续执行。',
                                  ),
                                  for (final n in [1, 5, 15])
                                    AideaButton(
                                      '$n 分钟后继续',
                                      onPressed: () =>
                                          Navigator.pop(context, n),
                                    ),
                                ],
                              ),
                            ),
                          );
                          if (delay != null &&
                              context.mounted &&
                              live.canHold &&
                              live.requestId == request) {
                            await guard(
                              context,
                              () => widget.agent.schedule(
                                info.id,
                                Duration(minutes: delay),
                              ),
                            );
                          }
                        },
                      ),
                    if (resumeApproval && run.runId != null)
                      AideaButton(
                        '取消任务',
                        size: AideaSize.small,
                        onPressed: () => guard(context, () async {
                          final session = await widget.agent.open(info.id);
                          await session.cancelApproval(run.runId!);
                        }),
                      ),
                    if (touch && current && live.busy)
                      AideaButton(
                        '停止',
                        size: AideaSize.small,
                        onPressed: () => guard(context, live.cancelAsync),
                      ),
                    AideaButton(
                      confirm
                          ? '去确认'
                          : running
                          ? '暂停'
                          : resumeApproval
                          ? '去恢复'
                          : paused
                          ? '继续'
                          : '查看',
                      role: confirm
                          ? AideaButtonRole.primary
                          : AideaButtonRole.secondary,
                      size: AideaSize.small,
                      onPressed: () {
                        if (resumeApproval) {
                          openTask();
                        } else if (running) {
                          live.hold();
                        } else if (paused && current && live.held) {
                          live.continueTurn();
                        } else if (paused &&
                            current &&
                            live.pendingQuestion == null) {
                          guard(context, () async {
                            await widget.agent.resume(info.id);
                          });
                        } else {
                          openTask();
                        }
                      },
                    ),
                  ],
                  onPressed: openTask,
                ),
                if (!phone)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                    child: Row(
                      spacing: gap,
                      children: [
                        AideaProviderMark(modelMark(model), size: 16),
                        Expanded(
                          child: Text(
                            '$brand · $source · 第 ${runs.length - i} 次',
                            style: context.type.caption,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                if (!phone) stepDetails,
                if (!phone && reminder != null) reminder,
              ],
            ),
          );
        }
      }
      if (phone) {
        final paused = groups.remove(AideaTaskStatus.paused);
        if (paused != null) {
          (groups[AideaTaskStatus.running] ??= []).addAll(paused);
        }
      }
      var firstSection = true;
      Widget section(String title, List<Widget> rows) {
        final cards = Column(
          spacing: gap,
          children: [
            for (final row in rows)
              AideaCard(padding: EdgeInsets.zero, child: row),
          ],
        );
        if (!phone) {
          return AideaSection(
            title: title,
            trailing: Text('${rows.length}', style: context.type.caption),
            child: cards,
          );
        }
        final top = firstSection ? 4.0 : 22.0;
        firstSection = false;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(8, top, 8, 7),
              child: Row(
                spacing: 6,
                children: [
                  Text(
                    title,
                    style: context.type.caption.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text('${rows.length}', style: context.type.caption),
                ],
              ),
            ),
            cards,
          ],
        );
      }

      final sections = [
        for (final status in [
          AideaTaskStatus.waitingConfirm,
          AideaTaskStatus.running,
          AideaTaskStatus.paused,
          AideaTaskStatus.queued,
          AideaTaskStatus.failed,
          AideaTaskStatus.interrupted,
          AideaTaskStatus.denied,
          AideaTaskStatus.cancelled,
          AideaTaskStatus.done,
        ])
          if (groups[status] case final rows?)
            section(
              status == AideaTaskStatus.waitingConfirm
                  ? '需要你处理'
                  : status == AideaTaskStatus.queued
                  ? '定时'
                  : status.label,
              rows,
            ),
        if (loading)
          const Padding(
            padding: inset,
            child: Center(child: Text('正在读取任务…')),
          )
        else if (groups.isEmpty)
          Padding(
            padding: inset,
            child: Center(child: Text(compact ? '暂无进行中的任务' : '没有符合条件的任务')),
          ),
        if (unavailable > 0)
          Text('$unavailable 个会话记录无法读取', style: context.type.caption),
      ];
      if (compact) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(child: Text('任务', style: context.type.heading)),
                AideaButton(
                  '查看全部',
                  role: AideaButtonRole.text,
                  size: AideaSize.small,
                  onPressed: widget.onViewAll,
                ),
                AideaIconButton.close(onPressed: () => Navigator.pop(context)),
              ],
            ),
            ...sections,
          ],
        );
      }
      return Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 732),
          child: ListView(
            padding: phone
                ? EdgeInsets.fromLTRB(
                    16,
                    MediaQuery.paddingOf(context).top,
                    16,
                    MediaQuery.paddingOf(context).bottom + 24,
                  )
                : inset,
            children: [
              Text(
                '任务',
                style: phone
                    ? context.type.title.copyWith(fontSize: 32)
                    : context.type.title,
              ),
              const SizedBox(height: 14),
              LayoutBuilder(
                builder: (context, box) {
                  final fit =
                      phone && MediaQuery.textScalerOf(context).scale(13) <= 17;
                  final control = AideaSegmentedControl<String>(
                    style: touch
                        ? AideaSegmentStyle.flat
                        : AideaSegmentStyle.glass,
                    size: phone ? AideaSize.small : AideaSize.regular,
                    expanded: fit,
                    items: {
                      for (final option in [
                        '全部',
                        '进行中',
                        '需确认',
                        '定时',
                        '已完成',
                        if (touch) '失败',
                      ])
                        option: option,
                    },
                    value: filter,
                    onChanged: (v) => setState(() => filter = v),
                  );
                  return fit
                      ? control
                      : SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: control,
                        );
                },
              ),
              ...sections,
            ],
          ),
        ),
      );
    },
  );
}
