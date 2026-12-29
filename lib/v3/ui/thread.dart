part of 'desktop.dart';

String threadDateLabel(DateTime at, {DateTime? now}) {
  final local = at.toLocal();
  final today = (now ?? DateTime.now()).toLocal();
  final day = DateTime(today.year, today.month, today.day);
  final date = DateTime(local.year, local.month, local.day);
  if (date == day) return '今天 ${DateFormat('HH:mm').format(local)}';
  if (date == DateTime(day.year, day.month, day.day - 1)) {
    return '昨天 ${DateFormat('HH:mm').format(local)}';
  }
  return DateFormat('M/d').format(local);
}

({String text, List<String> files})? _attachmentMessage(String message) {
  final match = RegExp(r'(?:^|\n)工作区附件：(\[.*\])$').firstMatch(message);
  if (match == null) return null;
  try {
    final files = jsonDecode(match.group(1)!);
    if (files is List &&
        files.isNotEmpty &&
        files.every((name) => name is String && name.isNotEmpty)) {
      return (
        text: message.substring(0, match.start),
        files: files.cast<String>(),
      );
    }
  } on FormatException {
    // A user can also type the marker literally.
  }
  return null;
}

Set<String> _attachmentPaths(Conversation c) => {
  for (final m in c.messages)
    if (m.role == 'user') ...?_attachmentMessage(m.text)?.files,
};

class _Thread extends StatelessWidget {
  const _Thread({
    super.key,
    required this.session,
    this.scheduledResult,
    required this.onContinueReply,
    required this.onPreview,
    required this.model,
    required this.preview,
    required this.suggest,
    required this.onQuote,
    required this.agent,
    required this.id,
    required this.recharge,
    required this.reauthenticate,
    required this.models,
    required this.start,
  });
  final AgentSession session;
  final String? scheduledResult;
  final VoidCallback onContinueReply;
  final ModelDescriptor model;
  final ValueChanged<_Preview?> onPreview;
  final _Preview? preview;

  final ValueChanged<String> suggest, onQuote;
  final AgentService agent;
  final String id;
  final VoidCallback recharge, reauthenticate, start;
  final Widget models;
  void openPreview(_Preview target) =>
      onPreview(preview?.reselect(target) ?? target);

  Future<void> _continueReply(
    BuildContext context,
    Future<void> Function() action,
  ) => guard(context, () {
    onContinueReply();
    return action();
  });

  @override
  Widget build(BuildContext context) {
    final c = session.conversation;
    return ListenableBuilder(
      listenable: Listenable.merge([
        c,
        session,
        session.capabilities.availability,
        session.capabilities.settings,
      ]),
      builder: (context, _) {
        final timeline = c.timeline;
        final failed = session.failedRequestId;
        final unknownOwner = session.pauseOwnerUnknown;
        final recovery = session.turnRecovery;
        final blockedReply = session.blockedReply;
        final mcp = session.blockedMcp;
        final slot = unknownOwner
            ? null
            : mcp?.slot ?? session.failedCredential(model);
        final error = session.errorFor(model) ?? c.error;
        final app = context.findAncestorWidgetOfExactType<Desktop>()!.app;
        final messages = c.messages;
        final prompts = {
          for (final m in messages)
            if (m.role == 'user') m.runId: m.text,
        };
        final runs = projectTaskRuns(timeline);
        final byInput = {for (final run in runs) run.inputId: run};
        final byRun = {for (final run in runs) run.runId: run};
        final events = <String, List<TimelineEntry>>{};
        final stopped = session.stoppedReplies;
        final stoppedByInput = <String, List<String>>{};
        String? latestFinishedRun;
        for (final e in timeline) {
          final run = e.runId;
          if (run == null) continue;
          if (e.kind == TimelineKind.runFinished) {
            latestFinishedRun = run;
            if (stopped.containsKey(run)) {
              (stoppedByInput[c.inputRun(run)] ??= []).add(run);
            }
          }
          if (e.kind == TimelineKind.modelResponded ||
              e.kind == TimelineKind.approvalRequested ||
              e.kind == TimelineKind.approvalDecided ||
              e.kind == TimelineKind.toolStarted ||
              e.kind == TimelineKind.toolFinished) {
            (events[c.inputRun(run)] ??= []).add(e);
          }
        }
        final result = scheduledResult;
        final resultKey = result == null ? null : ValueKey(result);
        final children = <Widget>[
          for (final m in messages)
            if (m.role == 'user') ...[
              if (c.runTime(m.runId) case final at?)
                Center(
                  child: Text(threadDateLabel(at), style: context.type.caption),
                ),
              ...userMessage(m.text),
              if (c.deletedReply(m.runId) case final deletion?)
                if (session.replyHistoryRevision case final revision?)
                  Align(
                    alignment: Alignment.centerRight,
                    child: AideaButton(
                      '撤销删除回复',
                      size: AideaSize.small,
                      role: AideaButtonRole.text,
                      onPressed: session.busy || c.status == 'paused'
                          ? null
                          : () => guard(context, () async {
                              final app = context
                                  .findAncestorWidgetOfExactType<Desktop>()!
                                  .app;
                              await app.undoReply(id, revision, deletion);
                            }),
                    ),
                  ),
              if (byInput[m.runId] case final run?) ?taskCard(run, m.text),
              if (events[m.runId] case final list?) ...activity(list, c, byRun),
              for (final run in stoppedByInput[m.runId] ?? const <String>[])
                stoppedReply(context, stopped[run]!),
            ] else ...[
              answer(
                context,
                m,
                prompts[c.inputRun(m.runId)],
                events[c.inputRun(m.runId)] ?? [],
                m == messages.last,
              ),
              if (blockedReply case final failure?
                  when failure.edit.target == m.runId && !session.busy)
                _blockedReplyCard(context, app, failure),
            ],
          for (final a in c.attempts.entries) ...[
            if (session.router.settings.showThinking &&
                a.value.thinking.isNotEmpty)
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
          if (!session.busy && session.effectNeedsReview)
            const AideaCard(child: Text('上一项操作的结果无法确认，请先核对工作区。'))
          else if (!session.busy && c.status == 'paused')
            if (!unknownOwner)
              question(context)
            else if (session.pendingQuestion?['question']
                case final String prompt)
              AideaCard(child: Text(prompt)),
          if (session.capabilityWarning case final warning?
              when mcp == null && blockedReply?.mcp != true)
            AideaCard(child: Text(warning)),
          if (!session.busy &&
              c.status == 'cancelled' &&
              !stopped.containsKey(latestFinishedRun))
            Text(AideaTaskStatus.cancelled.label),
          if (!session.busy &&
              !session.effectNeedsReview &&
              c.status == 'interrupted')
            Text(AideaTaskStatus.interrupted.label),
        ];
        final resultIndex = resultKey == null
            ? -1
            : children.indexWhere((child) => child.key == resultKey);
        final showFailure = !session.busy && (error != null || failed != null);
        return LayoutBuilder(
          builder: (context, box) {
            final adaptive = showFailure && context.aidea.touch;
            final phone = AideaAppShell.edgeToEdge(context);
            final padding = phone
                ? MediaQuery.paddingOf(context)
                : EdgeInsets.zero;
            final viewport = Size(
              box.maxWidth,
              (box.maxHeight - padding.vertical).clamp(0.0, double.infinity),
            );
            return _MessageList(
              [
                ...children,
                if (showFailure && session.unsentMessage != null)
                  ...userMessage(session.unsentMessage!),
                if (showFailure)
                  _FailureCard(
                    key: ValueKey((failed, error)),
                    viewport: adaptive ? viewport : null,
                    message: slot == null
                        ? error ?? '任务失败'
                        : mcp != null
                        ? '无法读取 MCP 服务 ${mcp.server} 的凭据'
                        : _lockedTitle(model),
                    detail: slot == null
                        ? null
                        : !session.hasTurnRecovery
                        ? '这条消息没有发出。请授权访问钥匙串，然后重试。'
                        : '请授权访问钥匙串，然后重试。',
                    actions: [
                      if (slot != null)
                        _KeychainNotices(app).authorize(context, slot)
                      else if (failed != null || recovery != null)
                        AideaButton(
                          '重试',
                          size: AideaSize.small,
                          role: AideaButtonRole.primary,
                          onPressed: () => _continueReply(context, () async {
                            await agent.retry(
                              id,
                              expectedRequestId: failed,
                              recovery: recovery,
                            );
                          }),
                        ),
                      if (slot == null && error?.contains('登录') == true)
                        AideaButton(
                          '登录',
                          size: AideaSize.small,
                          onPressed: reauthenticate,
                        ),
                      if (error?.contains('智慧果') == true)
                        AideaButton(
                          '去充值',
                          size: AideaSize.small,
                          onPressed: recharge,
                        ),
                      if (unknownOwner || error?.contains('30 分钟') == true)
                        AideaButton(
                          '新对话',
                          size: AideaSize.small,
                          onPressed: start,
                        ),
                      if (!unknownOwner) models,
                    ],
                  ),
              ],
              key: resultIndex >= 0 ? resultKey : null,
              adaptive: adaptive,
              resultIndex: resultIndex,
            );
          },
        );
      },
    );
  }

  Widget stoppedReply(
    BuildContext context,
    ({String runId, String requestId, String text, String? owner}) reply,
  ) {
    bool canRetry() =>
        !session.busy &&
        session.turnRecovery == null &&
        session.stoppedRetryRequestId == reply.requestId;

    return Column(
      key: ValueKey(reply.runId),
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: AideaSpacing.s2,
      children: [
        if (reply.text.isNotEmpty) AideaMarkdownBody(reply.text),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: AideaSpacing.s2,
          children: [
            Text(
              '已停止生成',
              style: context.type.caption.copyWith(
                color: context.colors.labelSecondary,
              ),
            ),
            if (canRetry())
              AideaButton(
                '重试',
                role: AideaButtonRole.text,
                onPressed: () {
                  if (!context.mounted || !canRetry()) return;
                  guard(context, () async {
                    try {
                      await agent.retry(id, expectedRequestId: reply.requestId);
                    } on StateError {
                      if (canRetry()) rethrow;
                    }
                  });
                },
              ),
          ],
        ),
        if (session.stoppedReplyUnsaved(reply.runId))
          Text('部分回复未保存。请检查存储空间和写入权限，再点重试。', style: context.type.caption),
        if (reply.owner == null)
          Text('旧版停止正文已隐藏，无法确认凭据已遮盖。', style: context.type.caption),
      ],
    );
  }

  String _lockedTitle(ModelDescriptor target) =>
      target.official ? '无法从钥匙串恢复 AIdea 登录' : '无法读取 ${target.provider} 的模型密钥';

  Future<void> _regenerate(
    BuildContext context,
    V3AppServices app,
    ReplyHistoryRevision revision,
    String run,
    ModelDescriptor selected, {
    required bool adoptModel,
    String? expectedBinding,
  }) => _continueReply(context, () async {
    try {
      await app.regenerateReply(
        id,
        revision,
        run,
        selected,
        adoptModel: adoptModel,
        expectedBinding: expectedBinding,
      );
    } on StateError catch (error) {
      // Only suppress the error already represented beside the original reply.
      if (!identical(session.blockedReply?.cause, error)) rethrow;
    }
  });

  Widget _blockedReplyCard(
    BuildContext context,
    V3AppServices app,
    BlockedReply failure,
  ) {
    final edit = failure.edit;
    final selected = edit.model!;
    final mcp = failure.mcp
        ? session.capabilities.blockedCredentialFor(session.workspace)
        : null;
    final slot = mcp?.slot ?? app.models.blockedCredential(selected);
    final locked = slot != null;
    return _FailureCard(
      viewport: null,
      message: mcp != null
          ? '无法读取 MCP 服务 ${mcp.server} 的凭据'
          : locked
          ? _lockedTitle(selected)
          : '尚未重新生成回复',
      detail: locked
          ? '原回复已保留。请授权访问钥匙串，然后重试。'
          : '重试将使用 ${selected.name ?? selected.id}。',
      actions: [
        if (locked)
          _KeychainNotices(app).authorize(context, slot)
        else
          AideaButton(
            '重试',
            role: AideaButtonRole.primary,
            size: AideaSize.small,
            onPressed: () {
              if (session.blockedReply != failure) return;
              _regenerate(
                context,
                app,
                edit.expected,
                edit.target,
                selected,
                adoptModel: failure.adoptModel,
                expectedBinding: failure.binding,
              );
            },
          ),
      ],
    );
  }

  Widget answer(
    BuildContext context,
    Message m,
    String? prompt,
    List<TimelineEntry> events,
    bool last,
  ) {
    final response = events
        .where((e) => e.kind == TimelineKind.modelResponded)
        .lastOrNull;
    final binding = response?.data['model'];
    final origin = switch (binding) {
      {'provider': String provider, 'model': String id} => ModelDescriptor(
        provider,
        id,
        name: provider == model.provider && id == model.id ? model.name : null,
      ),
      _ => null,
    };
    // A balance refresh includes other sessions. Only show a per-response receipt.
    final cost = response?.data['usage']?['wisdomFruit'];
    final idle = !session.busy && session.conversation.status != 'paused';
    final canPrompt = idle && last;
    final reply = _Preview.answer(session, m.runId);
    final displayedReply = session.visibleReply(m.runId);
    String? visibleBody() =>
        reply.readReply(session, session.workspace.path)?.body;
    Future<void> copyAnswer() => guard(context, () async {
      final body = visibleBody();
      if (!context.mounted || body == null) return;
      await Clipboard.setData(ClipboardData(text: body));
      if (context.mounted) AideaHudOverlay.of(context).show('已复制');
    });
    final app = context.findAncestorWidgetOfExactType<Desktop>()!.app;
    final revision = session.replyHistoryRevision;
    final canEdit = idle && app.canEditReplies && revision != null;
    final canRetry = prompt != null && !events.any((e) => e.toolCallId != null);
    final replyModel = origin ?? model;
    final alternateModels =
        [
              if (app.account.signedIn) ...app.settings.catalog,
              ...app.settings.customModels.where(
                (m) => app.settings.providers.any((p) => p.id == m.provider),
              ),
            ]
            .where(
              (m) => (m.provider, m.id) != (replyModel.provider, replyModel.id),
            )
            .take(4)
            .toList();
    Future<void> retryWith(
      ModelDescriptor selected, {
      bool adoptModel = false,
    }) => _regenerate(
      context,
      app,
      revision!,
      m.runId,
      selected,
      adoptModel: adoptModel,
    );
    Future<void> deleteAnswer() => guard(context, () async {
      final hud = AideaHudOverlay.of(context);
      final operation = await app.deleteReply(id, revision!, m.runId);
      if (!context.mounted || operation == null) return;
      final deletedAt = session.replyHistoryRevision!;
      hud.show(
        '已删除这条回复',
        action: AideaButton(
          '撤销',
          role: AideaButtonRole.text,
          size: AideaSize.small,
          onPressed: () => guard(context, () async {
            if (await app.undoReply(id, deletedAt, operation)) hud.dismiss();
          }),
        ),
      );
    });
    return AideaMessageActions(
      key: m.runId == scheduledResult ? ValueKey(m.runId) : null,
      alwaysVisible: last,
      meta: origin == null
          ? null
          : AideaMessageMeta(
              provider: modelMark(origin),
              model: origin.name ?? origin.id,
              thinking: response == null
                  ? null
                  : session.conversation.thought(response)?.level.label,
              byok: !origin.official,
              cost: cost is int && cost >= 0 ? cost : null,
            ),
      actions: {
        AideaMessageAction.copy: copyAnswer,
        if (canEdit && canRetry)
          AideaMessageAction.retry: () => retryWith(replyModel),
      },
      onMoreMenu: (anchor) async {
        final action = await showAideaTrailingMenu<String>(
          anchor,
          alignRight: false,
          gap: 4,
          width: 236,
          providers: {
            if (idle && canRetry)
              for (final (index, candidate) in alternateModels.indexed)
                'retry:$index': modelMark(candidate),
          },
          items: [
            if (idle && canRetry && alternateModels.isNotEmpty) ...[
              const AideaMenuEntry.header('用其他模型重试'),
              for (final (index, candidate) in alternateModels.indexed)
                AideaMenuEntry(
                  candidate.name ?? candidate.id,
                  value: 'retry:$index',
                  disabled: !canEdit,
                ),
              const AideaMenuEntry.divider(),
            ],
            const AideaMenuEntry(
              '复制为 Markdown',
              icon: LucideIcons.copy,
              value: 'copy',
            ),
            const AideaMenuEntry(
              '预览回复',
              icon: LucideIcons.panelRight,
              value: 'preview',
            ),
            const AideaMenuEntry(
              '导出 Markdown',
              icon: LucideIcons.download,
              value: 'export',
            ),
            if (idle)
              const AideaMenuEntry(
                '引用回复',
                icon: LucideIcons.quote,
                value: 'quote',
              ),
            if (idle)
              AideaMenuEntry(
                '删除这条回复',
                icon: LucideIcons.trash2,
                value: 'delete',
                danger: true,
                disabled: !canEdit,
              ),
          ],
        );
        if (!context.mounted) return;
        if (canEdit && action == 'delete') {
          await deleteAnswer();
          return;
        }
        if (canEdit && action != null && action.startsWith('retry:')) {
          await retryWith(
            alternateModels[int.parse(action.substring(6))],
            adoptModel: true,
          );
          return;
        }
        if (action == 'copy') {
          await copyAnswer();
          return;
        }
        if (action == null) return;
        await guard(context, () async {
          final body = visibleBody();
          if (!context.mounted || body == null) return;
          if (action == 'preview') openPreview(reply);
          if (action == 'export') {
            await exportMarkdown(context, reply.path, body);
          }
          if (action == 'quote') onQuote(body);
        });
      },
      suggestions: {
        if (canPrompt)
          for (final label
              in AideaTableData.fromMarkdown(m.text) != null ||
                      (m.text.contains('|') &&
                          ReportSeries.parse(m.text) != null)
                  ? ['分析变化趋势', '整理成周报']
                  : ['提炼关键要点', '列出下一步行动'])
            label: () => suggest(label),
      },
      child: AideaMarkdownBody(
        m.text,
        onQuote: onQuote,
        canCopyCode: () =>
            context.mounted &&
            displayedReply?.body == m.text &&
            reply.canCopyReplyCode(
              session,
              session.workspace.path,
              displayedReply,
            ),
      ),
    );
  }

  Iterable<Widget> activity(
    List<TimelineEntry> list,
    Conversation c,
    Map<String?, TaskRun> runs,
  ) sync* {
    final tools = <TimelineEntry>[];

    for (final e in list) {
      if (e.kind != TimelineKind.modelResponded) {
        tools.add(e);
        continue;
      }
      if (tools.isNotEmpty) {
        yield* taskReceipts(tools, c, runs);
        tools.clear();
      }
      if (e.data['calls'] case List calls when calls.isNotEmpty) tools.add(e);
      if (c.thought(e) case final thought?
          when session.router.settings.showThinking) {
        yield AideaThinkingBlock(
          thought.text,
          key: ValueKey(e.attemptId),
          elapsed: thought.elapsed,
          summary: thought.level.label,
        );
      }
    }
    if (tools.isNotEmpty) yield* taskReceipts(tools, c, runs);
  }

  Iterable<Widget> userMessage(String message) sync* {
    final parsed = _attachmentMessage(message);
    if (parsed != null) {
      yield Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        spacing: AideaSpacing.attachmentGap,
        children: [
          AideaAttachmentBar([
            for (final path in parsed.files)
              AideaAttachmentChip(
                agent.isChatWorkspace(session.workspace.path)
                    ? p.basename(path)
                    : path,
                onPreview: () => openPreview(_Preview.file(path)),
              ),
          ]),
          if (parsed.text.isNotEmpty)
            AideaMessageBubble(parsed.text, user: true),
        ],
      );
      return;
    }
    if (message.isNotEmpty) yield AideaMessageBubble(message, user: true);
  }

  Widget? taskCard(TaskRun run, String prompt) {
    final view = _presentTask(run, session);
    if (!view.hasTools) return null;
    final current = _isCurrentTask(run, session);
    final request = session.requestId;
    bool stillCurrent() => session.matchesTask(run.runId, request);
    return AideaTaskCard(
      key: ValueKey(run.inputId),
      title: taskIntentSummary(_attachmentMessage(prompt)?.text ?? prompt),
      steps: view.steps,
      progress: AideaTaskStep.overallProgress(view.steps),
      status: view.status,
      footer: current && request != null
          ? Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
              child: _TaskElapsed(session),
            )
          : null,
      onPause: current && session.canHold && !session.held
          ? () {
              if (stillCurrent()) session.hold();
            }
          : null,
      onResume: current && session.held
          ? () {
              if (stillCurrent()) session.continueTurn();
            }
          : null,
    );
  }

  Iterable<Widget> taskReceipts(
    List<TimelineEntry> entries,
    Conversation c,
    Map<String?, TaskRun> runs,
  ) sync* {
    for (final draft in scriptDrafts(entries)) {
      yield ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 320),
        child: SingleChildScrollView(
          child: AideaCodeBlock(
            draft.content,
            'Python',
            filename: '只读草稿 · 尚未写入 · ${draft.path}',
            lineNumbers: true,
            showCopy: false,
          ),
        ),
      );
    }
    final requested = entries
        .where((e) => e.kind == TimelineKind.approvalRequested)
        .map((e) => e.toolCallId)
        .toSet();
    for (final e in entries) {
      if (e.kind == TimelineKind.approvalDecided &&
          requested.contains(e.toolCallId)) {
        final finished = entries
            .where(
              (receipt) =>
                  receipt.kind == TimelineKind.toolFinished &&
                  receipt.toolCallId == e.toolCallId,
            )
            .lastOrNull;
        final approved = e.data['approved'] == true;
        final outcome = approved
            ? taskSteps([e, ?finished], runs[e.runId]?.phase).first.status
            : AideaTaskStatus.denied;
        final result = finished?.data['result'];
        final path = e.data['arguments']?['path'];
        final resolution = !approved
            ? '未执行 · ${toolSummary(e.data)}'
            : outcome == AideaTaskStatus.done && finished != null
            ? '${toolSummary(e.data)} · 已完成${result is Map && result['replacements'] is int ? ' · ${result['replacements']} 处替换' : ''}'
            : result is Map && result['status'] == 'conflict' && path is String
            ? '文件冲突，未覆盖 $path'
            : '${outcome.label} · ${toolSummary(e.data)}';
        yield AideaConfirmCard(
          title: toolSummary(e.data),
          details: const {},
          decision: approved ? AideaDecision.approved : AideaDecision.rejected,
          resolution: resolution,
          outcome: outcome,
          onDecision: (_) {},
        );
      }
      if (e.kind != TimelineKind.toolFinished ||
          !{'write_file', 'edit_file'}.contains(e.tool) ||
          e.data['result']?['status'] != 'ok') {
        continue;
      }
      final path = e.data['arguments']?['path'];
      if (path is! String) continue;
      final versions = c.versions(path);
      final index = versions.indexWhere(
        (v) => v.sequence == e.sequence && v.runId == e.runId,
      );
      final version = index < 0 ? null : versions[index];
      final target = _Preview.file(path, version);
      yield _FileCard(
        target,
        index: index,
        selected:
            preview?.path == path &&
            preview?.version?.sequence == version?.sequence,
        onPressed: () => openPreview(target),
      );
    }
  }

  Widget approval(BuildContext context, Approval item) {
    final settings = session.router.settings;
    final offerSession = settings.offerSessionApproval && item.supportsSession;
    final proposal = item.proposal;
    final arguments = proposal['arguments'] as Map? ?? {};
    final scope = proposal['offeredScope'];
    final pathScope = switch (scope) {
      {'kind': 'path', 'path': String path, 'match': 'exact'} => path,
      _ => null,
    };
    final scopeDetails = offerSession && scope != null && pathScope == null
        ? const JsonEncoder.withIndent('  ').convert(scope)
        : null;
    final name = proposal['name'] as String?;
    final terminal = name == 'run_command' || name == 'run_shell';
    final details = <String, String>{};
    final longContent = <String, String>{};
    // Keep overlapping names visible, including permission scopes.
    void addDetail(Map<String, String> target, String name, String value) {
      var key = name;
      for (var n = 2; target.containsKey(key); n++) {
        key = '$name ($n)';
      }
      target[key] = value;
    }

    for (final entry in arguments.entries) {
      final key = entry.key;
      final value = entry.value is String
          ? entry.value as String
          : jsonEncode(entry.value);
      if (name == 'run_written_script' &&
          key == 'scriptInput' &&
          entry.value is Map) {
        addDetail(details, '产物标识', entry.value['slot'].toString());
        continue;
      }
      if (terminal &&
          (key == 'command' || key == 'executable' || key == 'args')) {
        continue;
      }
      if ({'content', 'oldText', 'newText'}.contains(key) &&
          entry.value is String) {
        final label = const {
          'content': '内容',
          'oldText': '原文',
          'newText': '替换为',
        }[key]!;
        addDetail(longContent, label, value);
        if (key == 'content') {
          final path = arguments['path'];
          final language = path is String ? _sourceLanguage(path) : null;
          addDetail(
            details,
            '内容',
            [
              ?language,
              '${const LineSplitter().convert(value).length} 行',
              '${utf8.encode(value).length} 字节',
            ].join(' · '),
          );
        }
        continue;
      }
      addDetail(
        details,
        {
              'path': '位置',
              'cwd': '工作目录',
              'args': '参数',
              'expectedVersion': '原版本',
              if (name == 'write_file') 'outputSlot': '产物标识',
              'env': '环境变量',
              'timeoutMs': '超时（毫秒）',
              'network': '网络',
              'background': '后台运行',
            }[key] ??
            key.toString(),
        value,
      );
    }
    if (terminal && !arguments.containsKey('cwd')) {
      addDetail(details, '工作目录', session.workspace.path);
    }
    String? scriptCommand;
    if ((name, proposal['launchPreview']) case (
      'run_written_script',
      {
        'path': String path,
        'version': String version,
        'executable': String exe,
        'args': List args,
      },
    )) {
      addDetail(details, '脚本', path);
      addDetail(details, 'SHA-256', version);
      addDetail(details, '校验方式', '仅执行本次写入的版本。文件缺失或内容变化时停止。');
      scriptCommand = '$exe ${jsonEncode(args)}';
    } else if (proposal['launchPreview'] case final preview?) {
      addDetail(
        details,
        '启动预览',
        preview is String ? preview : jsonEncode(preview),
      );
    }
    if (offerSession && scope != null) {
      final summary = switch (scope) {
        {'kind': 'shell'} => '仅限此命令、工作目录和网络权限',
        {'kind': 'command'} => '程序、参数匹配条件和执行环境',
        _ => '仅限下方详细范围',
      };
      addDetail(
        details,
        '本会话放行范围',
        pathScope == null ? summary : '仅限 $pathScope',
      );
    }
    final command = switch (name) {
      'run_written_script' => scriptCommand,
      'run_shell' => arguments['command']?.toString(),
      'run_command' => [
        if (arguments.containsKey('executable'))
          arguments['executable'].toString(),
        if (arguments.containsKey('args')) jsonEncode(arguments['args']),
      ].join(' '),
      _ => null,
    };
    final impact = switch (name) {
      'write_file' =>
        arguments.containsKey('expectedVersion')
            ? '仅在原版本匹配时替换文件，版本冲突不会覆盖。'
            : '只新建文件，不覆盖已有文件。',
      'edit_file' => '替换现有文件中的指定内容。',
      'delete_file' => '删除指定文件。',
      'run_written_script' || 'run_command' || 'run_shell' => '命令可能修改文件或启动进程。',
      'read_file' => '读取指定文件。',
      _ => '按上方参数执行操作。',
    };
    return AideaConfirmCard(
      key: ObjectKey(item),
      title: toolSummary(proposal),
      tool: toolDisplayName(name),
      details: details,
      longContent: longContent,
      highlightPythonContent:
          name == 'write_file' &&
          arguments['path'] is String &&
          _sourceLanguage(arguments['path'] as String) == 'Python',
      command: command,
      sessionScopeDetails: scopeDetails,
      impact: impact,
      undo: name == 'read_file' ? null : '操作完成后不会自动撤销。',
      foldContent: settings.foldApprovalContent,
      onApproveSession: offerSession
          ? () => session.decide(item, Decision.session)
          : null,
      onDecision: (d) => session.decide(
        item,
        d == AideaDecision.approved ? Decision.once : Decision.deny,
      ),
    );
  }

  Widget question(BuildContext context) {
    final q = session.pendingQuestion;
    if (q == null) {
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          AideaButton(
            '继续任务',
            onPressed: () => guard(context, () async {
              if (session.pausedApprovalRun case final runId?) {
                await agent.resumeApproval(id, runId);
              } else {
                await agent.resume(id);
              }
            }),
          ),
          if (session.pausedApprovalRun case final runId?)
            AideaButton(
              '取消任务',
              role: AideaButtonRole.secondary,
              onPressed: () =>
                  guard(context, () => session.cancelApproval(runId)),
            ),
        ],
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
  const _Inspector(
    this.app,
    this.session,
    this.root,
    this.preview,
    this.select,
    this.onQuote,
    this.close, {
    super.key,
  });
  final _Preview? preview;
  final ValueChanged<_Preview?> select;
  final ValueChanged<String> onQuote;
  final VoidCallback close;
  final V3AppServices app;
  final AgentSession? session;
  final String? root;
  @override
  State<_Inspector> createState() => _InspectorState();
}

class _InspectorState extends State<_Inspector> {
  String? get root => widget.root;
  V3AppServices get app => widget.app;

  String shortVersion(String value) =>
      value.length > 14 ? '${value.substring(0, 10)}…' : value;
  String? lastScan;
  Future<List<SkillInfo>>? scan;
  @override
  Widget build(BuildContext context) {
    final c = widget.session?.conversation;
    final managedChat = root != null && app.agent.isChatWorkspace(root!);
    if (widget.preview case final target? when c != null && root != null) {
      return _ArtifactPreview(
        root!,
        target,
        widget.session!,
        widget.select,
        widget.onQuote,
        widget.close,
        key: ValueKey((root, target.path, target.reply, c)),
      );
    }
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
    final phone = context.aidea.touch && MediaQuery.sizeOf(context).width < 640;
    final content = ListView(
      padding: inset,
      children: [
        Row(
          children: [
            if (phone) AideaIconButton.close(onPressed: widget.close),
            Expanded(
              child: Text(
                '任务详情',
                textAlign: phone ? TextAlign.center : TextAlign.start,
                style: phone ? context.type.heading : context.type.title,
              ),
            ),
            if (phone)
              const SizedBox(width: 44)
            else
              AideaIconButton.close(onPressed: widget.close),
          ],
        ),
        AideaSection(
          title: '工作区',
          child: AideaGroupedSurface(
            children: [
              if (!managedChat)
                AideaButtonListItem(
                  root == null ? '未选择' : p.basename(root!),
                  subtitle: root == null ? null : displayPath(root!),
                  leading: const Icon(LucideIcons.folder),
                ),
              for (final path in app.settings.skillDirectories)
                AideaButtonListItem(
                  'Skill 目录',
                  subtitle: displayPath(path),
                  leading: Icon(
                    app.failedDirectories.value.contains(path)
                        ? LucideIcons.folderX
                        : LucideIcons.folder,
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
              final attached = _attachmentPaths(
                c,
              ).difference(c.artifacts.keys.toSet());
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
                        for (final path in attached)
                          AideaButtonListItem(
                            managedChat ? p.basename(path) : path,
                            leading: const Icon(LucideIcons.paperclip),
                            chevron: true,
                            onPressed: () => widget.select(_Preview.file(path)),
                          ),
                        if (c.artifacts.isEmpty && attached.isEmpty)
                          const AideaButtonListItem('暂无文件'),
                        for (final a in c.artifacts.values)
                          AideaButtonListItem(
                            a.path,
                            subtitle:
                                '${a.operation} · ${shortVersion(a.summary)}',
                            leading: const Icon(LucideIcons.fileText),
                            chevron: true,
                            onPressed: () =>
                                widget.select(_Preview.file(a.path)),
                          ),
                      ],
                    ),
                  ),
                  AideaSection(
                    title: '执行时间线',
                    trailing: Text(
                      _timelineStatus(widget.session!),
                      style: context.type.caption,
                    ),
                    child: AideaCard(
                      child: Column(
                        children: [
                          for (final e in events.reversed.where(
                            (e) => labels.containsKey(e.kind),
                          ))
                            AideaButtonListItem(
                              [
                                labels[e.kind]!,
                                if (e.tool != null) toolDisplayName(e.tool),
                              ].join(' · '),
                              onPressed: () => modal<void>(
                                context,
                                SingleChildScrollView(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    spacing: gap,
                                    children: [
                                      Text('技术详情', style: context.type.heading),
                                      SelectableText(
                                        const JsonEncoder.withIndent(
                                          '  ',
                                        ).convert(e.data),
                                        style: context.type.mono,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              leading: Icon(
                                LucideIcons.circle,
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
    );
    if (phone) return content;
    return ColoredBox(
      color: context.colors.bgSecondary,
      child: AideaGlassSurface(
        radius: BorderRadius.zero,
        child: SafeArea(child: content),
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

class _FailureCard extends StatefulWidget {
  const _FailureCard({
    super.key,
    required this.viewport,
    required this.message,
    this.detail,
    required this.actions,
  });
  final Size? viewport;
  final String message;
  final String? detail;
  final List<Widget> actions;

  @override
  State<_FailureCard> createState() => _FailureCardState();
}

class _FailureCardState extends State<_FailureCard> {
  double? normalHeight;
  AideaAppShellState? _shell;

  @override
  void dispose() {
    final shell = _shell;
    if (shell != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => shell.releaseShortDock(this),
      );
    }
    super.dispose();
  }

  @override
  void didUpdateWidget(_FailureCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.viewport?.width != widget.viewport?.width) {
      normalHeight = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final viewport = widget.viewport;
    final compact = viewport != null && (normalHeight ?? 0) > viewport.height;
    if (viewport != null) {
      // Measure after Wrap has laid out the actual actions. Remember the
      // normal height so keyboard animation cannot flip the layout back.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || widget.viewport != viewport) return;
        final height = context.size!.height;
        if (!compact) {
          normalHeight = height;
          if (height > viewport.height) setState(() {});
          return;
        }
        // Keep the active text connection, selection and composing range.
        // The dock can scroll the draft instead of dismissing the keyboard.
        if (height > viewport.height) {
          (_shell ??= AideaAppShell.of(context)).requestShortDock(this);
        }
      });
    }
    final crowded = compact && widget.actions.length > 2;
    final singleRow =
        crowded && viewport.height < 2 * context.aidea.metrics.control;
    final reason = Text(
      widget.message,
      style: (singleRow ? context.type.caption : context.type.body).copyWith(
        color: context.colors.critical,
      ),
    );
    final rowGap = crowded ? 2.0 : AideaSpacing.s1;
    final actions = Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: crowded ? AideaSpacing.s1 : AideaSpacing.s2,
      runSpacing: compact ? rowGap : gap,
      children: widget.actions,
    );
    // Include trailing list space in the measured height on touch screens.
    if (!compact) {
      final colors = context.colors;
      final card = Semantics(
        liveRegion: true,
        child: AideaCard(
          elevated: false,
          radius: 14,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          tint: colors.critical.withValues(alpha: .07),
          border: Border.all(
            width: context.aidea.metrics.hairline,
            color: colors.critical.withValues(alpha: .3),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 10,
            children: [
              Icon(
                LucideIcons.triangleAlert,
                color: colors.critical,
                size: context.aidea.metrics.smallIcon,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.message,
                      style: context.type.body.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (widget.detail case final detail?) ...[
                      const SizedBox(height: 2),
                      Text(
                        detail,
                        style: context.type.caption.copyWith(
                          color: colors.labelSecondary,
                          height: 1.5,
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    actions,
                  ],
                ),
              ),
            ],
          ),
        ),
      );
      return viewport == null
          ? card
          : Padding(
              padding: const EdgeInsets.only(bottom: AideaSpacing.s4),
              child: card,
            );
    }
    // Spend only the space remaining after a full touch target on insets.
    final spare = (viewport.height - context.aidea.metrics.control).clamp(
      0.0,
      6.0,
    );
    return Padding(
      padding: EdgeInsets.only(bottom: spare / 3),
      child: AideaCard(
        padding: EdgeInsets.symmetric(
          horizontal: crowded ? 8 : 12,
          vertical: spare / 3,
        ),
        child: LayoutBuilder(
          builder: (context, box) {
            if (box.maxWidth < 480) {
              return Column(spacing: rowGap, children: [reason, actions]);
            }
            return Row(
              spacing: crowded ? AideaSpacing.s1 : gap,
              children: [
                Expanded(child: reason),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: box.maxWidth * .6),
                  child: actions,
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _MessageList extends StatefulWidget {
  const _MessageList(
    this.items, {
    super.key,
    required this.adaptive,
    required this.resultIndex,
  });
  final bool adaptive;
  final int resultIndex;
  final List<Widget> items;
  @override
  State<_MessageList> createState() => _MessageListState();
}

class _MessageListState extends State<_MessageList> {
  final scroll = ScrollController();
  late bool follow = widget.resultIndex < 0;
  bool userScrolling = false;
  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final phone = AideaAppShell.edgeToEdge(context);
    final padding = MediaQuery.paddingOf(context);
    final insets = EdgeInsets.only(
      left: phone ? 18 : AideaSpacing.messageInset,
      right: phone ? 18 : AideaSpacing.messageInset,
      top: phone ? padding.top : AideaSpacing.s4,
      bottom: phone
          ? padding.bottom
          : widget.adaptive
          ? 0
          : AideaSpacing.s4,
    );
    Widget item(int index) => Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: AideaSpacing.messageMaxWidth,
        ),
        child: SizedBox(width: double.infinity, child: widget.items[index]),
      ),
    );
    Widget separator(BuildContext _, int _) =>
        const SizedBox(height: AideaSpacing.s5);
    final result = widget.resultIndex;
    Widget indexedItem(int index) =>
        IndexedSemantics(index: index, child: item(index));
    const resultSliver = ValueKey('scheduled-result');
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
      child: NotificationListener<ScrollNotification>(
        onNotification: (event) {
          if (event.depth == 0) {
            // Only user input changes follow mode. Keyboard and picker resizes
            // can also emit updates while the list is correcting its offset.
            if ((event is ScrollStartNotification &&
                    event.dragDetails != null) ||
                (event is UserScrollNotification &&
                    event.direction != ScrollDirection.idle)) {
              userScrolling = true;
              follow = false;
            }
            if (userScrolling &&
                (event is ScrollEndNotification ||
                    event is UserScrollNotification ||
                    event is ScrollUpdateNotification)) {
              follow = event.metrics.extentAfter <= 0.5;
              if (event is ScrollEndNotification) userScrolling = false;
            }
          }
          return false;
        },
        child: result < 0
            ? ListView.separated(
                controller: scroll,
                padding: insets,
                itemCount: widget.items.length,
                separatorBuilder: separator,
                itemBuilder: (_, i) => item(i),
              )
            // A centered sliver can start at an old result without building
            // all preceding messages. Earlier messages grow above it.
            : CustomScrollView(
                controller: scroll,
                center: resultSliver,
                semanticChildCount: widget.items.length,
                slivers: [
                  if (result > 0)
                    SliverPadding(
                      padding: insets.copyWith(bottom: AideaSpacing.s5),
                      sliver: SliverList.separated(
                        addSemanticIndexes: false,
                        itemCount: result,
                        itemBuilder: (_, i) => indexedItem(result - i - 1),
                        separatorBuilder: separator,
                      ),
                    ),
                  SliverPadding(
                    key: resultSliver,
                    padding: insets,
                    sliver: SliverList.separated(
                      addSemanticIndexes: false,
                      itemCount: widget.items.length - result,
                      itemBuilder: (_, i) => indexedItem(result + i),
                      separatorBuilder: separator,
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

String toolSummary(Map proposal) {
  final name = proposal['name'] as String?;
  final path = proposal['arguments']?['path'];
  if (path is String &&
      path.isNotEmpty &&
      const {
        'write_file',
        'edit_file',
        'delete_file',
        'read_file',
      }.contains(name)) {
    return '${toolDisplayName(name)} $path';
  }
  if (name == 'run_shell' || name == 'run_command') return '运行命令';
  return toolDisplayName(name);
}

AideaTaskStatus? taskStatus(AgentSession? session) {
  if (session == null) return null;
  if (session.taskRunId == null && !session.preparingTask) return null;
  if (session.approvals.isNotEmpty) return AideaTaskStatus.waitingConfirm;
  if (session.scheduled != null) return AideaTaskStatus.queued;
  if (session.held) return AideaTaskStatus.paused;
  return session.busy ? AideaTaskStatus.running : AideaTaskStatus.paused;
}

class _TaskElapsed extends StatelessWidget {
  const _TaskElapsed(this.session);
  final AgentSession session;

  @override
  Widget build(BuildContext context) {
    Widget display() => Text(
      '已用时 ${(session.taskElapsed.inMilliseconds / 1000).toStringAsFixed(1)} 秒',
      style: context.type.caption,
    );
    if (session.held) {
      return Column(
        spacing: 4,
        children: [
          display(),
          Text(_taskPauseNote, style: context.type.caption),
        ],
      );
    }
    return StreamBuilder<int>(
      stream: Stream.periodic(
        const Duration(milliseconds: 250),
        (tick) => tick,
      ),
      builder: (_, _) => display(),
    );
  }
}

const _taskPauseNote = '暂停模型输出和计时，同批工具仍按原权限推进。';

bool _isCurrentTask(TaskRun run, AgentSession? session) =>
    session != null &&
    taskStatus(session) != null &&
    (run.runId != null
        ? run.runId == session.taskRunId
        : session.preparingTask && run.request == session.requestId);

String _taskPhase(TaskRun run, AgentSession? session) {
  if (_isCurrentTask(run, session)) {
    return switch (taskStatus(session)) {
      AideaTaskStatus.paused || AideaTaskStatus.queued => 'paused',
      _ => 'running',
    };
  }
  return run.phase == 'running' ? 'interrupted' : run.phase;
}

List<AideaTaskStep> _runSteps(TaskRun run, AgentSession? session) =>
    taskSteps(run.tools, _taskPhase(run, session));

AideaTaskStatus _runStatus(
  TaskRun run,
  AgentSession? session,
  List<AideaTaskStep> steps,
) {
  if (_isCurrentTask(run, session)) return taskStatus(session)!;
  final status = switch (_taskPhase(run, session)) {
    'completed' => AideaTaskStatus.done,
    'paused' => AideaTaskStatus.paused,
    'cancelled' => AideaTaskStatus.cancelled,
    'interrupted' => AideaTaskStatus.interrupted,
    _ => AideaTaskStatus.failed,
  };
  return _taskOutcome(status, steps);
}

double taskProgress(AgentSession session) {
  final runId = session.taskRunId;
  if (runId == null) return 0;
  final run = projectTaskRuns(
    session.conversation.timeline,
  ).where((run) => run.runId == runId).firstOrNull;
  return run == null
      ? 0
      : AideaTaskStep.overallProgress(_presentTask(run, session).steps);
}

({AideaTaskStatus status, List<AideaTaskStep> steps, bool hasTools})
_presentTask(TaskRun run, AgentSession? session) {
  final tools = _runSteps(run, session);
  final status = _runStatus(run, session, tools);
  final showReply = tools.every(
    (step) => const {
      AideaTaskStatus.done,
      AideaTaskStatus.denied,
      AideaTaskStatus.skipped,
      AideaTaskStatus.failed,
    }.contains(step.status),
  );
  final waitingForAnswer =
      status == AideaTaskStatus.paused &&
      !run.awaitingApproval &&
      _isCurrentTask(run, session) &&
      session?.pendingQuestion != null;
  // Once the tool steps settle, the reply belongs to this run's step list
  // throughout generation, completion and journal replay.
  return (
    status: status,
    hasTools: tools.isNotEmpty,
    steps: [
      ...tools,
      if (showReply)
        AideaTaskStep(
          waitingForAnswer ? '等待回答' : '生成回复',
          run.phase == 'completed' ? AideaTaskStatus.done : status,
        ),
    ],
  );
}

AideaTaskStatus _stepStatus(List<AideaTaskStep> steps) {
  final states = steps.map((s) => s.status).toSet();
  return const [
    AideaTaskStatus.waitingConfirm,
    AideaTaskStatus.running,
    AideaTaskStatus.paused,
    AideaTaskStatus.cancelled,
    AideaTaskStatus.failed,
    AideaTaskStatus.denied,
    AideaTaskStatus.interrupted,
    AideaTaskStatus.done,
    AideaTaskStatus.skipped,
  ].firstWhere(states.contains);
}

String _dependencyDetail(
  TimelineEntry batch,
  TimelineEntry event,
  Map<String?, TimelineEntry> latest,
) {
  const fallback = '已跳过';
  final result = event.data['result'];
  final target = event.toolCallId;
  final sources = batch.data['successDependencies'][target];
  final calls = batch.data['calls'];
  if (event.runId == null ||
      batch.data['sessionId'] is! String ||
      batch.data['sessionId'] != event.data['sessionId'] ||
      calls is! List ||
      result['toolCallId'] != target) {
    return fallback;
  }
  bool matches(TimelineEntry entry) =>
      calls
          .where(
            (c) =>
                c is Map &&
                c['toolCallId'] == entry.toolCallId &&
                c['name'] == entry.tool,
          )
          .length ==
      1;
  if (!matches(event)) return fallback;
  if (sources == null &&
      result['reason'] == 'invalidDependency' &&
      !result.containsKey('dependencyToolCallId')) {
    return '已跳过 · 无法验证步骤依赖';
  }
  final id = result['dependencyToolCallId'];
  final source = latest[id];
  if (sources is! List ||
      id is! String ||
      !sources.contains(id) ||
      source == null ||
      source.runId != event.runId ||
      source.data['sessionId'] != event.data['sessionId'] ||
      source.kind != TimelineKind.toolFinished ||
      !matches(source)) {
    return fallback;
  }
  final label = toolDisplayName(source.tool);
  final prior = source.data['result'];
  if (prior is! Map) return fallback;
  return switch ((result['reason'], prior['status'])) {
    ('dependencyDenied', 'denied') => '已跳过 · $label被拒绝',
    ('dependencyFailed', 'failed' || 'error' || 'conflict' || 'rejected') =>
      '已跳过 · $label失败',
    ('dependencyUnknown', 'unknown' || 'interrupted') => '已跳过 · $label结果待核对',
    ('dependencyPending', 'pending' || 'running' || 'paused' || 'notStarted') =>
      '已跳过 · $label尚未完成',
    _ => fallback,
  };
}

List<AideaTaskStep> taskSteps(Iterable<TimelineEntry> entries, String? status) {
  final bindings = <(String?, String), TimelineEntry>{};
  final latest = <String?, TimelineEntry>{};
  final original = <String?, TimelineEntry>{};
  final started = <String?>{};
  // Recovery may retain only the pending approval, losing later calls in
  // that same response. Count outcomes per batch, never replay audit data.
  var missing = 0;
  var expected = 0;
  final finished = <String>{};
  for (final entry in entries) {
    if (entry.kind == TimelineKind.modelResponded) {
      if (entry.data['successDependencies'] case final Map edges) {
        for (final id in edges.keys.whereType<String>()) {
          bindings[(entry.runId, id)] = entry;
        }
      }
      if (expected > finished.length) missing += expected - finished.length;
      finished.clear();
      expected =
          entry.data['callCount'] as int? ??
          (entry.data['calls'] as List?)?.length ??
          0;
      continue;
    }
    if (entry.kind == TimelineKind.toolFinished && entry.toolCallId != null) {
      finished.add(entry.toolCallId!);
    }
    if (entry.kind == TimelineKind.toolStarted) started.add(entry.toolCallId);
    original.putIfAbsent(entry.toolCallId, () => entry);
    latest[entry.toolCallId] = entry;
  }
  if (expected > finished.length) missing += expected - finished.length;
  final steps = latest.values.map((e) {
    final result = e.data['result'];
    final resultStatus = result is Map ? result['status'] : null;
    final state = switch (e.kind) {
      TimelineKind.approvalRequested when status == 'running' =>
        AideaTaskStatus.waitingConfirm,
      TimelineKind.approvalDecided when e.data['approved'] == false =>
        AideaTaskStatus.denied,
      TimelineKind.toolFinished => switch (resultStatus) {
        'answered' ||
        'declined' when e.tool == 'ask_user' => AideaTaskStatus.done,
        null || 'ok' => AideaTaskStatus.done,
        // Older read prompts threw before toolStarted. Other rejections
        // (invalid arguments, missing files, etc.) remain genuine errors.
        'rejected'
            when result is Map &&
                result['reason'] == 'permissionDenied' &&
                !started.contains(e.toolCallId) &&
                readTools.contains(e.tool) &&
                e.tool != 'ask_user' =>
          AideaTaskStatus.denied,
        'notStarted' when status == 'cancelled' => AideaTaskStatus.cancelled,
        'notStarted' => AideaTaskStatus.interrupted,
        'denied' => AideaTaskStatus.denied,
        'cancelled' => AideaTaskStatus.cancelled,
        'interrupted' => AideaTaskStatus.interrupted,
        'skipped' => AideaTaskStatus.skipped,
        _ => AideaTaskStatus.failed,
      },
      _ => switch (status) {
        'running' => AideaTaskStatus.running,
        'cancelled' => AideaTaskStatus.cancelled,
        'interrupted' => AideaTaskStatus.interrupted,
        'failed' => AideaTaskStatus.failed,
        _ => AideaTaskStatus.paused,
      },
    };
    final before = original[e.toolCallId]!;
    final proposal = {...before.data, ...e.data};
    final reason = result is Map ? result['reason'] : null;
    final detail = switch (resultStatus) {
      'skipped'
          when e.toolCallId != null &&
              bindings.containsKey((e.runId, e.toolCallId!)) =>
        _dependencyDetail(bindings[(e.runId, e.toolCallId!)]!, e, latest),
      'skipped' when reason is String && reason.isNotEmpty => '已跳过 · $reason',
      'declined' || 'skipped' => '已跳过',
      'notStarted' => '未开始 · ${state.label}',
      'conflict' when proposal['name'] == 'write_file' => '文件冲突，未覆盖',
      _ => state.label,
    };
    final tool = proposal['name'] as String?;
    return AideaTaskStep(
      toolSummary(proposal),
      state,
      tool: tool,
      toolLabel: toolDisplayName(tool),
      detail: detail,
      description: [
        if (proposal['name'] case final String name) name,
        for (final arg in (proposal['arguments'] as Map? ?? {}).entries)
          '${arg.key}: ${arg.value.toString().characters.take(200)}',
        detail,
      ].join('\n'),
    );
  }).toList();
  if (missing > 0 && (status == 'done' || status == 'completed')) {
    steps.add(
      AideaTaskStep(
        '$missing 项操作未完成',
        AideaTaskStatus.interrupted,
        detail: '恢复记录不完整，请核对后重新发起',
      ),
    );
  }
  return steps;
}
