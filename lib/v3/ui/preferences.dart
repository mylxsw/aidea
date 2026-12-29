part of 'desktop.dart';

void _modelHint(
  AideaHudController hud,
  ModelDescriptor model,
  AideaReasoning? before,
  AideaReasoning? after,
) {
  final name = model.name ?? model.id;
  if (after == null) {
    hud.show('$name 不支持思考', warning: true);
  } else if (model.reasoning.fixedOn) {
    hud.show('$name 始终思考');
  } else if (before != null && before != after) {
    hud.show('已切换到 $name，思考级别调整为「${after.label}」');
  } else {
    hud.show('已切换到 $name');
  }
}

AideaProvider provider(String id) => switch (id) {
  'openai' || 'openai-responses' => AideaProvider.gpt,
  'anthropic' => AideaProvider.claude,
  _ =>
    AideaProvider.values
            .where((p) => p.name.toLowerCase() == id.toLowerCase())
            .firstOrNull ??
        AideaProvider.custom,
};

final _brands = <AideaProvider, RegExp>{
  AideaProvider.qwen: RegExp(r'qwen|通义|千问'),
  AideaProvider.deepSeek: RegExp(r'deep[-_ ]?seek|深度求索'),
  AideaProvider.claude: RegExp(r'claude|anthropic'),
  AideaProvider.gpt: RegExp(
    r'\b(?:chat)?gpt(?![a-z])|openai|\bo[134](?:mini)?\b',
  ),
  AideaProvider.gemini: RegExp(r'gemini|google'),
  AideaProvider.grok: RegExp(r'grok|\bx[. ]?ai\b'),
  AideaProvider.kimi: RegExp(r'kimi|moonshot|月之暗面'),
  AideaProvider.glm: RegExp(r'\b(?:chat)?glm(?![a-z])|zhipu|智谱'),
  AideaProvider.doubao: RegExp(r'doubao|豆包'),
  AideaProvider.miniMax: RegExp(r'minimax'),
  AideaProvider.openRouter: RegExp(r'openrouter'),
};

AideaProvider modelMark(ModelDescriptor model) {
  if (!model.official) return provider(model.provider);
  // Prefer the model family over a routing prefix such as openrouter:.
  final parts = ModelReasoning.routeParts(model.id);
  for (final value in [
    parts.last,
    ?model.name,
    ?model.category,
    ...parts.reversed.skip(1),
  ]) {
    final key = value.trim().toLowerCase().replaceAll('_', ' ');
    // A distilled model can name another family later in the same ID.
    AideaProvider? family;
    var first = key.length;
    for (final brand in _brands.entries) {
      final match = brand.value.firstMatch(key);
      if (match != null && match.start < first) {
        first = match.start;
        family = brand.key;
      }
    }
    if (family != null) return family;
  }
  return AideaProvider.custom;
}

String _vendor(AideaProvider mark) => switch (mark) {
  AideaProvider.gpt => 'OpenAI',
  AideaProvider.claude => 'Anthropic',
  AideaProvider.gemini => 'Google',
  AideaProvider.grok => 'xAI',
  AideaProvider.custom => '其他',
  _ => mark.label,
};

class _Models extends StatelessWidget {
  const _Models(
    this.app,
    this.session,
    this.manage, {
    this.switching = false,
    this.work = false,
  });
  final bool switching;
  final bool work;
  final V3AppServices app;
  final SessionInfo? session;
  final VoidCallback manage;
  @override
  Widget build(BuildContext context) {
    final s = app.settings;
    final current = session?.model ?? (work ? s.workModel ?? s.model : s.model);
    final selection = s.selectionSnapshot;
    final providers = s.providerSnapshot;
    final workSelection = s.workSelectionSnapshot;
    final all = [
      ...s.catalog,
      ...s.customModels.where(
        (m) => s.providers.any((p) => p.id == m.provider),
      ),
    ];
    String key(ModelDescriptor m) => jsonEncode([m.provider, m.id]);
    final options = all.map((m) {
      final mark = modelMark(m);
      final profile = m.reasoning;
      return AideaModelOption(
        key(m),
        m.name ?? m.id,
        mark,
        byok: !m.official,
        vendor: m.official
            ? _vendor(mark)
            : s.providers.firstWhere((p) => p.id == m.provider).displayName ??
                  m.provider,
        vision: m.supportVision,
        tag: m.tag,
        isDefault: s.model != null && key(s.model!) == key(m),
        levels: profile.levels,
        tools: profile.supportsTools,
      );
    }).toList();
    final selected = options
        .where((o) => current != null && o.id == key(current))
        .firstOrNull;
    if (all.isEmpty) {
      if (switching) return AideaButton('切换模型', onPressed: manage);
      return AideaModelPickerPill(
        provider: AideaProvider.custom,
        model: current != null && !current.official
            ? '请重新选择模型'
            : current?.name ?? current?.id ?? '选择模型',
        onPressed: manage,
      );
    }
    final profile = s.profile(current);
    final before = profile.choice(
      session?.thinking ?? (work ? s.workThinking : s.thinking),
    );
    return AideaModelPicker(
      models: options,
      triggerLabel: switching ? '切换模型' : null,
      model:
          selected ??
          AideaModelOption(
            '',
            current != null && !current.official ? '请重新选择模型' : '选择模型',
            AideaProvider.custom,
          ),
      level: before,
      onManage: manage,
      onChanged: (value) {
        final model = all.firstWhere((m) => key(m) == value.model.id);
        // Initial setup preserves the default off slot. Switching from a
        // model without levels instead uses the picker's medium fallback.
        final level = current == null
            ? value.model.nearest(AideaReasoning.off)
            : value.level;
        final thinking = level?.slot ?? ThinkingLevel.off;
        guard(context, () async {
          if (work && session == null) {
            await s.saveWorkSelection(
              model,
              thinking,
              expectedSelection: workSelection,
              expectedProviders: providers,
            );
          } else if (session == null) {
            await s.save(
              model: model,
              thinking: thinking,
              expectedSelection: selection,
              expectedProviders: providers,
            );
          } else {
            await app.agent.edit(session!.id, model: model, thinking: thinking);
          }
          if (context.mounted &&
              current != null &&
              key(current) != value.model.id) {
            _modelHint(AideaHudOverlay.of(context), model, before, level);
          }
        });
      },
    );
  }
}

void _dismissPreferenceKeyboard() {
  FocusManager.instance.primaryFocus?.unfocus();
  unawaited(SystemChannels.textInput.invokeMethod<void>('TextInput.hide'));
}

/// Called by the touch shell after closing the drawer.
Future<void> showTouchPreferences(
  BuildContext context,
  V3AppServices app,
  int tab,
  String? workspace, {
  bool managedChat = false,
}) {
  _dismissPreferenceKeyboard();
  app.settings.refresh();
  if (MediaQuery.sizeOf(context).width < 640) {
    final navigator = Navigator.of(context, rootNavigator: true);
    final themes = InheritedTheme.capture(from: context, to: navigator.context);
    return navigator.push<void>(
      MaterialPageRoute(
        builder: (context) => themes.wrap(
          Builder(
            builder: (context) => AnnotatedRegion<SystemUiOverlayStyle>(
              value:
                  (context.colors.isDark
                          ? SystemUiOverlayStyle.light
                          : SystemUiOverlayStyle.dark)
                      .copyWith(
                        statusBarColor: Colors.transparent,
                        systemNavigationBarColor: context.colors.bg,
                      ),
              child: Scaffold(
                backgroundColor: context.colors.bg,
                body: _Preferences(
                  app,
                  tab,
                  workspace,
                  managedChat: managedChat,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
  return showAideaGlassDialog<void>(
    context: context,
    useSafeArea: MediaQuery.sizeOf(context).width >= 640,
    builder: (context) {
      final compact = MediaQuery.sizeOf(context).width < 640;
      return Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: compact ? EdgeInsets.zero : inset,
        child: SizedBox(
          width: 800,
          child: AideaOverlaySurface(
            tier: AideaGlassTier.thick,
            radius: compact
                ? BorderRadius.zero
                : context.aidea.radii.sheetBorder(
                    MediaQuery.sizeOf(context).width,
                  ),
            child: SafeArea(
              left: compact,
              top: compact,
              right: compact,
              bottom: compact,
              child: _Preferences(
                app,
                tab,
                workspace,
                managedChat: managedChat,
              ),
            ),
          ),
        ),
      );
    },
  );
}

bool _desktopTool(BuildContext context, String id) =>
    context.aidea.touch && (id == 'run_command' || id == 'run_shell');

const _remoteOnly = '移动端仅支持远程 HTTP 或 SSE，无法运行本地命令（stdio）。';

class _Preferences extends StatefulWidget {
  const _Preferences(
    this.app,
    this.tab,
    this.workspace, {
    this.managedChat = false,
  });
  final V3AppServices app;
  final int tab;
  final String? workspace;
  final bool managedChat;
  @override
  State<_Preferences> createState() => _PreferencesState();
}

class _PreferencesState extends State<_Preferences> {
  final hud = AideaHudController();
  // Keep the page and its sheet owner when the settings layout changes.
  final _phoneAccessPageKey = GlobalKey<_PhoneAccessPreferencesState>();
  late final _MobilePhoneAccessPresentation? _mobilePhoneAccess = switch ((
    app.phoneAccessClient,
    app.pairingClient,
    app.phoneAccessClientConfiguration,
  )) {
    (final service?, final ledger?, final configuration?) =>
      _MobilePhoneAccessPresentation(
        service,
        ledger,
        configuration,
        app.account,
      ),
    _ => null,
  };

  PhoneAccessPresentation? get _phoneAccess =>
      PhoneAccessScope.maybeOf(context) ?? _mobilePhoneAccess;
  late int tab = widget.tab;
  late bool overview = widget.tab == 0;
  final history = <int>[];

  void back() {
    if (saving) return;
    _dismissPreferenceKeyboard();
    if (editor != null) {
      finishEditor();
    } else if (history.isNotEmpty) {
      setState(() => tab = history.removeLast());
    } else {
      setState(() => overview = true);
    }
  }

  V3AppServices get app => widget.app;
  V3SettingsStore get s => app.settings;
  String? get workspace => widget.workspace ?? s.workspace;
  String? get skillWorkspace =>
      widget.managedChat ? app.capabilities.chatSkillWorkspace.path : workspace;
  static const phoneAccessTab = 10;
  Map<int, (String, IconData)> get tabs => {
    5: ('账户与安全', LucideIcons.userRound),
    6: ('智慧果与邀请', LucideIcons.gift),
    1: ('模型与服务商', LucideIcons.network),
    2: ('工具与审批', LucideIcons.wrench),
    3: ('Skills', LucideIcons.sparkles),
    4: ('MCP 服务器', LucideIcons.server),
    phoneAccessTab: app.capabilities.mobile
        ? ('电脑', LucideIcons.monitor)
        : ('手机访问', LucideIcons.smartphone),
    0: ('通用', LucideIcons.slidersHorizontal),
    7: ('AIdea API Key', LucideIcons.keyRound),
    8: ('系统与诊断', LucideIcons.activity),
    9: ('关于', LucideIcons.info),
  };
  List<SkillInfo>? skills;
  ProbeResult? resultFor(McpServer server) =>
      workspace == null || testing.containsKey(server.id)
      ? null
      : app.capabilities.resultFor(Directory(workspace!), server);
  final testing = <String, int>{};
  int sequence = 0;
  Map<String, String> probeScopes = {};
  void syncProbes() {
    // Saving or reordering a sibling, or changing an approval mode, cannot
    // invalidate discovery for an unchanged transport.
    final next = {
      for (final server in s.servers)
        server.id: jsonEncode([
          workspace,
          server.enabled,
          server.sourceId,
          s.connectionVersion(server.id),
        ]),
    };
    testing.removeWhere((id, _) => next[id] != probeScopes[id]);
    probeScopes = next;
  }

  @override
  void didUpdateWidget(_Preferences oldWidget) {
    super.didUpdateWidget(oldWidget);
    syncProbes();
  }

  @override
  void dispose() {
    _mobilePhoneAccess?.dispose();
    hud.dispose();
    s.removeListener(syncProbes);
    super.dispose();
  }

  bool refreshing = false;
  @override
  void initState() {
    super.initState();
    syncProbes();
    s.addListener(syncProbes);
    if (tab == 3) scan();
  }

  void scan() => guard(context, () async {
    final dir = skillWorkspace;
    if (dir == null) return;
    final list = await app.capabilities.scan(Directory(dir));
    if (mounted && skillWorkspace == dir) setState(() => skills = list);
  });
  Widget? editor;
  final editorKey = GlobalKey();
  Widget get mountedEditor => KeyedSubtree(key: editorKey, child: editor!);
  bool saving = false;
  void finishEditor() {
    if (!mounted) return;
    _dismissPreferenceKeyboard();
    setState(() {
      saving = false;
      editor = null;
    });
    if (tab == 1) s.refresh();
    if (tab == 3) scan();
  }

  void change(int i) {
    if (saving) return;
    if (i == 4 || i == 0 || i == 1) s.refresh();
    setState(() {
      if (overview) {
        history.clear();
      } else if (tab != i) {
        history.add(tab);
      }
      overview = false;
      tab = i;
      editor = null;
    });
    if (i == 3) scan();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final touch = context.aidea.touch;
      final compact = touch && box.maxWidth < 640;
      final showIndex = compact && overview && editor == null;
      return PopScope(
        canPop: editor == null && (!compact || showIndex),
        onPopInvokedWithResult: (popped, _) {
          if (!popped) back();
        },
        child: SizedBox(
          height: touch
              ? box.maxHeight
              : editor != null || tab == 2
              ? (MediaQuery.sizeOf(context).height - 80).clamp(560.0, 700.0)
              : 560,
          child: _preferences(compact, showIndex, box.maxWidth),
        ),
      );
    },
  );

  Widget _preferences(
    bool compact,
    bool showIndex,
    double width,
  ) => ListenableBuilder(
    listenable: Listenable.merge([
      s,
      app.account,
      app.capabilities.availability,
      ?app.keychain,
    ]),
    builder: (context, _) {
      final content = showIndex || editor != null ? const <Widget>[] : pages;
      if (compact) {
        return AideaHudOverlay(
          controller: hud,
          child: phonePreferences(showIndex, content),
        );
      }
      return AideaHudOverlay(
        controller: hud,
        child: Column(
          children: [
            if (compact)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 2, 14, 8),
                child: SizedBox(
                  height: 48,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 58),
                        child: Text(
                          !showIndex && editor == null ? tabs[tab]!.$1 : '设置',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: context.type.heading.copyWith(
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: AideaGlassSurface(
                          oval: true,
                          padding: const EdgeInsets.all(2),
                          child: AideaIconButton(
                            LucideIcons.chevronLeft,
                            tooltip: showIndex ? '返回对话' : '返回',
                            onPressed: saving
                                ? null
                                : showIndex
                                ? () => Navigator.pop(context)
                                : back,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Text(
                      '设置',
                      style: context.type.heading.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: AideaIconButton.close(
                        onPressed: () {
                          if (!saving) Navigator.pop(context);
                        },
                      ),
                    ),
                  ],
                ),
              ),
            if (app.keychain?.blockedKeys.isNotEmpty == true)
              _KeychainNotice(app),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (!compact || showIndex)
                    SizedBox(
                      width: compact ? width : 200,
                      child: DecoratedBox(
                        decoration: compact
                            ? const BoxDecoration()
                            : BoxDecoration(
                                border: Border(
                                  right: BorderSide(
                                    color: context.colors.separator,
                                    width: context.aidea.metrics.hairline,
                                  ),
                                ),
                              ),
                        child: compact
                            ? phoneOverview(top: 0, bottom: 26)
                            : ListView(
                                padding: const EdgeInsets.fromLTRB(
                                  10,
                                  4,
                                  10,
                                  12,
                                ),
                                children: [
                                  for (final t in tabs.entries)
                                    AideaNavItem(
                                      t.value.$1,
                                      icon: t.value.$2,
                                      iconColor: switch (t.key) {
                                        0 || 5 => context.colors.labelSecondary,
                                        3 || 9 => context.colors.purple,
                                        1 ||
                                        phoneAccessTab => context.colors.blue,
                                        4 || 8 => context.colors.positive,
                                        7 => const Color(0xffc9962b),
                                        _ => context.colors.accentFill,
                                      },
                                      selected: tab == t.key,
                                      wrapTitle: context.aidea.touch,
                                      onPressed: () => change(t.key),
                                    ),
                                ],
                              ),
                      ),
                    ),
                  if (!showIndex)
                    Expanded(
                      key: const ValueKey('preference-detail'),
                      child: Padding(
                        padding: compact
                            ? const EdgeInsets.symmetric(horizontal: 10)
                            : const EdgeInsets.fromLTRB(24, 4, 24, 0),
                        child: editor == null
                            ? Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (!compact)
                                    Text(
                                      tabs[tab]!.$1,
                                      style: context.type.caption.copyWith(
                                        fontWeight: FontWeight.w600,
                                        color: context.colors.labelTertiary,
                                      ),
                                    ),
                                  const SizedBox(height: 6),
                                  Expanded(
                                    child: ListView.separated(
                                      key: ValueKey(tab),
                                      padding: const EdgeInsets.only(
                                        bottom: 26,
                                      ),
                                      itemCount: content.length,
                                      itemBuilder: (_, i) => content[i],
                                      separatorBuilder: (_, _) =>
                                          const SizedBox(height: gap),
                                    ),
                                  ),
                                ],
                              )
                            : Padding(
                                padding: const EdgeInsets.only(bottom: 16),
                                child: mountedEditor,
                              ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );
  String get editorTitle => switch (editor) {
    _Editor e =>
      e.mcp
          ? e.server == null
                ? '添加 MCP 服务器'
                : e.server!.id
          : e.provider == null
          ? '添加服务商或模型'
          : '服务商详情',
    _SkillEditor e => e.source == null ? '新建 Skill' : e.source!.name,
    _ => tabs[tab]!.$1,
  };

  Widget phonePreferences(bool showIndex, List<Widget> content) {
    final safe = MediaQuery.viewPaddingOf(context);
    final top = math.max(56.0, safe.top - 3);
    final start = top + 56;
    final bottom = math.max(60.0, safe.bottom + 26);
    return Stack(
      children: [
        Positioned.fill(
          child: showIndex
              ? phoneOverview(top: start, bottom: bottom)
              : editor == null
              ? ListView.separated(
                  key: const ValueKey('preference-detail'),
                  padding: EdgeInsets.fromLTRB(16, start, 16, bottom),
                  itemCount:
                      content.length +
                      (app.keychain?.blockedKeys.isNotEmpty == true ? 1 : 0),
                  itemBuilder: (_, i) {
                    if (app.keychain?.blockedKeys.isNotEmpty == true) {
                      if (i == 0) return _KeychainNotice(app);
                      i--;
                    }
                    return content[i];
                  },
                  separatorBuilder: (_, _) => const SizedBox(height: gap),
                )
              : Padding(
                  key: const ValueKey('preference-detail'),
                  padding: EdgeInsets.fromLTRB(
                    16,
                    start,
                    16,
                    math.max(16.0, MediaQuery.paddingOf(context).bottom),
                  ),
                  child: mountedEditor,
                ),
        ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: top + 70,
          child: IgnorePointer(
            child: DecoratedBox(
              key: const ValueKey('phone-preferences-top-fade'),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    context.colors.bg,
                    context.colors.bg,
                    context.colors.bg.withValues(alpha: .9),
                    context.colors.bg.withValues(alpha: 0),
                  ],
                  stops: const [0, .52, .76, 1],
                ),
              ),
            ),
          ),
        ),
        Positioned(
          top: top,
          left: 14,
          right: 14,
          height: 48,
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (!showIndex)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 58),
                  child: Text(
                    editor == null ? tabs[tab]!.$1 : editorTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: context.type.heading.copyWith(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              Align(
                alignment: Alignment.centerLeft,
                child: AideaGlassSurface(
                  oval: true,
                  padding: const EdgeInsets.all(2),
                  child: AideaIconButton(
                    LucideIcons.chevronLeft,
                    tooltip: showIndex ? '返回对话' : '返回',
                    onPressed: saving
                        ? null
                        : showIndex
                        ? () => Navigator.pop(context)
                        : back,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget phoneOverview({
    required double top,
    required double bottom,
  }) => Builder(
    builder: (context) {
      final account = app.account;
      final user = account.signedIn ? account.user?.user : null;
      final name =
          user?.displayName() ?? (account.signedIn ? '账户与安全' : '登录 AIdea');
      final identity = user == null
          ? account.signedIn
                ? account.error ?? '账户信息未获取'
                : '账户与安全'
          : [
              if (user.phone?.isNotEmpty == true)
                user.phone!
              else if (user.email?.isNotEmpty == true)
                user.email!,
              '账号 ID ${user.id}',
            ].join(' · ');
      // Use the same selectable catalog as the model picker, not demo totals.
      final modelCount =
          s.catalog.length +
          s.customModels
              .where((m) => s.providers.any((p) => p.id == m.provider))
              .length;
      final enabledSkills = skills == null
          ? null
          : {
              travelSkill.name,
              for (final skill in skills!) skill.name,
            }.where((name) => !s.disabledSkills.contains(name)).length;
      Widget row(int index, {String? label, String? value}) =>
          AideaButtonListItem(
            label ?? tabs[index]!.$1,
            leading: AideaSettingIcon(
              tabs[index]!.$2,
              color: switch (index) {
                0 || 5 => context.colors.labelSecondary,
                1 || phoneAccessTab => const Color(0xff4c7bb5),
                3 || 9 => const Color(0xff8a64b0),
                4 || 8 => const Color(0xff3e8e6e),
                7 => const Color(0xffc9962b),
                _ => context.colors.accent,
              },
            ),
            value: value,
            chevron: true,
            onPressed: () => change(index),
          );
      Widget group(String title, List<Widget> rows) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 22, 8, 7),
            child: Text(
              title,
              style: context.type.caption.copyWith(
                fontWeight: FontWeight.w600,
                color: context.colors.labelTertiary,
              ),
            ),
          ),
          AideaGroupedSurface(children: rows),
        ],
      );
      return ListView(
        key: const ValueKey('phone-preferences-overview'),
        padding: EdgeInsets.fromLTRB(16, top, 16, bottom),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 14),
            child: Text(
              '设置',
              style: context.type.display.copyWith(fontSize: 32),
            ),
          ),
          if (app.keychain?.blockedKeys.isNotEmpty == true)
            _KeychainNotice(app),
          Tooltip(
            message: tabs[5]!.$1,
            child: AideaCard(
              elevated: false,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              onPressed: () => change(5),
              child: Row(
                spacing: 12,
                children: [
                  Container(
                    width: 46,
                    height: 46,
                    alignment: Alignment.center,
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [Color(0xfff08a5d), Color(0xffc4512a)],
                      ),
                    ),
                    child: user == null
                        ? const Icon(
                            LucideIcons.userRound,
                            size: 21,
                            color: Colors.white,
                          )
                        : Text(
                            name.characters.first,
                            style: context.type.body.copyWith(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.type.heading.copyWith(
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          identity,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.type.caption.copyWith(
                            color: context.colors.labelTertiary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    LucideIcons.chevronRight,
                    size: context.aidea.metrics.smallIcon,
                    color: context.colors.labelTertiary,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          AideaGroupedSurface(
            children: [
              row(
                6,
                value: !account.signedIn
                    ? '登录后查看'
                    : account.quota == null
                    ? '未获取'
                    : NumberFormat.decimalPattern().format(
                        account.quota!.total,
                      ),
              ),
            ],
          ),
          group('模型', [row(1, value: '$modelCount 个可用')]),
          group('Agent', [
            row(
              2,
              value:
                  '${toolLabels.keys.where((id) => toolMode(id) == ApprovalMode.ask).length} 个需确认',
            ),
            row(3, value: enabledSkills == null ? null : '$enabledSkills 个已启用'),
            row(
              4,
              value:
                  '${s.servers.where((server) => server.enabled).length} 个已启用',
            ),
          ]),
          const SizedBox(height: 12),
          if (_phoneAccess case final access?)
            ValueListenableBuilder(
              valueListenable: access.overview,
              builder: (context, view, _) => AideaGroupedSurface(
                children: [
                  row(
                    phoneAccessTab,
                    value: view.available ? '${view.devices.length} 台' : null,
                  ),
                ],
              ),
            )
          else
            AideaGroupedSurface(children: [row(phoneAccessTab)]),
          group('通用', [
            ...appearanceRows(inline: true),
            row(0, label: '对话与默认设置'),
          ]),
          group('开发者', [row(7)]),
          group('系统', [row(8)]),
          const SizedBox(height: 12),
          AideaGroupedSurface(
            children: [row(9, label: '关于 AIdea', value: account.api.version)],
          ),
          if (account.signedIn) ...[
            const SizedBox(height: 24),
            AideaCard(
              elevated: false,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
              onPressed: () => guard(context, () async {
                final epoch = account.sessionEpoch;
                if (await _confirmLogout(context) &&
                    context.mounted &&
                    epoch == account.sessionEpoch) {
                  await account.logout();
                }
              }),
              child: Text(
                '退出登录',
                textAlign: TextAlign.center,
                style: context.type.control.copyWith(
                  color: context.colors.critical,
                ),
              ),
            ),
          ],
        ],
      );
    },
  );

  List<Widget> get pages => switch (tab) {
    0 => general(s.selectionSnapshot),
    1 => models(s.selectionSnapshot, s.providerSnapshot),
    2 => tools(),
    3 => skillPage(),
    4 => mcp(),
    phoneAccessTab => [_phoneAccessPage()],
    _ => [
      _AccountSettings(
        app,
        tab,
        () => change(1),
        onUsage: () => change(6),
        key: ValueKey((tab, app.account.signedIn, app.account.user?.user.id)),
      ),
    ],
  };

  Widget _phoneAccessPage() {
    final access = _phoneAccess;
    final client = app.capabilities.mobile;
    final host = app.phoneAccessHost;
    if (access == null && !client && host != null) {
      return _DesktopPhoneAccessPage(key: ObjectKey(host), host: host);
    }
    return _PhoneAccessPreferences(
      key: _phoneAccessPageKey,
      client: client,
      access: access,
    );
  }

  Widget directory() => context.aidea.touch
      ? AideaButtonListItem(
          '应用工作区',
          subtitle: workspace == null ? '未就绪' : '仅可访问应用沙箱',
        )
      : AideaButtonListItem(
          '默认工作区',
          leading: AideaSettingIcon(
            LucideIcons.folder,
            color: context.colors.blue,
          ),
          subtitle: s.workspace == null ? '选择文件夹' : displayPath(s.workspace!),
          chevron: true,
          onPressed: () => guard(context, () async {
            final path = await choose();
            if (path != null && mounted) {
              await app.useWorkspace(null, path);
              if (mounted) {
                scan();
              }
            }
          }),
        );
  Widget control(
    String label, {
    Widget? leading,
    String? subtitle,
    required Widget trailing,
  }) {
    if (!context.aidea.touch) {
      return AideaButtonListItem(
        label,
        leading: leading,
        subtitle: subtitle,
        trailing: trailing,
      );
    }
    return Padding(
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Text(label, style: context.type.control),
          if (subtitle != null) Text(subtitle, style: context.type.caption),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: trailing,
          ),
        ],
      ),
    );
  }

  List<Widget> appearanceRows({bool inline = false}) {
    Widget choice(String label, IconData icon, Widget trailing) => inline
        ? LayoutBuilder(
            builder: (context, box) => AideaButtonListItem(
              label,
              leading: AideaSettingIcon(
                icon,
                color: context.colors.labelSecondary,
              ),
              trailing: SizedBox(
                // Reserve a readable two-character label beside the icon.
                width: math.max(100.0, box.maxWidth - 132),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: trailing,
                ),
              ),
            ),
          )
        : control(label, trailing: trailing);
    return [
      choice(
        '外观',
        LucideIcons.sun,
        AideaSegmentedControl(
          size: context.aidea.touch ? AideaSize.small : AideaSize.regular,
          style: AideaSegmentStyle.flat,
          items: const {
            Appearance.system: '跟随系统',
            Appearance.light: '浅色',
            Appearance.dark: '深色',
          },
          value: s.appearance,
          onChanged: (v) => guard(context, () => s.save(appearance: v)),
        ),
      ),
      AideaButtonListItem(
        '降低透明度',
        leading: inline
            ? AideaSettingIcon(
                LucideIcons.layers,
                color: context.colors.labelSecondary,
              )
            : null,
        trailing: AideaSwitch(
          value: s.reducedTransparency,
          onChanged: (v) =>
              guard(context, () => s.save(reducedTransparency: v)),
        ),
      ),
      choice(
        '语言',
        LucideIcons.languages,
        AideaSegmentedControl(
          size: context.aidea.touch ? AideaSize.small : AideaSize.regular,
          style: AideaSegmentStyle.flat,
          items: const {
            LanguagePreference.system: '跟随系统',
            LanguagePreference.chinese: '简体中文',
            LanguagePreference.english: '英语',
          },
          value: s.language,
          onChanged: (v) => guard(context, () => s.save(language: v)),
        ),
      ),
    ];
  }

  Widget note(String text) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 6),
    child: Text(
      text,
      style: context.type.caption.copyWith(
        color: context.colors.labelTertiary,
        height: 1.6,
      ),
    ),
  );

  List<Widget> general(String selection) => [
    AideaGroupedSurface(
      children: [
        ...appearanceRows(),
        if (!context.aidea.touch)
          AideaButtonListItem(
            '发送键',
            trailing: AideaSegmentedControl(
              items: const {false: 'Enter', true: '⌘ Enter'},
              value: s.modifierSend,
              onChanged: (v) => guard(context, () => s.save(modifierSend: v)),
            ),
          ),
        AideaButtonListItem(
          '显示思考过程',
          trailing: AideaSwitch(
            value: s.showThinking,
            onChanged: (v) => guard(context, () => s.save(showThinking: v)),
          ),
        ),
        AideaButtonListItem(
          '任务完成通知',
          subtitle: '在应用内提醒',
          trailing: AideaSwitch(
            value: s.completionAlerts,
            onChanged: (v) => guard(context, () => s.save(completionAlerts: v)),
          ),
        ),
        AideaButtonListItem(
          '对外操作始终需确认',
          leading: const Icon(LucideIcons.lock),
          subtitle: '日历和邮件 · 查看工具与审批',
          chevron: true,
          onPressed: () => change(2),
        ),
      ],
    ),
    AideaSection(
      title: '新对话',
      child: AideaGroupedSurface(
        children: [
          control(
            '默认模型',
            leading: AideaSettingIcon(
              LucideIcons.sparkles,
              color: context.colors.purple,
            ),
            trailing: _Models(app, null, () => change(1)),
          ),
          if (s.profile(s.model) case final profile
              when profile.levels.isNotEmpty)
            control(
              '思考级别',
              leading: AideaSettingIcon(
                LucideIcons.gauge,
                color: context.colors.accentFill,
              ),
              trailing: profile.fixedOn
                  ? Text(profile.defaultLevel.label)
                  : AideaSegmentedControl(
                      style: AideaSegmentStyle.flat,
                      items: {for (final v in profile.levels) v.slot: v.label},
                      value: s.thinking,
                      onChanged: (v) => guard(
                        context,
                        () => s.save(thinking: v, expectedSelection: selection),
                      ),
                    ),
            ),
          directory(),
        ],
      ),
    ),
  ];
  Future<void> refresh() => guard(context, () async {
    setState(() => refreshing = true);
    try {
      await app.models.refreshCatalog();
    } finally {
      if (mounted) setState(() => refreshing = false);
    }
  });
  Widget serverSwitch(McpServer server) {
    final version = s.connectionVersion(server.id);
    final snapshot = server.snapshot;
    return AideaSwitch(
      value: server.enabled,
      onChanged: (v) => guard(
        context,
        () => app.capabilities.put(
          server.toggle(v),
          expectedVersion: version,
          expectedSnapshot: snapshot,
        ),
      ),
    );
  }

  bool cleanupFailed = false;
  Widget cleanupNotice() => AideaCard(
    child: Row(
      children: [
        Expanded(
          child: Text(
            cleanupFailed
                ? '配置已生效，旧凭据仍未清理，请检查钥匙串后重试'
                : '配置已生效，旧凭据尚未清理。解锁后可重试，启动时也会自动重试。',
          ),
        ),
        AideaButton(
          '清理旧凭据',
          onPressed: () => guard(context, () async {
            await app.capabilities.retryCleanup(interactive: true);
            if (mounted) setState(() => cleanupFailed = s.cleanupPending);
          }),
        ),
      ],
    ),
  );

  List<Widget> models(String selection, String providers) => [
    if (s.cleanupPending) cleanupNotice(),
    if (app.localAcp case final host?) _LocalAcpSettings(host),
    AideaGroupedSurface(
      children: [
        control(
          '默认模型',
          subtitle: '新对话使用',
          leading: AideaSettingIcon(
            LucideIcons.star,
            color: context.colors.accentFill,
          ),
          trailing: _Models(app, null, editProvider),
        ),
      ],
    ),
    AideaSection(
      title: 'AIdea 官方',
      trailing: AideaButton('刷新', loading: refreshing, onPressed: refresh),
      child: AideaGroupedSurface(
        children: [
          if (!app.account.signedIn)
            AideaButtonListItem(
              '登录 AIdea',
              leading: AideaSettingIcon(
                LucideIcons.userRound,
                color: context.colors.blue,
              ),
              chevron: true,
              onPressed: () => showAccount(context, app, () => change(1)),
            ),
          for (final m in s.catalog) modelRow(m, selection, providers),
        ],
      ),
    ),
    AideaSection(
      title: '自配服务商',
      trailing: AideaButton('添加服务商', onPressed: () => editProvider()),
      child: Column(
        spacing: gap,
        children: [
          for (final p in s.providers)
            AideaGroupedSurface(
              children: [
                AideaButtonListItem(
                  p.displayName ?? p.id,
                  leading: AideaProviderMark(provider(p.id)),
                  subtitle:
                      '${p.baseUrl} · 已启用 ${s.customModels.where((m) => m.provider == p.id).length} 个模型',
                  chevron: true,
                  onPressed: () => editProvider(p),
                ),
                for (final m in s.customModels.where((m) => m.provider == p.id))
                  modelRow(m, selection, providers),
              ],
            ),
        ],
      ),
    ),
  ];
  Widget modelRow(ModelDescriptor m, String selection, String providers) =>
      AideaButtonListItem(
        m.name ?? m.id,
        leading: AideaProviderMark(modelMark(m)),
        subtitle: [
          if (m.supportVision) '视觉',
          if (m.reasoning.supportsTools) '工具',
          if (m.reasoning.levels.length > 1) '思考',
        ].join(' · '),
        checked: s.model?.id == m.id && s.model?.provider == m.provider,
        onPressed: () => guard(context, () async {
          final current = s.model;
          final profile = s.profile(current);
          final before = profile.choice(s.thinking);
          await s.save(
            model: m,
            expectedSelection: selection,
            expectedProviders: providers,
          );
          if (mounted &&
              current != null &&
              (current.provider != m.provider || current.id != m.id)) {
            _modelHint(hud, m, before, m.reasoning.choice(s.thinking));
          }
        }),
      );
  void editProvider([ModelProviderConfig? provider]) =>
      setState(() => editor = _Editor(this, provider: provider));
  ApprovalMode toolMode(String name) => _desktopTool(context, name)
      ? ApprovalMode.deny
      : app.capabilities.modeFor(name);

  List<Widget> tools() => [
    note('Agent 完成任务时可以使用的能力。每个工具都能单独设为「自动」「需确认」或「停用」。'),
    AideaGroupedSurface(
      children: [
        directory(),
        control(
          '审批策略',
          leading: AideaSettingIcon(
            LucideIcons.shieldCheck,
            color: context.colors.positive,
          ),
          trailing: AideaSegmentedControl(
            size: context.aidea.touch ? AideaSize.small : AideaSize.regular,
            style: AideaSegmentStyle.flat,
            items: const {
              ApprovalMode.ask: '询问',
              ApprovalMode.auto: '自动',
              ApprovalMode.deny: '只读',
            },
            value: s.approval,
            onChanged: (v) => guard(context, () async {
              if (v == ApprovalMode.auto &&
                  await showAideaDialog(
                        context,
                        title: '自动批准操作？',
                        message: context.aidea.touch
                            ? '工具可能修改应用工作区内的文件。'
                            : '仅对可信工作区启用。工具可能修改文件或执行命令。',
                      ) !=
                      true) {
                return;
              }
              await s.save(approval: v);
            }),
          ),
        ),
      ],
    ),
    Wrap(
      spacing: gap,
      children: [
        for (final mode in ApprovalMode.values)
          Text(
            '${mode.label} · ${toolLabels.keys.where((id) => toolMode(id) == mode).length}',
            style: context.type.caption.copyWith(
              color: mode == ApprovalMode.ask ? context.colors.accent : null,
            ),
          ),
      ],
    ),
    for (final group in [
      ('获取信息', readTools),
      (
        context.aidea.touch ? '在此设备上操作' : '在这台电脑上操作',
        builtInTools.difference(readTools),
      ),
      ('对外操作', {'calendar', 'mail'}),
    ]) ...[
      AideaSection(
        title: group.$1,
        child: AideaGroupedSurface(
          children: [
            for (final name in group.$2)
              AideaButtonListItem(
                toolLabels[name]!.$1,
                subtitle: _desktopTool(context, name)
                    ? '仅桌面端可用'
                    : toolLabels[name]!.$2,
                leading: Tooltip(
                  message: name,
                  child: AideaSettingIcon(
                    _toolIcon(name),
                    color: toolMode(name) == ApprovalMode.deny
                        ? context.colors.labelTertiary
                        : switch (name) {
                            'read_file' ||
                            'glob_files' => AideaColors.starterReport,
                            'list_dir' ||
                            'calendar' => AideaColors.starterTravel,
                            'search_text' ||
                            'ask_user' => AideaColors.starterCompare,
                            'delete_file' => context.colors.critical,
                            'mail' => context.colors.blue,
                            _ => context.colors.accent,
                          },
                  ),
                ),
                trailing: _modeButton(
                  toolMode(name),
                  _desktopTool(context, name) ||
                          requiresConfirmation(name) ||
                          s.approval == ApprovalMode.deny &&
                              !readTools.contains(name)
                      ? null
                      : (v) => guard(context, () async {
                          if (v == ApprovalMode.auto &&
                              !readTools.contains(name) &&
                              await showAideaDialog(
                                    context,
                                    title: '自动执行该操作？',
                                    message: toolLabels[name]!.$2,
                                  ) !=
                                  true) {
                            return;
                          }
                          await app.capabilities.changeMode(name, v);
                        }),
                ),
              ),
          ],
        ),
      ),
      note(
        group.$2 == readTools
            ? '读取类工具不会修改文件；访问范围仍受工作区权限限制。'
            : group.$1 == '对外操作'
            ? '写日历、发邮件等对外操作始终需要你确认。'
            : context.aidea.touch
            ? '仅可操作应用工作区内的文件，本地命令仅桌面端可用。'
            : '写入、删除和执行命令默认需确认，仅对可信工作区开启自动执行。',
      ),
    ],
    AideaSection(
      title: '审批方式',
      child: AideaGroupedSurface(
        children: [
          AideaButtonListItem(
            '批准时可选“同类操作不再询问”',
            subtitle: '只对当前对话有效，不会改变上面的设置',
            trailing: AideaSwitch(
              value: s.offerSessionApproval,
              onChanged: (v) =>
                  guard(context, () => s.save(offerSessionApproval: v)),
            ),
          ),
          AideaButtonListItem(
            '长内容默认折叠',
            subtitle: '写文件、长命令在确认卡里只显示摘要，可展开查看全文',
            trailing: AideaSwitch(
              value: s.foldApprovalContent,
              onChanged: (v) =>
                  guard(context, () => s.save(foldApprovalContent: v)),
            ),
          ),
        ],
      ),
    ),
  ];
  Widget workspaceContext() {
    final scanning = tab == 3;
    final path = scanning ? skillWorkspace : workspace;
    return context.aidea.touch
        ? directory()
        : AideaGroupedSurface(
            children: [
              directory(),
              AideaButtonListItem(
                '当前会话工作区',
                leading: AideaSettingIcon(
                  LucideIcons.folderOpen,
                  color: context.colors.blue,
                ),
                subtitle: widget.workspace != null && widget.managedChat
                    ? '独立 Chat 空间'
                    : widget.workspace == null
                    ? '无'
                    : displayPath(widget.workspace!),
              ),
              AideaButtonListItem(
                scanning ? '扫描工作区' : '探测工作区',
                leading: AideaSettingIcon(
                  scanning ? LucideIcons.scanSearch : LucideIcons.server,
                  color: context.colors.purple,
                ),
                subtitle: path == null
                    ? '未选择'
                    : !scanning &&
                          widget.workspace != null &&
                          widget.managedChat
                    ? '独立 Chat 空间'
                    : displayPath(path),
              ),
            ],
          );
  }

  void newSkill([SkillInfo? skill, String template = '周报']) =>
      guard(context, () async {
        final path = skillWorkspace;
        if (path == null) throw StateError('请先选择工作区');
        String? content;
        if (skill?.path == travelSource) {
          content = travelSkill.markdown;
        } else if (skill != null) {
          final file = File(skill.path);
          if (await file.length() > 65536) throw StateError('Skill 内容过长');
          content = await file.readAsString();
        }
        if (!mounted || path != skillWorkspace) return;
        setState(
          () => editor = _SkillEditor(
            this,
            Directory(path),
            skill,
            content,
            template,
          ),
        );
      });
  List<Widget> skillPage() => [
    note('Skill 是一套可复用的做事方法：说到触发说法时，Agent 会按写好的步骤、用指定的工具完成任务。'),
    if (!context.aidea.touch) workspaceContext(),
    if (!context.aidea.touch)
      AideaSection(
        title: 'Skill 目录',
        trailing: AideaButton(
          '添加目录',
          onPressed: () => guard(context, () async {
            final path = await choose();
            if (path != null) {
              await s.save(
                skillDirectories: {...s.skillDirectories, path}.toList(),
              );
              if (mounted) scan();
            }
          }),
        ),
        child: Column(
          children: [
            for (final path in s.skillDirectories)
              AideaButtonListItem(
                displayPath(path),
                trailing: AideaIconButton(
                  LucideIcons.circleMinus,
                  tooltip: '移除目录',
                  onPressed: () => guard(context, () async {
                    await s.save(
                      skillDirectories: s.skillDirectories..remove(path),
                    );
                    if (mounted) scan();
                  }),
                ),
              ),
          ],
        ),
      ),
    AideaSection(
      title: '已发现',
      trailing: AideaButton('重新扫描', onPressed: scan),
      child: AideaGroupedSurface(
        children: [
          if (skills == null)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                skillWorkspace == null ? '应用工作区未就绪，请稍后重试' : '正在扫描可用 Skill',
                style: context.type.caption,
              ),
            ),
          if (skills != null &&
              !skills!.any((item) => item.name == travelSkill.name))
            AideaButtonListItem(
              '旅行规划',
              leading: const AideaSettingIcon(
                LucideIcons.map,
                color: AideaColors.starterTravel,
              ),
              chevron: true,
              subtitle: '内置 · 只读 · 按同行人、预算与步行限制排行程，生成行程单',
              onPressed: () => newSkill((
                name: travelSkill.name,
                path: travelSource,
                description: travelSkill.triggers.join('、'),
                enabled: !s.disabledSkills.contains(travelSkill.name),
              )),
              trailing: AideaSwitch(
                value: !s.disabledSkills.contains(travelSkill.name),
                onChanged: (v) => guard(
                  context,
                  () => app.capabilities.enableSkill(travelSkill.name, v),
                ),
              ),
            ),
          for (final skill in skills ?? <SkillInfo>[])
            AideaButtonListItem(
              skill.name,
              leading: AideaSettingIcon(
                LucideIcons.bookOpen,
                color: s.disabledSkills.contains(skill.name)
                    ? context.colors.labelTertiary
                    : AideaColors.starterCompare,
              ),
              subtitle: skill.description,
              chevron: true,
              onPressed: () => newSkill(skill),
              trailing: AideaSwitch(
                value: !s.disabledSkills.contains(skill.name),
                onChanged: (v) => guard(
                  context,
                  () => app.capabilities.enableSkill(skill.name, v),
                ),
              ),
            ),
        ],
      ),
    ),
    Align(
      alignment: Alignment.centerLeft,
      child: AideaButton(
        '新建 Skill',
        leading: const Icon(LucideIcons.plus),
        onPressed: () => newSkill(),
      ),
    ),
    note('内置 Skill 可以停用，不能直接修改；复制一份后可编辑。执行方式沿用「工具与审批」。'),
    AideaSection(
      title: '从模板新建',
      child: AideaGroupedSurface(
        children: [
          for (final entry in _skillTemplates.entries)
            AideaButtonListItem(
              entry.key == '空白'
                  ? '空白 Skill'
                  : entry.key == '旅行规划'
                  ? '旅行规划模板'
                  : entry.key,
              subtitle: entry.key == '空白'
                  ? '从零写一个做事方法'
                  : entry.value.description,
              leading: AideaSettingIcon(switch (entry.key) {
                '读论文' => LucideIcons.bookOpen,
                '整理合同' => LucideIcons.fileText,
                '每日简报' => LucideIcons.clock,
                '旅行规划' => LucideIcons.map,
                '周报' => LucideIcons.calendar,
                _ => LucideIcons.plus,
              }, color: context.colors.blue),
              chevron: true,
              onPressed: () => newSkill(null, entry.key),
            ),
        ],
      ),
    ),
  ];
  Future<void> probe(McpServer server) => guard(context, () async {
    final dir = workspace;
    if (dir == null) throw StateError('请先选择工作区');
    final request = ++sequence;
    final startScope = probeScopes[server.id];
    setState(() {
      testing[server.id] = request;
    });
    bool current() =>
        mounted &&
        testing[server.id] == request &&
        probeScopes[server.id] == startScope;
    try {
      await app.capabilities.probeSaved(Directory(dir), server);
    } catch (_) {
      if (current()) rethrow;
    } finally {
      if (current()) setState(() => testing.remove(server.id));
    }
  });
  void editServer([McpServer? server]) => setState(
    () => editor = _Editor(
      this,
      mcp: true,
      server: server,
      workspace: workspace,
      filesystemDirectory: widget.managedChat
          ? app.capabilities.desktopDefaultWorkspace?.path
          : workspace,
    ),
  );

  List<Widget> mcp() => [
    note('MCP 服务器给 Agent 接入更多工具，比如 GitHub 和 Notion。接入的工具同样遵守「工具与审批」。'),
    if (s.cleanupPending) cleanupNotice(),
    if (!context.aidea.touch) workspaceContext(),
    if (s.servers.isEmpty)
      AideaCard(
        elevated: false,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            spacing: gap,
            children: [
              Icon(LucideIcons.server, color: context.colors.labelTertiary),
              Text('还没有 MCP 服务器', style: context.type.control),
              Text('添加远程服务后，连接并读取可用工具', style: context.type.caption),
            ],
          ),
        ),
      ),
    for (final server in s.servers)
      AideaCard(
        elevated: false,
        child: Column(
          spacing: gap,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const AideaSettingIcon(
                  LucideIcons.server,
                  color: AideaColors.starterTravel,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    server.id,
                    style: context.type.heading,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (context.aidea.touch && server.type == McpType.stdio)
                  const Text('仅桌面端')
                else
                  serverSwitch(server),
              ],
            ),
            if (!(context.aidea.touch && server.type == McpType.stdio)) ...[
              FutureBuilder<bool>(
                key: ValueKey(probeScopes[server.id]),
                future: server.enabled && server.secretEnv.isNotEmpty
                    ? app.capabilities.needsLogin(server)
                    : null,
                builder: (_, snapshot) => Text(
                  !server.enabled
                      ? '已停用'
                      : snapshot.hasError
                      ? '无法读取凭据'
                      : s.loginRequired(server.id) || snapshot.data == true
                      ? '需要登录'
                      : resultFor(server)?.state == ProbeState.online
                      ? '已连接'
                      : resultFor(server)?.state == ProbeState.failed ||
                            workspace != null &&
                                app.capabilities.serverFailed(
                                  Directory(workspace!),
                                  server,
                                )
                      ? '连接失败'
                      : '待连接',
                  style: context.type.caption,
                ),
              ),
              Wrap(
                spacing: gap,
                children: [
                  AideaButton(
                    s.loginRequired(server.id) ? '重新授权' : '编辑',
                    role: AideaButtonRole.secondary,
                    onPressed: testing.containsKey(server.id)
                        ? null
                        : () => editServer(server),
                  ),
                  AideaButton(
                    '探测测试',
                    loading: testing.containsKey(server.id),
                    onPressed: server.enabled ? () => probe(server) : null,
                  ),
                ],
              ),
              if (resultFor(server) case final result? when server.enabled) ...[
                Text(
                  result.state == ProbeState.online
                      ? '连接成功 · ${result.tools.length} 个工具'
                      : result.state == ProbeState.unauthorized
                      ? '凭据失效，请重新授权'
                      : '连接失败，请检查地址和网络',
                ),
                for (final tool in result.tools) ...[
                  Text(_mcpLabel(tool.name), style: context.type.control),
                  Text(tool.description),
                ],
              ],
            ],
          ],
        ),
      ),
    Align(
      alignment: Alignment.centerLeft,
      child: AideaButton(
        '添加 MCP 服务器',
        leading: const Icon(LucideIcons.plus),
        onPressed: editServer,
      ),
    ),
    note(
      context.aidea.touch
          ? _remoteOnly
          : '本机服务器只能访问已授权的文件夹；远程服务器通过 HTTP 连接。凭据只保存在这台设备上。',
    ),
  ];
}

String _mcpLabel(String name) =>
    toolLabels[name]?.$1 ??
    switch (name) {
      'list_repositories' => '列出仓库',
      'create_issue' => '创建议题',
      'list_issues' => '列出议题',
      'search_repositories' => '搜索仓库',
      'get_file_contents' => '读取文件内容',
      'list_directory' => '浏览目录',
      _ => name,
    };

IconData _toolIcon(String name) => switch (name) {
  'read_file' => LucideIcons.fileText,
  'list_dir' => LucideIcons.folder,
  'search_text' => LucideIcons.search,
  'glob_files' => LucideIcons.files,
  'ask_user' => LucideIcons.messageCircle,
  'write_file' => LucideIcons.filePlus,
  'edit_file' => LucideIcons.filePen,
  'delete_file' => LucideIcons.trash2,
  'calendar' => LucideIcons.calendar,
  'mail' => LucideIcons.mail,
  _ => LucideIcons.terminal,
};

/// The composer's tool panel. Switches persist `disabledTools`; execution
/// modes stay in Settings, so the panel only marks tools that ask first.
Widget toolsPanel(
  BuildContext context,
  V3AppServices app,
  ModelDescriptor? model, {
  VoidCallback? onSettings,
}) {
  final s = app.settings;
  return ListenableBuilder(
    listenable: s,
    builder: (context, _) => AideaToolsPanel(
      tools: [
        for (final name
            in s.approval == ApprovalMode.deny
                ? readTools
                : builtInTools.difference(app.capabilities.unsupportedTools))
          AideaToolOption(
            name,
            toolLabels[name]?.$1 ?? name,
            description: toolLabels[name]?.$2 ?? '',
            icon: _toolIcon(name),
            enabled: !s.disabledTools.contains(name),
            confirms: app.capabilities.asksFirst(name),
          ),
      ],
      unavailable: s.profile(model).supportsTools
          ? null
          : '${model?.name ?? '当前模型'} 不支持工具调用，换个模型即可使用',
      onChanged: (tool, on) => guard(
        context,
        () => s.save(
          disabledTools: on
              ? (s.disabledTools..remove(tool.id))
              : (s.disabledTools..add(tool.id)),
        ),
      ),
      onSettings: onSettings,
    ),
  );
}

Widget _modeButton(ApprovalMode mode, ValueChanged<ApprovalMode>? change) =>
    Builder(
      builder: (anchor) => DecoratedBox(
        decoration: BoxDecoration(
          color: mode == ApprovalMode.ask
              ? anchor.colors.accentTint
              : anchor.colors.fill,
          borderRadius: anchor.aidea.radii.pill,
        ),
        child: AideaButton(
          mode.label,
          role: mode == ApprovalMode.ask
              ? AideaButtonRole.text
              : AideaButtonRole.secondary,
          size: AideaSize.small,
          trailing: Icon(
            change == null ? LucideIcons.lock : LucideIcons.chevronDown,
            size: 13,
            color: mode == ApprovalMode.ask ? anchor.colors.accent : null,
          ),
          onPressed: change == null
              ? null
              : () async {
                  final picked = await showAideaMenu<ApprovalMode>(
                    anchor,
                    width: 158,
                    alignRight: true,
                    items: [
                      for (final v in ApprovalMode.values)
                        AideaMenuEntry(
                          v.label,
                          value: v,
                          checked: mode == v,
                          icon: switch (v) {
                            ApprovalMode.ask => LucideIcons.shieldCheck,
                            ApprovalMode.auto => LucideIcons.sparkles,
                            ApprovalMode.deny => LucideIcons.circleMinus,
                          },
                        ),
                    ],
                  );
                  if (anchor.mounted && picked != null && mode != picked) {
                    change(picked);
                  }
                },
        ),
      ),
    );
