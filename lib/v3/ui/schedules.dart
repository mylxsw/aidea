part of 'desktop.dart';

const _schedulePrefill = '每个工作日 9:00 ';

class _Schedules extends ChangeNotifier {
  _Schedules(this.service, this.account, this.onAccountChanged)
    : _epoch = account.sessionEpoch {
    account.addListener(_accountChanged);
    service?.changes.addListener(refresh);
    refresh();
  }

  final SchedulePageService? service;
  final AccountController account;
  final VoidCallback onAccountChanged;
  int _epoch;
  int _request = 0;
  bool _disposed = false;
  List<SchedulePlan>? plans;
  bool listFailed = false, refreshing = false;
  bool get canRead => switch (service) {
    LocalSchedulePageService(:final hasListAuthority) => hasListAuthority,
    null => false,
    _ => true,
  };
  int get enabledCount => !canRead || listFailed
      ? 0
      : plans?.where((plan) => plan.enabled).length ?? 0;
  int snapshot = 0;
  final pending = <String>{};

  void _accountChanged() {
    if (_epoch == account.sessionEpoch) return;
    _epoch = account.sessionEpoch;
    plans = null;
    listFailed = false;
    pending.clear();
    onAccountChanged();
    unawaited(refresh());
  }

  bool _valid(int epoch) => !_disposed && epoch == account.sessionEpoch;

  Future<void> refresh() async {
    final source = service;
    if (source == null) return;
    final request = ++_request, epoch = _epoch;
    if (!canRead) {
      plans = null;
      listFailed = false;
      refreshing = false;
      notifyListeners();
      return;
    }
    refreshing = true;
    notifyListeners();
    try {
      final result = await source.list();
      if (!_valid(epoch) || request != _request) return;
      plans = List.unmodifiable(result);
      listFailed = false;
      snapshot++;
    } catch (_) {
      if (!_valid(epoch) || request != _request) return;
      listFailed = true;
    }
    refreshing = false;
    notifyListeners();
  }

  Future<String?> toggle(SchedulePlan plan, bool enabled) async {
    final source = service;
    if (source == null || !canRead || listFailed || !pending.add(plan.id)) {
      return null;
    }
    final epoch = _epoch;
    notifyListeners();
    try {
      await source.setEnabled(
        plan.id,
        enabled,
        expectedRevision: plan.revision,
      );
      if (!_valid(epoch)) return null;
      await refresh();
      if (!_valid(epoch)) return null;
      final current = plans?.where((item) => item.id == plan.id).firstOrNull;
      if (listFailed || current == null || current.enabled != enabled) {
        return null;
      }
      return enabled ? '已开启 · ${scheduleNextLabel(current)}' : '已暂停';
    } on ScheduleRevisionConflict {
      if (!_valid(epoch)) return null;
      await refresh();
      if (!_valid(epoch)) return null;
      throw StateError(listFailed ? '计划已变更，请重试刷新' : '计划已变更，请核对后再操作');
    } catch (_) {
      if (!_valid(epoch)) return null;
      await refresh();
      if (!_valid(epoch)) return null;
      throw StateError('无法确认开关结果，请核对当前状态');
    } finally {
      if (_valid(epoch)) {
        pending.remove(plan.id);
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    account.removeListener(_accountChanged);
    service?.changes.removeListener(refresh);
    super.dispose();
  }
}

class _ScheduleResultUnavailable implements Exception {
  const _ScheduleResultUnavailable();
}

ScheduleRun _newerScheduleRun(ScheduleRun? latest, ScheduleRun run) =>
    latest == null || run.dueAt.isAfter(latest.dueAt) ? run : latest;

String _runLabel(ScheduleRunStatus status) => switch (status) {
  ScheduleRunStatus.queued => '排队中',
  ScheduleRunStatus.running => '执行中',
  ScheduleRunStatus.reconciling => '正在确认运行结果',
  ScheduleRunStatus.completed => '已完成',
  ScheduleRunStatus.failed => '执行失败',
  ScheduleRunStatus.interrupted => '已中断',
};

Widget _scheduleTouchTarget(Widget child, VoidCallback? onTap) =>
    GestureDetector(
      excludeFromSemantics: true,
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(height: 44, child: Center(widthFactor: 1, child: child)),
    );

class _SchedulePage extends StatelessWidget {
  const _SchedulePage({
    required this.state,
    required this.systemTop,
    required this.onNew,
    required this.onLogin,
    required this.onOpen,
    required this.onToggle,
  });

  final _Schedules state;
  final double systemTop;
  final VoidCallback onNew;
  final VoidCallback onLogin;
  final ValueChanged<SchedulePlan> onOpen;
  final void Function(SchedulePlan, bool) onToggle;

  @override
  Widget build(BuildContext context) {
    final design = context.aidea;
    final phone = design.touch && MediaQuery.sizeOf(context).width < 640;
    final plans = state.plans;
    final source = state.service;
    final newAction = state.canRead ? onNew : null;
    final newButton = AideaButton(
      '新建',
      size: AideaSize.small,
      role: AideaButtonRole.primary,
      leading: const Icon(LucideIcons.plus),
      onPressed: newAction,
    );
    final top = phone
        ? 112.0
        : design.touch
        ? 90.0
        : Theme.of(context).platform == TargetPlatform.windows
        ? 98.0
        : 74.0;
    final horizontal = phone ? 16.0 : 28.0;
    final head = Row(
      spacing: AideaSpacing.s3,
      children: [
        Expanded(
          child: Padding(
            padding: EdgeInsets.only(left: phone ? 4 : 0),
            child: Text(
              '定时任务',
              style: context.type.display.copyWith(fontSize: phone ? 32 : 28),
            ),
          ),
        ),
        design.touch ? _scheduleTouchTarget(newButton, newAction) : newButton,
      ],
    );
    return AideaPageContainer(
      padding: EdgeInsets.fromLTRB(
        horizontal,
        math.max(0, top - systemTop - MediaQuery.paddingOf(context).top),
        horizontal,
        60,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AideaSpacing.s2,
        children: [
          Padding(
            padding: EdgeInsets.only(
              bottom: phone ? AideaSpacing.s2 : AideaSpacing.s3,
            ),
            child: head,
          ),
          if (source == null)
            const _ScheduleNotice('定时服务尚未连接')
          else if (!state.canRead)
            switch (state.account.identityStatus) {
              AccountIdentityStatus.signedOut => _ScheduleNotice(
                '登录后查看定时任务',
                action: ('登录', onLogin),
              ),
              AccountIdentityStatus.expired => _ScheduleNotice(
                '登录已失效，请重新登录',
                action: ('登录', onLogin),
              ),
              AccountIdentityStatus.unconfirmed => _ScheduleNotice(
                '账户身份尚未确认',
                action: ('重试', state.account.retryIdentity),
              ),
              AccountIdentityStatus.checking ||
              AccountIdentityStatus.confirmed => const _ScheduleNotice(
                '正在确认账户身份…',
              ),
            }
          else if (state.listFailed)
            _ScheduleNotice(
              state.refreshing ? '正在读取定时任务…' : '无法读取定时任务',
              action: state.refreshing ? null : ('重试', state.refresh),
            )
          else if (plans == null)
            const _ScheduleNotice('正在读取定时任务…')
          else if (plans.isEmpty)
            const _ScheduleNotice('还没有定时任务', empty: true)
          else
            AideaGroupedSurface(
              key: ValueKey((state, state._epoch)),
              children: [
                for (final plan in plans)
                  _ScheduleRow(
                    key: ValueKey(plan.id),
                    plan: plan,
                    service: source,
                    snapshot: state.snapshot,
                    busy: state.pending.contains(plan.id),
                    onOpen: () => onOpen(plan),
                    onToggle: (value) => onToggle(plan, value),
                  ),
              ],
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 0, 6, 0),
            child: Text(
              '本机任务需保持电脑开机。',
              style: context.type.caption.copyWith(
                color: context.colors.labelTertiary,
                fontSize: design.touch ? 13 : 11.5,
                height: 1.55,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ScheduleNotice extends StatelessWidget {
  const _ScheduleNotice(this.message, {this.action, this.empty = false});

  final String message;
  final (String, VoidCallback)? action;
  final bool empty;

  @override
  Widget build(BuildContext context) => AideaCard(
    elevated: false,
    padding: empty
        ? const EdgeInsets.symmetric(vertical: 44, horizontal: 20)
        : const EdgeInsets.all(AideaSpacing.s4),
    child: Column(
      spacing: AideaSpacing.s2,
      children: [
        Icon(
          LucideIcons.clock,
          size: empty ? 36 : null,
          color: context.colors.labelTertiary,
        ),
        Text(
          message,
          textAlign: TextAlign.center,
          style: empty
              ? context.type.control.copyWith(
                  color: context.colors.labelTertiary,
                )
              : context.type.caption,
        ),
        if (action case (final label, final onPressed))
          AideaButton(label, size: AideaSize.small, onPressed: onPressed),
      ],
    ),
  );
}

class _ScheduleRow extends StatefulWidget {
  const _ScheduleRow({
    super.key,
    required this.plan,
    required this.service,
    required this.snapshot,
    required this.busy,
    required this.onOpen,
    required this.onToggle,
  });

  final SchedulePlan plan;
  final SchedulePageService service;
  final int snapshot;
  final bool busy;
  final VoidCallback onOpen;
  final ValueChanged<bool> onToggle;

  @override
  State<_ScheduleRow> createState() => _ScheduleRowState();
}

class _ScheduleRowState extends State<_ScheduleRow> {
  bool expanded = false;
  late Future<ScheduleRun?> latest;

  Future<ScheduleRun?> _latestRun() async {
    final runs = await widget.service.runs(widget.plan.id);
    return runs.fold<ScheduleRun?>(null, _newerScheduleRun);
  }

  @override
  void initState() {
    super.initState();
    latest = _latestRun();
  }

  @override
  void didUpdateWidget(covariant _ScheduleRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.service != widget.service ||
        oldWidget.snapshot != widget.snapshot) {
      latest = _latestRun();
    }
  }

  Widget _details(BuildContext context, AsyncSnapshot<ScheduleRun?> result) {
    final plan = widget.plan;
    final touch = context.aidea.touch;
    final colors = context.colors;
    final caption = context.type.caption;
    final run = result.data;
    final details = <Widget>[
      if (expanded) ...[
        if (!touch && (plan.model.isNotEmpty || plan.instruction.isNotEmpty))
          const SizedBox(height: 5),
        if (plan.model.isNotEmpty)
          Text(
            plan.model,
            style: caption.copyWith(color: colors.labelTertiary),
          ),
        if (plan.instruction.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              plan.instruction,
              style: caption.copyWith(
                color: colors.labelSecondary,
                height: 1.45,
              ),
            ),
          ),
      ],
      if (plan.waitingReason case final reason? when reason.isNotEmpty)
        Text(reason, style: caption),
      if (result.hasError)
        Text('无法读取运行状态', style: caption)
      else if (run != null)
        Text(switch (run.status) {
          ScheduleRunStatus.queued ||
          ScheduleRunStatus.running ||
          ScheduleRunStatus.reconciling => _runLabel(run.status),
          _ => '上次运行 · ${_runLabel(run.status)}',
        }, style: caption),
    ];
    if (details.isEmpty) return const SizedBox.shrink();
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: details,
    );
    if (!touch) return content;
    // Use the empty tail of the 44 pt time button for the visual spacing,
    // keeping its full hit area. The offset and padding leave 10 pt at the
    // bottom including the row's 2 pt inset.
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Transform.translate(
        offset: const Offset(0, -5),
        transformHitTests: false,
        child: content,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final plan = widget.plan;
    final theme = context.aidea, colors = theme.colors;
    final touch = theme.touch;
    ButtonStyle outline({required bool title}) => TextButton.styleFrom(
      padding: touch
          ? EdgeInsets.only(top: title ? 7 : 0, bottom: title ? 0 : 7)
          : EdgeInsets.zero,
      minimumSize: touch ? const Size(44, 44) : Size(0, title ? 19 : 18),
      visualDensity: VisualDensity.standard,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      alignment: Alignment.centerLeft,
      foregroundColor: colors.label,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
    );
    final control = AideaSwitch(
      label: plan.name,
      value: plan.enabled,
      onChanged: widget.busy ? null : widget.onToggle,
    );
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: touch ? 16 : 14,
        vertical: touch ? 2 : 10,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: AideaSpacing.s3,
        children: [
          Padding(
            padding: EdgeInsets.only(top: touch ? 11.5 : 2),
            child: AideaSettingIcon(
              LucideIcons.clock,
              color: plan.enabled
                  ? AideaColors.starterTravel
                  : const Color(0xffaeaeb2),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextButton(
                  style: outline(title: true),
                  onPressed: widget.onOpen,
                  child: Row(
                    spacing: 5,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          plan.name,
                          style: context.type.control.copyWith(
                            color: plan.enabled
                                ? colors.label
                                : colors.labelSecondary,
                          ),
                        ),
                      ),
                      Icon(
                        LucideIcons.chevronRight,
                        size: 12,
                        color: colors.labelTertiary,
                      ),
                    ],
                  ),
                ),
                if (!touch) const SizedBox(height: 4),
                Semantics(
                  expanded: expanded,
                  child: TextButton(
                    style: outline(title: false),
                    onPressed: () => setState(() => expanded = !expanded),
                    child: Row(
                      spacing: 2,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          expanded ? Icons.arrow_drop_down : Icons.arrow_right,
                          size: 12,
                        ),
                        Flexible(
                          child: Text(
                            scheduleSummary(plan),
                            style: context.type.caption.copyWith(
                              fontSize: 13,
                              fontWeight: FontWeight.w400,
                              color: colors.labelSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                FutureBuilder<ScheduleRun?>(future: latest, builder: _details),
              ],
            ),
          ),
          if (touch)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: _scheduleTouchTarget(
                control,
                widget.busy ? null : () => widget.onToggle(!plan.enabled),
              ),
            )
          else
            Padding(padding: const EdgeInsets.only(top: 4), child: control),
        ],
      ),
    );
  }
}
