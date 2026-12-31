import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_agent_harness/harness.dart'
    show
        Cancellation,
        DurableSession,
        ModelClient,
        ModelError,
        Transcript,
        newId;
import 'package:flutter_agent_harness/http_io.dart';
import 'package:path/path.dart' as p;

import '../account/controller.dart';
import 'mobile_sample.dart';
import '../agent/service.dart';
import '../agent/session.dart';
import '../capabilities/config.dart' show ApprovalMode;
import '../capabilities/service.dart';
import '../models/config.dart';
import '../models/reasoning.dart';
import '../models/router.dart';
import '../scheduling/desktop_host.dart';
import '../scheduling/local_schedule_service.dart';
import '../security/secret_store.dart';
import '../settings/store.dart';
import '../pairing/pairing.dart';
import '../pairing/phone_access_host.dart';
import '../pairing/phone_access_client.dart';
import 'local_acp_host.dart';

class _DurableReplyHistoryWriter implements ReplyHistoryWriter {
  const _DurableReplyHistoryWriter();

  @override
  Future<Transcript> read(DurableSession session) => session.read();

  @override
  Future<ReplyHistoryCommit?> apply(
    DurableSession session,
    ReplyHistoryEdit edit, {
    required Cancellation cancel,
    ModelClient? client,
  }) async {
    if (cancel.cancelled) return null;
    final sequence = edit.expected.sequence;
    String? deleteOperationId;
    switch (edit.action) {
      case ReplyHistoryAction.regenerate:
        try {
          await session.regenerate(
            runId: edit.target,
            expectedSequence: sequence,
            client: client!,
            cancel: cancel,
            // The client selects the wire model. Retain the host binding
            // when several configured providers use the same model ID.
            model: edit.modelBinding,
          );
        } on ModelError catch (e) {
          if (cancel.cancelled || e.kind == 'cancelled') return null;
          throw StateError('重新生成失败，已保留原回复');
        }
      case ReplyHistoryAction.delete:
        deleteOperationId = await session.deleteTurn(
          runId: edit.target,
          expectedSequence: sequence,
        );
      case ReplyHistoryAction.undo:
        await session.undoDelete(
          operationId: edit.target,
          expectedSequence: sequence,
        );
    }
    return (
      history: await session.read(),
      deleteOperationId: deleteOperationId,
    );
  }
}

typedef PhoneAccessClientConfiguration = ({
  PairingProfile? Function() identity,
  List<PairingAddress> trustedComputers,
});

class V3AppServices {
  V3AppServices._(
    this._native,
    this.keychain,
    this._http,
    this.settings,
    this.account,
    this.pairingHost,
    this.phoneAccessHost,
    this.pairingClient,
    this.phoneAccessClient,
    this.phoneAccessClientConfiguration,
    this.models,
    this.capabilities,
    this.agent,
    this._replyHistoryWriter,
    this.localSchedules,
    this._desktopScheduleHost,
  );
  final bool _native;
  final MacSecretStore? keychain;
  late final Future<void> credentialsReady;
  final http.Client _http;
  final V3SettingsStore settings;
  final AccountController account;
  final LocalPairingHost? pairingHost;
  final LocalPhoneAccessHost? phoneAccessHost;
  final LocalPairingClient? pairingClient;
  final LocalPhoneAccessClient? phoneAccessClient;
  final PhoneAccessClientConfiguration? phoneAccessClientConfiguration;
  final ModelRouter models;
  final CapabilityService capabilities;
  final AgentService agent;
  final LocalScheduleService? localSchedules;
  final DesktopScheduleHost? _desktopScheduleHost;
  String? get chatWorkspace => capabilities.chatWorkspace;
  final ReplyHistoryWriter? _replyHistoryWriter;
  LocalAcpHost? localAcp;
  VoidCallback? _accountBoundary;

  Future<String> latestRelease() async {
    final response = await _http
        .get(Uri.https('api.github.com', '/repos/mylxsw/aidea/releases/latest'))
        .timeout(const Duration(seconds: 12));
    if (response.statusCode == 404) throw StateError('暂无公开发布版本');
    if (response.statusCode != 200) throw StateError('暂时无法检查更新');
    final tag = jsonDecode(response.body)['tag_name'];
    if (tag is! String || tag.isEmpty) throw StateError('版本信息不可用');
    return tag;
  }

  bool get canEditReplies => _replyHistoryWriter != null;

  Future<bool> regenerateReply(
    String id,
    ReplyHistoryRevision expected,
    String runId,
    ModelDescriptor model, {
    bool adoptModel = true,
    String? expectedBinding,
  }) async =>
      await _editReply(
        id,
        ReplyHistoryEdit.regenerate(
          operationId: newId(),
          expected: expected,
          runId: runId,
          model: model,
          expectedBinding: expectedBinding,
        ),
        adoptModel: adoptModel,
      ) !=
      null;

  Future<String?> deleteReply(
    String id,
    ReplyHistoryRevision expected,
    String runId,
  ) async {
    final operationId = newId();
    final committed = await _editReply(
      id,
      ReplyHistoryEdit.delete(
        operationId: operationId,
        expected: expected,
        runId: runId,
      ),
    );
    return committed?.deleteOperationId;
  }

  Future<bool> undoReply(
    String id,
    ReplyHistoryRevision expected,
    String deletedOperationId,
  ) async =>
      await _editReply(
        id,
        ReplyHistoryEdit.undo(
          operationId: newId(),
          expected: expected,
          deletedOperationId: deletedOperationId,
        ),
      ) !=
      null;

  Future<ReplyHistoryCommit?> _editReply(
    String id,
    ReplyHistoryEdit edit, {
    bool adoptModel = false,
  }) async {
    final writer = _replyHistoryWriter;
    if (writer == null) throw UnsupportedError('当前会话日志暂不支持编辑回复');
    final session = await agent.open(id);
    return session.editReply(
      writer,
      edit,
      () {
        settings.refresh();
        final info = agent.info(id);
        final model = edit.model;
        if (!adoptModel || model == null) return info.thinking;
        final previous = settings.profile(info.model);
        return settings
            .profile(model)
            .switchFrom(previous, previous.resolve(info.thinking).name)
            .slot;
      },
      prepareRoute: adoptModel && edit.model != null
          ? (thinking) => agent.prepareReplyRoute(id, edit, thinking)
          : null,
      discardRoute: adoptModel && edit.model != null
          ? () => agent.discardReplyRoute(id, edit)
          : null,
    );
  }

  static Future<V3AppServices> bootstrap({
    Directory? directory,
    Directory? mobileBase,
    Directory? home,
    Directory? chatWorkspace,
    PairingHostOptions Function(AccountController, AgentService)? pairingHost,
    PhoneAccessHostOptions Function(AccountController, AgentService)?
    phoneAccessHost,
    PairingClientOptions Function(AccountController)? pairingClient,
    Iterable<PairingAddress> trustedPairingComputers = const [],
    http.Client? client,
    SecretStore? secrets,
    LocalScheduleHost Function(AgentService, AccountController)?
    localScheduleHost,
    DateTime Function()? localScheduleClock,
    String? localScheduleTimeZone,
    String apiBaseUrl = const String.fromEnvironment(
      'AIDEA_API_BASE_URL',
      defaultValue: 'https://ai-api.aicode.cc',
    ),
    String? version,
    Directory? localAcpHelpers,
    ReplyHistoryWriter? replyHistoryWriter = const _DurableReplyHistoryWriter(),
  }) async {
    // Apply the same HTTPS or loopback-only rule before restoring a login.
    ioTransport(apiBaseUrl);
    final useManagedChat = directory == null && mobileBase == null;
    final mobile =
        mobileBase != null ||
        (directory == null && (Platform.isIOS || Platform.isAndroid));
    if (mobile) {
      final support =
          mobileBase?.path ??
          (await NativeSecretStore.channel.invokeMethod<String>('support'))!;
      version ??= await NativeSecretStore.channel.invokeMethod<String>(
        'appVersion',
      );
      final base = mobileSample ? p.join(support, 'Sample') : support;
      directory = Directory(p.join(base, 'AIdea', 'V3'));
      home = await Directory(p.join(base, 'Workspace')).create(recursive: true);
      secrets ??= NativeSecretStore(prefix: mobileSample ? 'sample.' : '');
    }
    if (directory == null && version == null) {
      version = await MacSecretStore.channel.invokeMethod<String>('appVersion');
    }
    final root =
        directory ??
        Directory(
          p.join(
            (await MacSecretStore.channel.invokeMethod<String>('support'))!,
            'AIdea',
            'V3',
          ),
        );
    await root.create(recursive: true);
    final settings = V3SettingsStore(File(p.join(root.path, 'settings.json')));
    final store = secrets ?? MacSecretStore();
    final transport = client ?? http.Client();
    final account = AccountController(
      store,
      transport,
      Uri.parse(apiBaseUrl),
      version: version ?? '2.0.0',
    );
    final models = ModelRouter(account, settings, store);
    final userHome = home ?? Directory(Platform.environment['HOME']!);
    // The app creates a separate working directory for each Chat.
    final managedChat =
        chatWorkspace ??
        (useManagedChat && !mobileSample
            ? Directory(
                mobile
                    ? p.join(userHome.parent.path, 'Chat Workspace')
                    : p.join(root.parent.path, 'Chat Workspace'),
              )
            : null);
    if (managedChat != null) await managedChat.create(recursive: true);
    final chatRoot = managedChat?.resolveSymbolicLinksSync();
    if (mobile && chatRoot != null) {
      final legacyRoot = userHome.resolveSymbolicLinksSync();
      if (!p.equals(
            p.dirname(chatRoot),
            userHome.parent.resolveSymbolicLinksSync(),
          ) ||
          p.equals(chatRoot, legacyRoot) ||
          p.isWithin(legacyRoot, chatRoot) ||
          p.isWithin(chatRoot, legacyRoot) ||
          p.isWithin(chatRoot, root.resolveSymbolicLinksSync())) {
        throw StateError('Chat 空间必须独立于应用工作区和私有目录');
      }
    }
    final capabilities = CapabilityService(
      settings,
      store,
      userHome,
      root,
      mobile: mobile,
      chatWorkspace: chatRoot,
    );
    final agent = AgentService(root, models, capabilities);
    final pairings = Directory(p.join(root.path, 'pairing'));
    assert(pairingHost == null || phoneAccessHost == null);
    final accessOptions = mobile ? null : phoneAccessHost?.call(account, agent);
    final hostOptions =
        accessOptions?.pairing ??
        (mobile ? null : pairingHost?.call(account, agent));
    final host = hostOptions == null
        ? null
        : LocalPairingHost(
            File(p.join(pairings.path, 'phones.json')),
            hostOptions,
          );
    final access = accessOptions == null
        ? null
        : LocalPhoneAccessHost(
            host!,
            accessOptions,
            account,
            accountRevision: () => account.credentialRevision,
          );
    final clientOptions = mobile ? pairingClient?.call(account) : null;
    final phone = clientOptions == null
        ? null
        : LocalPairingClient(
            File(p.join(pairings.path, 'computers.json')),
            clientOptions,
          );
    final phoneAccess = clientOptions == null
        ? null
        : LocalPhoneAccessClient(phone!, clientOptions.identity, account);
    final trustedComputers = List<PairingAddress>.unmodifiable(
      trustedPairingComputers,
    );
    final phoneAccessConfiguration =
        clientOptions == null || trustedComputers.isEmpty
        ? null
        : (
            identity: clientOptions.identity,
            trustedComputers: trustedComputers,
          );
    if (mobile) {
      final workspace = agent.validateWorkspace(home!);
      if (settings.workspace != workspace) {
        await settings.save(workspace: workspace);
      }
    }
    late final V3AppServices services;
    final scheduleDirectory = Directory(p.join(root.path, 'local-schedules'));
    final desktopScheduleHost =
        !mobile &&
            directory == null &&
            Platform.isMacOS &&
            localScheduleHost == null
        ? DesktopScheduleHost(
            agent,
            account,
            await _scheduleDeviceId(scheduleDirectory),
            <T>(path, action) =>
                services._withScheduleDirectory<T>(path, action),
          )
        : null;
    final scheduleHost = mobile
        ? null
        : localScheduleHost?.call(agent, account) ?? desktopScheduleHost;
    final localSchedules = scheduleHost == null
        ? null
        : LocalScheduleService(
            scheduleDirectory,
            scheduleHost,
            now: localScheduleClock,
          );
    if (localSchedules != null) {
      final timeZone =
          localScheduleTimeZone ??
          (directory == null && Platform.isMacOS
              ? await MacSecretStore.channel.invokeMethod<String>(
                  'scheduleTimeZone',
                )
              : null);
      agent.scheduleCreationTool = (binding, currentJournal) =>
          localSchedules.creationTool(
            binding,
            defaultTimeZone: timeZone,
            allowed: () {
              settings.refresh();
              return currentJournal() &&
                  (desktopScheduleHost == null ||
                      !agent.info(binding.conversationId).model.official) &&
                  settings.approval != ApprovalMode.deny &&
                  !settings.disabledTools.contains(scheduleCreateToolName);
            },
          );
    }
    services = V3AppServices._(
      directory == null,
      store is MacSecretStore ? store : null,
      transport,
      settings,
      account,
      host,
      access,
      phone,
      phoneAccess,
      phoneAccessConfiguration,
      models,
      capabilities,
      agent,
      replyHistoryWriter,
      localSchedules,
      desktopScheduleHost,
    );
    if (services._native) {
      if (const bool.fromEnvironment('AIDEA_LOCAL_ACP') &&
          Platform.isMacOS &&
          !mobile) {
        final acp = services.localAcp = LocalAcpHost(
          root,
          agent.validateWorkspace,
          services.syncDirectories,
          helpers: localAcpHelpers,
        );
        final restored = await MacSecretStore.channel.invokeMethod<String>(
          'acpDirectory',
        );
        if (restored != null) {
          await acp.selectWorkspace(restored, remember: false);
        }
        var epoch = account.sessionEpoch;
        services._accountBoundary = () {
          final next = account.sessionEpoch;
          if (next == epoch) return;
          epoch = next;
          acp.invalidateAccounts();
        };
        account.addListener(services._accountBoundary!);
      }
      // The index is shared. Only use its selection to restore this window.
      if (agent.selected case final id?) {
        services._restoringWorkspace = agent.info(id).workspace;
      }
      await services.syncDirectories();
      settings.addListener(services.syncDirectories);
      agent.addListener(services.syncDirectories);
    }
    if (mobile && mobileSample) {
      try {
        services._sample = await startSample(services);
      } catch (_) {
        await services.dispose();
        rethrow;
      }
    }
    if (store is MacSecretStore) {
      var providers = settings.providerSnapshot;
      settings.addListener(() {
        final next = settings.providerSnapshot;
        final changed = providers != next;
        providers = next;
        final active = {
          for (final server in settings.servers.where((s) => s.enabled))
            for (final key in server.secretEnv)
              server.slot(key, settings.connectionVersion(server.id)),
        };
        store.invalidateWhere(
          (key) =>
              (changed && key.startsWith('byok.')) ||
              (key.startsWith('mcp.') && !active.contains(key)),
        );
      });
    }
    // Only local state and directory access gate the first frame. Start the
    // restore now so a later login/logout always wins the account epoch.
    services.credentialsReady = Future.wait([
      account.restore(),
      capabilities.refreshCredentials(),
      capabilities.retryCleanup(),
    ]).then<void>((_) {});
    services.credentialsReady.ignore();
    if (localSchedules != null) {
      services.credentialsReady.then<void>((_) {
        if (services._closing == null) localSchedules.start();
      }).ignore();
    }
    return services;
  }

  Future<void> retryKeychainAccess(
    String key, {
    bool Function()? beginRestore,
  }) async {
    final store = keychain;
    if (store == null || store.retrying || !store.isBlocked(key)) {
      return;
    }
    final epoch = account.sessionEpoch;
    await store.retry(key);
    if (_closing != null) return;
    if (key == AccountController.sessionKey &&
        epoch == account.sessionEpoch &&
        !account.signedIn &&
        (beginRestore?.call() ?? true)) {
      await account.restore();
      if (_closing == null && account.signedIn) await models.refreshCatalog();
    } else if (key.startsWith('mcp.')) {
      await capabilities.refreshCredentials();
    }
  }

  final failedDirectories = ValueNotifier<List<String>>(const []);
  String? _candidate;
  Future<void> useWorkspace(String? id, String path) async {
    if (_candidate != null) throw StateError('正在切换工作区');
    _candidate = path;
    try {
      if (_native) {
        // The native picker returns canonical paths. Report an occupied Chat
        // before trying to renew a bookmark for its app-managed directory.
        if (id == null) agent.checkDefaultWorkspaceOwnership(path);
        await syncDirectories();
        if (failedDirectories.value.contains(path) ||
            await MacSecretStore.channel.invokeMethod<bool>(
                  'workspaceAccess',
                  path,
                ) !=
                true) {
          throw StateError('请重新选择文件夹以授权访问');
        }
      }
      final root = Directory(path);
      if (id == null) {
        final canonical = agent.validateWorkspace(root);
        agent.checkDefaultWorkspaceOwnership(canonical);
        await settings.save(
          workspace: canonical,
          aroundCommit: agent.isChatWorkspace(canonical)
              ? (publish) {
                  agent.checkDefaultWorkspaceOwnership(canonical);
                  return publish();
                }
              : null,
        );
      } else {
        await agent.changeWorkspace(id, root);
      }
    } finally {
      _candidate = null;
      if (_native && _closing == null) await syncDirectories();
    }
  }

  String? _restoringWorkspace;
  AgentSession? _visibleSession;

  void showSession(AgentSession? session) {
    _restoringWorkspace = null;
    _visibleSession = session;
    if (_native && _closing == null) syncDirectories();
  }

  static Future<String> _scheduleDeviceId(Directory directory) async {
    final state = AtomicJson(File(p.join(directory.path, 'device.json')));
    try {
      await state.update((row) => row['id'] ??= newId());
      return state.data['id'] as String;
    } finally {
      await state.close();
    }
  }

  final _scheduleDirectories = <String, int>{};
  Future<T?> _withScheduleDirectory<T>(
    String path,
    Future<T> Function() action,
  ) async {
    if (_closing != null) return null;
    _scheduleDirectories.update(path, (count) => count + 1, ifAbsent: () => 1);
    try {
      await syncDirectories();
      final allowed = await MacSecretStore.channel.invokeMethod<bool>(
        'workspaceAccess',
        path,
      );
      if (allowed != true || _closing != null) return null;
      return await action();
    } finally {
      final count = _scheduleDirectories[path]!;
      if (count == 1) {
        _scheduleDirectories.remove(path);
      } else {
        _scheduleDirectories[path] = count - 1;
      }
      if (_closing == null) await syncDirectories();
    }
  }

  int _syncSequence = 0;
  Future<void> syncDirectories() async {
    final sequence = ++_syncSequence;
    final paths = {
      ?settings.workspace,
      ?localAcp?.workspace,
      ?_candidate,
      ...settings.skillDirectories,
      ?_restoringWorkspace,
      ?_visibleSession?.workspace.path,
      ...agent.busyWorkspaces,
      ..._scheduleDirectories.keys,
    }.where((path) => !agent.isChatWorkspace(path)).toList();
    List<String> failures;
    try {
      failures =
          await MacSecretStore.channel.invokeListMethod<String>(
            'directories',
            paths,
          ) ??
          paths;
    } on PlatformException {
      failures = paths;
    }
    if (_closing == null &&
        sequence == _syncSequence &&
        !listEquals(failures, failedDirectories.value)) {
      failedDirectories.value = failures;
    }
  }

  HttpServer? _sample;
  Future<void>? _closing;
  Future<void> dispose() => _closing ??= _dispose();
  Future<void> _dispose() async {
    await _sample?.close(force: true);
    settings.removeListener(syncDirectories);
    agent.removeListener(syncDirectories);
    if (_accountBoundary case final listener?) account.removeListener(listener);
    failedDirectories.dispose();
    try {
      try {
        try {
          if (localSchedules case final schedules?) await schedules.close();
        } finally {
          try {
            if (phoneAccessHost case final access?) await access.close();
          } finally {
            if (pairingHost case final host?) await host.close();
            try {
              phoneAccessClient?.close();
            } finally {
              if (pairingClient case final phone?) await phone.close();
            }
          }
        }
      } finally {
        await Future.wait([
          // Run the synchronous host disposal first while allowing the shared
          // services to close even if it throws.
          Future<void>.sync(() => _desktopScheduleHost?.dispose()),
          if (localAcp case final acp?) acp.close(),
          agent.close(),
          capabilities.dispose(),
          settings.close(),
        ]);
      }
    } finally {
      models.dispose();
      account.dispose();
      keychain?.dispose();
      _http.close();
      if (_native) {
        await MacSecretStore.channel.invokeListMethod<String>(
          'directories',
          <String>[],
        );
      }
    }
  }
}
