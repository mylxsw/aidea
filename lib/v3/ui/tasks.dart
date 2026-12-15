part of 'desktop.dart';

typedef _Task = ({String prompt, AideaTaskStatus status});

List<_Task> _runs(Iterable<Map<String, dynamic>> events) {
  final tasks = <String, _Task>{};
  for (final e in events) {
    final id = e['runId'];
    if (id is! String) continue;
    final status = switch (e['type']) {
      'runStarted' || 'runResumed' => AideaTaskStatus.running,
      'runPaused' => AideaTaskStatus.paused,
      'runFinished' =>
        e['status'] == 'completed'
            ? AideaTaskStatus.done
            : AideaTaskStatus.failed,
      _ => null,
    };
    if (status == null) continue;
    final message = e['message'];
    final prompt = message is String
        ? _attachmentMessage(message)?.text ?? message
        : '';
    tasks[id] = (prompt: tasks[id]?.prompt ?? prompt, status: status);
  }
  return tasks.values.toList();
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

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final agent = widget.agent;
    for (final info in agent.sessions.reversed) {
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
    '需确认' => status == AideaTaskStatus.waitingConfirm,
    _ => status.label == filter,
  };

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.agent,
    builder: (context, _) {
      final compact = widget.onViewAll != null;
      final groups = <AideaTaskStatus, List<Widget>>{};
      for (final info in widget.agent.sessions.reversed) {
        final live = widget.agent.loaded(info.id);
        final runs = live == null
            ? history[info.id] ?? const <_Task>[]
            : _runs(live.conversation.timeline.map((e) => e.data));
        final active = taskStatus(live);
        if (active != null &&
            (runs.isEmpty ||
                runs.last.status == AideaTaskStatus.done ||
                runs.last.status == AideaTaskStatus.failed)) {
          runs.add((prompt: '', status: active));
        }
        for (final (i, run) in runs.reversed.indexed) {
          final status = i == 0 && active != null
              ? active
              : run.status == AideaTaskStatus.running &&
                    (live == null || live.conversation.status == 'interrupted')
              ? AideaTaskStatus.failed
              : run.status;
          if (!matches(status) ||
              compact &&
                  (status == AideaTaskStatus.done ||
                      status == AideaTaskStatus.failed)) {
            continue;
          }
          void openTask() => widget.select(info.id);
          final confirm = status == AideaTaskStatus.waitingConfirm;
          (groups[status] ??= []).add(
            AideaButtonListItem(
              compact || run.prompt.isEmpty
                  ? info.title
                  : taskIntentSummary(run.prompt),
              leading: AideaTaskStatusGlyph(
                status,
                progress: live == null ? null : taskProgress(live),
              ),
              subtitle: compact || confirm
                  ? confirm && live?.approvals.isNotEmpty == true
                        ? toolSummary(live!.approvals.first.proposal)
                        : p.basename(info.workspace)
                  : '${info.title} · ${info.model.name ?? info.model.id}',
              trailing: AideaButton(
                confirm ? '去确认' : '查看',
                role: confirm
                    ? AideaButtonRole.primary
                    : AideaButtonRole.secondary,
                size: AideaSize.small,
                onPressed: openTask,
              ),
              onPressed: openTask,
            ),
          );
        }
      }
      final sections = [
        for (final status in [
          AideaTaskStatus.waitingConfirm,
          AideaTaskStatus.running,
          AideaTaskStatus.paused,
          AideaTaskStatus.failed,
          AideaTaskStatus.done,
        ])
          if (groups[status] case final rows?)
            AideaSection(
              title: status == AideaTaskStatus.waitingConfirm
                  ? '需要你处理'
                  : status.label,
              trailing: Text('${rows.length}', style: context.type.caption),
              child: Column(
                spacing: gap,
                children: [
                  for (final row in rows)
                    AideaCard(padding: EdgeInsets.zero, child: row),
                ],
              ),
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
            padding: inset,
            children: [
              Text('任务', style: context.type.title),
              const SizedBox(height: gap),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: AideaSegmentedControl<String>(
                  items: {
                    for (final option in ['全部', '进行中', '需确认', '定时', '已完成'])
                      option: option,
                  },
                  value: filter,
                  onChanged: (v) => setState(() => filter = v),
                ),
              ),
              ...sections,
            ],
          ),
        ),
      );
    },
  );
}
