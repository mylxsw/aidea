part of 'desktop.dart';

String _acpName(LocalAcpAgent agent) => switch (agent) {
  LocalAcpAgent.codex => 'Codex',
  LocalAcpAgent.claudeCode => 'Claude Code',
};

String _acpState(LocalAcpStatus status) =>
    switch ((status.failure, status.account?.state)) {
      (LocalAcpFailure.notInstalled, _) => '安装包内缺少适配器',
      (LocalAcpFailure.launchFailed, _) => '沙盒内无法启动适配器',
      (LocalAcpFailure.authorizationChanged, _) => '账号已变化，请刷新',
      (final failure?, _) => '连接失败 · ${failure.name}',
      (_, LocalAcpAuthState.authenticated) => status.account?.label ?? '已登录',
      (_, LocalAcpAuthState.notRequired) => '可用',
      (_, LocalAcpAuthState.unauthenticated) => '未登录',
      (_, LocalAcpAuthState.unknown) => '身份未确认',
      _ => '尚未检查',
    };

class _LocalAcpSettings extends StatelessWidget {
  const _LocalAcpSettings(this.host);
  final LocalAcpHost host;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: host,
    builder: (context, _) => AideaSection(
      title: '本机 Agent',
      child: Column(
        children: [
          for (final agent in LocalAcpAgent.values) ...[
            ListTile(
              title: Text(_acpName(agent)),
              subtitle: Text(_acpState(host.status(agent))),
              trailing: TextButton(
                onPressed: () => guard(context, () async {
                  await host.refresh(agent);
                }),
                child: const Text('检查账号'),
              ),
            ),
            if (host.canLogout(agent))
              TextButton(
                onPressed: () => guard(context, () => host.logout(agent)),
                child: Text('退出 ${_acpName(agent)}'),
              ),
          ],
        ],
      ),
    ),
  );
}

class _LocalAcpWork extends StatefulWidget {
  const _LocalAcpWork(this.host);
  final LocalAcpHost host;

  @override
  State<_LocalAcpWork> createState() => _LocalAcpWorkState();
}

class _LocalAcpWorkState extends State<_LocalAcpWork> {
  final _input = TextEditingController();
  final _output = StringBuffer();
  LocalAcpAgent _agent = LocalAcpAgent.codex;
  bool _sending = false;
  bool _opening = false;
  String? _error;

  LocalAcpHost get host => widget.host;

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _error = null);
    try {
      await action();
    } on LocalAcpException catch (error) {
      if (mounted) {
        setState(
          () => _error = switch (error.failure) {
            LocalAcpFailure.workspaceUnavailable => '请选择并授权项目目录',
            LocalAcpFailure.authorizationChanged => '账号已变化，请开启新会话',
            LocalAcpFailure.authenticationRequired => '请先在设置检查本机账号',
            _ => '本机会话失败 · ${error.failure.name}',
          },
        );
      }
    } catch (_) {
      if (mounted) setState(() => _error = '本机操作失败，请检查配置和权限');
    }
  }

  Future<void> _open({bool resume = false}) async {
    setState(() => _opening = true);
    _output.clear();
    final agent = _agent;
    try {
      await _run(() async {
        await host.openWork(
          agent,
          resume: resume,
          approve: (_, request, cancelled) async {
            if (!mounted) return false;
            final tool = request['toolCall'];
            final title = tool is Map ? tool['title'] : null;
            var open = true;
            final dialog = showDialog<bool>(
              context: context,
              builder: (context) {
                unawaited(
                  cancelled.then((_) {
                    if (open && context.mounted) {
                      ModalRoute.of(
                        context,
                      )?.navigator?.removeRoute(ModalRoute.of(context)!, false);
                    }
                  }),
                );
                return AlertDialog(
                  title: const Text('允许本机 Agent 操作？'),
                  content: Text(title is String ? title : '工作区操作'),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('拒绝'),
                    ),
                    TextButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('允许一次'),
                    ),
                  ],
                );
              },
            );
            try {
              return await dialog ?? false;
            } finally {
              open = false;
            }
          },
          onUpdate: (update) {
            final content = update.data['content'];
            if (mounted &&
                update.data['sessionUpdate'] == 'agent_message_chunk' &&
                content is Map &&
                content['text'] is String) {
              setState(() => _output.write(content['text']));
            }
          },
        );
        if (!mounted) await host.closeWork(agent);
      });
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (_sending || text.isEmpty) return;
    setState(() => _sending = true);
    try {
      await _run(() async {
        await host.prompt(_agent, text);
        if (mounted && _input.text.trim() == text) _input.clear();
      });
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  void initState() {
    super.initState();
    host.addListener(_clearInvalidatedWork);
  }

  void _clearInvalidatedWork() {
    if (host.work(_agent)?.session == null && _output.isNotEmpty) {
      setState(_output.clear);
    }
  }

  @override
  void dispose() {
    host.removeListener(_clearInvalidatedWork);
    unawaited(host.closeWork(_agent));
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: host,
    builder: (context, _) {
      final client = host.work(_agent);
      final connected = client?.connected == true;
      return ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 560),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('本机 Work', style: Theme.of(context).textTheme.titleLarge),
              DropdownButton<LocalAcpAgent>(
                value: _agent,
                onChanged: _opening || _sending
                    ? null
                    : (agent) async {
                        if (agent == null || agent == _agent) return;
                        await host.closeWork(_agent);
                        if (mounted) {
                          setState(() {
                            _agent = agent;
                            _output.clear();
                            _error = null;
                          });
                        }
                      },
                items: [
                  for (final agent in LocalAcpAgent.values)
                    DropdownMenuItem(
                      value: agent,
                      child: Text(_acpName(agent)),
                    ),
                ],
              ),
              Text(_acpState(host.status(_agent))),
              Text(
                host.workspace == null
                    ? '尚未选择项目'
                    : displayPath(host.workspace!),
              ),
              Wrap(
                children: [
                  TextButton(
                    onPressed: () => _run(() async {
                      await host.refresh(_agent);
                    }),
                    child: const Text('检查账号'),
                  ),
                  TextButton(
                    onPressed: () => _run(() async {
                      if (await choose() case final path?) {
                        await host.selectWorkspace(path);
                      }
                    }),
                    child: const Text('授权项目'),
                  ),
                  if (host.workspace != null)
                    TextButton(
                      onPressed: () => _run(host.revokeWorkspace),
                      child: const Text('撤销目录授权'),
                    ),
                  if (!connected)
                    TextButton(
                      onPressed: _opening ? null : _open,
                      child: const Text('开启会话'),
                    ),
                  if (!connected && host.canResume(_agent))
                    TextButton(
                      onPressed: _opening ? null : () => _open(resume: true),
                      child: const Text('恢复会话'),
                    ),
                  if (connected)
                    TextButton(
                      onPressed: () => _run(() => host.closeWork(_agent)),
                      child: const Text('关闭会话'),
                    ),
                ],
              ),
              if (connected) ...[
                for (final option in [
                  client!.options.model,
                  client.options.thoughtLevel,
                ].nonNulls)
                  DropdownButton<String>(
                    value:
                        option.choices.any(
                          (choice) => choice.id == option.current,
                        )
                        ? option.current
                        : null,
                    items: [
                      for (final choice in option.choices)
                        DropdownMenuItem(
                          value: choice.id,
                          child: Text(choice.name),
                        ),
                    ],
                    onChanged: _sending
                        ? null
                        : (id) => _run(() async {
                            if (id == null) return;
                            if (option == client.options.model) {
                              await client.selectModel(id);
                            } else {
                              await client.selectThoughtLevel(id);
                            }
                          }),
                  ),
                TextField(
                  controller: _input,
                  onSubmitted: (_) => _send(),
                  decoration: const InputDecoration(hintText: '输入本机任务'),
                ),
                if (_sending)
                  TextButton(
                    onPressed: client.cancelPrompt,
                    child: const Text('取消'),
                  )
                else
                  TextButton(onPressed: _send, child: const Text('发送')),
              ],
              if (_error case final message?) Text(message),
              if (_output.isNotEmpty) SelectableText(_output.toString()),
            ],
          ),
        ),
      );
    },
  );
}
