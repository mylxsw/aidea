part of 'desktop.dart';

class _Thread extends StatelessWidget {
  const _Thread({
    super.key,
    required this.session,
    required this.agent,
    required this.id,
    required this.account,
    required this.reauthenticate,
    required this.models,
    required this.start,
  });
  final AgentSession session;
  final AgentService agent;
  final String id;
  final VoidCallback account, reauthenticate, start;
  final Widget models;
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
          if (e.kind == TimelineKind.modelResponded ||
              e.kind == TimelineKind.toolStarted ||
              e.kind == TimelineKind.toolFinished) {
            (events[e.runId] ??= []).add(e);
          }
        }
        final children = <Widget>[
          for (final m in c.messages)
            if (m.role == 'user') ...[
              if (c.runTime(m.runId) case final at?)
                Center(
                  child: Text(
                    DateFormat('MM/dd HH:mm').format(at.toLocal()),
                    style: context.type.caption,
                  ),
                ),
              ...userMessage(m.text),
              if (events[m.runId] case final list?) ...activity(list, c),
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
              StreamBuilder<int>(
                key: ValueKey(a.key),
                stream: Stream.periodic(const Duration(seconds: 1), (i) => i),
                builder: (_, _) => AideaThinkingBlock(
                  a.value.thinking,
                  live: true,
                  elapsed: c.elapsed(a.key),
                ),
              ),
            if (a.value.text.isNotEmpty) AideaMarkdownBody(a.value.text),
          ],
          for (final item in session.approvals) approval(context, item),
          if (!session.busy && c.status == 'paused') question(context),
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
                        AideaButton('登录', onPressed: reauthenticate),
                      if (error?.contains('智慧果') == true)
                        AideaButton('去充值', onPressed: account),
                      if (error?.contains('30 分钟') == true)
                        AideaButton('新对话', onPressed: start),
                      models,
                    ],
                  ),
                ],
              ),
            ),
          if (!session.busy && ['interrupted', 'cancelled'].contains(c.status))
            const Text('已中断'),
        ];
        return _MessageList(children);
      },
    );
  }

  Iterable<Widget> activity(List<TimelineEntry> list, Conversation c) sync* {
    final tools = <TimelineEntry>[];
    for (final e in list) {
      if (e.kind != TimelineKind.modelResponded) {
        tools.add(e);
        continue;
      }
      if (tools.isNotEmpty) {
        yield tasks(tools, c.status);
        tools.clear();
      }
      if (c.thought(e) case final thought?) {
        yield AideaThinkingBlock(
          thought.text,
          key: ValueKey(e.attemptId),
          elapsed: thought.elapsed,
          summary: thought.level.label,
        );
      }
    }
    if (tools.isNotEmpty) yield tasks(tools, c.status);
  }

  Iterable<Widget> userMessage(String message) sync* {
    final match = RegExp(r'(?:^|\n)工作区附件：(\[.*\])$').firstMatch(message);
    if (match != null) {
      try {
        final files = jsonDecode(match.group(1)!);
        if (files is List &&
            files.isNotEmpty &&
            files.every((name) => name is String && name.isNotEmpty)) {
          final text = message.substring(0, match.start);
          yield Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            spacing: AideaSpacing.attachmentGap,
            children: [
              AideaAttachmentBar([
                for (final path in files) AideaAttachmentChip(path),
              ]),
              if (text.isNotEmpty) AideaMessageBubble(text, user: true),
            ],
          );
          return;
        }
      } on FormatException {
        // A user can also type the marker literally.
      }
    }
    if (message.isNotEmpty) yield AideaMessageBubble(message, user: true);
  }

  Widget tasks(List<TimelineEntry> entries, String? status) {
    final tools = {for (final e in entries) e.toolCallId: e}.values;
    AideaTaskStep step(TimelineEntry entry) {
      final result = entry.data['result']?['status'];
      final state = switch ((entry.kind, entry.tool, result)) {
        (TimelineKind.toolStarted, _, _) =>
          status == 'running'
              ? AideaTaskStatus.running
              : AideaTaskStatus.paused,
        (_, 'ask_user', 'answered' || 'declined') => AideaTaskStatus.done,
        (_, _, null || 'ok') => AideaTaskStatus.done,
        (_, _, 'denied') => AideaTaskStatus.denied,
        _ => AideaTaskStatus.failed,
      };
      return AideaTaskStep(
        entry.tool ?? '工具',
        state,
        detail: entry.tool == 'ask_user' && result == 'declined'
            ? '已跳过'
            : entry.data['arguments']?['path']?.toString(),
      );
    }

    final steps = tools.map(step).toList();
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
    final arguments = proposal['arguments'] as Map? ?? {};
    final path = arguments['path'];
    final summary = switch (proposal['name']) {
      'write_file' => '写入文件 $path',
      'edit_file' => '编辑文件 $path',
      'delete_file' => '删除文件 $path',
      'run_command' || 'run_shell' => '运行命令',
      'mcp_discover' => '获取 MCP 服务器的工具列表',
      _ => '调用工具 ${proposal['name']}',
    };
    final scope = proposal['offeredScope'];
    final scopeLabel = switch (scope) {
      {'kind': 'path', 'path': String path, 'match': 'exact'} => '仅限 $path',
      _ => jsonEncode(scope),
    };
    return AideaCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: Border.all(color: context.colors.accent.withValues(alpha: .4)),
      shadows: [
        BoxShadow(
          color: context.colors.accent.withValues(alpha: .1),
          offset: const Offset(0, 6),
          blurRadius: 24,
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: gap,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 6,
            children: [
              Row(
                spacing: 6,
                children: [
                  Icon(
                    Icons.shield_outlined,
                    size: 14,
                    color: context.colors.accent,
                  ),
                  Expanded(
                    child: Text(
                      '需要你确认 · ${proposal['name']}',
                      style: context.type.caption.copyWith(
                        color: context.colors.accent,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              Text(
                summary,
                style: context.type.heading.copyWith(
                  fontSize: 15,
                  height: 1.4,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          AideaGroupedSurface(
            children: [
              for (final entry in arguments.entries)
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
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: AideaSpacing.s2,
              runSpacing: AideaSpacing.s2,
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
          ),
        ],
      ),
    );
  }

  Widget question(BuildContext context) {
    final q = session.pendingQuestion;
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
    final selected = session.choices;
    return AideaCard(
      key: ValueKey(q['questionId']),
      child: Column(
        spacing: gap,
        children: [
          Text(q['question'], style: context.type.heading),
          for (final o in q['options'] ?? [])
            AideaCheckbox(
              showLabel: true,
              label: o['label'],
              value: selected.contains(o['id']),
              onChanged: (_) => session.toggleChoice(q['questionId'], o['id']),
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
                  role: AideaButtonRole.primary,
                  onPressed: () =>
                      answer(QuestionAnswer.choices(selected.toList())),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Inspector extends StatefulWidget {
  const _Inspector(this.app, this.session, this.root, {super.key});
  final V3AppServices app;
  final AgentSession? session;
  final String? root;
  @override
  State<_Inspector> createState() => _InspectorState();
}

class _InspectorState extends State<_Inspector> {
  String? get root => widget.root;
  V3AppServices get app => widget.app;
  String? selected;
  String shortVersion(String value) =>
      value.length > 14 ? '${value.substring(0, 10)}…' : value;
  @override
  void didUpdateWidget(_Inspector old) {
    super.didUpdateWidget(old);
    if (old.session != widget.session) selected = null;
  }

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
    final artifact = c?.artifacts[selected];
    if (artifact != null && root != null) {
      return _ArtifactPreview(
        root!,
        artifact,
        () => setState(() => selected = null),
        key: ValueKey((root, artifact)),
      );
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
                    for (final path in app.settings.skillDirectories)
                      AideaButtonListItem(
                        'Skill 目录',
                        subtitle: displayPath(path),
                        leading: Icon(
                          app.failedDirectories.value.contains(path)
                              ? Icons.folder_off_outlined
                              : Icons.folder_outlined,
                        ),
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
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: gap,
                      children: [
                        AideaSection(
                          title: 'Token 用量',
                          child: AideaCard(
                            child: Text(
                              '输入  ${c.inputTokens}     输出  ${c.outputTokens}',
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
                                  subtitle:
                                      '${a.operation} · ${shortVersion(a.summary)}',
                                  leading: const Icon(
                                    Icons.description_outlined,
                                  ),
                                  chevron: true,
                                  onPressed: () =>
                                      setState(() => selected = a.path),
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

class _MessageList extends StatefulWidget {
  const _MessageList(this.items);
  final List<Widget> items;
  @override
  State<_MessageList> createState() => _MessageListState();
}

class _MessageListState extends State<_MessageList> {
  final scroll = ScrollController();
  bool follow = true;
  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (event) {
        if (event.depth == 0 && follow) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted &&
                follow &&
                scroll.hasClients &&
                scroll.position.extentAfter > 0) {
              scroll.jumpTo(scroll.position.maxScrollExtent);
            }
          });
        }
        return false;
      },
      child: NotificationListener<ScrollUpdateNotification>(
        onNotification: (event) {
          if (event.depth == 0) {
            follow = event.metrics.extentAfter < AideaSpacing.s6;
          }
          return false;
        },
        child: ListView.separated(
          controller: scroll,
          padding: const EdgeInsets.symmetric(
            horizontal: AideaSpacing.messageInset,
            vertical: AideaSpacing.s4,
          ),
          itemCount: widget.items.length,
          separatorBuilder: (_, _) => const SizedBox(height: AideaSpacing.s5),
          itemBuilder: (_, i) => Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: AideaSpacing.messageMaxWidth,
              ),
              child: SizedBox(width: double.infinity, child: widget.items[i]),
            ),
          ),
        ),
      ),
    );
  }
}

class _ArtifactPreview extends StatefulWidget {
  const _ArtifactPreview(this.root, this.artifact, this.close, {super.key});
  final String root;
  final Artifact artifact;
  final VoidCallback close;
  @override
  State<_ArtifactPreview> createState() => _ArtifactPreviewState();
}

class _ArtifactPreviewState extends State<_ArtifactPreview> {
  String resolve() {
    final file = File(
      p.join(widget.root, widget.artifact.path),
    ).resolveSymbolicLinksSync();
    if (!p.isWithin(widget.root, file) ||
        FileSystemEntity.typeSync(file) != FileSystemEntityType.file) {
      throw StateError('文件不存在或不在工作区内');
    }
    return file;
  }

  late final preview = read();
  Future<({String? body, bool? changed})> read() async {
    final bytes = await File(
      resolve(),
    ).openRead(0, 256 * 1024 + 1).expand((chunk) => chunk).toList();
    if (bytes.length > 256 * 1024) return (body: null, changed: null);
    final version = widget.artifact.summary;
    final changed = RegExp(r'^[0-9a-f]{64}$').hasMatch(version)
        ? sha256.convert(bytes).toString() != version
        : null;
    String? body;
    if (!bytes.contains(0)) {
      try {
        body = utf8.decode(bytes);
      } on FormatException {
        body = null;
      }
    }
    return (body: body, changed: changed);
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.artifact;
    return ColoredBox(
      color: context.colors.bgSecondary,
      child: SafeArea(
        child: Padding(
          padding: inset,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: gap,
            children: [
              Row(
                children: [
                  AideaIconButton(
                    Icons.chevron_left,
                    tooltip: '返回任务详情',
                    onPressed: widget.close,
                  ),
                  Expanded(
                    child: Text(
                      p.basename(a.path),
                      style: context.type.heading,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  AideaIconButton(
                    Icons.folder_open,
                    tooltip: '在访达中显示',
                    onPressed: () => guard(
                      context,
                      () => MacSecretStore.channel.invokeMethod<void>(
                        'reveal',
                        resolve(),
                      ),
                    ),
                  ),
                ],
              ),
              SelectableText(
                '${a.path} · ${a.operation}\n记录版本 · ${a.summary}',
                style: context.type.caption,
              ),
              Expanded(
                child: AideaCard(
                  child: SingleChildScrollView(
                    child: FutureBuilder<({String? body, bool? changed})>(
                      future: preview,
                      builder: (context, snapshot) {
                        if (snapshot.hasError) {
                          return const Text('无法打开文件，请检查路径与权限');
                        }
                        if (snapshot.connectionState != ConnectionState.done) {
                          return const Center(child: AideaProgressRing());
                        }
                        final data = snapshot.requireData;
                        final body = data.body;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: gap,
                          children: [
                            Text(
                              switch (data.changed) {
                                true
                                    when body != null &&
                                        body.trim().isNotEmpty =>
                                  '文件已在磁盘上更改，以下为当前内容',
                                true => '文件已在磁盘上更改',
                                false => '磁盘内容与记录版本一致',
                                null => '当前磁盘文件 · 未核对版本',
                              },
                              style: context.type.caption.copyWith(
                                color: data.changed == true
                                    ? context.colors.critical
                                    : null,
                              ),
                            ),
                            if (body == null)
                              const Text('仅预览 256 KB 以内的 UTF-8 文本')
                            else if (body.isEmpty)
                              const Text('空文件')
                            else if (p.extension(a.path) == '.md')
                              AideaMarkdownBody(body)
                            else
                              SelectableText(body, style: context.type.mono),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
