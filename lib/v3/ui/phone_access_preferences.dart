part of 'desktop.dart';

/// Presentation boundary for the settings routes. The app supplies no binding
/// until the host service is wired. Tests provide one above the app navigator.
/// These display values are neither persisted nor used to authorize requests.
class PhoneAccessScope extends InheritedWidget {
  const PhoneAccessScope({
    super.key,
    required this.access,
    required super.child,
  });

  final PhoneAccessPresentation access;

  static PhoneAccessPresentation? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PhoneAccessScope>()?.access;

  @override
  bool updateShouldNotify(PhoneAccessScope oldWidget) =>
      !identical(access, oldWidget.access);
}

typedef PhoneAccessPeer = ({
  String id,
  String name,
  String status,
  bool online,
});
typedef PhoneAccessProject = ({String id, String name});
typedef PhoneAccessRequest = ({
  String id,
  String name,
  List<PhoneAccessProject> projects,
});
typedef PhoneAccessInvite = ({
  ImageProvider qr,
  String code,
  DateTime expiresAt,
});

class PhoneAccessOverview {
  const PhoneAccessOverview({
    required this.scope,
    this.available = true,
    this.canShare = true,
    this.sharing = false,
    this.invite,
    this.request,
    this.lan,
    this.tailscale,
    this.devices = const [],
    this.nearby = const [],
    this.revocationPending = false,
    this.waitingForPhone = false,
    this.inviteExpired = false,
  });

  // The adapter changes this when the account or device authority changes.
  final Object scope;
  final bool available, canShare;
  final bool sharing, revocationPending, waitingForPhone, inviteExpired;
  final PhoneAccessInvite? invite;
  final PhoneAccessRequest? request;
  final String? lan, tailscale;
  final List<PhoneAccessPeer> devices, nearby;
}

/// The production adapter will project GUL-14 service results here.
abstract interface class PhoneAccessPresentation {
  ValueListenable<PhoneAccessOverview> get overview;
  Future<void> setSharing(bool enabled);
  Future<void> createInvite();
  Future<void> cancelInvite();
  Future<void> confirmRequest(String id, Set<String> projects);
  Future<void> revoke(String deviceId);
  PhonePairingPresentation startPairing();
  Future<List<PhoneAccessProject>> listProjects(String deviceId);
}

enum PhonePairPhase {
  entry,
  scanning,
  connecting,
  awaitingComputer,
  readyToConfirm,
  paired,
}

enum PhonePairProblem {
  wrongCode,
  limited,
  expired,
  cancelled,
  unauthorized,
  unreachable,
  cameraDenied,
}

typedef PhonePairDisplay = ({
  PhonePairPhase phase,
  PhonePairProblem? problem,
  String? deviceId,
});

/// An attempt exists before a scan or submission, so it can always be
/// cancelled. cancel() is idempotent and only cancels an unfinished attempt.
abstract interface class PhonePairingPresentation {
  ValueListenable<PhonePairDisplay> get display;
  Future<void> scan();

  /// Stops capture and discards its late results before returning to entry.
  Future<void> stopScan();
  Future<void> accept({
    String? deviceId,
    required String address,
    required String code,
  });
  Future<void> confirm();
  Future<void> cancel();
}

class _PhoneAccessPreferences extends StatefulWidget {
  const _PhoneAccessPreferences({
    super.key,
    required this.client,
    required this.access,
  });

  final bool client;
  final PhoneAccessPresentation? access;

  @override
  State<_PhoneAccessPreferences> createState() =>
      _PhoneAccessPreferencesState();
}

class _PhoneAccessPreferencesState extends State<_PhoneAccessPreferences> {
  bool _busy = false, _creatingInvite = false, _inviteExpired = false;
  DateTime? _inviteDeadline;
  Timer? _inviteTimer;
  ModalRoute<dynamic>? _accessOverlay;
  Object? _accessOverlayScope;
  ({Object scope, String deviceId, PhoneAccessProject project})? _selection;

  @override
  void initState() {
    super.initState();
    widget.access?.overview.addListener(_overviewChanged);
    _overviewChanged();
  }

  @override
  void didUpdateWidget(_PhoneAccessPreferences oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.access, widget.access)) {
      _dismissAccessOverlay();
      oldWidget.access?.overview.removeListener(_overviewChanged);
      _selection = null;
      widget.access?.overview.addListener(_overviewChanged);
      _overviewChanged();
    }
  }

  void _overviewChanged() {
    _watchInviteExpiry();
    final access = widget.access;
    if (_accessOverlayScope case final scope?
        when access?.overview.value.scope != scope) {
      _dismissAccessOverlay();
    }
    final selected = _selection;
    if (access != null &&
        selected != null &&
        !_available(access, selected.scope, selected.deviceId)) {
      setState(() => _selection = null);
    }
  }

  void _watchInviteExpiry() {
    final deadline = widget.access?.overview.value.invite?.expiresAt;
    if (deadline == _inviteDeadline) return;
    _inviteDeadline = deadline;
    _inviteTimer?.cancel();
    final remaining = deadline?.difference(DateTime.now());
    _inviteExpired = remaining != null && remaining <= Duration.zero;
    if (remaining != null && remaining > Duration.zero) {
      _inviteTimer = Timer(
        remaining,
        () => setState(() => _inviteExpired = true),
      );
    }
  }

  bool _inviteIsLive(PhoneAccessInvite? invite) =>
      !_inviteExpired &&
      invite != null &&
      invite.expiresAt.isAfter(DateTime.now());

  Future<void> _confirmInvite(
    PhoneAccessPresentation access,
    PhoneAccessOverview view,
    String request,
    Set<String> projects,
  ) async {
    if (!identical(widget.access, access)) return;
    final current = access.overview.value;
    if (current.scope != view.scope || current.request?.id != request) return;
    if (!_inviteIsLive(current.invite)) {
      setState(() => _inviteExpired = true);
      return;
    }
    await access.confirmRequest(request, projects);
  }

  @override
  void dispose() {
    _dismissAccessOverlay();
    final access = widget.access;
    access?.overview.removeListener(_overviewChanged);
    _inviteTimer?.cancel();
    final view = access?.overview.value;
    if (!widget.client &&
        view != null &&
        (_creatingInvite || view.invite != null || view.request != null)) {
      unawaited(access!.cancelInvite().catchError((Object _) {}));
    }
    super.dispose();
  }

  Future<void> _perform(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await guard(context, action);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _createInvite(PhoneAccessPresentation access) async {
    final scope = access.overview.value.scope;
    _creatingInvite = true;
    try {
      await access.createInvite();
      if ((!mounted || !identical(widget.access, access)) &&
          access.overview.value.scope == scope) {
        await access.cancelInvite();
      }
    } finally {
      _creatingInvite = false;
    }
  }

  Future<void> _performHost(
    PhoneAccessPresentation access,
    PhoneAccessOverview view,
    Future<void> Function() action,
  ) async {
    bool isCurrent() =>
        mounted &&
        identical(widget.access, access) &&
        access.overview.value.scope == view.scope;
    if (!isCurrent()) return;
    await _perform(() async {
      try {
        await action();
      } on PairingException {
        if (isCurrent()) rethrow;
      }
    });
  }

  bool _available(PhoneAccessPresentation access, Object scope, String id) =>
      identical(widget.access, access) &&
      access.overview.value.scope == scope &&
      access.overview.value.devices.any((peer) => peer.id == id && peer.online);

  Future<void> _remove(
    PhoneAccessPresentation access,
    PhoneAccessPeer peer,
  ) async {
    final scope = access.overview.value.scope;
    await _perform(() async {
      final confirmed = await _showAccessOverlay(
        access,
        showAideaDialogBuilder,
        (_) => const AideaDialog(
          title: '移除这台设备？',
          message: '需要重新扫码配对才能再次访问。',
          confirm: '移除',
          danger: true,
        ),
        scope: scope,
      );
      if (confirmed != true ||
          !mounted ||
          !identical(widget.access, access) ||
          access.overview.value.scope != scope ||
          !access.overview.value.devices.any((item) => item.id == peer.id)) {
        return;
      }
      await access.revoke(peer.id);
      if (mounted && _selection?.deviceId == peer.id) {
        setState(() => _selection = null);
      }
    });
  }

  void _removeOverlay(ModalRoute<dynamic> route) {
    // The page can be removed during a navigator or widget update.
    scheduleMicrotask(() {
      if (route.isActive) route.navigator?.removeRoute(route);
    });
  }

  void _dismissAccessOverlay() {
    final route = _accessOverlay;
    _accessOverlay = null;
    _accessOverlayScope = null;
    if (route != null) _removeOverlay(route);
  }

  Future<T?> _showAccessOverlay<T>(
    PhoneAccessPresentation access,
    Future<T?> Function(BuildContext, WidgetBuilder) present,
    WidgetBuilder builder, {
    Object? scope,
  }) {
    ModalRoute<dynamic>? route;
    return present(context, (context) {
      final current = route ?? ModalRoute.of(context);
      if (!mounted ||
          !identical(widget.access, access) ||
          (scope != null && access.overview.value.scope != scope)) {
        if (current != null) _removeOverlay(current);
        return const SizedBox.shrink();
      }
      // The previous sheet can rebuild during its exit animation while the
      // next sheet is already open. Register each active route only once.
      if (route == null && current?.isActive == true) {
        route = current;
        _accessOverlay = current;
        _accessOverlayScope = scope;
      }
      return builder(context);
    }).whenComplete(() {
      if (identical(_accessOverlay, route)) {
        _accessOverlay = null;
        _accessOverlayScope = null;
      }
    });
  }

  Future<void> _pair(PhoneAccessPresentation access) async {
    await _perform(() async {
      final scope = access.overview.value.scope;
      final pairing = access.startPairing();
      var invalidated = false;
      Future<void>? cancellation;
      Future<void> cancel() => cancellation ??= pairing.cancel();
      void scopeChanged() {
        if (invalidated || access.overview.value.scope == scope) return;
        invalidated = true;
        if (pairing.display.value.phase != PhonePairPhase.paired) {
          unawaited(cancel().catchError((Object _) {}));
        }
      }

      access.overview.addListener(scopeChanged);
      // The sheet can switch between phone and tablet layouts while open.
      final formKey = GlobalKey<_PairComputerState>();
      String? peer;
      try {
        peer = await _showAccessOverlay<String>(
          access,
          showAideaSheetBuilder<String>,
          (context) => AideaSheet(
            title: '添加电脑',
            compactWithKeyboard: true,
            child: _PairComputer(
              key: formKey,
              access: access,
              isInvalidated: () => invalidated,
              pairing: pairing,
            ),
          ),
        );
      } finally {
        access.overview.removeListener(scopeChanged);
        if (cancellation != null ||
            pairing.display.value.phase != PhonePairPhase.paired) {
          await cancel();
        }
      }
      if (mounted &&
          !invalidated &&
          peer != null &&
          _available(access, scope, peer)) {
        await _showProjects(access, peer, scope);
      }
    });
  }

  Future<void> _showProjects(
    PhoneAccessPresentation access,
    String peer,
    Object scope,
  ) async {
    if (_selection case final selection? when selection.deviceId != peer) {
      setState(() => _selection = null);
    }
    final projectsKey = GlobalKey<_AuthorizedProjectsState>();
    await _showAccessOverlay<void>(
      access,
      showAideaSheetBuilder<void>,
      (context) => AideaSheet(
        title: '选择项目',
        child: _AuthorizedProjects(
          key: projectsKey,
          access: access,
          peer: peer,
          scope: scope,
          onRead: (projects) {
            final selected = _selection;
            if (!mounted ||
                !_available(access, scope, peer) ||
                selected == null ||
                selected.scope != scope ||
                selected.deviceId != peer) {
              return;
            }
            final current = projects
                .where((project) => project.id == selected.project.id)
                .firstOrNull;
            if (current == selected.project) return;
            setState(() {
              _selection = current == null
                  ? null
                  : (scope: scope, deviceId: peer, project: current);
            });
          },
          onSelect: (project) {
            if (mounted && _available(access, scope, peer)) {
              setState(
                () => _selection = (
                  scope: scope,
                  deviceId: peer,
                  project: project,
                ),
              );
            }
          },
        ),
      ),
    );
  }

  Widget _unavailable() => AideaGroupedSurface(
    children: [
      if (widget.client)
        const AideaButtonListItem('添加电脑', leading: Icon(LucideIcons.plus))
      else
        const AideaButtonListItem(
          '允许手机访问',
          trailing: AideaSwitch(value: false, onChanged: null, label: '允许手机访问'),
        ),
      const AideaButtonListItem('当前环境暂不可用'),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final access = widget.access;
    if (access == null) return _unavailable();
    return ValueListenableBuilder(
      valueListenable: access.overview,
      builder: (context, view, _) {
        if (!view.available) return _unavailable();
        final selected = _selection;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: gap,
          children: widget.client
              ? [
                  AideaGroupedSurface(
                    children: [
                      for (final peer in view.devices)
                        _peer(
                          peer,
                          onOpen: !_busy && peer.online
                              ? () => _perform(
                                  () => _showProjects(
                                    access,
                                    peer.id,
                                    view.scope,
                                  ),
                                )
                              : null,
                          onRemove: !_busy ? () => _remove(access, peer) : null,
                          project:
                              selected != null && selected.deviceId == peer.id
                              ? selected.project.name
                              : null,
                        ),
                      if (view.revocationPending)
                        const AideaButtonListItem(
                          '撤销待同步',
                          subtitle: '恢复连接后同步撤销',
                        ),
                      AideaButtonListItem(
                        '添加电脑',
                        titleSpan: TextSpan(
                          text: '添加电脑',
                          style: TextStyle(color: context.colors.accent),
                        ),
                        leading: Icon(
                          LucideIcons.plus,
                          color: context.colors.accent,
                        ),
                        onPressed: _busy ? null : () => _pair(access),
                      ),
                    ],
                  ),
                ]
              : _hostRows(access, view),
        );
      },
    );
  }

  List<Widget> _hostRows(
    PhoneAccessPresentation access,
    PhoneAccessOverview view,
  ) => [
    AideaGroupedSurface(
      children: [
        AideaButtonListItem(
          '允许手机访问',
          trailing: AideaSwitch(
            // A press belongs to the authority present at pointer down.
            key: ObjectKey(view.scope),
            label: '允许手机访问',
            value: view.sharing,
            onChanged: _busy || !view.canShare
                ? null
                : (enabled) => _performHost(access, view, () async {
                    await access.setSharing(enabled);
                    final current = access.overview.value;
                    if (mounted &&
                        identical(widget.access, access) &&
                        enabled &&
                        current.scope == view.scope &&
                        current.sharing &&
                        current.invite == null) {
                      await _createInvite(access);
                    }
                  }),
          ),
        ),
        if (view.sharing)
          _InviteRow(
            invite: view.invite,
            expired:
                view.inviteExpired ||
                (view.invite != null && !_inviteIsLive(view.invite)),
            waitingForPhone: view.waitingForPhone,
            onCreate: _busy
                ? null
                : () => _performHost(access, view, () => _createInvite(access)),
            onCancel: _busy
                ? null
                : () => _performHost(access, view, access.cancelInvite),
          ),
      ],
    ),
    if (view.sharing) ...[
      if (view.request case final request? when _inviteIsLive(view.invite))
        _PairRequest(
          key: ValueKey((view.scope, request.id)),
          request: request,
          confirm: _busy
              ? null
              : (ids) => _perform(
                  () => _confirmInvite(access, view, request.id, ids),
                ),
        ),
      AideaSection(
        title: '连接方式',
        trailing: Text(
          '自动选择',
          style: context.type.caption.copyWith(
            fontSize: 12,
            color: context.colors.labelTertiary,
          ),
        ),
        child: AideaGroupedSurface(
          children: [
            _connection('局域网直连', LucideIcons.wifi, address: view.lan),
            _connection(
              'Tailscale 直连',
              LucideIcons.link,
              address: view.tailscale,
            ),
            _connection('AIdea 中继', LucideIcons.server, unavailable: '暂不可用'),
          ],
        ),
      ),
      AideaSection(
        title: '已配对的手机',
        child: AideaGroupedSurface(
          children: [
            if (view.devices.isEmpty) const AideaButtonListItem('还没有配对的手机'),
            for (final peer in view.devices)
              _peer(
                peer,
                onRemove: !_busy ? () => _remove(access, peer) : null,
              ),
          ],
        ),
      ),
      const AideaGroupedSurface(
        children: [
          AideaButtonListItem(
            '任务运行时保持唤醒',
            trailing: AideaSwitch(
              value: false,
              onChanged: null,
              label: '任务运行时保持唤醒',
            ),
          ),
        ],
      ),
    ],
  ];

  Widget _connection(
    String title,
    IconData icon, {
    String? address,
    String unavailable = '不可用',
  }) => AideaButtonListItem(
    title,
    leading: AideaSettingIcon(icon, color: const Color(0xff636366)),
    subtitle: address,
    value: address == null ? unavailable : null,
    trailing: address == null
        ? null
        : const AideaStatusBadge('可用', status: AideaStatus.ok),
  );

  Widget _peer(
    PhoneAccessPeer peer, {
    VoidCallback? onOpen,
    VoidCallback? onRemove,
    String? project,
  }) => AideaButtonListItem(
    peer.name,
    leading: AideaSettingIcon(
      widget.client ? LucideIcons.monitor : LucideIcons.smartphone,
      color: peer.online ? context.colors.blue : context.colors.labelTertiary,
    ),
    subtitle: project == null ? peer.status : '${peer.status} · $project',
    onPressed: onOpen,
    trailing: AideaButton('移除', size: AideaSize.small, onPressed: onRemove),
  );
}

class _PairRequest extends StatefulWidget {
  const _PairRequest({super.key, required this.request, this.confirm});

  final PhoneAccessRequest request;
  final ValueChanged<Set<String>>? confirm;

  @override
  State<_PairRequest> createState() => _PairRequestState();
}

class _PairRequestState extends State<_PairRequest> {
  final _selection = <String>{};

  @override
  void didUpdateWidget(_PairRequest oldWidget) {
    super.didUpdateWidget(oldWidget);
    _selection.retainAll(widget.request.projects.map((project) => project.id));
  }

  @override
  Widget build(BuildContext context) => AideaSection(
    title: '待确认的手机',
    child: AideaGroupedSurface(
      children: [
        AideaButtonListItem(
          widget.request.name,
          subtitle: widget.request.projects.isEmpty
              ? '没有可授权的项目'
              : '选择允许这台手机访问的项目',
        ),
        for (final project in widget.request.projects)
          AideaButtonListItem(
            project.name,
            trailing: AideaCheckbox(
              label: project.name,
              value: _selection.contains(project.id),
              onChanged: widget.confirm == null
                  ? null
                  : (enabled) => setState(() {
                      if (enabled) {
                        _selection.add(project.id);
                      } else {
                        _selection.remove(project.id);
                      }
                    }),
            ),
          ),
        AideaButtonListItem(
          '允许此次配对',
          trailing: AideaButton(
            '确认配对',
            role: AideaButtonRole.primary,
            onPressed: _selection.isEmpty || widget.confirm == null
                ? null
                : () => widget.confirm!(Set.unmodifiable(_selection)),
          ),
        ),
      ],
    ),
  );
}

class _InviteRow extends StatelessWidget {
  const _InviteRow({
    required this.invite,
    required this.expired,
    required this.waitingForPhone,
    this.onCreate,
    this.onCancel,
  });

  final PhoneAccessInvite? invite;
  final bool expired, waitingForPhone;
  final VoidCallback? onCreate, onCancel;

  @override
  Widget build(BuildContext context) {
    final invite = this.invite;
    if (invite == null || expired) {
      return AideaButtonListItem(
        '扫码配对',
        subtitle: expired ? '配对二维码已过期' : '在手机上打开 设置 › 电脑 › 添加电脑',
        trailing: AideaButton(expired ? '重新生成' : '生成配对码', onPressed: onCreate),
      );
    }
    final hint = context.type.caption.copyWith(
      fontSize: 12,
      color: context.colors.labelSecondary,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
      child: Row(
        spacing: 14,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 96,
            height: 96,
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Image(
              image: invite.qr,
              semanticLabel: '配对二维码',
              filterQuality: FilterQuality.none,
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 3,
              children: [
                if (waitingForPhone)
                  Semantics(
                    liveRegion: true,
                    child: Text('等待手机确认…', style: context.type.control),
                  )
                else
                  Text('扫码配对', style: context.type.control),
                Text('手机端 · 设置 › 电脑 › 添加电脑', style: hint),
                Text('二维码 5 分钟内有效', style: hint),
                Text('配对码 ${invite.code}', style: hint),
                AideaButton('取消配对', size: AideaSize.small, onPressed: onCancel),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PairComputer extends StatefulWidget {
  const _PairComputer({
    super.key,
    required this.access,
    required this.isInvalidated,
    required this.pairing,
  });

  final PhoneAccessPresentation access;
  final bool Function() isInvalidated;
  final PhonePairingPresentation pairing;

  @override
  State<_PairComputer> createState() => _PairComputerState();
}

enum _PairAction {
  scan('正在启动扫码…', '无法启动扫码，请重试'),
  stopScan('正在停止扫码…', '无法停止扫码，请重试'),
  accept('正在连接电脑…', '无法提交配对，请重试'),
  confirm('正在确认配对…', '无法确认配对，请重试');

  const _PairAction(this.progress, this.error);

  final String progress, error;

  bool canRetry(PhonePairDisplay display) {
    return switch (this) {
      scan || stopScan =>
        display.problem == null &&
            (display.phase == PhonePairPhase.entry ||
                display.phase == PhonePairPhase.scanning),
      // An active submission may still hold the previous form problem.
      // A newly reported problem supersedes the operation.
      accept =>
        display.phase == PhonePairPhase.entry ||
            display.phase == PhonePairPhase.connecting,
      confirm =>
        display.phase == PhonePairPhase.readyToConfirm &&
            (display.problem == null ||
                display.problem == PhonePairProblem.unreachable),
    };
  }
}

class _PairFailure {
  const _PairFailure(this.action, this.display);

  final _PairAction action;
  final PhonePairDisplay display;
}

class _PairOperation {
  _PairOperation(this.action, this.display, {this.selectedDevice});

  final _PairAction action;
  final String? selectedDevice;
  PhonePairDisplay display;

  bool advance(PhonePairDisplay next) {
    // Only the initial scan and connect transitions belong to this operation.
    // A decision, a reported problem, or a different peer supersedes it.
    if (next.problem != null || display.phase != PhonePairPhase.entry) {
      return false;
    }
    final progress = switch (action) {
      _PairAction.scan => next.phase == PhonePairPhase.scanning,
      _PairAction.accept =>
        next.phase == PhonePairPhase.connecting &&
            (selectedDevice == null ||
                next.deviceId == null ||
                next.deviceId == selectedDevice),
      _PairAction.stopScan || _PairAction.confirm => false,
    };
    if (progress) display = next;
    return progress;
  }
}

class _PairComputerState extends State<_PairComputer> {
  final _address = TextEditingController(), _code = TextEditingController();
  final _addressFocus = FocusNode(), _codeFocus = FocusNode();
  final _addressField = GlobalKey(), _codeField = GlobalKey();
  bool _revealScheduled = false;
  PhoneAccessPeer? _nearby;
  bool _form = false;
  _PairOperation? _operation;
  _PairFailure? _failed;
  late PhonePairDisplay _display;
  int _viewRevision = 0;
  int _confirmRevision = 0;
  PhonePairDisplay? _dismissedProblem;
  String? _validation;

  bool get _scanPending => _operation?.action == _PairAction.scan;
  bool get _busy => _operation != null && !_scanPending;

  @override
  void initState() {
    super.initState();
    _display = widget.pairing.display.value;
    widget.pairing.display.addListener(_displayChanged);
    _addressFocus.addListener(_revealFocusedField);
    _codeFocus.addListener(_revealFocusedField);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.of(context).viewInsets.bottom > 0) _revealFocusedField();
  }

  void _revealFocusedField() {
    if (_revealScheduled) return;
    _revealScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _revealScheduled = false;
      if (!mounted ||
          MediaQuery.viewInsetsOf(context).bottom <= 0 ||
          ModalRoute.isCurrentOf(context) != true) {
        return;
      }
      final field = _addressFocus.hasPrimaryFocus
          ? _addressField.currentContext
          : _codeFocus.hasPrimaryFocus
          ? _codeField.currentContext
          : null;
      if (field != null) {
        unawaited(Scrollable.ensureVisible(field, alignment: .5));
      }
    });
  }

  @override
  void dispose() {
    widget.pairing.display.removeListener(_displayChanged);
    _address.dispose();
    _code.dispose();
    _addressFocus.dispose();
    _codeFocus.dispose();
    super.dispose();
  }

  void _displayChanged() {
    final display = widget.pairing.display.value;
    if (display == _display) return;
    // Invalidate synchronously, including a state change that returns to the
    // same value before the sheet gets another frame.
    setState(() {
      // Keep a pressed confirmation button alive while the same device
      // recovers its connection. A different peer or phase invalidates it.
      if (_display.deviceId != display.deviceId ||
          !_PairAction.confirm.canRetry(_display) ||
          !_PairAction.confirm.canRetry(display)) {
        _confirmRevision++;
      }
      _display = display;
      _viewRevision++;
      if (_operation?.advance(display) == false) _operation = null;
      _failed = null;
      _validation = null;
      _dismissedProblem = null;
    });
  }

  Future<void> _perform(_PairAction action, Future<void> Function() run) async {
    if (_busy ||
        (_scanPending && action != _PairAction.stopScan) ||
        widget.isInvalidated()) {
      return;
    }
    final operation = _PairOperation(
      action,
      _display,
      selectedDevice: action == _PairAction.accept ? _nearby?.id : null,
    );
    setState(() {
      _failed = null;
      _operation = operation;
      _viewRevision++;
      _confirmRevision++;
    });
    var failed = false;
    try {
      await run();
    } catch (_) {
      failed = true;
    }
    if (!mounted ||
        !identical(_operation, operation) ||
        widget.isInvalidated()) {
      return;
    }
    setState(() {
      _operation = null;
      _viewRevision++;
      _confirmRevision++;
      if (failed && action.canRetry(operation.display)) {
        _failed = _PairFailure(action, operation.display);
      }
    });
  }

  Future<void> _scan() => _perform(_PairAction.scan, widget.pairing.scan);
  Future<void> _stopScan() =>
      _perform(_PairAction.stopScan, widget.pairing.stopScan);
  Future<void> _confirm() async {
    if (!_PairAction.confirm.canRetry(widget.pairing.display.value)) return;
    await _perform(_PairAction.confirm, widget.pairing.confirm);
  }

  VoidCallback _confirmAction() {
    final revision = _confirmRevision;
    return () {
      if (mounted && revision == _confirmRevision) _confirm();
    };
  }

  void _edited() => setState(() {
    _validation = null;
    _dismissedProblem = widget.pairing.display.value;
  });

  VoidCallback _stateAction(VoidCallback run) {
    final revision = _viewRevision;
    final display = _display;
    return () {
      if (mounted &&
          revision == _viewRevision &&
          widget.pairing.display.value == display &&
          !widget.isInvalidated()) {
        run();
      }
    };
  }

  void _submit() {
    if (_busy || widget.isInvalidated()) return;
    final address = _address.text.trim();
    final code = _code.text.trim();
    final problem = switch ((
      address.isEmpty && _nearby == null,
      RegExp(r'^\d{6}$').hasMatch(code),
    )) {
      (true, _) => '请输入电脑地址',
      (_, false) => '请输入六位配对码',
      _ => null,
    };
    setState(() {
      _validation = problem;
      _dismissedProblem = null;
    });
    if (problem == null) {
      _perform(
        _PairAction.accept,
        () => widget.pairing.accept(
          deviceId: _nearby?.id,
          address: address,
          code: code,
        ),
      );
    }
  }

  void _formFor([PhoneAccessPeer? peer]) {
    if (_busy || widget.isInvalidated()) return;
    setState(() {
      _nearby = peer;
      _form = true;
      _viewRevision++;
      _failed = null;
      _validation = null;
      _dismissedProblem = widget.pairing.display.value;
    });
    if (_scanPending ||
        widget.pairing.display.value.phase == PhonePairPhase.scanning) {
      _stopScan();
    }
  }

  String? _message(PhonePairDisplay value) {
    if (_validation != null) return _validation;
    final problem = value.problem;
    return problem == null || value == _dismissedProblem
        ? null
        : _problem(problem);
  }

  String _problem(PhonePairProblem problem) => switch (problem) {
    PhonePairProblem.wrongCode => '配对码不正确，请重试',
    PhonePairProblem.limited => '尝试次数已达上限，请在电脑上生成新配对码',
    PhonePairProblem.expired => '配对码已过期，请在电脑上生成新配对码',
    PhonePairProblem.cancelled => '配对已取消，可以重新发起',
    PhonePairProblem.unauthorized => '电脑未授权此设备，请检查配对和账户',
    PhonePairProblem.unreachable => '找不到设备，请检查地址和连接后重试',
    PhonePairProblem.cameraDenied => '无法使用相机，可输入地址和配对码',
  };

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: widget.access.overview,
    builder: (context, overview, _) {
      if (widget.isInvalidated()) {
        return const _AccessStatus('账户或设备访问已变更，请关闭后重试');
      }
      if (_operation case _PairOperation(:final action) when _busy) {
        return _AccessStatus(action.progress);
      }
      final value = _display;
      if (_failed case final failure?) return _retry(failure);
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          if (_message(value) case final message?)
            _AccessStatus(message, error: true),
          switch (value.phase) {
            PhonePairPhase.scanning => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const _AccessStatus('对准电脑上的二维码', icon: LucideIcons.scanLine),
                AideaButton('输入地址', onPressed: _stateAction(_formFor)),
              ],
            ),
            PhonePairPhase.connecting => const _AccessStatus('正在连接电脑…'),
            PhonePairPhase.awaitingComputer => const _AccessStatus('等待电脑确认…'),
            PhonePairPhase.readyToConfirm => AideaButton(
              '确认配对',
              key: ValueKey(_confirmRevision),
              role: AideaButtonRole.primary,
              onPressed: _PairAction.confirm.canRetry(value)
                  ? _confirmAction()
                  : null,
            ),
            PhonePairPhase.paired => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                const _AccessStatus('已配对', icon: LucideIcons.check),
                AideaButton(
                  '查看已授权项目',
                  role: AideaButtonRole.primary,
                  onPressed:
                      overview.devices.any(
                        (peer) => peer.id == value.deviceId && peer.online,
                      )
                      ? _stateAction(
                          () => Navigator.pop(context, value.deviceId),
                        )
                      : null,
                ),
              ],
            ),
            PhonePairPhase.entry =>
              _form ? _manual() : _sources(overview.nearby),
          },
        ],
      );
    },
  );

  Widget _retry(_PairFailure failure) {
    final action = failure.action;
    final run = switch (action) {
      _PairAction.scan => _scan,
      _PairAction.stopScan => _stopScan,
      _PairAction.accept => _submit,
      _PairAction.confirm => _confirm,
    };
    final retry = _stateAction(() {
      if (identical(_failed, failure) && _display == failure.display) run();
    });
    if (action == _PairAction.accept) return _manual(retry: retry);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        _AccessStatus(action.error, error: true),
        AideaButton('重试', key: ObjectKey(failure), onPressed: retry),
        if (action == _PairAction.scan)
          AideaButton('输入地址', onPressed: _stateAction(_formFor)),
      ],
    );
  }

  Widget _sources(List<PhoneAccessPeer> nearby) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 8,
    children: [
      if (_scanPending) _AccessStatus(_PairAction.scan.progress),
      AideaGroupedSurface(
        children: [
          AideaButtonListItem(
            '扫码添加电脑',
            leading: const Icon(LucideIcons.camera),
            subtitle: '在电脑上打开 设置 › 手机访问',
            chevron: true,
            onPressed: _busy || _scanPending ? null : _stateAction(_scan),
          ),
        ],
      ),
      if (nearby.isNotEmpty)
        AideaSection(
          title: '附近的电脑',
          child: AideaGroupedSurface(
            children: [
              for (final peer in nearby)
                AideaButtonListItem(
                  peer.name,
                  leading: const Icon(LucideIcons.monitor),
                  subtitle: peer.status,
                  chevron: true,
                  onPressed: _busy ? null : _stateAction(() => _formFor(peer)),
                ),
            ],
          ),
        ),
      AideaGroupedSurface(
        children: [
          AideaButtonListItem(
            '输入地址',
            leading: const Icon(LucideIcons.plus),
            subtitle: '局域网 IP 或 Tailscale 名称',
            chevron: true,
            onPressed: _busy ? null : _stateAction(_formFor),
          ),
        ],
      ),
    ],
  );

  Widget _manual({VoidCallback? retry}) {
    final submit = retry ?? _stateAction(_submit);
    final edited = _stateAction(_edited);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        if (_nearby case final peer?)
          Text(peer.name, style: context.type.control)
        else
          AideaTextField(
            key: _addressField,
            controller: _address,
            focusNode: _addressFocus,
            label: '设备地址',
            placeholder: 'Tailscale 名称或 IP',
            enabled: !_busy,
            onChanged: (_) => edited(),
          ),
        Text(
          '电脑端 · 设置 › 手机访问',
          style: context.type.caption.copyWith(
            color: context.colors.labelSecondary,
          ),
        ),
        AideaTextField(
          key: _codeField,
          controller: _code,
          focusNode: _codeFocus,
          label: '配对码',
          placeholder: '六位配对码',
          enabled: !_busy,
          keyboardType: TextInputType.number,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(6),
          ],
          onChanged: (_) => edited(),
          onSubmitted: (_) => submit(),
        ),
        if (retry != null)
          _AccessStatus(_validation ?? _PairAction.accept.error, error: true),
        AideaButton(
          retry == null ? '配对' : '重试',
          key: ValueKey(_viewRevision),
          role: AideaButtonRole.primary,
          onPressed: _busy ? null : submit,
        ),
      ],
    );
  }
}

class _AuthorizedProjects extends StatefulWidget {
  const _AuthorizedProjects({
    super.key,
    required this.access,
    required this.peer,
    required this.scope,
    required this.onRead,
    required this.onSelect,
  });

  final PhoneAccessPresentation access;
  final String peer;
  final Object scope;
  final ValueChanged<List<PhoneAccessProject>> onRead;
  final ValueChanged<PhoneAccessProject> onSelect;

  @override
  State<_AuthorizedProjects> createState() => _AuthorizedProjectsState();
}

class _AuthorizedProjectsState extends State<_AuthorizedProjects> {
  Future<List<PhoneAccessProject>>? _projects;
  bool _invalidated = false;

  bool get _authorized {
    final overview = widget.access.overview.value;
    return overview.scope == widget.scope &&
        overview.devices.any((peer) => peer.id == widget.peer && peer.online);
  }

  @override
  void initState() {
    super.initState();
    _invalidated = !_authorized;
    widget.access.overview.addListener(_checkAuthorization);
    if (!_invalidated) _projects = _load();
  }

  bool get _canSelect =>
      mounted &&
      !_invalidated &&
      _authorized &&
      ModalRoute.isCurrentOf(context) == true;

  Future<List<PhoneAccessProject>> _load() async {
    try {
      final projects = await Future.sync(
        () => widget.access.listProjects(widget.peer),
      );
      if (_canSelect) widget.onRead(projects);
      return projects;
    } catch (_) {
      if (_canSelect) widget.onRead(const []);
      rethrow;
    }
  }

  void _checkAuthorization() {
    if (!_invalidated && !_authorized) setState(() => _invalidated = true);
  }

  @override
  void dispose() {
    widget.access.overview.removeListener(_checkAuthorization);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_invalidated) {
      return const _AccessStatus('电脑已断开或访问已失效，请重新连接');
    }
    return FutureBuilder(
      future: _projects,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: AideaProgressRing());
        }
        if (snapshot.hasError) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              const _AccessStatus('无法读取已授权项目', error: true),
              AideaButton(
                '重试',
                onPressed: () {
                  final projects = _load();
                  setState(() {
                    _projects = projects;
                  });
                },
              ),
            ],
          );
        }
        final projects = snapshot.data!;
        if (projects.isEmpty) {
          return const _AccessStatus('没有已授权的项目', icon: LucideIcons.folder);
        }
        return AideaSection(
          title: '已授权项目',
          child: AideaGroupedSurface(
            children: [
              for (final project in projects)
                AideaButtonListItem(
                  project.name,
                  leading: const Icon(LucideIcons.folder),
                  chevron: true,
                  onPressed: () {
                    if (!_canSelect) return;
                    widget.onSelect(project);
                    Navigator.pop(context);
                  },
                ),
            ],
          ),
        );
      },
    );
  }
}

class _AccessStatus extends StatelessWidget {
  const _AccessStatus(this.message, {this.icon, this.error = false});

  final String message;
  final IconData? icon;
  final bool error;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Padding(
      padding: EdgeInsets.symmetric(vertical: icon == null ? 8 : 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          if (icon != null)
            Icon(icon, size: 36, color: context.colors.labelTertiary),
          Text(
            message,
            textAlign: TextAlign.center,
            style: context.type.body.copyWith(
              color: error
                  ? context.colors.critical
                  : context.colors.labelSecondary,
            ),
          ),
        ],
      ),
    ),
  );
}
