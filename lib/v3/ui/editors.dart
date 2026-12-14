part of 'desktop.dart';

class _Editor extends StatefulWidget {
  const _Editor(this.app, {this.provider, this.server, this.mcp = false});
  final V3AppServices app;
  final ModelProviderConfig? provider;
  final McpServer? server;
  final bool mcp;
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
    final defaults = {
      'ID': server?.id ?? (widget.mcp ? '' : initial.id),
      'Base URL': initial.baseUrl,
      'Endpoint Path': initial.endpointPath,
      'Thinking Budget': initial.thinkingBudget?.toString(),
      'Model ID': s.customModels
          .where((m) => m.provider == old?.id)
          .map((m) => m.id)
          .join(','),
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

  Future<void> provider(String id, bool remove) async {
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
    final ids = list('Model ID');
    final next = ModelProviderConfig(
      id,
      read('Base URL'),
      protocol: protocol,
      endpointPath: optional('Endpoint Path'),
      thinkingBudget: optional('Thinking Budget') == null
          ? null
          : int.parse(read('Thinking Budget')),
      includeStreamUsage: usage,
    );
    final originChanged =
        old != null &&
        Uri.parse(old!.baseUrl).origin != Uri.parse(next.baseUrl).origin;

    if (ids.isEmpty ||
        !RegExp(r'^[a-z0-9][a-z0-9_-]{0,47}$').hasMatch(id) ||
        (next.thinkingBudget ?? 1) < 1) {
      throw StateError('请检查供应商 ID、模型和思考预算');
    }
    next.transport();
    final key = read('API Key');
    if (key.isEmpty &&
        (old == null || originChanged || read('Extra Headers').isNotEmpty)) {
      throw StateError('请填写 API Key 和所需请求头');
    }
    if (key.isNotEmpty) {
      await app.models.credentials(
        next,
        key: key,
        headers: map('Extra Headers'),
      );
    }
    providers.add(next);
    models.addAll(ids.map((m) => existing[m] ?? ModelDescriptor(id, m)));
    await s.save(providers: providers, customModels: models);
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
        await provider(id, remove);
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

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: gap,
      children: [
        Row(
          children: [
            Text(widget.mcp ? 'MCP 服务器' : '模型供应商', style: context.type.title),
            const Spacer(),
            AideaIconButton.close(onPressed: () => Navigator.pop(context)),
          ],
        ),
        if (!editing && !widget.mcp)
          Wrap(
            spacing: AideaSpacing.s1,
            runSpacing: AideaSpacing.s1,
            children: [
              for (final p in ModelProviderConfig.presets)
                AideaChip(
                  p.id,
                  selected: read('ID') == p.id,
                  onPressed: () => setState(() {
                    fields['ID']!.text = p.id;
                    fields['Base URL']!.text = p.baseUrl;
                    protocol = p.protocol;
                    for (final k in [
                      'API Key',
                      'Extra Headers',
                      'Model ID',
                      'Endpoint Path',
                    ]) {
                      fields[k]?.clear();
                    }
                  }),
                ),
            ],
          ),
        field('ID'),
        if (widget.mcp) ...[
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
        ] else ...[
          AideaSegmentedControl(
            items: {for (final v in Protocol.values) v: v.name},
            value: protocol,
            onChanged: (v) => setState(() => protocol = v),
          ),
          field('Base URL'),
          field('Endpoint Path', hint: '可选'),
          field('Model ID', hint: '多个模型用逗号分隔'),
          field('Thinking Budget', hint: '可选'),
          AideaButtonListItem(
            '流式用量统计',
            trailing: AideaSwitch(
              value: usage,
              onChanged: (v) => setState(() => usage = v),
            ),
          ),
          field('API Key', hint: editing ? '留空保留原凭据' : '存入钥匙串', secret: true),
          field('Extra Headers', hint: 'JSON 对象 · 与 Key 一起替换', secret: true),
        ],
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
                onPressed: () => commit(true),
              ),
            const Spacer(),
            AideaButton('保存', loading: busy, onPressed: commit),
          ],
        ),
      ],
    ),
  );
}
