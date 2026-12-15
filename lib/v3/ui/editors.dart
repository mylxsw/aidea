part of 'desktop.dart';

class _Editor extends StatefulWidget {
  const _Editor(
    this.app, {
    this.provider,
    this.server,
    this.mcp = false,
    this.workspace,
  });
  final V3AppServices app;
  final ModelProviderConfig? provider;
  final McpServer? server;
  final bool mcp;
  final String? workspace;
  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> {
  V3AppServices get app => widget.app;
  V3SettingsStore get s => app.settings;
  late final old = widget.provider;
  late final server = widget.server;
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
    if (old != null) {
      enabled.addAll(
        s.customModels.where((m) => m.provider == old!.id).map((m) => m.id),
      );
      ids.addAll([...enabled, ...old!.inactive]);
      if (s.model?.provider == old!.id) selected = s.model?.id;
    }
    final defaults = {
      'ID': server?.id ?? (widget.mcp ? '' : initial.id),
      'Base URL': initial.baseUrl,
      'Endpoint Path': initial.endpointPath,
      'Thinking Budget': initial.thinkingBudget?.toString(),
      '显示名称': old?.displayName,
      '命令': server?.command,
      '参数': jsonEncode(server?.args ?? []),
      '工作目录': server?.cwd,
      'URL': server?.url,
      'Headers': jsonEncode(server?.headers ?? {}),
      'secretEnv': server?.secretEnv.join(','),
    };
    for (final f in defaults.entries) {
      fields[f.key] = TextEditingController(text: f.value);
    }
  }

  @override
  void dispose() {
    for (final c in fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  String read(String label) => fields[label]?.text.trim() ?? '';
  String? optional(String label) => read(label).isEmpty ? null : read(label);
  List<String> list(String label) => read(
    label,
  ).split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toSet().toList();
  Map<String, String> map(String label) =>
      Map<String, String>.from(jsonDecode(optional(label) ?? '{}'));
  Widget field(String name, {String? hint, bool secret = false}) =>
      AideaTextField(
        key: ValueKey(name),
        controller: fields.putIfAbsent(name, TextEditingController.new),
        label: name,
        placeholder: hint,
        enabled: name != 'ID' || !editing,
        obscureText: secret,
        onChanged: (_) {
          if (result != null || error != null) {
            setState(() {
              result = null;
              error = null;
            });
          }
        },
      );
  Future<void> saveServer(String id) async {
    if (!editing && s.servers.any((e) => e.id == id)) {
      throw StateError('服务器已存在');
    }
    final stdio = type == McpType.stdio;
    final next = McpServer(
      id,
      type,
      enabled: server?.enabled ?? true,
      command: stdio ? read('命令') : null,
      args: stdio ? List<String>.from(jsonDecode(read('参数'))) : [],
      cwd: stdio ? optional('工作目录') : null,
      url: stdio ? null : read('URL'),
      headers: stdio ? {} : map('Headers'),
      secretEnv: list('secretEnv'),
    );
    next.toJson();
    final values = map('密钥');
    if (values.keys.any((key) => !next.secretEnv.contains(key)) ||
        next.secretEnv.any(
          (key) =>
              values[key]?.isNotEmpty != true &&
              jsonEncode(server?.source) != jsonEncode(next.source),
        )) {
      throw StateError('请为每个 secretEnv 变量填写密钥');
    }
    for (final e in values.entries) {
      await app.capabilities.secret(next, e.key, e.value);
    }
    await app.capabilities.put(next);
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
      await s.save(providers: providers, customModels: models);
      await app.models.forget(old!);
      return;
    }
    final next = config(id);
    final originChanged =
        old != null &&
        Uri.parse(old!.baseUrl).origin != Uri.parse(next.baseUrl).origin;

    if (ids.isEmpty || (!editing && enabled.isEmpty)) {
      throw StateError('请至少选择一个模型');
    }
    final key = read('API Key');
    final replace =
        key.isNotEmpty ||
        old == null ||
        originChanged ||
        read('Extra Headers').isNotEmpty;
    if (replace && key.isEmpty && !next.local) throw StateError('请填写 API Key');
    if (s.model?.provider == id &&
        !enabled.contains(s.model?.id) &&
        selected == null) {
      throw StateError('请先指定其他默认模型');
    }
    providers.add(next);
    for (final name in enabled) {
      models.add(
        existing[name] ??
            ModelDescriptor(id, name, recommended: recommended.contains(name)),
      );
    }
    await app.models.saveProvider(
      next,
      key: key,
      headers: map('Extra Headers'),
      replace: replace,
      persist: () => s.save(
        providers: providers,
        customModels: models,
        model: selected == null
            ? null
            : models.firstWhere((m) => m.provider == id && m.id == selected),
      ),
    );
    if (old != null && originChanged) await app.models.forget(old!);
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
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final id = old?.id ?? server?.id ?? read('ID');
      if (widget.mcp) {
        if (remove) {
          await app.capabilities.remove(id);
        } else {
          await saveServer(id);
        }
      } else {
        await saveProvider(id, remove);
      }
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = e is StateError ? e.message : '保存失败，请检查地址、JSON 格式和钥匙串';
        });
      }
    }
  }

  String? preset, selected, result;
  final ids = <String>{}, enabled = <String>{}, added = <String>{};
  bool only = false, manual = false, advanced = false;
  String query = '';
  List<String> get recommended =>
      ModelProviderConfig.highlights[old?.id ?? preset] ?? const [];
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
      inactive: ids.difference(enabled).toList(),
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
      Navigator.pop(context);
      modal<void>(context, _Editor(app, provider: existing), width: 560);
      return;
    }
    setState(() {
      for (final c in fields.values) {
        c.clear();
      }
      fields['ID']!.text = p.id;
      fields['Base URL']!.text = p.baseUrl;
      preset = p.id;
      protocol = p.protocol;
      selected = result = error = null;
      usage = true;
      manual = advanced = only = false;
      query = '';
      ids
        ..clear()
        ..addAll(recommended);
      enabled.clear();
      added.clear();
    });
  }

  Future<void> connect() async {
    setState(() {
      busy = true;
      result = error = null;
    });
    final timer = Stopwatch()..start();
    try {
      final next = config(read('ID'));
      final found = await app.models.discover(
        next,
        key: read('API Key'),
        headers: map('Extra Headers'),
        reuse:
            old != null &&
            Uri.parse(old!.baseUrl).origin == Uri.parse(next.baseUrl).origin,
      );
      if (!mounted) return;
      if (editing) added.addAll(found.where((id) => !ids.contains(id)));
      ids.addAll(found);
      result =
          '连接成功 · ${timer.elapsedMilliseconds} ms · 发现 ${found.length} 个模型';
    } catch (e) {
      error = e is StateError ? e.message : '连接失败，请检查地址、密钥和网络';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  List<Widget> providerForm(BuildContext context) {
    if (!editing && preset == null) {
      return [
        const Text('选一个服务商，填好 API Key，就能把它的模型加进聊天。'),
        Text('①  选择服务商', style: context.type.heading),
        LayoutBuilder(
          builder: (context, box) => Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [
              for (final p in ModelProviderConfig.presets.where(
                (v) => v.id != 'openai-responses',
              ))
                SizedBox(
                  width: (box.maxWidth - 2 * gap) / 3,
                  child: AideaCard(
                    child: InkWell(
                      onTap: () => pick(p),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              AideaProviderMark(provider(p.id), size: 30),
                              const Spacer(),
                              if (s.providers.any((v) => v.id == p.id))
                                Icon(
                                  LucideIcons.check,
                                  color: context.colors.positive,
                                  size: 16,
                                ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            p.id == 'custom'
                                ? '自定义兼容服务'
                                : _vendor(provider(p.id)),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.type.control,
                          ),
                          Text(
                            p.id == 'custom'
                                ? 'OneAPI / Ollama'
                                : Uri.parse(p.baseUrl).host,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.type.caption,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ];
    }
    final custom = editing || preset == 'custom';
    final visible = ids
        .where(
          (id) =>
              (!only || recommended.contains(id)) &&
              id.toLowerCase().contains(query),
        )
        .toList();
    return [
      AideaButtonListItem(
        old?.displayName ?? (custom ? read('ID') : _vendor(provider(preset!))),
        leading: AideaProviderMark(provider(read('ID'))),
        subtitle: read('Base URL'),
        trailing: editing
            ? null
            : AideaButton('更换', onPressed: () => setState(() => preset = null)),
      ),
      Text('②  连接账户', style: context.type.heading),
      if (custom) ...[
        field('显示名称'),
        field('Base URL', hint: 'https://api.example.com/v1'),
      ],
      field(
        'API Key',
        hint: editing
            ? '留空保留原凭据'
            : custom
            ? '本机服务可不填'
            : '只保存在这台设备上',
        secret: true,
      ),
      AideaButton(
        editing ? '同步模型列表' : '连接并获取模型',
        loading: busy,
        onPressed: connect,
      ),
      if (result != null)
        Text(
          result!,
          style: context.type.control.copyWith(color: context.colors.positive),
        ),
      Text('③  选择模型 · 已选 ${enabled.length} 个', style: context.type.heading),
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
              onPressed: () => setState(
                () => enabled.addAll(ids.where(recommended.contains)),
              ),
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
                return AideaButtonListItem(
                  id,
                  subtitle: added.contains(id)
                      ? '新'
                      : recommended.contains(id)
                      ? '推荐'
                      : null,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AideaButton(
                        selected == id ? '默认' : '设为默认',
                        role: AideaButtonRole.text,
                        size: AideaSize.small,
                        onPressed: () => setState(() {
                          selected = id;
                          enabled.add(id);
                        }),
                      ),
                      AideaSwitch(
                        value: enabled.contains(id),
                        onChanged: (v) => setState(() {
                          if (v) {
                            enabled.add(id);
                          } else {
                            enabled.remove(id);
                            if (selected == id) selected = null;
                          }
                        }),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
      ],
      AideaButtonListItem(
        '没找到？手动补充模型 ID',
        chevron: true,
        onPressed: () => setState(() => manual = !manual),
      ),
      if (manual) ...[
        field('模型 ID'),
        AideaButton(
          '添加模型',
          onPressed: () => setState(() {
            final id = read('模型 ID');
            if (id.isEmpty || RegExp(r'[,\s，]').hasMatch(id)) {
              error = '请一次填写一个模型 ID';
              return;
            }
            error = null;
            ids.add(id);
            enabled.add(id);
            only = false;
            fields['模型 ID']!.clear();
          }),
        ),
      ],
      AideaButtonListItem(
        '高级选项',
        subtitle: '接口协议、内部标识、请求路径与请求头',
        chevron: true,
        onPressed: () => setState(() => advanced = !advanced),
      ),
      if (advanced) ...[
        AideaSegmentedControl(
          items: {for (final v in Protocol.values) v: v.name},
          value: protocol,
          onChanged: (v) => setState(() => protocol = v),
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

  List<Widget> serverForm() => [
    field('ID'),
    AideaSegmentedControl(
      items: const {
        McpType.stdio: 'stdio',
        McpType.streamableHttp: 'streamable-http',
        McpType.sse: 'sse',
      },
      value: type,
      onChanged: (v) => setState(() => type = v),
    ),
    if (type == McpType.stdio) ...[
      field('命令'),
      field('参数', hint: 'JSON 数组'),
      field('工作目录'),
    ] else ...[
      field('URL'),
      field('Headers', hint: r'{"Authorization":"Bearer ${TOKEN}"}'),
    ],
    field('secretEnv', hint: '变量名，逗号分隔'),
    field('密钥', hint: 'JSON 对象 · 配置变化后重新填写', secret: true),
  ];
  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    spacing: gap,
    children: [
      Row(
        children: [
          Expanded(
            child: Text(
              widget.mcp
                  ? 'MCP 服务器'
                  : editing
                  ? '服务商详情'
                  : '添加服务商或模型',
              style: context.type.heading,
            ),
          ),
          AideaIconButton.close(onPressed: () => Navigator.pop(context)),
        ],
      ),
      Flexible(
        child: SingleChildScrollView(
          child: AbsorbPointer(
            absorbing: busy,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: gap,
              children: widget.mcp ? serverForm() : providerForm(context),
            ),
          ),
        ),
      ),
      if (error != null)
        Text(
          error!,
          style: context.type.body.copyWith(color: context.colors.critical),
        ),
      Row(
        children: [
          if (editing)
            AideaButton(
              '删除',
              role: AideaButtonRole.danger,
              onPressed: busy ? null : () => commit(true),
            ),
          const Spacer(),
          AideaButton('取消', onPressed: () => Navigator.pop(context)),
          const SizedBox(width: gap),
          if (editing || preset != null || widget.mcp)
            AideaButton(
              '保存',
              role: AideaButtonRole.primary,
              onPressed: busy ? null : () => commit(),
            ),
        ],
      ),
    ],
  );
}
