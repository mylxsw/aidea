import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart' show ValueNotifier, mapEquals;
import 'package:flutter_agent_harness/harness.dart';
import 'package:flutter_agent_harness/policy_host.dart' show createPolicy;
import 'package:path/path.dart' as p;
import '../security/secret_store.dart';
import '../scheduling/local_schedule_service.dart' show scheduleCreateToolName;
import '../settings/store.dart';
import 'config.dart';
import '../agent/script_execution.dart';

typedef SkillInfo = ({
  String name,
  String description,
  String path,
  bool enabled,
});
typedef McpTool = ({String name, String description, Json inputSchema});

enum ProbeState { online, unauthorized, failed, cancelled }

// Harness collapses HTTP failures into mcpHttpError. Observe only the status
// of its own requests in the probe zone, without sending a second request.
class _ProbeHttp implements HttpClient {
  _ProbeHttp(this.client);
  final HttpClient client;
  bool unauthorized = false;
  bool serverError = false;
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    final request = await client.openUrl(method, url);
    request.done.then((response) {
      if (response.statusCode >= 500) serverError = true;
      if (response.statusCode == HttpStatus.unauthorized) unauthorized = true;
    }).ignore();
    return request;
  }

  @override
  void close({bool force = false}) => client.close(force: force);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

typedef ProbeResult = ({ProbeState state, List<McpTool> tools});

// A packaged document has no writable path in the user's workspace.
final travelSkill = SkillDraft(
  'aidea-travel-plan',
  ['规划一次旅行', '带爸妈出游', '排个行程'],
  ['确认日期、人数和限制条件', '核对天气、开放时间与交通', '按每天的体力分配景点', '生成行程单并估算预算'],
  {'ask_user'},
);
const travelSource = 'builtin:aidea-travel-plan';

/// Preserve Harness discovery and workspace path checks when hiding individual skills.
class _EnabledSkills implements SkillSource {
  _EnabledSkills(this.files, this.disabled);
  final LocalCapabilities files;
  final Set<String> disabled;
  late HarnessPolicy gate;
  @override
  List<Json> catalog() {
    final rows = files.skillCatalog(gate);
    final name = travelSkill.name;
    final id = 'skills:$name';
    return [
      for (final row in rows)
        if (row['name'] != null && !disabled.contains(row['name']))
          _withTriggers(row),
      if (!disabled.contains(name) &&
          !rows.any((row) => row['id'] == id) &&
          gate.canDiscover('skill_activate', CapabilityResource(id, '1')))
        {
          'id': id,
          'name': name,
          'description': travelSkill.triggers.join('、'),
          'source': travelSource,
        },
    ];
  }

  // Harness exposes only description. Keep explicit activation phrases visible
  // in the model catalog, without altering the description shown in Settings.
  Json _withTriggers(Json row) {
    final dir = files.skillDirectories.first;
    if (row['source'] != dir.source) return row;
    try {
      final path = Workspace(
        Directory(dir.root),
      ).resolve(p.join(dir.directory, row['name'], 'SKILL.md'));
      final file = File(path);
      if (file.lengthSync() > 65536) return row;
      final handle = file.openSync();
      try {
        final header = utf8.decode(handle.readSync(8192), allowMalformed: true);
        final tags = SkillDraft.readTriggers(
          header,
          row['name'],
          row['description'],
        );
        if (tags != null) {
          return {
            ...row,
            'description': "${row['description']} · 触发说法：${tags.join('、')}",
          };
        }
      } finally {
        handle.closeSync();
      }
    } on FileSystemException {
      return row;
    } on ArgumentError {
      return row;
    }
    return row;
  }

  @override
  SkillDocument load(String id) {
    final item = catalog().firstWhere((e) => e['id'] == id);
    if (item['source'] == travelSource) {
      return SkillDocument(travelSource, utf8.encode(travelSkill.markdown));
    }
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

/// Harness binds a process environment to a LocalCapabilities instance.
/// Share the workspace policy, never the environment or the transport pool.
class TurnCapabilities {
  TurnCapabilities(
    this.host,
    this.servers,
    this.unavailable, {
    required this.credentialsComplete,
  });
  final LocalCapabilities host;
  final Map<String, LocalCapabilities> servers;
  final List<String> unavailable;
  final bool credentialsComplete;
  SkillSource? get skillSource => host.skillSource;
  Future<List<Json>> catalog(HarnessPolicy gate) => host.catalog(gate);
  Map<String, String> get environment =>
      servers.length == 1 ? servers.values.single.environment : const {};
  Iterable<String> get privateValues =>
      servers.values.expand((s) => s.environment.values);

  Future<void> close() async {
    await Future.wait([
      if (skillSource case final _EnabledSkills source) source.files.close(),
      host.close(),
      for (final server in servers.values) server.close(),
    ]);
  }

  Map<String, Tool> tools(HarnessPolicy gate) {
    // The host handles Skills and the capability inventory only. Bind both
    // permission resolution and execution to the same server-specific tool.
    final tools = host.tools(gate);
    if (servers.isEmpty) return tools;
    final bySource = <String, Map<String, Tool>>{};
    final refreshers = <Future<Map<String, Tool>> Function()>[];
    for (final entry in servers.entries) {
      bySource['mcp:${entry.key}'] = entry.value.tools(gate);
      if (gate.refreshConnectedTools case final refresh?) {
        refreshers.add(refresh);
      }
    }
    gate.refreshConnectedTools = () async {
      final connected = <String, Tool>{};
      for (final refresh in refreshers) {
        connected.addAll(await refresh());
      }
      return connected;
    };
    for (final name in ['mcp_discover', 'mcp_invoke']) {
      final original = tools[name];
      if (original == null) continue;
      Tool select(Json args) {
        final id = args['id'];
        if (id is! String) throw ToolFailure('invalidArguments');
        final source = name == 'mcp_invoke'
            ? id.split(':').take(2).join(':')
            : id;
        return bySource[source]?[name] ??
            (throw ToolFailure('unknownCapability'));
      }

      tools[name] = Tool(
        original.execute,
        schema: original.schema,
        modelSchema: original.modelSchema,
        meta: original.meta,
        discoveryRoles: original.discoveryRoles,
        credentialValues: () => privateValues,
        resolveCapability: (args) => select(args).resolveCapability!(args),
        start: (args, context) => select(args).start!(args, context),
      );
    }
    return tools;
  }
}

typedef _McpEnvironment = ({
  Map<McpServer, Map<String, String>> ready,
  List<String> unavailable,
  bool complete,
});

class CapabilityService {
  CapabilityService(
    this.settings,
    this._store,
    this.home,
    this.support, {
    this.mobile = false,
    this.chatWorkspace,
  }) {
    _syncConnections();
    settings.addListener(_syncConnections);
  }
  final V3SettingsStore settings;
  final SecretStore _store;
  final Directory home, support;
  final bool mobile;
  final String? chatWorkspace;

  bool isChatWorkspace(String path) =>
      p.dirname(path) == chatWorkspace && p.basename(path).startsWith('chat-');

  Directory? get desktopDefaultWorkspace {
    final path = settings.workspace;
    if (mobile || path == null) return null;
    try {
      final root = Directory(path).resolveSymbolicLinksSync();
      final chatRoot = chatWorkspace;
      if (chatRoot == null ||
          (root != chatRoot && !p.isWithin(chatRoot, root))) {
        return Directory(root);
      }
    } on FileSystemException {
      // The default folder may be disconnected.
    }
    return null;
  }

  Directory get chatSkillWorkspace => desktopDefaultWorkspace ?? home;

  bool supports(McpType type) => !mobile || type != McpType.stdio;

  void _checkTransport(McpServer server) {
    if (!supports(server.type)) throw StateError('移动端不支持本地 stdio，请使用远程 MCP');
  }

  Set<String> get unsupportedTools =>
      mobile ? const {'run_command', 'run_shell'} : const {};
  Set<String> get disabledTools => {
    ...settings.disabledTools,
    ...unsupportedTools,
  };

  ApprovalMode modeFor(String name) {
    if (unsupportedTools.contains(name)) return ApprovalMode.deny;
    if (requiresConfirmation(name)) return ApprovalMode.ask;
    if (settings.disabledTools.contains(name)) return ApprovalMode.deny;
    if (settings.approval == ApprovalMode.deny && !readTools.contains(name)) {
      return ApprovalMode.deny;
    }
    return _chosenMode(name);
  }

  ApprovalMode _chosenMode(String name) =>
      ApprovalMode.values.asNameMap()[settings.toolModes[name]] ??
      (readTools.contains(name) ? ApprovalMode.auto : settings.approval);

  /// Whether a tool asks before it runs once it is switched on. The composer
  /// marks these tools even while they are off.
  bool asksFirst(String name) =>
      requiresConfirmation(name) || _chosenMode(name) == ApprovalMode.ask;

  Future<void> changeMode(String name, ApprovalMode mode) async {
    if (!builtInTools.contains(name)) throw StateError('无法修改该工具');
    await settings.changeToolMode(name, mode);
  }

  final _probes = <Cancellation, Future<ProbeResult>>{};
  bool _closed = false;
  List<SkillDirectory> _dirs(Directory workspace) {
    // Only Skill discovery uses the default project for a managed Chat.
    // The session and its tools continue to use the conversation's own root.
    final local = isChatWorkspace(workspace.path)
        ? chatSkillWorkspace
        : workspace;
    final roots = {
      local.resolveSymbolicLinksSync(),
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

  Future<void> createSkill(
    Directory workspace,
    SkillDraft draft, {
    String? original,
  }) async {
    draft.validate();
    if (utf8.encode(draft.markdown).length > 65536) {
      throw StateError('Skill 内容过长');
    }
    final root = await workspace.resolveSymbolicLinks();
    final dir = Directory(p.join(root, '.agents', 'skills', draft.name));
    var parent = root;
    for (final segment in ['.agents', 'skills', draft.name]) {
      parent = p.join(parent, segment);
      if (await FileSystemEntity.isLink(parent)) {
        throw StateError('请使用工作区内的实际目录');
      }
    }
    await dir.create(recursive: true);
    if (await dir.resolveSymbolicLinks() != dir.path) {
      throw StateError('请检查工作区路径');
    }
    final file = File(p.join(dir.path, 'SKILL.md'));
    if (await FileSystemEntity.isLink(file.path)) throw StateError('不支持链接文件');
    if (original != null) {
      if (!await file.exists() || await file.readAsString() != original) {
        throw StateError('文件已变化，请重新打开');
      }
    } else {
      try {
        await file.create(exclusive: true);
      } on FileSystemException {
        throw StateError('名称已存在或目录不可写');
      }
    }
    try {
      await file.writeAsString(draft.markdown, flush: true);
      if (!(await scan(workspace)).any(
        (item) =>
            item.path == file.path && item.description == draft.description,
      )) {
        throw StateError('无法读回 Skill，请检查名称和说明');
      }
    } catch (_) {
      if (original == null) {
        await file.delete();
      } else {
        await file.writeAsString(original, flush: true);
      }
      rethrow;
    }
  }

  Future<void> enableSkill(String name, bool enabled) =>
      settings.enableSkill(name, enabled);

  Future<void> retryCleanup({bool interactive = false}) =>
      settings.retryCleanup(_store, interactive: interactive);

  // Drop both in-flight and cached results when this process learns about
  // another writer. Approval edits leave the transport identity unchanged.
  Map<String, (String, bool)> _connections = {};
  void _syncConnections() {
    final next = {
      for (final server in settings.servers)
        server.id: (settings.connectionVersion(server.id), server.enabled),
    };
    for (final id in _connections.keys) {
      if (_connections[id] != next[id]) _invalidateProbes(id);
    }
    _connections = next;
  }

  // A saved server's HTTP 5xx is local to this workspace and transport.
  // Never persist it as a login requirement or probe on every chat message.
  final _failedProbes = <(String, String), String>{};
  final _pendingProbes = <(String, String), Cancellation>{};
  (String, String) _scope(Directory workspace, McpServer server) {
    // Sessions canonicalize the root (e.g. /var vs /private/var on macOS).
    try {
      return (workspace.resolveSymbolicLinksSync(), server.id);
    } on FileSystemException {
      return (p.normalize(workspace.absolute.path), server.id);
    }
  }

  final availability = ValueNotifier<int>(0);
  final _results = <(String, String), ProbeResult>{};
  final _missing = <String>{};

  void _changed() {
    if (!_closed) availability.value++;
  }

  ProbeResult? resultFor(Directory workspace, McpServer server) {
    final result = _results[_scope(workspace, server)];
    // A credential challenge applies across roots, unlike a transport failure.
    if (settings.loginRequired(server.id) !=
        (result?.state == ProbeState.unauthorized)) {
      return null;
    }
    return result;
  }

  bool _blocked(Directory workspace, McpServer server) =>
      !supports(server.type) ||
      settings.loginRequired(server.id) ||
      serverFailed(workspace, server);

  ({String server, String slot})? blockedCredentialFor(Directory workspace) {
    final store = _store;
    if (store is! MacSecretStore || !store.hasBlockedKeys) return null;
    for (final server in _missingCredentialsFor(workspace)) {
      final version = settings.connectionVersion(server.id);
      for (final name in server.secretEnv) {
        final slot = server.slot(name, version);
        if (store.isBlocked(slot)) return (server: server.id, slot: slot);
      }
    }
    return null;
  }

  Iterable<McpServer> _missingCredentialsFor(Directory workspace) =>
      settings.servers.where(
        (s) => s.enabled && !_blocked(workspace, s) && _missing.contains(s.id),
      );

  List<String> unavailableFor(Directory workspace) => [
    for (final server in settings.servers)
      if (server.enabled &&
          supports(server.type) &&
          (_blocked(workspace, server) || _missing.contains(server.id)))
        server.id,
  ];

  void _credentialsMissing(String id, bool missing) {
    if (missing ? _missing.add(id) : _missing.remove(id)) _changed();
  }

  Future<void> refreshCredentials() async {
    for (final server in settings.servers.where((s) => s.enabled)) {
      if (_closed) return;
      await _checkCredentials(server);
    }
  }

  Future<void> _checkCredentials(McpServer server) async {
    if (!supports(server.type)) return;
    final connection = _connections[server.id];
    var missing = false;
    try {
      await _env(server);
    } catch (_) {
      missing = true;
    }
    if (_connections[server.id] == connection) {
      _credentialsMissing(server.id, missing);
    }
  }

  void _invalidateProbes(String id) {
    _results.removeWhere((key, _) => key.$2 == id);
    _missing.remove(id);
    _failedProbes.removeWhere((key, _) => key.$2 == id);
    _pendingProbes.removeWhere((key, _) => key.$2 == id);
  }

  bool serverFailed(Directory workspace, McpServer server) =>
      _failedProbes.isNotEmpty &&
      _failedProbes[_scope(workspace, server)] == server.sourceId;

  Future<void> secret(McpServer s, String key, String value) =>
      saveDraft(s, {key: value});

  Future<void> saveDraft(
    McpServer next,
    Map<String, String> values, {
    ({Directory workspace, ProbeResult result})? verified,
    String? expectedVersion,
    String? expectedSnapshot,
  }) async {
    _checkTransport(next);
    next.toJson();
    if (verified != null && verified.result.state != ProbeState.online) {
      throw ArgumentError('未成功连接');
    }
    if (!values.keys.every(next.secretEnv.contains)) {
      throw ArgumentError('未声明的密钥');
    }
    // This short locale collides with journal identity redaction. Keep
    // environment values private and fail before staging any replacement.
    if (values['LANG'] == 'en') {
      throw StateError('LANG 的短值与会话日志不兼容，请使用完整区域名（如 en_US.UTF-8）');
    }
    final id = next.id;
    final version = expectedVersion ?? settings.connectionVersion(id);
    final old = settings.servers.where((s) => s.id == id).firstOrNull;
    final sameSource = old != null && old.sourceId == next.sourceId;
    final credentials = <String, String>{};
    var changed = !sameSource;
    if (values.isNotEmpty) {
      for (final key in next.secretEnv) {
        final prior = sameSource
            ? await _store.read(next.slot(key, version))
            : null;
        final value = values[key] ?? prior;
        if (value != null) credentials[key] = value;
        if (value != prior) changed = true;
      }
    }

    // Stage a new keychain namespace before switching the settings pointer.
    // A losing writer can only roll back its own unpublished entries.
    final staged = changed ? newId() : null;
    try {
      if (staged != null) {
        for (final entry in credentials.entries) {
          await _store.write(next.slot(entry.key, staged), entry.value);
        }
      }
      await settings.replaceServer(
        id,
        next,
        expectedVersion: version,
        nextVersion: staged,
        expectedSnapshot: expectedSnapshot ?? old?.snapshot,
        verified: verified != null || changed,
      );
    } catch (_) {
      if (staged != null) {
        await settings.rollbackStaged(
          _store,
          credentials.keys.map((key) => next.slot(key, staged)),
        );
      }
      rethrow;
    }
    if (verified != null &&
        settings.connectionVersion(id) == (staged ?? version)) {
      final key = _scope(verified.workspace, next);
      _pendingProbes.remove(key);
      _failedProbes.remove(key);
      _results[key] = verified.result;
    }
    if (next.enabled && (changed || old?.enabled == false)) {
      await _checkCredentials(next);
    }
    _changed();
    await retryCleanup();
  }

  Future<void> put(
    McpServer s, {
    String? expectedVersion,
    String? expectedSnapshot,
  }) => saveDraft(
    s,
    {},
    expectedVersion: expectedVersion,
    expectedSnapshot: expectedSnapshot,
  );
  Future<void> remove(
    String id, {
    String? expectedVersion,
    String? expectedSnapshot,
  }) async {
    final version = expectedVersion ?? settings.connectionVersion(id);
    await settings.replaceServer(
      id,
      null,
      expectedVersion: version,
      expectedSnapshot: expectedSnapshot,
    );
    await retryCleanup();
  }

  Future<bool> needsLogin(McpServer server) async {
    if (!supports(server.type)) return false;
    if (settings.loginRequired(server.id)) return true;
    final version = settings.connectionVersion(server.id);
    for (final key in server.secretEnv) {
      if ((await _store.read(server.slot(key, version)) ?? '').isEmpty) {
        return true;
      }
    }
    return false;
  }

  Future<Map<String, String>> _env(McpServer server) async {
    server.toJson();
    final env = <String, String>{};
    final version = settings.connectionVersion(server.id);
    for (final key in server.secretEnv) {
      final value = await _store.read(server.slot(key, version));
      if (value == null || value.isEmpty) throw StateError('请配置 MCP 密钥');
      env[key] = value;
    }
    return env;
  }

  // Re-read after asynchronous keychain access. Only local preparation can
  // repeat here, never model requests, discovery or tool calls.
  Future<_McpEnvironment> _environment(Directory workspace) async {
    settings.refresh();
    for (var attempt = 0; attempt < 3; attempt++) {
      final before = _connections;
      final blocked = {
        for (final s in settings.servers)
          if (_blocked(workspace, s)) s.id,
      };
      final environment = await _readEnvironment(workspace);
      settings.refresh();
      if (mapEquals(before, _connections) &&
          settings.servers.every(
            (s) => blocked.contains(s.id) == _blocked(workspace, s),
          )) {
        return environment;
      }
    }
    throw StateError('MCP 配置正在更改，请稍后重试');
  }

  Future<_McpEnvironment> _readEnvironment(Directory workspace) async {
    final ready = <McpServer, Map<String, String>>{};
    final unavailable = <String>[];
    var complete = true;
    for (final s in settings.servers.where((s) => s.enabled)) {
      if (_blocked(workspace, s)) {
        unavailable.add(s.id);
        continue;
      }
      try {
        ready[s] = await _env(s);
        _credentialsMissing(s.id, false);
      } catch (_) {
        complete = false;
        _credentialsMissing(s.id, true);
        // Do not leak a keychain exception or prevent unrelated model calls.
        unavailable.add(s.id);
      }
    }
    return (ready: ready, unavailable: unavailable, complete: complete);
  }

  // Reply regeneration only needs a noninteractive redaction snapshot.
  // It must not open tools, skill roots or MCP transports.
  Future<({Iterable<String> values, bool complete})> replyCredentials(
    Directory workspace,
  ) async {
    try {
      final env = await _environment(workspace);
      return (
        values: [for (final values in env.ready.values) ...values.values],
        complete: env.complete,
      );
    } catch (_) {
      return (values: const <String>[], complete: false);
    }
  }

  Future<TurnCapabilities> open(Directory workspace) async {
    final env = await _environment(workspace);
    final dirs = _dirs(workspace);
    final disabled = settings.disabledSkills;
    final servers = {
      for (final MapEntry(key: server, :value) in env.ready.entries)
        server.id: LocalCapabilities({
          'mcp': {server.id: server.source},
        }, environment: value),
    };
    final sources = {
      for (final server in env.ready.keys) server.id: server.source,
    };
    return TurnCapabilities(
      LocalCapabilities(
        {'mcp': sources},
        environment: const {},
        skillDirectories: dirs,
        skillSource: _EnabledSkills(
          LocalCapabilities({}, environment: const {}, skillDirectories: dirs),
          disabled,
        ),
      ),
      servers,
      env.unavailable,
      credentialsComplete: env.complete,
    );
  }

  Future<void> release(TurnCapabilities local) => local.close();

  PolicyOptions policy(
    TurnCapabilities local,
    Future<String> Function(Json) decide,
    Json model, {
    Set<String> pendingTools = const {},
    Set<String> pendingIds = const {},
    Tool? scheduleCreate,
    ScriptExecution? scripts,
  }) {
    settings.refresh();
    // Restore the read capability (and thus its approval fingerprint) by
    // name, but only force the outstanding invocation through the prompt.
    final legacyPending = pendingIds.isEmpty ? pendingTools : const <String>{};
    final disabled = disabledTools;
    final modes = {for (final name in builtInTools) name: modeFor(name)};
    final servers = {for (final s in settings.servers) s.id: s};
    bool allowScript() =>
        !mobile &&
        ['read_file', 'write_file', 'run_command', scriptTool].every(
          (name) =>
              !disabledTools.contains(name) &&
              modeFor(name) != ApprovalMode.deny,
        );
    final canSchedule =
        scheduleCreate != null &&
        !disabled.contains(scheduleCreateToolName) &&
        settings.approval != ApprovalMode.deny;
    // A recovered proposal still needs a person, even after switching to auto.
    final custom =
        pendingTools.isNotEmpty ||
        pendingIds.isNotEmpty ||
        settings.toolModes.isNotEmpty ||
        servers.isNotEmpty ||
        scripts != null ||
        canSchedule;
    return PolicyOptions(
      model: model,
      privatePaths: [support.path],
      permissionMode: switch (settings.approval) {
        ApprovalMode.auto => custom ? 'default' : 'bypassPermissions',
        ApprovalMode.ask => 'default',
        ApprovalMode.deny => 'plan',
      },
      decide: (proposal) {
        final name = proposal['name'];
        if (name == scriptTool) {
          return scripts != null && allowScript()
              ? decide({
                  ...proposal,
                  'offers': ['once'],
                })
              : Future.value('deny');
        }
        if (name == scheduleCreateToolName) {
          return canSchedule
              ? decide({
                  ...proposal,
                  'offers': ['once'],
                })
              : Future.value('deny');
        }
        final resource = proposal['resource']?['id'];
        var mode = modes[name];
        if (resource is String && resource.startsWith('mcp:')) {
          final parts = resource.split(':');
          mode = parts.length == 3
              ? servers[parts[1]]?.modeFor(parts[2])
              : ApprovalMode.ask;
        }
        if (mode == ApprovalMode.deny) return Future.value('deny');
        if (pendingIds.contains(proposal['toolCallId']) ||
            legacyPending.contains(name) ||
            readTools.contains(name) &&
                !(pendingIds.isNotEmpty &&
                    pendingTools.contains(name) &&
                    mode == ApprovalMode.auto)) {
          return decide({
            ...proposal,
            'offers': ['once'],
          });
        }
        if (mode == ApprovalMode.auto) return Future.value('once');
        return decide(proposal);
      },
      capabilities: (gate) {
        // A session grant must not silently override a later settings change.
        gate.grants.removeWhere((rule) {
          final name = rule['tool'];
          return legacyPending.contains(name) ||
              name == scheduleCreateToolName ||
              !settings.offerSessionApproval ||
              settings.toolModes[name] == 'ask' ||
              name == 'mcp_invoke' ||
              (name is String && name.startsWith('mcp__'));
        });
        for (final name in readTools) {
          final tool = gate.tools[name];
          if (tool == null ||
              (modes[name] != ApprovalMode.ask &&
                  !pendingTools.contains(name))) {
            continue;
          }
          gate.tools[name] = Tool(
            tool.execute,
            workspaceRoot: tool.workspaceRoot,
            schema: tool.schema,
            modelSchema: tool.modelSchema,
            meta: tool.meta,
            start: tool.start,
            validate: tool.validate,
            prepare: tool.prepare,
            // The harness journals approval before execution and can recover it.
            // Keep the canonical read path for underlying path deny rules.
            discoveryRoles: {gate.role},
            resolveCapability: (args) => CapabilityResource(
              'workspace:$name',
              tool.metaFor(name).version,
              readPath: gate.resource(name, args)['path'] as String,
              requiresApproval: true,
            ),
          );
        }
        gate.tools.removeWhere((name, _) => disabled.contains(name));
        if (local.skillSource case final _EnabledSkills source) {
          source.gate = gate;
        }
        final runner = scripts?.register(gate, allowScript);
        return local.tools(gate)
          ..removeWhere(
            (name, _) =>
                disabled.contains(name) || name == scheduleCreateToolName,
          )
          ..addAll({
            if (canSchedule) scheduleCreateToolName: scheduleCreate,
            scriptTool: ?runner,
          });
      },
    );
  }

  Future<ProbeResult> probeSaved(Directory workspace, McpServer server) async {
    settings.refresh();
    if (!settings.servers.any(
      (s) => s.id == server.id && s.sourceId == server.sourceId,
    )) {
      return (state: ProbeState.cancelled, tools: <McpTool>[]);
    }
    final version = settings.connectionVersion(server.id);
    final key = _scope(workspace, server);
    final request = _pendingProbes[key] = Cancellation();
    try {
      var serverError = false;
      final result = await probe(
        workspace,
        server,
        cancellation: request,
        onServerError: () => serverError = true,
      );
      if (_closed) return result;
      settings.refresh();
      if (_pendingProbes[key] != request) return result;
      if (result.state == ProbeState.online ||
          result.state == ProbeState.unauthorized) {
        final required = result.state == ProbeState.unauthorized;
        if (settings.loginRequired(server.id) != required) {
          await settings.recordLogin(
            server,
            required,
            version: version,
            current: () => _pendingProbes[key] == request,
          );
        }
      }
      if (_pendingProbes[key] == request &&
          result.state != ProbeState.cancelled) {
        if (result.state == ProbeState.online) {
          _failedProbes.remove(key);
          _credentialsMissing(server.id, false);
        }
        if (serverError) _failedProbes[key] = server.sourceId;
        _results[key] = result;
        _changed();
      }
      return result;
    } finally {
      if (_pendingProbes[key] == request) _pendingProbes.remove(key);
    }
  }

  Future<ProbeResult> probe(
    Directory workspace,
    McpServer server, {
    Map<String, String> draft = const {},
    Cancellation? cancellation,
    Duration timeout = const Duration(seconds: 5),
    void Function()? onServerError,
  }) {
    final token = cancellation ?? Cancellation();
    _checkTransport(server);
    if (_closed || _probes.containsKey(token)) throw StateError('探测不可用');
    return _probes[token] =
        _probe(
          workspace,
          server,
          token,
          timeout,
          draft,
          onServerError,
        ).whenComplete(() {
          _probes.remove(token);
        });
  }

  Future<ProbeResult> _probe(
    Directory workspace,
    McpServer server,
    Cancellation token,
    Duration timeout,
    Map<String, String> draft,
    void Function()? onServerError,
  ) async {
    LocalCapabilities? local;
    _ProbeHttp? observer;
    try {
      server.toJson();
      final env = draft.isEmpty
          ? await _env(server)
          : {
              for (final k in server.secretEnv)
                k: draft[k] ?? (throw StateError('请填写密钥')),
            };
      if (token.cancelled) {
        return (state: ProbeState.cancelled, tools: <McpTool>[]);
      }
      local = LocalCapabilities({}, environment: env);
      Future<List<Json>> list() => local!.probeMcpServer(
        server.source,
        policy: _gate(workspace),
        cancellation: token,
        timeout: timeout,
      );
      final List<Json> rows;
      if (server.type == McpType.stdio) {
        rows = await list();
      } else {
        final http = observer = _ProbeHttp(HttpClient());
        rows = await HttpOverrides.runZoned(
          list,
          createHttpClient: (_) => http,
        );
      }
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
      if (!token.cancelled && observer?.serverError == true) {
        onServerError?.call();
      }
      return (
        state: token.cancelled
            ? ProbeState.cancelled
            : observer?.unauthorized == true
            ? ProbeState.unauthorized
            : ProbeState.failed,
        tools: <McpTool>[],
      );
    } finally {
      observer?.close(force: true);
      await local?.close();
    }
  }

  Future<void> dispose() async {
    if (_closed) return;
    _closed = true;
    settings.removeListener(_syncConnections);
    availability.dispose();
    for (final token in _probes.keys) {
      token.cancel();
    }
    await Future.wait(_probes.values);
  }
}
