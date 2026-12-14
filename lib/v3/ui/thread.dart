part of 'desktop.dart';

class _Thread extends StatelessWidget {
  const _Thread({
    super.key,
    required this.session,
    required this.agent,
    required this.id,
    required this.account,
    required this.models,
    required this.start,
  });
  final AgentSession session;
  final AgentService agent;
  final String id;
  final VoidCallback account, models, start;
  @override
  Widget build(BuildContext context) {
    final c = session.conversation;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final timeline = c.timeline;
        final failed = session.failedRequestId;
        final error = session.error ?? c.error;
        final events = <String?, List<TimelineEntry>>{};
        for (final e in timeline) {
          if (e.kind == TimelineKind.toolStarted ||
              e.kind == TimelineKind.toolFinished) {
            (events[e.runId] ??= []).add(e);
          }
        }
        final children = <Widget>[
          for (final m in c.messages)
            if (m.role == 'user') ...[
              AideaMessageBubble(m.text, user: true),
              if (events[m.runId] case final list?) tasks(list, c.status),
            ] else
              AideaMessageActions(
                actions: {
                  AideaMessageAction.copy: () =>
                      Clipboard.setData(ClipboardData(text: m.text)),
                },
                child: AideaMarkdownBody(m.text),
              ),
          for (final a in c.attempts.entries) ...[
            if (a.value.thinking.isNotEmpty)
              AideaThinkingBlock(
                a.value.thinking,
                key: ValueKey(a.key),
                live: true,
                elapsed: DateTime.now().difference(
                  timeline.where((e) => e.attemptId == a.key).firstOrNull?.at ??
                      DateTime.now(),
                ),
              ),
            if (a.value.text.isNotEmpty) AideaMarkdownBody(a.value.text),
          ],
          for (final item in session.approvals) approval(context, item),
          if (!session.busy && c.status == 'paused')
            question(context, timeline),
          if (!session.busy && (error != null || failed != null))
            AideaCard(
              child: Column(
                spacing: gap,
                children: [
                  Text(
                    error ?? '任务失败',
                    style: context.type.body.copyWith(
                      color: context.colors.critical,
                    ),
                  ),
                  Wrap(
                    spacing: gap,
                    runSpacing: gap,
                    children: [
                      if (failed != null)
                        AideaButton(
                          '重试',
                          onPressed: () => guard(context, () async {
                            await agent.retry(id, expectedRequestId: failed);
                          }),
                        ),
                      if (error?.contains('登录') == true)
                        AideaButton('登录', onPressed: account),
                      if (error?.contains('智慧果') == true)
                        AideaButton('去充值', onPressed: account),
                      if (error?.contains('30 分钟') == true)
                        AideaButton('新对话', onPressed: start),
                      AideaButton('切换模型', onPressed: models),
                    ],
                  ),
                ],
              ),
            ),
          if (!session.busy && ['interrupted', 'cancelled'].contains(c.status))
            const Text('已中断'),
        ];
        return ListView.separated(
          reverse: true,
          padding: inset,
          itemCount: children.length,
          separatorBuilder: (_, _) => const SizedBox(height: AideaSpacing.s5),
          itemBuilder: (_, i) => children[children.length - 1 - i],
        );
      },
    );
  }

  Widget tasks(List<TimelineEntry> entries, String? status) {
    final tools = {for (final e in entries) e.toolCallId: e}.values;
    final steps = [
      for (final e in tools)
        AideaTaskStep(
          e.tool ?? '工具',
          e.kind == TimelineKind.toolFinished
              ? (e.data['result']?['status'] == null ||
                        e.data['result']?['status'] == 'ok'
                    ? AideaTaskStatus.done
                    : AideaTaskStatus.failed)
              : status == 'running'
              ? AideaTaskStatus.running
              : AideaTaskStatus.paused,
          detail: e.data['arguments']?['path']?.toString(),
        ),
    ];
    final done = steps.where((s) => s.status == AideaTaskStatus.done).length;
    return AideaTaskCard(
      title: '工具调用',
      steps: steps,
      progress: done / steps.length,
      status: done == steps.length
          ? AideaTaskStatus.done
          : steps.firstWhere((s) => s.status != AideaTaskStatus.done).status,
    );
  }

  Widget approval(BuildContext context, Approval item) {
    final proposal = item.proposal;
    final scope = proposal['offeredScope'];
    final scopeLabel = switch (scope) {
      {'kind': 'path', 'path': String path, 'match': 'exact'} => '仅限 $path',
      _ => jsonEncode(scope),
    };
    return AideaCard(
      border: Border.all(color: context.colors.accent),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: gap,
        children: [
          Text('需要你确认 · ${proposal['name']}', style: context.type.heading),
          AideaGroupedSurface(
            children: [
              for (final entry in (proposal['arguments'] as Map? ?? {}).entries)
                Padding(
                  padding: const EdgeInsets.all(AideaSpacing.s2),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        const {
                              'path': '文件',
                              'content': '内容',
                              'command': '命令',
                              'args': '参数',
                            }[entry.key] ??
                            entry.key.toString(),
                        style: context.type.caption,
                      ),
                      SelectableText(
                        entry.value is String
                            ? entry.value
                            : jsonEncode(entry.value),
                        style: context.type.mono,
                      ),
                    ],
                  ),
                ),
            ],
          ),
          if (proposal['launchPreview'] case final preview?)
            SelectableText(preview.toString(), style: context.type.mono),
          if (item.supportsSession && proposal['offeredScope'] != null)
            Text('本会话放行范围 · $scopeLabel', style: context.type.caption),
          Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [
              AideaButton(
                '拒绝',
                role: AideaButtonRole.secondary,
                onPressed: () => session.decide(item, Decision.deny),
              ),
              if (item.supportsSession)
                AideaButton(
                  '本会话同类放行',
                  role: AideaButtonRole.secondary,
                  onPressed: () => session.decide(item, Decision.session),
                ),
              AideaButton(
                '允许本次',
                role: AideaButtonRole.primary,
                onPressed: () => session.decide(item, Decision.once),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget question(BuildContext context, List<TimelineEntry> timeline) {
    final pause = timeline
        .where((e) => e.kind == TimelineKind.runPaused)
        .lastOrNull
        ?.data;
    final q = timeline
        .where(
          (e) =>
              e.kind == TimelineKind.questionAsked &&
              e.data['questionId'] ==
                  pause?['checkpoint']?['next']?['questionId'],
        )
        .lastOrNull
        ?.data;
    if (q == null) {
      return AideaButton(
        '继续任务',
        onPressed: () => guard(context, () async {
          await agent.resume(id);
        }),
      );
    }
    void answer(QuestionAnswer value) => guard(context, () async {
      await agent.resumeWithAnswer(id, value);
    });
    final selected = <String>{};
    return StatefulBuilder(
      builder: (context, update) => AideaCard(
        child: Column(
          spacing: gap,
          children: [
            Text(q['question'], style: context.type.heading),
            for (final o in q['options'] ?? [])
              AideaCheckbox(
                label: o['label'],
                value: selected.contains(o['id']),
                onChanged: (v) => update(() {
                  if (q['multiSelect'] != true) selected.clear();
                  if (v) {
                    selected.add(o['id']);
                  } else {
                    selected.remove(o['id']);
                  }
                }),
              ),
            Wrap(
              spacing: gap,
              children: [
                AideaButton(
                  '跳过',
                  onPressed: () => answer(const QuestionAnswer.decline()),
                ),
                if (selected.isNotEmpty)
                  AideaButton(
                    '提交',
                    onPressed: () =>
                        answer(QuestionAnswer.choices(selected.toList())),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Inspector extends StatefulWidget {
  const _Inspector(this.app, this.session, this.root);
  final V3AppServices app;
  final AgentSession? session;
  final String? root;
  @override
  State<_Inspector> createState() => _InspectorState();
}

class _InspectorState extends State<_Inspector> {
  String? get root => widget.root;
  V3AppServices get app => widget.app;
  String? lastScan;
  Future<List<SkillInfo>>? scan;
  @override
  Widget build(BuildContext context) {
    final c = widget.session?.conversation;
    final signature = jsonEncode([
      root,
      app.settings.skillDirectories,
      app.settings.disabledSkills.toList(),
    ]);
    if (lastScan != signature) {
      lastScan = signature;
      scan = root == null ? null : app.capabilities.scan(Directory(root!));
    }
    final servers = app.settings.servers.where((s) => s.enabled);
    return ColoredBox(
      color: context.colors.bgSecondary,
      child: AideaGlassSurface(
        radius: BorderRadius.zero,
        child: SafeArea(
          child: ListView(
            padding: inset,
            children: [
              Text('任务详情', style: context.type.title),
              AideaSection(
                title: '工作区',
                child: AideaGroupedSurface(
                  children: [
                    AideaButtonListItem(
                      root == null ? '未选择' : p.basename(root!),
                      subtitle: root == null ? null : displayPath(root!),
                      leading: const Icon(Icons.folder_outlined),
                    ),
                    AideaButtonListItem(
                      'MCP',
                      subtitle: servers.isEmpty
                          ? '未启用'
                          : servers.map((s) => s.id).join(' · '),
                    ),
                    if (root != null)
                      FutureBuilder<List<SkillInfo>>(
                        future: scan,
                        builder: (context, snapshot) {
                          final names = snapshot.data
                              ?.where((s) => s.enabled)
                              .map((s) => s.name)
                              .join(' · ');
                          return AideaButtonListItem(
                            'Skills',
                            subtitle: snapshot.hasError
                                ? '扫描失败'
                                : names == null
                                ? '扫描中'
                                : names.isEmpty
                                ? '未启用'
                                : names,
                          );
                        },
                      ),
                  ],
                ),
              ),
              if (c != null)
                ListenableBuilder(
                  listenable: c,
                  builder: (context, _) {
                    final events = c.timeline;
                    // modelResponded repeats the usage already reported for the attempt.
                    final usage = events.where(
                      (e) => e.kind == TimelineKind.modelUsageReported,
                    );
                    int total(int? Function(TimelineEntry) count) =>
                        usage.fold(0, (sum, e) => sum + (count(e) ?? 0));
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: gap,
                      children: [
                        AideaSection(
                          title: 'Token 用量',
                          child: AideaCard(
                            child: Text(
                              '输入  ${total((e) => e.inputTokens)}     输出  ${total((e) => e.outputTokens)}',
                            ),
                          ),
                        ),
                        AideaSection(
                          title: '文件与产物',
                          child: AideaGroupedSurface(
                            children: [
                              if (c.artifacts.isEmpty)
                                const AideaButtonListItem('暂无文件'),
                              for (final a in c.artifacts.values)
                                AideaButtonListItem(
                                  a.path,
                                  subtitle: '${a.operation} · ${a.summary}',
                                  leading: const Icon(
                                    Icons.description_outlined,
                                  ),
                                  chevron: true,
                                  onPressed: () => guard(context, () async {
                                    final path = File(
                                      p.join(root!, a.path),
                                    ).resolveSymbolicLinksSync();
                                    if (!p.isWithin(root!, path)) {
                                      throw StateError('文件不在工作区内');
                                    }
                                    await MacSecretStore.channel
                                        .invokeMethod<void>('reveal', path);
                                  }),
                                ),
                            ],
                          ),
                        ),
                        AideaSection(
                          title: '执行时间线',
                          trailing: Text(
                            const {
                                  'running': '执行中',
                                  'failed': '失败',
                                  'completed': '已完成',
                                  'cancelled': '已取消',
                                  'paused': '已暂停',
                                  'interrupted': '已中断',
                                }[c.status] ??
                                '',
                            style: context.type.caption,
                          ),
                          child: AideaCard(
                            child: Column(
                              children: [
                                for (final e in events.reversed.where(
                                  (e) => labels.containsKey(e.kind),
                                ))
                                  AideaButtonListItem(
                                    [labels[e.kind]!, ?e.tool].join(' · '),
                                    leading: Icon(
                                      Icons.circle_outlined,
                                      color: context.colors.accent,
                                    ),
                                    value: e.at?.toLocal().toString().substring(
                                      11,
                                      19,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                )
              else
                AideaSection(
                  title: '执行时间线',
                  child: Text('暂无任务', style: context.type.caption),
                ),
            ],
          ),
        ),
      ),
    );
  }

  static const labels = {
    TimelineKind.runStarted: '开始任务',
    TimelineKind.runFinished: '任务结束',
    TimelineKind.runPaused: '暂停',
    TimelineKind.runResumed: '继续',
    TimelineKind.toolStarted: '调用工具',
    TimelineKind.toolFinished: '工具返回',
    TimelineKind.approvalRequested: '等待审批',
    TimelineKind.approvalDecided: '已处理审批',
    TimelineKind.modelResponded: '模型响应',
    TimelineKind.modelAttemptFailed: '请求失败',
    TimelineKind.modelAttemptAborted: '请求中断',
    TimelineKind.questionAsked: '等待回答',
    TimelineKind.questionAnswered: '已回答',
  };
}
