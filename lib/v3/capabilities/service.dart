import 'dart:io';
import 'package:flutter_agent_harness/harness.dart';
import 'package:flutter_agent_harness/policy_host.dart'
    show createPolicy, digest;
import 'package:path/path.dart' as p;
import '../security/secret_store.dart';
import '../settings/store.dart';
import 'config.dart';

typedef SkillInfo = ({
  String name,
  String description,
  String path,
  bool enabled,
});
typedef McpTool = ({String name, String description, Json inputSchema});

enum ProbeState { online, failed, cancelled }

typedef ProbeResult = ({ProbeState state, List<McpTool> tools});

/// Preserve Harness discovery and workspace path checks when hiding individual skills.
class _EnabledSkills implements SkillSource {
  _EnabledSkills(this.files, this.disabled);
  final LocalCapabilities files;
  final Set<String> disabled;
  late HarnessPolicy gate;
  @override
  List<Json> catalog() => files
      .skillCatalog(gate)
      .where((s) => s['name'] != null && !disabled.contains(s['name']))
      .toList();
  @override
  SkillDocument load(String id) {
    final item = catalog().firstWhere((e) => e['id'] == id);
    final dir = files.skillDirectories.firstWhere(
      (d) => d.source == item['source'],
    );
    final path = Workspace(
      Directory(dir.root),
    ).resolve(p.join(dir.directory, item['name'], 'SKILL.md'));
    final file = File(path);
    if (file.lengthSync() > 65536) throw ToolFailure('skillTooLarge');
    return SkillDocument(path, file.readAsBytesSync());
  }
}

class CapabilityService {
  CapabilityService(this.settings, this._store, this.home, this.support);
  final V3SettingsStore settings;
  final SecretStore _store;
  final Directory home, support;
  final _probes = <Cancellation, Future<ProbeResult>>{};
  bool _closed = false;
  List<SkillDirectory> _dirs(Directory workspace) {
    final roots = {
      workspace.resolveSymbolicLinksSync(),
      home.resolveSymbolicLinksSync(),
    };
    return [
      for (final root in roots)
        (
          root: root,
          directory: '.agents/skills',
          source: p.join(root, '.agents/skills'),
        ),
      for (final dir in settings.skillDirectories)
        (
          root: p.dirname(p.absolute(dir)),
          directory: p.basename(dir),
          source: p.absolute(dir),
        ),
    ];
  }

  HarnessPolicy _gate(Directory workspace) => createPolicy(
    PolicyOptions(),
    Workspace(workspace),
    null,
    support,
    [],
    (_) {},
  );
  Future<List<SkillInfo>> scan(Directory workspace) async {
    final local = LocalCapabilities(
      {},
      environment: {},
      skillDirectories: _dirs(workspace),
    );
    try {
      final rows = await local.catalog(_gate(workspace));
      final disabled = settings.disabledSkills;
      return [
        for (final s in rows)
          if (s['name'] != null)
            (
              name: s['name'] as String,
              description: s['description'] as String,
              path: p.join(s['source'], s['name'], 'SKILL.md'),
              enabled: !disabled.contains(s['name']),
            ),
      ];
    } finally {
      await local.close();
    }
  }

  Future<void> enableSkill(String name, bool enabled) =>
      settings.enableSkill(name, enabled);

  String _key(McpServer s, String key) =>
      'mcp.${s.id}.${digest(s.source)}.$key';
  Future<void> secret(McpServer s, String key, String value) {
    if (!s.secretEnv.contains(key)) throw ArgumentError('未声明的密钥');
    return _store.write(_key(s, key), value);
  }

  Future<void> put(McpServer s) => _replace(s.id, s);
  Future<void> remove(String id) => _replace(id, null);
  Future<void> _replace(String id, McpServer? next) async {
    final old = await settings.replaceServer(id, next);
    if (old == null ||
        next != null && digest(old.source) == digest(next.source)) {
      return;
    }
    for (final name in old.secretEnv) {
      await _store.delete(_key(old, name));
    }
  }

  Future<Map<String, String>> _env(Iterable<McpServer> servers) async {
    final env = <String, String>{};
    for (final s in servers) {
      s.toJson();
      for (final key in s.secretEnv) {
        final value = await _store.read(_key(s, key));
        if (value == null || value.isEmpty) throw StateError('请配置 MCP 密钥');
        if (env.containsKey(key) && env[key] != value) {
          throw StateError('不同 MCP 密钥请使用不同环境变量名');
        }
        env[key] = value;
      }
    }
    return env;
  }

  Future<LocalCapabilities> open(Directory workspace) async {
    final servers = settings.servers.where((s) => s.enabled).toList();
    final env = await _env(servers);
    final dirs = _dirs(workspace);
    final disabled = settings.disabledSkills;
    return LocalCapabilities(
      {
        'mcp': {for (final s in servers) s.id: s.source},
      },
      environment: env,
      skillDirectories: dirs,
      skillSource: disabled.isEmpty
          ? null
          : _EnabledSkills(
              LocalCapabilities({}, environment: env, skillDirectories: dirs),
              disabled,
            ),
    );
  }

  Future<void> release(LocalCapabilities local) async {
    if (local.skillSource case final _EnabledSkills source) {
      await source.files.close();
    }
    await local.close();
  }

  PolicyOptions policy(
    LocalCapabilities local,
    Future<String> Function(Json) decide,
    Json model,
  ) {
    final disabled = settings.disabledTools;
    return PolicyOptions(
      model: model,
      privatePaths: [support.path],
      permissionMode: switch (settings.approval) {
        ApprovalMode.auto => 'bypassPermissions',
        ApprovalMode.ask => 'default',
        ApprovalMode.deny => 'plan',
      },
      decide: decide,
      capabilities: (gate) {
        gate.tools.removeWhere((name, _) => disabled.contains(name));
        if (local.skillSource case final _EnabledSkills source) {
          source.gate = gate;
        }
        return local.tools(gate)
          ..removeWhere((name, _) => disabled.contains(name));
      },
    );
  }

  Future<ProbeResult> probe(
    Directory workspace,
    McpServer server, {
    Cancellation? cancellation,
    Duration timeout = const Duration(seconds: 5),
  }) {
    final token = cancellation ?? Cancellation();
    if (_closed || _probes.containsKey(token)) throw StateError('探测不可用');
    return _probes[token] = _probe(workspace, server, token, timeout)
        .whenComplete(() {
          _probes.remove(token);
        });
  }

  Future<ProbeResult> _probe(
    Directory workspace,
    McpServer server,
    Cancellation token,
    Duration timeout,
  ) async {
    LocalCapabilities? local;
    try {
      final env = await _env([server]);
      if (token.cancelled) {
        return (state: ProbeState.cancelled, tools: <McpTool>[]);
      }
      local = LocalCapabilities({}, environment: env);
      final rows = await local.probeMcpServer(
        server.source,
        policy: _gate(workspace),
        cancellation: token,
        timeout: timeout,
      );
      return (
        state: ProbeState.online,
        tools: [
          for (final row in rows)
            (
              name: row['name'] as String,
              description: (row['description'] ?? '') as String,
              inputSchema: row['inputSchema'] as Json,
            ),
        ],
      );
    } catch (_) {
      return (
        state: token.cancelled ? ProbeState.cancelled : ProbeState.failed,
        tools: <McpTool>[],
      );
    } finally {
      await local?.close();
    }
  }

  Future<void> dispose() async {
    _closed = true;
    for (final token in _probes.keys) {
      token.cancel();
    }
    await Future.wait(_probes.values);
  }
}
