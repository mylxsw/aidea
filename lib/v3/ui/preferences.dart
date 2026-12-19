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
  const _Models(this.app, this.session, this.manage, {this.switching = false});
  final bool switching;
  final V3AppServices app;
  final SessionInfo? session;
  final VoidCallback manage;
  @override
  Widget build(BuildContext context) {
    final s = app.settings;
    final current = session?.model ?? s.model;
    final selection = s.selectionSnapshot;
    final providers = s.providerSnapshot;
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
    final before = profile.choice(session?.thinking ?? s.thinking);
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
          if (session == null) {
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

/// Called by the touch shell after closing the drawer.
Future<void> showTouchPreferences(
  BuildContext context,
  V3AppServices app,
  int tab,
  String? workspace,
) {
  app.settings.refresh();
  // A phone shows the panel full-bleed and keeps its content inside the safe
  // area, so the surface does not stop short of the screen edges.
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
            radius: BorderRadius.circular(
              compact ? 0 : context.aidea.radii.sheet,
            ),
            child: compact
                ? SafeArea(child: _Preferences(app, tab, workspace))
                : _Preferences(app, tab, workspace),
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
  const _Preferences(this.app, this.tab, this.workspace);
  final V3AppServices app;
  final int tab;
  final String? workspace;
  @override
  State<_Preferences> createState() => _PreferencesState();
}

class _PreferencesState extends State<_Preferences> {
  final hud = AideaHudController();
  late int tab = widget.tab;
  late bool overview = widget.tab == 0;

  void back() {
    if (saving) return;
    if (editor != null) {
      finishEditor();
    } else {
      setState(() => overview = true);
    }
  }

  V3AppServices get app => widget.app;
  V3SettingsStore get s => app.settings;
  String? get workspace => widget.workspace ?? s.workspace;
  static const tabs = <int, (String, IconData)>{
    5: ('账户与安全', LucideIcons.userRound),
    6: ('智慧果与邀请', LucideIcons.gift),
    1: ('模型与服务商', LucideIcons.network),
    2: ('工具与审批', LucideIcons.wrench),
    3: ('Skills', LucideIcons.sparkles),
    4: ('MCP 服务器', LucideIcons.server),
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
    final dir = workspace;
    if (dir == null) return;
    final list = await app.capabilities.scan(Directory(dir));
    if (mounted && workspace == dir) setState(() => skills = list);
  });
  Widget? editor;
  bool saving = false;
  void finishEditor() {
    if (!mounted) return;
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
      return AideaHudOverlay(
        controller: hud,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Text(
                    compact && !showIndex && editor == null
                        ? tabs[tab]!.$1
                        : '设置',
                    style: context.type.heading.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: compact && !showIndex
                        ? AideaIconButton(
                            LucideIcons.chevronLeft,
                            tooltip: '返回',
                            onPressed: back,
                          )
                        : AideaIconButton.close(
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
                        child: ListView(
                          padding: const EdgeInsets.fromLTRB(10, 4, 10, 12),
                          children: [
                            for (final t in tabs.entries)
                              AideaNavItem(
                                t.value.$1,
                                icon: t.value.$2,
                                iconColor: switch (t.key) {
                                  0 || 5 => context.colors.labelSecondary,
                                  3 || 9 => context.colors.purple,
                                  1 => context.colors.blue,
                                  4 || 8 => context.colors.positive,
                                  7 => const Color(0xffc9962b),
                                  _ => context.colors.accentFill,
                                },
                                selected: !compact && tab == t.key,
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
                                child: editor,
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
  List<Widget> get pages => switch (tab) {
    0 => general(s.selectionSnapshot),
    1 => models(s.selectionSnapshot, s.providerSnapshot),
    2 => tools(),
    3 => skillPage(),
    4 => mcp(),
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
            if (path != null) {
              await s.save(workspace: path);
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

  List<Widget> general(String selection) => [
    AideaGroupedSurface(
      children: [
        control(
          '外观',
          leading: AideaSettingIcon(
            LucideIcons.sun,
            color: context.colors.accentFill,
          ),
          trailing: AideaSegmentedControl(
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
          leading: AideaSettingIcon(
            LucideIcons.layers,
            color: context.colors.purple,
          ),
          trailing: AideaSwitch(
            value: s.reducedTransparency,
            onChanged: (v) =>
                guard(context, () => s.save(reducedTransparency: v)),
          ),
        ),
        control(
          '语言',
          subtitle: '当前界面仅提供简体中文',
          trailing: AideaSegmentedControl(
            size: context.aidea.touch ? AideaSize.small : AideaSize.regular,
            style: AideaSegmentStyle.flat,
            items: const {
              LanguagePreference.system: '跟随系统',
              LanguagePreference.chinese: '简体中文',
              LanguagePreference.english: 'English',
            },
            value: s.language,
            onChanged: (v) => guard(context, () => s.save(language: v)),
          ),
        ),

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
    ])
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
                    color: readTools.contains(name)
                        ? context.colors.blue
                        : context.colors.accentFill,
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
  Widget workspaceContext() => context.aidea.touch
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
              subtitle: widget.workspace == null
                  ? '无'
                  : displayPath(widget.workspace!),
            ),
            AideaButtonListItem(
              tab == 3 ? '扫描工作区' : '探测工作区',
              leading: AideaSettingIcon(
                tab == 3 ? LucideIcons.scanSearch : LucideIcons.server,
                color: context.colors.purple,
              ),
              subtitle: workspace == null ? '未选择' : displayPath(workspace!),
            ),
          ],
        );
  void newSkill([SkillInfo? skill, String template = '周报']) =>
      guard(context, () async {
        final path = workspace;
        if (path == null) throw StateError('请先选择工作区');
        String? content;
        if (skill?.path == travelSource) {
          content = travelSkill.markdown;
        } else if (skill != null) {
          final file = File(skill.path);
          if (await file.length() > 65536) throw StateError('Skill 内容过长');
          content = await file.readAsString();
        }
        if (!mounted || path != workspace) return;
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
    Align(
      alignment: Alignment.centerRight,
      child: AideaButton('新建 Skill', onPressed: () => newSkill()),
    ),
    workspaceContext(),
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
      child: Column(
        spacing: gap,
        children: [
          if (skills != null &&
              !skills!.any((item) => item.name == travelSkill.name))
            AideaButtonListItem(
              '旅行规划',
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
            Column(
              children: [
                AideaCapabilityCard(
                  skill.name,
                  enabled: !s.disabledSkills.contains(skill.name),
                  tags: [
                    p.isWithin(workspace ?? '', skill.path) ? '工作区' : '外部目录',
                    skill.description,
                  ],
                  onChanged: (v) => guard(
                    context,
                    () => app.capabilities.enableSkill(skill.name, v),
                  ),
                ),
                AideaButtonListItem(
                  '查看 Skill',
                  chevron: true,
                  onPressed: () => newSkill(skill),
                ),
              ],
            ),
        ],
      ),
    ),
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
    () =>
        editor = _Editor(this, mcp: true, server: server, workspace: workspace),
  );

  List<Widget> mcp() => [
    if (s.cleanupPending) cleanupNotice(),
    workspaceContext(),
    if (context.aidea.touch) const Text(_remoteOnly),
    Align(
      alignment: Alignment.centerRight,
      child: AideaButton('添加服务器', onPressed: editServer),
    ),
    for (final server in s.servers)
      AideaCard(
        child: Column(
          spacing: gap,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(server.id, style: context.type.heading)),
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
Widget toolRows(
  BuildContext context,
  V3SettingsStore s,
  Iterable<String> tools,
) => AideaGroupedSurface(
  children: [
    for (final name in tools)
      AideaButtonListItem(
        toolLabels[name]?.$1 ?? name,
        leading: AideaSettingIcon(
          _toolIcon(name),
          color: readTools.contains(name)
              ? context.colors.blue
              : context.colors.accentFill,
        ),
        trailing: AideaSwitch(
          value: !s.disabledTools.contains(name),
          onChanged: (v) => guard(
            context,
            () => s.save(
              disabledTools: v
                  ? (s.disabledTools..remove(name))
                  : (s.disabledTools..add(name)),
            ),
          ),
        ),
      ),
  ],
);
Widget _modeButton(ApprovalMode mode, ValueChanged<ApprovalMode>? change) =>
    Builder(
      builder: (anchor) => AideaButton(
        mode.label,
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
    );
