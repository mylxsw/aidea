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
    this.sharing = false,
    this.invite,
    this.request,
    this.lan,
    this.tailscale,
    this.devices = const [],
    this.nearby = const [],
    this.revocationPending = false,
  });

  // The adapter changes this when the account or device authority changes.
  final Object scope;
  final bool sharing, revocationPending;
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
  Future<void> accept({
    String? deviceId,
    required String address,
    required String code,
  });
  Future<void> confirm();
  Future<void> cancel();
}

class _PhoneAccessPreferences extends StatefulWidget {
  const _PhoneAccessPreferences({required this.client, required this.access});

  final bool client;
  final PhoneAccessPresentation? access;

  @override
  State<_PhoneAccessPreferences> createState() =>
      _PhoneAccessPreferencesState();
}

class _PhoneAccessPreferencesState extends State<_PhoneAccessPreferences> {
  bool _busy = false, _creatingInvite = false;
  ({Object scope, String deviceId, PhoneAccessProject project})? _selection;

  @override
  void initState() {
    super.initState();
    widget.access?.overview.addListener(_checkSelection);
  }

  @override
  void didUpdateWidget(_PhoneAccessPreferences oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.access, widget.access)) {
      oldWidget.access?.overview.removeListener(_checkSelection);
      _selection = null;
      widget.access?.overview.addListener(_checkSelection);
    }
  }

  void _checkSelection() {
    final access = widget.access;
    final selected = _selection;
    if (access != null &&
        selected != null &&
        !_available(access, selected.scope, selected.deviceId)) {
      setState(() => _selection = null);
    }
  }

  @override
  void dispose() {
    final access = widget.access;
    access?.overview.removeListener(_checkSelection);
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
      final confirmed = await showAideaDialog(
        context,
        title: '移除这台设备？',
        message: '需要重新扫码配对才能再次访问。',
        confirm: '移除',
        danger: true,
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

  Future<void> _pair(PhoneAccessPresentation access) async {
    await _perform(() async {
      final scope = access.overview.value.scope;
      final pairing = access.startPairing();
      Future<void>? cancellation;
      Future<void> cancel() => cancellation ??= pairing.cancel();
      void scopeChanged() {
        if (access.overview.value.scope != scope &&
            pairing.display.value.phase != PhonePairPhase.paired) {
          unawaited(cancel().catchError((Object _) {}));
        }
      }

      access.overview.addListener(scopeChanged);
      String? peer;
      try {
        peer = await showAideaSheetBuilder<String>(
          context,
          (context) => AideaSheet(
            title: '添加电脑',
            child: _PairComputer(
              access: access,
              scope: scope,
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
      if (mounted && peer != null && _available(access, scope, peer)) {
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
    await showAideaSheet<void>(
      context,
      title: '选择项目',
      builder: (context) => _AuthorizedProjects(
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
              () =>
                  _selection = (scope: scope, deviceId: peer, project: project),
            );
          }
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final access = widget.access;
    if (access == null) {
      return AideaGroupedSurface(
        children: [
          if (widget.client)
            const AideaButtonListItem('添加电脑', leading: Icon(LucideIcons.plus))
          else
            const AideaButtonListItem(
              '允许手机访问',
              trailing: AideaSwitch(
                value: false,
                onChanged: null,
                label: '允许手机访问',
              ),
            ),
          const AideaButtonListItem('当前环境暂不可用'),
        ],
      );
    }
    return ValueListenableBuilder(
      valueListenable: access.overview,
      builder: (context, view, _) {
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
            label: '允许手机访问',
            value: view.sharing,
            onChanged: _busy
                ? null
                : (enabled) => _perform(() async {
                    final scope = access.overview.value.scope;
                    await access.setSharing(enabled);
                    final current = access.overview.value;
                    if (mounted &&
                        enabled &&
                        current.scope == scope &&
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
            onCreate: _busy
                ? null
                : () => _perform(() => _createInvite(access)),
            onCancel: _busy ? null : () => _perform(access.cancelInvite),
          ),
      ],
    ),
    if (view.sharing) ...[
      if (view.request case final request?)
        _PairRequest(
          key: ValueKey((view.scope, request.id)),
          request: request,
          confirm: _busy
              ? null
              : (ids) => _perform(() => access.confirmRequest(request.id, ids)),
        ),
      AideaSection(
        title: '连接方式',
        trailing: const Text('自动选择'),
        child: AideaGroupedSurface(
          children: [
            AideaButtonListItem(
              '局域网直连',
              leading: const Icon(LucideIcons.wifi),
              subtitle: view.lan,
              value: view.lan == null ? '不可用' : '可用',
            ),
            AideaButtonListItem(
              'Tailscale 直连',
              leading: const Icon(LucideIcons.link),
              subtitle: view.tailscale,
              value: view.tailscale == null ? '不可用' : '可用',
            ),
            const AideaButtonListItem(
              'AIdea 中继',
              leading: Icon(LucideIcons.server),
              value: '暂不可用',
            ),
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

class _InviteRow extends StatefulWidget {
  const _InviteRow({this.invite, this.onCreate, this.onCancel});

  final PhoneAccessInvite? invite;
  final VoidCallback? onCreate, onCancel;

  @override
  State<_InviteRow> createState() => _InviteRowState();
}

class _InviteRowState extends State<_InviteRow> {
  Timer? _expiry;

  @override
  void initState() {
    super.initState();
    _arm();
  }

  @override
  void didUpdateWidget(_InviteRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.invite?.expiresAt != widget.invite?.expiresAt) _arm();
  }

  void _arm() {
    _expiry?.cancel();
    final remaining = widget.invite?.expiresAt.difference(DateTime.now());
    if (remaining != null && remaining > Duration.zero) {
      _expiry = Timer(remaining, () => setState(() {}));
    }
  }

  @override
  void dispose() {
    _expiry?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final invite = widget.invite;
    if (invite == null || !invite.expiresAt.isAfter(DateTime.now())) {
      return AideaButtonListItem(
        '扫码配对',
        subtitle: invite == null ? '在手机上打开 设置 › 电脑 › 添加电脑' : '配对二维码已过期',
        trailing: AideaButton(
          invite == null ? '生成配对码' : '重新生成',
          onPressed: widget.onCreate,
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Row(
        spacing: 12,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Image(
            image: invite.qr,
            width: 92,
            height: 92,
            semanticLabel: '配对二维码',
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                Text('扫码配对', style: context.type.control),
                const Text('手机端 · 设置 › 电脑 › 添加电脑'),
                const Text('二维码 5 分钟内有效'),
                Text('配对码 ${invite.code}'),
                AideaButton(
                  '取消配对',
                  size: AideaSize.small,
                  onPressed: widget.onCancel,
                ),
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
    required this.access,
    required this.scope,
    required this.pairing,
  });

  final PhoneAccessPresentation access;
  final Object scope;
  final PhonePairingPresentation pairing;

  @override
  State<_PairComputer> createState() => _PairComputerState();
}

class _PairComputerState extends State<_PairComputer> {
  final _address = TextEditingController(), _code = TextEditingController();
  PhoneAccessPeer? _nearby;
  bool _form = false, _busy = false;
  String? _validation;

  @override
  void dispose() {
    _address.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _perform(Future<void> Function() operation) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await guard(context, operation);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _submit() {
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
    setState(() => _validation = problem);
    if (problem == null) {
      _perform(
        () => widget.pairing.accept(
          deviceId: _nearby?.id,
          address: address,
          code: code,
        ),
      );
    }
  }

  void _formFor([PhoneAccessPeer? peer]) => setState(() {
    _nearby = peer;
    _form = true;
    _validation = null;
  });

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
      if (overview.scope != widget.scope) {
        return const _AccessStatus('账户或设备访问已变更，请关闭后重试');
      }
      return ValueListenableBuilder(
        valueListenable: widget.pairing.display,
        builder: (context, value, _) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            if (value.problem case final problem?)
              _AccessStatus(_problem(problem), error: true),
            switch (value.phase) {
              PhonePairPhase.scanning => Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const _AccessStatus('对准电脑上的二维码', icon: LucideIcons.scanLine),
                  AideaButton(
                    '输入地址',
                    onPressed: _busy ? null : () => _formFor(),
                  ),
                ],
              ),
              PhonePairPhase.connecting => const _AccessStatus('正在连接电脑…'),
              PhonePairPhase.awaitingComputer => const _AccessStatus('等待电脑确认…'),
              PhonePairPhase.readyToConfirm => AideaButton(
                '确认配对',
                role: AideaButtonRole.primary,
                onPressed: _busy
                    ? null
                    : () => _perform(widget.pairing.confirm),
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
                        ? () => Navigator.pop(context, value.deviceId)
                        : null,
                  ),
                ],
              ),
              PhonePairPhase.entry =>
                _form
                    ? _manual()
                    : AideaGroupedSurface(
                        children: [
                          AideaButtonListItem(
                            '扫码添加电脑',
                            leading: const Icon(LucideIcons.camera),
                            subtitle: '在电脑上打开 设置 › 手机访问',
                            chevron: true,
                            onPressed: _busy
                                ? null
                                : () => _perform(widget.pairing.scan),
                          ),
                          if (overview.nearby.isNotEmpty)
                            const AideaButtonListItem('附近的电脑'),
                          for (final peer in overview.nearby)
                            AideaButtonListItem(
                              peer.name,
                              leading: const Icon(LucideIcons.monitor),
                              subtitle: peer.status,
                              chevron: true,
                              onPressed: _busy ? null : () => _formFor(peer),
                            ),
                          AideaButtonListItem(
                            '输入地址',
                            leading: const Icon(LucideIcons.plus),
                            subtitle: '局域网 IP 或 Tailscale 名称',
                            chevron: true,
                            onPressed: _busy ? null : () => _formFor(),
                          ),
                        ],
                      ),
            },
          ],
        ),
      );
    },
  );

  Widget _manual() => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 8,
    children: [
      if (_nearby case final peer?)
        Text(peer.name, style: context.type.control)
      else
        AideaTextField(
          controller: _address,
          label: '设备地址',
          placeholder: 'Tailscale 名称或 IP',
          enabled: !_busy,
        ),
      AideaTextField(
        controller: _code,
        label: '配对码',
        placeholder: '六位配对码',
        enabled: !_busy,
        onSubmitted: (_) => _submit(),
      ),
      if (_validation case final message?) _AccessStatus(message, error: true),
      AideaButton(
        '配对',
        role: AideaButtonRole.primary,
        onPressed: _busy ? null : _submit,
      ),
    ],
  );
}

class _AuthorizedProjects extends StatefulWidget {
  const _AuthorizedProjects({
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
