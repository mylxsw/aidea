part of 'desktop.dart';

class _Editor extends StatefulWidget {
  _Editor(
    this.host, {
    this.provider,
    this.server,
    this.mcp = false,
    this.workspace,
    this.filesystemDirectory,
  }) : super(key: UniqueKey());
  final _PreferencesState host;
  V3AppServices get app => host.app;
  final ModelProviderConfig? provider;
  final McpServer? server;
  final bool mcp;
  final String? workspace;
  final String? filesystemDirectory;
  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> {
  V3AppServices get app => widget.app;
  V3SettingsStore get s => app.settings;
  late final old = widget.provider;
  late final server = widget.server;
  late final String initialVersion, initialProviders, initialSelection;
  late final ModelDescriptor? initialModel;
  bool pickedDefault = false;
  late final editing = old != null || server != null;
  late final initial = old ?? ModelProviderConfig.presets.first;
  late Protocol protocol = initial.protocol;
  late McpType type = server?.type ?? McpType.stdio;
  late bool usage = initial.includeStreamUsage;
  final fields = <String, TextEditingController>{};
  String? error;
  bool busy = false;
  @override
  void initState() {
    super.initState();
    initialProviders = s.providerSnapshot;
    initialSelection = s.selectionSnapshot;
    initialModel = s.model;
    initialVersion = server == null
        ? V3SettingsStore.missingConnection
        : s.connectionVersion(server!.id);
    if (old != null) {
      enabled.addAll(
        s.customModels.where((m) => m.provider == old!.id).map((m) => m.id),
      );
      ids.addAll([...enabled, ...old!.inactive.where(old!.allowsChat)]);
      manualIds.addAll(old!.manual.where((id) => !knownNonChat(id)));
      legacyIds.addAll(
        (old!.legacy ?? ids)
            .where(ids.contains)
            .where((id) => !manualIds.contains(id)),
      );
      discoveredAt = old;
      if (initialModel?.provider == old!.id) selected = initialModel?.id;
    }
    final defaults = {
      'ID': server?.id ?? (widget.mcp ? '' : initial.id),
      'Base URL': initial.baseUrl,
      'Endpoint Path': initial.endpointPath,
      'Thinking Budget': initial.thinkingBudget?.toString(),
      '显示名称': old?.displayName,
      '命令': server?.command,
      '工作目录': server?.cwd,
      'URL': server?.url,
    };
    for (final f in defaults.entries) {
      fields[f.key] = TextEditingController(text: f.value);
    }
    if (server != null) {
      fill(server!);
      advanced = true;
    }
  }

  @override
  void dispose() {
    login?.cancel();
    for (final c in fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  void addModel() => setState(() {
    final id = read('模型 ID');
    if (id.isEmpty || RegExp(r'[,\s，]').hasMatch(id)) {
      error = '请一次填写一个模型 ID';
      return;
    }
    error = null;
    if (knownNonChat(id) || nonChat.contains(id)) {
      error = '该模型不支持对话';
      return;
    }
    if (ids.contains(id)) {
      error = '模型已存在';
      return;
    }
    manualIds.add(id);
    legacyIds.remove(id);
    ids.add(id);
    setEnabled(id, true);
    only = false;
    fields['模型 ID']!.clear();
  });

  String read(String label) => fields[label]?.text.trim() ?? '';
  String? optional(String label) => read(label).isEmpty ? null : read(label);
  Map<String, String> map(String label) =>
      Map<String, String>.from(jsonDecode(optional(label) ?? '{}'));
  Widget field(String name, {String? hint, bool secret = false}) =>
      AideaTextField(
        key: ValueKey(name),
        controller: fields.putIfAbsent(name, TextEditingController.new),
        label: widget.mcp && !advanced && name.startsWith('值 ')
            ? switch (preset) {
                'github' => '个人访问令牌',
                'notion' => '访问令牌',
                'postgres' => '数据库连接串',
                _ => hint,
              }
            : name,
        placeholder: hint,
        enabled: !busy && (name != 'ID' || !editing),
        obscureText: secret,
        revealable: !widget.mcp && name == 'API Key',
        onSubmitted: name == '模型 ID' ? (_) => addModel() : null,
        onChanged: (_) {
          if (!widget.mcp &&
              const {
                'Base URL',
                'Endpoint Path',
                'API Key',
                'Extra Headers',
                'ID',
              }.contains(name)) {
            setState(invalidateConnection);
          } else if (widget.mcp && (result != null || error != null)) {
            setState(() {
              result = null;
              error = null;
              discovery = null;
            });
          }
        },
      );
  ModelProviderConfig? discoveredAt;
  ({int ms, List<String> found, int hidden})? modelResult;
  late final nonChat = {...?old?.nonChat};
  final manualIds = <String>{};
  final legacyIds = <String>{};
  // Saved choices apply to recommendation and fallback alike. Explicit
  // switches in this draft override them, but never a capability denial.
  late final disabledByUser = {...?old?.disabledByUser};
  final enabledByUser = <String>{};
  void setEnabled(String id, bool value) {
    if (value) {
      disabledByUser.remove(id);
      enabledByUser.add(id);
      enabled.add(id);
    } else {
      disabledByUser.add(id);
      enabledByUser.remove(id);
      enabled.remove(id);
      if (selected == id) {
        selected = null;
        pickedDefault = false;
      }
    }
  }

  bool chooseDefault = false;
  late bool needsCheck = !editing;

  void invalidateConnection() {
    needsCheck = true;
    modelResult = null;
    error = null;
    added.clear();
    if (!editing) {
      ids.retainAll(manualIds);
      enabled.retainAll(ids);
      if (!ids.contains(selected)) selected = null;
    }
  }

  Future<void> saveProvider(String id, bool remove) async {
    if (!editing && s.providers.any((e) => e.id == id)) {
      throw StateError('供应商已存在，请编辑原配置');
    }
    final providers = s.providers..removeWhere((e) => e.id == id);
    final models = s.customModels;
    // The budget belongs to the provider. Capabilities belong to each model.
    final existing = {
      for (final m in models)
        if (m.provider == id) m.id: m,
    };
    models.removeWhere((m) => m.provider == id);
    if (remove) {
      await s.save(
        providers: providers,
        customModels: models,
        expectedProviders: initialProviders,
        expectedSelection: initialSelection,
      );
      await app.capabilities.retryCleanup();
      return;
    }
    if (needsCheck) throw StateError('请先验证当前连接');
    final next = config(id);
    final originChanged =
        old != null &&
        Uri.parse(old!.baseUrl).origin != Uri.parse(next.baseUrl).origin;

    if (editing && enabled.isEmpty && nonChat.isNotEmpty) {
      if (await showAideaDialog(
            context,
            title: '停用此服务商？',
            message: '没有启用的对话模型。保存后保留连接配置，可重新同步或手动添加模型。',
            confirm: '停用',
          ) !=
          true) {
        throw StateError('未停用，原配置保持不变');
      }
      if (!mounted) return;
    } else if (ids.isEmpty || (!editing && enabled.isEmpty)) {
      throw StateError('请至少选择一个模型');
    }
    final key = read('API Key');
    final replace =
        key.isNotEmpty ||
        old == null ||
        originChanged ||
        read('Extra Headers').isNotEmpty;
    if (replace && key.isEmpty && !next.local) throw StateError('请填写 API Key');
    providers.add(next);
    for (final name in enabled) {
      models.add(
        existing[name] ??
            ModelDescriptor(id, name, recommended: recommended.contains(name)),
      );
    }
    final choice = selected == null
        ? null
        : models.firstWhere((m) => m.provider == id && m.id == selected);
    await app.models.saveProvider(
      next,
      key: key,
      headers: map('Extra Headers'),
      replace: replace,
      persist: (update) => s.save(
        expectedProviders: initialProviders,
        expectedSelection: initialSelection,
        providerCredential: update,
        providers: providers,
        customModels: models,
        requireDefault: chooseDefault && selected == null,
        model: pickedDefault ? choice : null,
        fallbackModel: !pickedDefault && choice?.id != initialModel?.id
            ? choice
            : null,
      ),
    );
    await app.capabilities.retryCleanup();
  }

  Future<void> commit([bool remove = false]) async {
    if (busy) return;
    if (remove &&
        await showAideaDialog(
              context,
              title: '确认删除？',
              message: old?.id ?? server?.id ?? read('ID'),
              danger: true,
              confirm: '删除',
            ) !=
            true) {
      return;
    }
    if (!mounted) return;
    widget.host.saving = true;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final id = old?.id ?? server?.id ?? read('ID');
      if (widget.mcp) {
        if (remove) {
          await app.capabilities.remove(
            id,
            expectedSnapshot: server?.snapshot,
            expectedVersion: initialVersion,
          );
        } else {
          await saveServer(id);
        }
      } else {
        await saveProvider(id, remove);
      }
      if (mounted) {
        widget.host.finishEditor();
      }
    } catch (e) {
      if (mounted) {
        if (e is KeychainUnavailable) notify(context, e.message);
        setState(() {
          busy = false;
          widget.host.saving = false;
          error = e is KeychainUnavailable
              ? null
              : e is StateError
              ? e.message
              : '保存失败，请检查地址、JSON 格式和钥匙串';
        });
      }
    }
  }

  String? preset, selected, result;
  final ids = <String>{}, enabled = <String>{}, added = <String>{};
  bool only = false, manual = false, advanced = false;
  String query = '';
  List<String> get recommended =>
      (ModelProviderConfig.highlights[old?.id ?? preset] ?? const <String>[])
          .where((id) => !knownNonChat(id))
          .toList();
  ModelProviderConfig config(String id) {
    if (!RegExp(r'^[a-z0-9][a-z0-9_-]{0,47}$').hasMatch(id)) {
      throw StateError('请检查内部 ID');
    }
    final budget = optional('Thinking Budget');
    if (budget != null && (int.tryParse(budget) ?? 0) < 1) {
      throw StateError('请检查思考预算');
    }
    final next = ModelProviderConfig(
      id,
      read('Base URL'),
      displayName: optional('显示名称'),
      protocol: protocol,
      nonChat: nonChat.toList(),
      inactive: ids.difference(enabled).toList(),
      disabledByUser: disabledByUser.toList(),
      manual: manualIds.toList(),
      legacy: legacyIds.toList(),
      endpointPath: optional('Endpoint Path'),
      thinkingBudget: budget == null ? null : int.parse(budget),
      includeStreamUsage: usage,
    );
    next.transport();
    return next;
  }

  void pick(ModelProviderConfig p) {
    final existing = s.providers.where((v) => v.id == p.id).firstOrNull;
    if (existing != null && p.id != 'custom') {
      widget.host.editProvider(existing);
      return;
    }
    setState(() {
      for (final c in fields.values) {
        c.clear();
      }
      var id = p.id;
      if (id == 'custom') {
        final used = s.providers.map((v) => v.id).toSet();
        for (var n = 2; used.contains(id); n++) {
          id = 'custom-$n';
        }
      }
      fields['ID']!.text = id;
      fields['Base URL']!.text = p.baseUrl;
      preset = p.id;
      protocol = p.id == 'openai' ? Protocol.responses : p.protocol;
      nonChat.clear();
      disabledByUser.clear();
      enabledByUser.clear();
      manualIds.clear();
      legacyIds.clear();
      needsCheck = true;
      selected = error = null;
      modelResult = null;
      usage = true;
      manual = advanced = only = false;
      query = '';
      ids
        ..clear()
        ..addAll(recommended);
      enabled
        ..clear()
        ..addAll(recommended);
      added.clear();
    });
  }

  Future<void> connect() async {
    setState(() {
      busy = true;
      modelResult = null;
      error = null;
      needsCheck = true;
    });
    final timer = Stopwatch()..start();
    try {
      final next = config(read('ID'));
      final directory = await app.models.discoverChat(
        next,
        key: read('API Key'),
        headers: map('Extra Headers'),
        reuse:
            old != null &&
            Uri.parse(old!.baseUrl).origin == Uri.parse(next.baseUrl).origin,
      );
      if (!mounted) return;
      needsCheck = false;
      final found = directory.ids;
      final same = discoveredAt?.sameEndpoint(next) == true;
      if (!same) nonChat.clear();
      nonChat
        ..removeAll(found)
        ..addAll(directory.excluded);
      discoveredAt = next;
      if (editing && same) {
        added.addAll(found.where((id) => !ids.contains(id)));
      } else {
        added.clear();
        final available = {...manualIds, ...legacyIds, ...found};
        if (editing) {
          // Changing back to the stored endpoint restores the saved toggles.
          ids.retainAll({...manualIds, ...legacyIds});
          enabled.retainAll(manualIds);
          // Legacy IDs remain visible, but only an explicit user choice or
          // discovery at the replacement address can authorize a new route.
          ids.addAll(legacyIds);
          if (old!.sameEndpoint(next)) {
            final saved = s.customModels
                .where((m) => m.provider == old!.id)
                .map((m) => m.id);
            ids.addAll([...saved, ...old!.inactive]);
            enabled.addAll(saved);
            available.addAll(ids);
            if (!pickedDefault && initialModel?.provider == old!.id) {
              selected = initialModel?.id;
            }
            added.addAll(found.where((id) => !ids.contains(id)));
          }
        }
        enabled.addAll(
          found.where(
            (id) =>
                !disabledByUser.contains(id) &&
                !added.contains(id) &&
                !ids.contains(id) &&
                recommended.contains(id),
          ),
        );
        ids.retainAll(available);
        enabled.retainAll(available);
        if (!available.contains(selected)) selected = null;
      }
      ids
        ..addAll(found)
        ..removeAll(nonChat);
      enabled.removeAll(nonChat);
      added.removeAll(nonChat);
      // Resolve only after filtering. A denial can invalidate even a retained
      // manual default. Never infer preference from directory order.
      enabled.removeAll(disabledByUser);
      enabled.addAll(enabledByUser.where(ids.contains));
      if (!enabled.contains(selected)) {
        selected = null;
        pickedDefault = false;
      }
      final previous = editing && initialModel?.provider == old!.id
          ? initialModel?.id
          : null;
      final lost =
          previous != null &&
          !disabledByUser.contains(previous) &&
          selected == null;
      chooseDefault = false;
      if (lost || (editing && !same && enabled.isEmpty)) {
        final candidates = found
            .where((id) => !disabledByUser.contains(id))
            .toSet();
        final confirmed = candidates.intersection(directory.confirmed);
        final pool = confirmed.isNotEmpty ? confirmed : candidates;
        final fallback = lost && candidates.contains(previous)
            ? previous
            : pool.length == 1
            ? pool.single
            : null;
        if (fallback != null) {
          enabled.add(fallback);
          if (lost) selected = fallback;
        } else if (lost && (pool.isNotEmpty || enabled.isNotEmpty)) {
          chooseDefault = true;
        }
      }
      modelResult = (
        ms: timer.elapsedMilliseconds,
        found: found,
        hidden: directory.excluded.length,
      );
    } on KeychainUnavailable {
      if (mounted) notify(context, '无法读取模型密钥，授权后请重新同步。');
    } catch (e) {
      error = e is StateError ? e.message : '连接失败，请检查地址、密钥和网络';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget connectionSummary(int ms, List<String> found, int hidden) {
    final picks = recommended;
    final count = found
        .where((id) => enabled.contains(id) && picks.contains(id))
        .length;
    final guidance = found.isEmpty
        ? '未发现可用的对话模型'
        : count > 0
        ? '已打开 $count 个推荐模型'
        : found.any(enabled.contains)
        ? '可使用开关调整模型'
        : '打开开关即可使用';
    return AideaCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: AideaSpacing.s1,
        children: [
          Text(
            '连接成功 · $ms ms · 发现 ${found.length} 个模型',
            style: context.type.control.copyWith(
              color: context.colors.positive,
            ),
          ),
          Text(
            hidden == 0 ? guidance : '$guidance · 已隐藏 $hidden 个非对话模型',
            style: context.type.caption.copyWith(
              color: context.colors.labelSecondary,
            ),
          ),
        ],
      ),
    );
  }

  Widget step(int number, String label) => Padding(
    padding: const EdgeInsets.fromLTRB(6, 10, 6, 1),
    child: Row(
      spacing: 8,
      children: [
        Container(
          key: ValueKey('editor-step-$number'),
          width: 20,
          height: 20,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: context.colors.accentTint,
          ),
          child: Text(
            '$number',
            style: context.type.caption.copyWith(
              fontSize: 11.5,
              fontWeight: FontWeight.w800,
              color: context.colors.accent,
              fontFeatures: AideaTypography.tabularFigures,
            ),
          ),
        ),
        Expanded(child: Text(label, style: context.type.control)),
      ],
    ),
  );

  Widget selectionCard(
    String label,
    String subtitle,
    Widget mark,
    VoidCallback onPressed, {
    bool custom = false,
    bool added = false,
  }) {
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: context.type.control.copyWith(
            fontSize: context.aidea.touch ? 14.5 : 13,
          ),
        ),
        const SizedBox(height: 1),
        Text(
          subtitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: context.type.caption.copyWith(
            fontSize: context.aidea.touch ? 12.5 : 11.5,
            color: context.colors.labelTertiary,
          ),
        ),
      ],
    );
    final child = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 80),
      child: custom
          ? Row(
              spacing: 10,
              children: [
                mark,
                Expanded(child: text),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 9,
              children: [
                Row(
                  children: [
                    mark,
                    const Spacer(),
                    if (added)
                      Icon(
                        LucideIcons.circleCheck,
                        size: 16,
                        color: context.colors.positive,
                      ),
                  ],
                ),
                text,
              ],
            ),
    );
    if (!custom) {
      return AideaCard(
        radius: 14,
        elevated: false,
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 11),
        onPressed: onPressed,
        child: child,
      );
    }
    return CustomPaint(
      foregroundPainter: _EditorDashedBorder(context.colors.separator),
      child: Semantics(
        button: true,
        label: label,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onPressed,
          child: Padding(padding: const EdgeInsets.all(12), child: child),
        ),
      ),
    );
  }

  Widget formCard(List<Widget> children) => AideaCard(
    elevated: false,
    padding: const EdgeInsets.all(14),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: gap,
      children: children,
    ),
  );

  List<Widget> providerForm(BuildContext context) {
    if (!editing && preset == null) {
      return [
        widget.host.note('选一个服务商，填好 API Key，就能把它的模型加进聊天。接口地址和推荐模型会自动填好。'),
        step(1, '选择服务商'),
        LayoutBuilder(
          builder: (context, box) {
            final columns = context.aidea.touch && box.maxWidth < 640 ? 3 : 4;
            final cell = (box.maxWidth - 8 * (columns - 1)) / columns;
            return Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final p in ModelProviderConfig.presets.where(
                  (v) => v.id != 'openai-responses',
                ))
                  SizedBox(
                    key: ValueKey('provider-choice-${p.id}'),
                    width: p.id == 'custom' ? cell * 2 + 8 : cell,
                    child: selectionCard(
                      p.id == 'custom' ? '自定义兼容服务' : _vendor(provider(p.id)),
                      p.id == 'custom'
                          ? 'OneAPI / Ollama'
                          : Uri.parse(p.baseUrl).host,
                      p.id == 'custom'
                          ? const Icon(LucideIcons.plus)
                          : AideaProviderMark(provider(p.id), size: 36),
                      () => pick(p),
                      custom: p.id == 'custom',
                      added: s.providers.any((v) => v.id == p.id),
                    ),
                  ),
              ],
            );
          },
        ),
        widget.host.note('带 ✓ 的服务商已用你的 Key 接入，再次添加可补充模型。密钥只保存在这台设备上。'),
      ];
    }
    final custom = editing || preset == 'custom';
    final vendorId = old?.id ?? preset;
    final official = ModelProviderConfig.presets
        .where((v) => v.id == vendorId && v.id != 'custom')
        .firstOrNull;
    final visible = ids
        .where(
          (id) =>
              (!only || recommended.contains(id)) &&
              id.toLowerCase().contains(query),
        )
        .toList();
    return [
      step(1, '服务商'),
      AideaGroupedSurface(
        children: [
          AideaButtonListItem(
            old?.displayName ??
                (custom ? read('ID') : _vendor(provider(preset!))),
            leading: AideaProviderMark(provider(read('ID'))),
            subtitle: official == null
                ? '兼容 OpenAI 接口的服务，如 OneAPI、Ollama、LM Studio'
                : editing
                ? '已接入 · 可以更新 Key 或补充模型'
                : '官方地址和推荐模型已自动填好',
            trailing: editing
                ? null
                : AideaButton(
                    '更换',
                    onPressed: () => setState(() => preset = null),
                  ),
          ),
        ],
      ),
      step(2, '连接账户'),
      formCard([
        if (custom) ...[
          if (!editing)
            Wrap(
              spacing: gap,
              children: [
                for (final entry in {
                  'Ollama': 11434,
                  'LM Studio': 1234,
                }.entries)
                  AideaButton(
                    entry.key,
                    size: AideaSize.small,
                    onPressed: busy
                        ? null
                        : () => setState(() {
                            invalidateConnection();
                            assign('显示名称', entry.key);
                            assign(
                              'Base URL',
                              'http://localhost:${entry.value}/v1',
                            );
                            assign('API Key', '');
                            assign('Extra Headers', '');
                            assign('Endpoint Path', '');
                            protocol = Protocol.chat;
                          }),
                  ),
              ],
            ),
          field('显示名称'),
          field('Base URL', hint: 'https://api.example.com/v1'),
        ],
        if (official != null)
          Row(
            children: [
              Expanded(
                child: Text(
                  editing ? '已保存的 Key 不会显示' : read('Base URL'),
                  style: context.type.caption,
                ),
              ),
              AideaButton(
                '在哪里获取？',
                size: AideaSize.small,
                onPressed: () => guard(context, () async {
                  final id = official.id == 'openai-responses'
                      ? 'openai'
                      : official.id;
                  if (await MacSecretStore.channel.invokeMethod<bool>(
                        'providerKeyHelp',
                        id,
                      ) !=
                      true) {
                    throw StateError('无法打开官方 API Key 页面');
                  }
                }),
              ),
            ],
          ),
        field(
          'API Key',
          hint: editing
              ? '留空保留原凭据'
              : custom
              ? '本机服务可不填'
              : '只保存在这台设备上',
          secret: true,
        ),
        if (!editing) AideaButton('连接并获取模型', loading: busy, onPressed: connect),
        if (modelResult case (:final ms, :final found, :final hidden))
          connectionSummary(ms, found, hidden),
      ]),
      if (editing || !needsCheck || manualIds.isNotEmpty) ...[
        step(3, '选择模型 · 已选 ${enabled.length} 个'),
        if (chooseDefault && selected == null) const Text('原默认模型不可用，请指定新的默认模型'),
        if (ids.isNotEmpty) ...[
          AideaTextField(
            placeholder: '搜索 ${ids.length} 个模型',
            onChanged: (v) => setState(() => query = v.trim().toLowerCase()),
          ),
          Wrap(
            spacing: gap,
            children: [
              AideaButton(
                '全选推荐',
                onPressed: () => setState(() {
                  final picks = ids.where(
                    (id) => recommended.contains(id) && !legacyIds.contains(id),
                  );
                  for (final id in picks) {
                    setEnabled(id, true);
                  }
                }),
              ),
              AideaChip(
                '仅看推荐',
                selected: only,
                onPressed: () => setState(() => only = !only),
              ),
            ],
          ),
          if (visible.isEmpty) const Text('没有匹配的模型'),
          if (visible.isNotEmpty)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 280),
              child: ListView.builder(
                primary: false,
                shrinkWrap: true,
                itemCount: visible.length,
                itemBuilder: (_, i) {
                  final id = visible[i];
                  final profile = ModelReasoning.identify(id);
                  return AideaButtonListItem(
                    id,
                    subtitle: legacyIds.contains(id)
                        ? enabled.contains(id)
                              ? '旧配置 · 来源未知'
                              : '旧配置 · 确认可用后再启用'
                        : added.contains(id)
                        ? '新'
                        : [
                            if (recommended.contains(id)) '推荐',
                            if (profile?.supportsTools == true) '工具',
                            if ((profile?.levels.length ?? 0) > 1) '思考',
                          ].join(' · '),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AideaButton(
                          selected == id ? '默认' : '设为默认',
                          role: AideaButtonRole.text,
                          size: AideaSize.small,
                          onPressed: () => setState(() {
                            setEnabled(id, true);
                            selected = id;
                            pickedDefault = true;
                          }),
                        ),
                        AideaSwitch(
                          value: enabled.contains(id),
                          onChanged: (v) => setState(() => setEnabled(id, v)),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
        ],
      ],
      AideaButtonListItem(
        '没找到？手动补充模型 ID',
        chevron: true,
        onPressed: () => setState(() => manual = !manual),
      ),
      if (manual) ...[field('模型 ID'), AideaButton('添加模型', onPressed: addModel)],
      AideaButtonListItem(
        '高级选项',
        subtitle: '接口协议、内部标识、请求路径与请求头',
        chevron: true,
        onPressed: () => setState(() => advanced = !advanced),
      ),
      if (advanced) ...[
        if (context.aidea.touch)
          Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [
              for (final v in Protocol.values)
                AideaChip(
                  v.name,
                  selected: protocol == v,
                  onPressed: () => setState(() {
                    protocol = v;
                    invalidateConnection();
                  }),
                ),
            ],
          )
        else
          AideaSegmentedControl(
            items: {for (final v in Protocol.values) v: v.name},
            value: protocol,
            onChanged: (v) => setState(() {
              protocol = v;
              invalidateConnection();
            }),
          ),
        field('ID'),
        if (!custom) field('Base URL'),
        field('Endpoint Path'),
        field('Thinking Budget'),
        AideaButtonListItem(
          '流式用量统计',
          trailing: AideaSwitch(
            value: usage,
            onChanged: (v) => setState(() => usage = v),
          ),
        ),
        field('Extra Headers', hint: 'JSON 对象 · 与 Key 一起替换', secret: true),
      ],
    ];
  }

  static const services = {
    'filesystem': '文件系统',
    'github': 'GitHub',
    'notion': 'Notion',
    'slack': 'Slack',
    'postgres': 'Postgres',
    'browser': '浏览器',
    'fetch': '网页抓取',
    'custom': '自定义',
  };
  static const filesystemPackage = '@modelcontextprotocol/server-filesystem';
  final modes = <String, ApprovalMode>{};
  final arguments = <int>[], variables = <int>[], headers = <int>[];
  int serial = 0;
  ProbeResult? discovery;
  bool jsonOpen = false;
  bool serverEnabled = true;
  void assign(String key, String text) {
    fields.putIfAbsent(key, TextEditingController.new).text = text;
  }

  void fill(McpServer next) {
    if (server != null && next.id != server!.id) throw StateError('不能修改服务器 ID');
    for (final c in fields.values) {
      c.clear();
    }
    arguments.clear();
    variables.clear();
    headers.clear();
    modes
      ..clear()
      ..addAll(next.modes);
    discovery = null;
    result = error = null;
    type = next.type;
    serverEnabled = next.enabled;
    assign('ID', next.id);
    assign('命令', next.command ?? '');
    assign('工作目录', next.cwd ?? '');
    assign('URL', next.url ?? '');
    for (final arg in next.args) {
      arguments.add(++serial);
      assign('参数 $serial', arg);
    }
    for (final name in next.secretEnv) {
      variables.add(++serial);
      assign('变量 $serial', name);
    }
    for (final h in next.headers.entries) {
      headers.add(++serial);
      assign('名称 $serial', h.key);
      assign('引用 $serial', h.value);
    }
  }

  void chooseService(String key) => setState(() {
    preset = key;
    final next = switch (key) {
      'github' => const McpServer(
        'github',
        McpType.streamableHttp,
        url: 'https://api.githubcopilot.com/mcp/',
        secretEnv: ['GITHUB_TOKEN'],
        headers: {'Authorization': r'Bearer ${GITHUB_TOKEN}'},
      ),
      'notion' => const McpServer(
        'notion',
        McpType.streamableHttp,
        url: BrowserLogin.notion,
        secretEnv: ['NOTION_TOKEN'],
        headers: {'Authorization': r'Bearer ${NOTION_TOKEN}'},
      ),
      'slack' => const McpServer(
        'slack',
        McpType.streamableHttp,
        url: BrowserLogin.slack,
        secretEnv: ['SLACK_TOKEN'],
        headers: {'Authorization': r'Bearer ${SLACK_TOKEN}'},
      ),
      'filesystem' => McpServer(
        key,
        McpType.stdio,
        command: 'npx',
        args: ['-y', filesystemPackage, widget.filesystemDirectory ?? ''],
      ),
      'postgres' => const McpServer(
        'postgres',
        McpType.stdio,
        command: 'postgres-mcp',
        secretEnv: ['DATABASE_URI'],
      ),
      'browser' => const McpServer(
        'browser',
        McpType.stdio,
        command: 'npx',
        args: ['-y', '@playwright/mcp'],
      ),
      'fetch' => const McpServer(
        'fetch',
        McpType.stdio,
        command: 'uvx',
        args: ['mcp-server-fetch'],
      ),
      _ => McpServer(
        '',
        context.aidea.touch ? McpType.streamableHttp : McpType.stdio,
      ),
    };
    fill(next);
    advanced = key == 'custom';
    jsonOpen = false;
  });

  bool get filesystemPreset =>
      preset == 'filesystem' &&
      type == McpType.stdio &&
      arguments.length >= 2 &&
      read('参数 ${arguments[1]}') == filesystemPackage;

  String? get filesystemFolder => filesystemPreset && arguments.length >= 3
      ? optional('参数 ${arguments[2]}')
      : null;

  Directory probeWorkspace() {
    final folder = filesystemFolder;
    if (filesystemPreset && folder == null) throw StateError('请选择文件夹');
    final path = widget.workspace ?? folder;
    if (path == null) throw StateError('请先选择工作区');
    return Directory(path);
  }

  McpServer draft() {
    final stdio = type == McpType.stdio;
    final names = [for (final i in variables) read('变量 $i')];
    final keys = [for (final i in headers) read('名称 $i')];
    if (names.toSet().length != names.length ||
        keys.toSet().length != keys.length) {
      throw StateError('名称重复');
    }
    final next = McpServer(
      read('ID'),
      type,
      enabled: serverEnabled,
      command: stdio ? read('命令') : null,
      cwd: stdio ? optional('工作目录') : null,
      args: stdio ? [for (final i in arguments) read('参数 $i')] : [],
      url: stdio ? null : read('URL'),
      headers: stdio
          ? {}
          : {for (final i in headers) read('名称 $i'): read('引用 $i')},
      secretEnv: names,
      modes: Map.of(modes),
    );
    next.toJson();
    return next;
  }

  Map<String, String> secrets(McpServer next) {
    final values = {
      for (final i in variables)
        if (read('值 $i').isNotEmpty) read('变量 $i'): read('值 $i'),
    };
    if ((s.loginRequired(next.id) ||
            values.isNotEmpty ||
            next.sourceId != server?.sourceId) &&
        values.length != variables.length) {
      throw StateError('请填写全部环境变量的值');
    }
    return values;
  }

  Future<void> saveServer(String id) async {
    if (!editing && s.servers.any((v) => v.id == id)) {
      throw StateError('服务器已存在');
    }
    final next = draft();
    final values = secrets(next);
    if (discovery == null &&
        (s.loginRequired(id) ||
            values.isNotEmpty ||
            !editing ||
            server!.sourceId != next.sourceId)) {
      throw StateError('请先连接服务器');
    }
    await app.capabilities.saveDraft(
      next,
      values,
      expectedSnapshot: server?.snapshot,
      expectedVersion: initialVersion,
      verified: discovery == null
          ? null
          : (workspace: probeWorkspace(), result: discovery!),
    );
  }

  BrowserLogin? login;
  bool get browserSupported {
    if (context.aidea.touch ||
        type != McpType.streamableHttp ||
        variables.length != 1 ||
        headers.length != 1) {
      return false;
    }
    final url = read('URL');
    final key = read('变量 ${variables.single}');
    return (url == BrowserLogin.notion || url == BrowserLogin.slack) &&
        read('名称 ${headers.single}') == 'Authorization' &&
        read('引用 ${headers.single}') == 'Bearer \${$key}';
  }

  Future<void> authorize() async {
    if (!browserSupported || busy) return;
    final attempt = login = BrowserLogin();
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final value = await attempt.login(
        read('URL'),
        (url) async =>
            await MacSecretStore.channel.invokeMethod<bool>(
              'openMcpLogin',
              url.toString(),
            ) ??
            false,
      );
      if (!mounted || value == null) return;
      assign('值 ${variables.single}', value);
      await discoverTools();
    } catch (e) {
      error = e is StateError ? e.message : '登录未完成，请检查网络后重试';
    } finally {
      login = null;
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> discoverTools() async {
    setState(() {
      busy = true;
      result = error = null;
      discovery = null;
    });
    try {
      final workspace = probeWorkspace();
      final next = draft();
      if (!editing && s.servers.any((v) => v.id == next.id)) {
        throw StateError('服务器已存在');
      }
      final values = secrets(next);
      if (next.type == McpType.stdio &&
          await showAideaDialog(
                context,
                title: '运行本地服务？',
                message: [next.command!, ...next.args].join(' '),
                confirm: '连接',
              ) !=
              true) {
        return;
      }
      if (!mounted) return;
      final watch = Stopwatch()..start();
      final reply = await app.capabilities.probe(
        workspace,
        next,
        draft: values,
        timeout: const Duration(seconds: 15),
      );
      if (reply.state == ProbeState.unauthorized) {
        throw StateError('需要登录 · HTTP 401，请重新授权');
      }
      if (reply.state != ProbeState.online) {
        throw StateError('连接失败，请检查服务、授权和工作区');
      }
      discovery = reply;
      result =
          '已连接 · ${watch.elapsedMilliseconds} ms · 发现 ${reply.tools.length} 个工具';
    } catch (e) {
      error = e is StateError ? e.message : '请检查服务器配置';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget rowFields(
    List<int> list,
    int index,
    Widget fieldA, [
    Widget? fieldB,
  ]) => Row(
    spacing: gap,
    children: [
      Expanded(child: fieldA),
      if (fieldB != null) Expanded(child: fieldB),
      AideaIconButton(
        LucideIcons.circleMinus,
        tooltip: '移除',
        onPressed: () => setState(() {
          list.remove(index);
          result = null;
          discovery = null;
        }),
      ),
    ],
  );
  Widget addField(List<int> list, String label) => AideaButton(
    label,
    onPressed: () => setState(() {
      list.add(++serial);
      result = null;
      discovery = null;
    }),
  );
  List<Widget> serverForm() {
    if (!editing && preset == null) {
      return [
        widget.host.note(
          context.aidea.touch
              ? '选一个常用远程服务，按提示填写连接信息；也可以添加 HTTP、SSE 地址或粘贴 JSON 配置。'
              : '选一个常用服务，按提示填一两项就能接入；也可以添加本机命令或远程地址。',
        ),
        step(1, '选择服务'),
        LayoutBuilder(
          builder: (context, box) {
            final columns = context.aidea.touch && box.maxWidth < 640 ? 3 : 4;
            final cell = (box.maxWidth - 8 * (columns - 1)) / columns;
            return Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final e in services.entries)
                  if (!context.aidea.touch ||
                      const {
                        'github',
                        'notion',
                        'slack',
                        'custom',
                      }.contains(e.key))
                    SizedBox(
                      key: ValueKey('service-choice-${e.key}'),
                      width: e.key == 'custom' ? cell * 2 + 8 : cell,
                      child: selectionCard(
                        e.value,
                        switch (e.key) {
                          'filesystem' => '读取与整理本地文件',
                          'github' => '查看仓库与管理议题',
                          'notion' => '搜索和整理笔记',
                          'slack' => '查询频道与团队消息',
                          'postgres' => '分析数据库中的记录',
                          'browser' => '在浏览器中操作网页',
                          'fetch' => '读取指定网页内容',
                          _ =>
                            context.aidea.touch
                                ? 'HTTP、SSE 或 JSON 配置'
                                : '命令、HTTP 或 JSON 配置',
                        },
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: switch (e.key) {
                              'github' || 'notion' => context.colors.label,
                              'slack' => AideaColors.starterCompare,
                              _ => AideaColors.starterTravel,
                            },
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(
                            switch (e.key) {
                              'github' => LucideIcons.code,
                              'notion' => LucideIcons.fileText,
                              'slack' => LucideIcons.messagesSquare,
                              'fetch' => LucideIcons.download,
                              'filesystem' => LucideIcons.folder,
                              'postgres' => LucideIcons.database,
                              'browser' => LucideIcons.globe,
                              'custom' => LucideIcons.plus,
                              _ => LucideIcons.server,
                            },
                            size: 19,
                            color: context.colors.onAccent,
                          ),
                        ),
                        () => chooseService(e.key),
                        custom: e.key == 'custom',
                        added: s.servers.any((v) => v.id == e.key),
                      ),
                    ),
              ],
            );
          },
        ),
        if (context.aidea.touch) widget.host.note(_remoteOnly),
      ];
    }
    return [
      step(1, '服务'),
      AideaGroupedSurface(
        children: [
          AideaButtonListItem(
            services[preset] ?? read('ID'),
            subtitle: type == McpType.stdio ? read('命令') : read('URL'),
            trailing: editing
                ? null
                : AideaButton(
                    '更换',
                    onPressed: () => setState(() => preset = null),
                  ),
          ),
        ],
      ),
      step(2, '连接'),
      formCard([
        if (browserSupported) ...[
          AideaButton(
            editing ? '重新授权' : '浏览器登录',
            loading: login != null,
            onPressed:
                read('URL') == BrowserLogin.slack &&
                    !BrowserLogin.slackConfigured
                ? null
                : authorize,
          ),
          if (read('URL') == BrowserLogin.slack &&
              !BrowserLogin.slackConfigured)
            const Text('浏览器登录不可用。请联系管理员配置 Slack 客户端与授权代理，或填写已授权的用户令牌。'),
        ],
        if (!advanced && variables.isNotEmpty)
          Text(switch (preset) {
            'github' => '在 GitHub 开发者设置中创建仅授权所需仓库的个人访问令牌。',
            'notion' || 'slack' when context.aidea.touch => '请输入已授权的用户令牌。',
            'notion' => '在浏览器选择 Notion 工作区并授权，返回后自动连接。',
            'slack' when BrowserLogin.slackConfigured =>
              '授权 Slack 工作区后自动获取可用工具。',
            _ => '连接成功后点击保存，凭据将存入本机钥匙串。',
          }, style: context.type.caption),
        if (!advanced && filesystemPreset && arguments.length >= 3)
          AideaButtonListItem(
            '文件夹',
            subtitle: filesystemFolder ?? '选择文件夹',
            chevron: true,
            onPressed: () async {
              final key = '参数 ${arguments[2]}';
              final dir = await choose();
              if (mounted &&
                  dir != null &&
                  filesystemPreset &&
                  arguments.length >= 3 &&
                  key == '参数 ${arguments[2]}') {
                setState(() {
                  assign(key, dir);
                  error = null;
                  discovery = null;
                  result = null;
                });
              }
            },
          ),
        if (!advanced &&
            (!browserSupported ||
                read('URL') == BrowserLogin.slack &&
                    !BrowserLogin.slackConfigured))
          for (final i in variables)
            field('值 $i', hint: read('变量 $i'), secret: true),
        AideaButtonListItem(
          '连接配置',
          chevron: true,
          onPressed: () => setState(() => advanced = !advanced),
        ),
        if (advanced) ...[
          field('ID'),
          AideaSegmentedControl(
            items: {
              if (!context.aidea.touch) McpType.stdio: '命令',
              McpType.streamableHttp: 'HTTP',
              McpType.sse: 'SSE',
            },
            value: type,
            onChanged: (v) => setState(() {
              type = v;
              discovery = null;
              result = null;
            }),
          ),
          if (type == McpType.stdio) ...[
            field('命令'),
            field('工作目录'),
            for (final i in arguments) rowFields(arguments, i, field('参数 $i')),
            addField(arguments, '添加参数'),
          ] else ...[
            field('URL'),
            for (final i in headers)
              rowFields(
                headers,
                i,
                field('名称 $i'),
                field('引用 $i', hint: r'Bearer ${TOKEN}'),
              ),
            addField(headers, '添加请求头'),
          ],
          for (final i in variables)
            rowFields(
              variables,
              i,
              field('变量 $i'),
              field('值 $i', secret: true),
            ),
          addField(variables, '添加环境变量'),
        ],
        AideaButtonListItem(
          'JSON 配置',
          chevron: true,
          onPressed: () => setState(() {
            jsonOpen = !jsonOpen;
            if (jsonOpen) {
              try {
                assign('JSON', jsonEncode(draft().toJson()));
              } catch (_) {
                assign('JSON', '');
              }
            }
          }),
        ),
        if (jsonOpen) ...[
          field('JSON'),
          AideaButton(
            '按 JSON 填写上面的表单',
            onPressed: () => setState(() {
              try {
                final values = <String, String>{};
                final next = McpServer.importJson(
                  jsonDecode(read('JSON')),
                  values: values,
                );
                if (context.aidea.touch && next.type == McpType.stdio) {
                  error = _remoteOnly;
                  return;
                }
                error = null;
                next.toJson();
                fill(next);
                for (final i in variables) {
                  assign('值 $i', values[read('变量 $i')] ?? '');
                }
                advanced = true;
                jsonOpen = false;
              } catch (_) {
                error = 'JSON 配置无效';
              }
            }),
          ),
        ],
        AideaButton('连接', loading: busy, onPressed: discoverTools),
      ]),
      if (discovery case final data?) ...[
        Text(
          result!,
          style: context.type.control.copyWith(color: context.colors.positive),
        ),
        step(3, '工具执行方式'),
        for (final tool in data.tools)
          AideaButtonListItem(
            _mcpLabel(tool.name),
            subtitle:
                '${RegExp(r"^(read|list|get|search)_").hasMatch(tool.name) ? "查询" : "操作"} · ${tool.description}',
            trailing: _modeButton(
              draft().modeFor(tool.name),
              requiresConfirmation('${read("ID")}:${tool.name}')
                  ? null
                  : (v) => setState(() => modes[tool.name] = v),
            ),
          ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    if (!context.aidea.touch) return form();
    // Keep the field subtree mounted when a landscape keyboard leaves too
    // little height for the fixed header, validation message and actions.
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        primary: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: math.max(300.0, box.maxHeight),
          ),
          child: form(),
        ),
      ),
    );
  }

  Widget form() => Column(
    mainAxisSize: MainAxisSize.min,
    spacing: gap,
    children: [
      if (!context.aidea.touch || MediaQuery.sizeOf(context).width >= 640)
        Row(
          children: [
            Expanded(
              child: Text(
                widget.mcp
                    ? editing
                          ? server!.id
                          : '添加 MCP 服务器'
                    : editing
                    ? '服务商详情'
                    : '添加服务商或模型',
                style: context.type.heading,
              ),
            ),
            if (old != null)
              AideaButton('同步模型列表', loading: busy, onPressed: connect),
          ],
        )
      else if (old != null)
        Align(
          alignment: Alignment.centerRight,
          child: AideaButton('同步模型列表', loading: busy, onPressed: connect),
        ),
      Flexible(
        child: SingleChildScrollView(
          child: AbsorbPointer(
            absorbing: busy,
            child: ListenableBuilder(
              listenable: Listenable.merge([s, ?app.keychain]),
              builder: (_, form) {
                final notices = _KeychainNotices(app);
                final rows = [
                  if (editing &&
                      old != null &&
                      initialProviders == s.providerSnapshot)
                    ?notices.provider(old!),
                  if (editing &&
                      server != null &&
                      initialVersion == s.connectionVersion(server!.id))
                    ...notices.server(server!),
                ];
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: gap,
                  children: [
                    if (rows.isNotEmpty) AideaGroupedSurface(children: rows),
                    form!,
                  ],
                );
              },
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: gap,
                children: [
                  if (widget.mcp) ...serverForm() else ...providerForm(context),
                ],
              ),
            ),
          ),
        ),
      ),
      if (error != null)
        ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: context.aidea.touch ? 72 : double.infinity,
          ),
          child: SingleChildScrollView(
            child: Text(
              error!,
              style: context.type.body.copyWith(color: context.colors.critical),
            ),
          ),
        ),
      Row(
        children: [
          if (editing)
            AideaButton(
              '删除',
              size: context.aidea.touch ? AideaSize.small : AideaSize.regular,
              role: AideaButtonRole.danger,
              onPressed: busy ? null : () => commit(true),
            ),
          const Spacer(),
          AideaButton(
            '取消',
            onPressed: widget.host.saving
                ? null
                : () => widget.host.finishEditor(),
          ),
          const SizedBox(width: gap),
          if (editing || preset != null && (!widget.mcp || discovery != null))
            AideaButton(
              '保存',
              role: AideaButtonRole.primary,
              onPressed: busy || (!widget.mcp && needsCheck)
                  ? null
                  : () => commit(),
            ),
        ],
      ),
    ],
  );
}

class _EditorDashedBorder extends CustomPainter {
  const _EditorDashedBorder(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(.5),
          const Radius.circular(14),
        ),
      );
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    for (final metric in path.computeMetrics()) {
      for (double start = 0; start < metric.length; start += 8) {
        canvas.drawPath(
          metric.extractPath(start, math.min(start + 4, metric.length)),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_EditorDashedBorder oldDelegate) =>
      color != oldDelegate.color;
}

final _skillTemplates = {
  '读论文': SkillDraft(
    'read-paper',
    ['帮我读这篇论文'],
    ['通读摘要、方法与结论', '整理研究问题与关键数据', '指出局限与可借鉴之处', '输出一页笔记'],
    {'read_file'},
    summary: '提炼方法、结论与局限',
  ),
  '整理合同': SkillDraft(
    'review-contract',
    ['总结这份合同'],
    ['定位付款、违约、续约条款', '标出对我方不利的表述', '给出修改建议'],
    {'read_file'},
    summary: '找出付款、违约与续约条款',
  ),
  '每日简报': SkillDraft(
    'daily-brief',
    ['每天早上给我简报'],
    ['读取指定来源的最新消息', '去重并按重要性排序', '每条写一句话摘要'],
    {'read_file', 'ask_user'},
    summary: '汇总你提供的新闻，按重要性排序',
  ),
  '空白': SkillDraft('', [], [''], {}, summary: ''),
  '周报': SkillDraft(
    'weekly-report',
    ['写周报', '总结本周工作'],
    ['整理本周工作记录', '按进展和风险分组', '列出下周计划'],
    {'read_file', 'list_dir'},
    summary: '按进展、风险和计划整理周报',
  ),
  '旅行规划': SkillDraft(
    'travel-plan',
    travelSkill.triggers,
    travelSkill.steps,
    travelSkill.tools,
    summary: '按同行人、预算和体力安排旅行',
  ),
};

class _SkillEditor extends StatefulWidget {
  const _SkillEditor(
    this.host,
    this.root,
    this.source,
    this.content,
    this.template,
  );
  final String template;
  final _PreferencesState host;
  V3AppServices get app => host.app;
  final Directory root;
  final SkillInfo? source;
  final String? content;
  @override
  State<_SkillEditor> createState() => _SkillEditorState();
}

class _SkillEditorState extends State<_SkillEditor> {
  final name = TextEditingController(),
      trigger = TextEditingController(),
      summary = TextEditingController();
  final steps = <TextEditingController>[];
  final tags = <String>{}, tools = <String>{};
  bool raw = false, busy = false, editingLocal = false;
  late bool readOnly = widget.source != null;
  String? error;
  @override
  void initState() {
    super.initState();
    if (widget.source case final item?) {
      summary.text = item.description;
      final phrases = SkillDraft.readTriggers(
        widget.content!,
        item.name,
        item.description,
      );
      final storedTags = phrases ?? item.description.split('、');
      tags.addAll(storedTags);
      final lines = widget.content!
          .replaceFirst(RegExp(r'^---\r?\n[\s\S]*?\r?\n---\r?\n'), '')
          .split('\n');
      for (final line in lines.where((s) => s.trim().isNotEmpty)) {
        if (line.startsWith('可用工具：')) {
          tools.addAll(
            line.substring(5).split('、').where(builtInTools.contains),
          );
        } else {
          steps.add(
            TextEditingController(
              text: line.replaceFirst(RegExp(r'^\d+\.\s*'), ''),
            ),
          );
        }
      }
      // Only edit documents our form can round-trip losslessly.
      final local = p.join(
        widget.root.resolveSymbolicLinksSync(),
        '.agents',
        'skills',
        item.name,
        'SKILL.md',
      );
      name.text = item.name;
      // Older saves could repeat the pending tag. Compare the original sequence
      // byte for byte; only an explicit save should normalize those files.
      final original = SkillDraft(
        item.name,
        storedTags,
        steps.map((c) => c.text).toList(),
        tools,
        summary: phrases == null ? null : item.description,
      );
      editingLocal = item.path == local && widget.content == original.markdown;
      readOnly = !editingLocal;
      if (readOnly) name.text = '${item.name}-copy';
    } else {
      template(widget.template);
    }
  }

  void template(String key) {
    for (final c in steps) {
      c.dispose();
    }
    steps.clear();
    final source = _skillTemplates[key]!;
    name.text = source.name;
    summary.text = source.description;
    tags
      ..clear()
      ..addAll(source.triggers);
    tools
      ..clear()
      ..addAll(source.tools);
    trigger.clear();
    error = null;
    for (final step in source.steps) {
      steps.add(TextEditingController(text: step));
    }
  }

  SkillDraft get draft => SkillDraft(
    name.text.trim(),
    {...tags, if (trigger.text.trim().isNotEmpty) trigger.text.trim()}.toList(),
    steps.map((c) => c.text.trim()).toList(),
    editingLocal
        ? tools
        : tools
              .where(
                (id) =>
                    widget.app.capabilities.modeFor(id) != ApprovalMode.deny,
              )
              .toSet(),
    summary: summary.text.trim(),
  );
  @override
  void dispose() {
    for (final c in [name, trigger, summary, ...steps]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> save() async {
    setState(() {
      busy = true;
      widget.host.saving = true;
    });
    try {
      await widget.app.capabilities.createSkill(
        widget.root,
        draft,
        original: editingLocal ? widget.content : null,
      );
      if (mounted) widget.host.finishEditor();
    } catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          widget.host.saving = false;
          error = e is StateError ? e.message : '保存失败，请检查工作区';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: gap,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                readOnly
                    ? widget.source!.path == travelSource
                          ? '旅行规划 · 内置只读'
                          : widget.source!.name
                    : editingLocal
                    ? '编辑 Skill'
                    : '新建 Skill',
                style: context.type.heading,
              ),
            ),
            AideaButton(
              '取消',
              onPressed: busy ? null : () => widget.host.finishEditor(),
            ),
          ],
        ),
        if (!readOnly) ...[
          if (!editingLocal)
            AideaCard(
              child: Wrap(
                spacing: gap,
                children: [
                  for (final label in _skillTemplates.keys)
                    AideaButton(
                      '$label模板',
                      onPressed: () => setState(() => template(label)),
                    ),
                ],
              ),
            ),
          AideaTextField(
            enabled: !editingLocal,
            controller: name,
            label: '名称',
            onChanged: (_) => setState(() {}),
          ),
          AideaTextField(
            controller: summary,
            label: '一句话说明',
            onChanged: (_) => setState(() {}),
          ),
        ] else
          Text(summary.text),
        const Text('触发说法'),
        Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final tag in tags)
              AideaChip(
                tag,
                selected: true,
                onPressed: readOnly
                    ? null
                    : () => setState(() => tags.remove(tag)),
              ),
          ],
        ),
        if (!readOnly)
          AideaTextField(
            controller: trigger,
            placeholder: '输入说法，回车添加',
            onChanged: (_) => setState(() {}),
            onSubmitted: (v) => setState(() {
              if (v.trim().isNotEmpty) tags.add(v.trim());
              trigger.clear();
            }),
          ),
        const Text('做法'),
        for (final (i, c) in steps.indexed)
          Row(
            spacing: gap,
            children: [
              Text('${i + 1}.'),
              Expanded(
                child: readOnly
                    ? Text(c.text)
                    : AideaTextField(
                        key: ObjectKey(c),
                        controller: c,
                        onChanged: (_) => setState(() {}),
                      ),
              ),
              if (!readOnly)
                AideaIconButton(
                  LucideIcons.circleMinus,
                  tooltip: '移除步骤',
                  onPressed: () => setState(() => steps.removeAt(i).dispose()),
                ),
            ],
          ),
        if (!readOnly)
          AideaButton(
            '添加步骤',
            onPressed: () => setState(() => steps.add(TextEditingController())),
          ),
        const Text('可用工具'),
        Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final id in builtInTools)
              if (!_desktopTool(context, id))
                AideaChip(
                  toolLabels[id]!.$1 +
                      switch (widget.app.capabilities.modeFor(id)) {
                        ApprovalMode.ask => ' · 需确认',
                        ApprovalMode.deny => ' · 已停用',
                        _ => '',
                      },
                  selected:
                      draft.tools.contains(id) &&
                      widget.app.capabilities.modeFor(id) != ApprovalMode.deny,
                  onPressed:
                      readOnly ||
                          widget.app.capabilities.modeFor(id) ==
                              ApprovalMode.deny
                      ? null
                      : () => setState(() {
                          if (!tools.add(id)) tools.remove(id);
                        }),
                ),
          ],
        ),
        AideaButtonListItem(
          'SKILL.md',
          chevron: true,
          onPressed: () => setState(() => raw = !raw),
        ),
        if (raw)
          SelectableText(
            readOnly ? widget.content! : draft.markdown,
            style: context.type.mono,
          ),
        if (error != null) Text(error!),
        if (readOnly)
          AideaButton(
            '复制并修改',
            onPressed: () => setState(() => readOnly = false),
          )
        else
          AideaButton(
            '保存',
            role: AideaButtonRole.primary,
            loading: busy,
            onPressed: busy ? null : save,
          ),
      ],
    ),
  );
}
