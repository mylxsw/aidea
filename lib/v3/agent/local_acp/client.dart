import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_agent_harness/harness.dart'
    show Cancellation, Json, newId;
import 'package:path/path.dart' as p;

part 'authorization.dart';
part 'options.dart';
part 'transport.dart';

enum LocalAcpAgent {
  codex('codex-acp'),
  claudeCode('claude-agent-acp');

  const LocalAcpAgent(this.executable);
  final String executable;
}

enum LocalAcpFailure {
  unsupportedPlatform,
  notInstalled,
  launchFailed,
  disconnected,
  timedOut,
  protocol,
  authenticationRequired,
  authorizationChanged,
  workspaceUnavailable,
  busy,
  unsupported,
  invalidSelection,
  sessionUnavailable,
  rejected,
}

class LocalAcpException implements Exception {
  const LocalAcpException(
    this.failure, {
    this.method,
    this.rpcCode,
    this.osCode,
  });

  final LocalAcpFailure failure;
  final String? method;
  final int? rpcCode, osCode;

  // Adapter errors and stderr can contain credentials and local paths.
  @override
  String toString() => 'Local ACP: ${failure.name}';
}

enum LocalAcpAuthState { unknown, authenticated, unauthenticated, notRequired }

typedef LocalAcpAccount = ({LocalAcpAuthState state, String? label});
typedef LocalAcpAuthMethod = ({String id, String name});
typedef LocalAcpSessionRef = ({
  LocalAcpAgent agent,
  String cwd,
  String sessionId,
  String authorizationGeneration,
});
typedef LocalAcpUpdate = ({LocalAcpSessionRef session, Json data, bool replay});
typedef LocalAcpApproval =
    FutureOr<bool> Function(
      LocalAcpSessionRef session,
      Json request,
      Future<void> turnEnded,
    );

/// One desktop ACP process with at most one Work session. Use a fresh client
/// when switching Agent or workspace, and keep the old reference for reopening.
final class LocalAcpClient {
  LocalAcpClient._(
    this.agent,
    this._validateWorkspace,
    this._approve,
    this._timeout,
    this._authorization,
    this._requireApprovalMode,
    this._requireKnownAccount,
    Process process,
  ) {
    _rpc = _AcpTransport(process, _notification, _request, _transportChanged);
    _authorization._connections.add(this);
  }

  /// [validateWorkspace] is the Work host's authorization and canonicalization
  /// function (e.g. AgentService.validateWorkspace for a user-selected folder).
  /// [approve] is the existing host's one-time approval path. With no approval
  /// callback all incoming permission requests fail closed.
  ///
  /// Executable overrides and environment values come from trusted host
  /// configuration. This client never needs application account credentials.
  static Future<LocalAcpClient> connect(
    LocalAcpAgent agent, {
    required String Function(Directory) validateWorkspace,
    LocalAcpApproval? approve,
    required LocalAcpAuthorization authorization,
    String? executable,
    List<String> arguments = const [],
    Map<String, String> environment = const {},
    bool inheritEnvironment = true,
    bool requireApprovalMode = false,
    bool requireKnownAccount = false,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    if (!(Platform.isMacOS || Platform.isLinux || Platform.isWindows)) {
      throw const LocalAcpException(LocalAcpFailure.unsupportedPlatform);
    }
    if (timeout <= Duration.zero) throw ArgumentError.value(timeout, 'timeout');
    if (authorization.agent != agent) throw ArgumentError.value(agent, 'agent');
    if (authorization._changing) {
      throw const LocalAcpException(LocalAcpFailure.busy);
    }
    final generation = authorization._generation;
    final env = _agentEnvironment(agent, environment, inheritEnvironment);
    final program = _findExecutable(executable ?? agent.executable, env);
    if (program == null) {
      throw const LocalAcpException(LocalAcpFailure.notInstalled);
    }
    final Process process;
    try {
      process = await Process.start(
        program,
        arguments,
        workingDirectory: Directory.systemTemp.path,
        environment: env,
        includeParentEnvironment: false,
      );
    } on ProcessException catch (error) {
      final absent =
          error.errorCode == 2 || (Platform.isWindows && error.errorCode == 3);
      throw LocalAcpException(
        absent ? LocalAcpFailure.notInstalled : LocalAcpFailure.launchFailed,
        osCode: error.errorCode,
      );
    }
    final client = LocalAcpClient._(
      agent,
      validateWorkspace,
      approve,
      timeout,
      authorization,
      requireApprovalMode,
      requireKnownAccount,
      process,
    );
    try {
      client._requireGeneration(generation);
      await client._call('initialize', {
        'protocolVersion': 1,
        'clientInfo': {'name': 'aidea', 'title': 'AIdea', 'version': '3'},
        // Client-side filesystem, terminal and gateway capabilities are absent.
        'clientCapabilities': <String, dynamic>{},
      }, apply: client._initialize);
      return client;
    } catch (_) {
      await client.close();
      rethrow;
    }
  }

  final LocalAcpAgent agent;
  final String Function(Directory) _validateWorkspace;
  final LocalAcpApproval? _approve;
  final Duration _timeout;
  final LocalAcpAuthorization _authorization;
  final bool _requireApprovalMode;
  final bool _requireKnownAccount;
  late final _AcpTransport _rpc;
  final _updates = StreamController<LocalAcpUpdate>.broadcast();
  final _changes = StreamController<void>.broadcast();
  Json _capabilities = const {};
  LocalAcpSessionRef? _session, _loading;
  List<LocalAcpAuthMethod> _authMethods = const [];
  LocalAcpAccount _account = (state: LocalAcpAuthState.unknown, label: null);
  LocalAcpOptions _options = const LocalAcpOptions._();
  String? _version;
  bool _busy = false;
  bool _opening = false;
  bool _invalidated = false;
  int _accountPushes = 0;
  Cancellation? _turn;
  Timer? _cancelDeadline;

  Stream<LocalAcpUpdate> get updates => _updates.stream.where(
    (event) =>
        event.session.authorizationGeneration == _authorization._generation,
  );
  Stream<void> get changes => _changes.stream;
  bool get connected => _rpc.connected;
  String? get version => _version;
  LocalAcpSessionRef? get session => _session;
  LocalAcpAccount get account =>
      connected ? _account : (state: LocalAcpAuthState.unknown, label: null);
  List<LocalAcpAuthMethod> get authMethods => _authMethods;
  LocalAcpOptions get options =>
      connected ? _options : const LocalAcpOptions._();
  bool get supportsLoad => _capabilities['loadSession'] == true;
  bool get supportsLogout => _object(_capabilities['auth'])['logout'] is Json;
  bool get supportsPreview =>
      _object(_capabilities['sessionCapabilities'])['options'] is Json;
  bool get _supportsStatus => _object(_capabilities['auth'])['status'] is Json;
  bool get _legacyStatus =>
      _object(_capabilities['_meta'])['authStatus'] is Json;

  void _initialize(Json response) {
    if (response['protocolVersion'] != 1) {
      throw const LocalAcpException(
        LocalAcpFailure.protocol,
        method: 'initialize',
      );
    }
    _capabilities = _object(response['agentCapabilities']);
    _version = _text(_object(response['agentInfo'])['version']);
    _authMethods = List.unmodifiable([
      for (final entry in _array(response['authMethods']))
        if (entry case {'id': String id, 'name': String name})
          (id: id, name: name),
    ]);
  }

  Future<LocalAcpAccount> refreshAccount() => _exclusive(_refreshAccount);

  Future<LocalAcpAccount> _refreshAccount() async {
    final generation = _authorization._generation;
    final pushes = _accountPushes;
    void applyAccount(Json response, void Function(Json) read) {
      if (generation == _authorization._generation &&
          pushes == _accountPushes) {
        read(response);
      }
    }

    if (_supportsStatus) {
      try {
        await _call(
          'auth/status',
          {},
          apply: (response) => applyAccount(response, _readAccount),
        );
        return account;
      } on LocalAcpException catch (error) {
        if (error.failure != LocalAcpFailure.unsupported) rethrow;
      }
    }
    if (agent == LocalAcpAgent.codex && _legacyStatus) {
      try {
        await _call(
          'authentication/status',
          {},
          apply: (response) => applyAccount(response, _readLegacyAccount),
        );
      } on LocalAcpException catch (error) {
        if (error.failure != LocalAcpFailure.unsupported) rethrow;
      }
    }
    return account;
  }

  /// Login is explicitly initiated by the host with an advertised method.
  /// Claude versions offering no method here use their native CLI login.
  Future<void> authenticate(String methodId) => _exclusive(() async {
    if (_session != null) {
      throw const LocalAcpException(LocalAcpFailure.busy);
    }
    if (!_authMethods.any((method) => method.id == methodId)) {
      throw const LocalAcpException(LocalAcpFailure.unsupported);
    }
    await _changeAuthentication(() async {
      await _call('authenticate', {
        'methodId': methodId,
      }, timeout: const Duration(minutes: 5));
      await _refreshAccount();
    });
  });

  /// Use a settings connection, after closing the provider's Work connections.
  Future<LocalAcpAccount> logout() => _exclusive(() async {
    if (_session != null) {
      throw const LocalAcpException(LocalAcpFailure.busy);
    }
    if (!supportsLogout) {
      throw const LocalAcpException(LocalAcpFailure.unsupported);
    }
    return _changeAuthentication(() async {
      await _call('logout', {});
      return _refreshAccount();
    });
  });

  Future<T> _changeAuthentication<T>(Future<T> Function() change) async {
    if (_authorization._changing) {
      throw const LocalAcpException(LocalAcpFailure.busy);
    }
    _authorization._changing = true;
    try {
      _authorization._rotate(observer: this);
      return await change();
    } finally {
      _authorization._changing = false;
    }
  }

  /// Null means this version needs a Work session to obtain its options.
  Future<LocalAcpOptions?> preview(Directory workspace) => _exclusive(() async {
    if (!supportsPreview) return null;
    final cwd = _workspace(workspace);
    if (_account.state == LocalAcpAuthState.unknown) await _refreshAccount();
    _requireAccount();
    final generation = _authorization._generation;
    final response = await _call('session/options', {'cwd': cwd});
    _requireGeneration(generation);
    _requireAccount();
    return LocalAcpOptions._read(response['configOptions']);
  });

  /// Reopen only a reference previously saved by the Work host. Replay
  /// notifications are tagged so the host can stage them until open succeeds.
  Future<LocalAcpSessionRef> open(
    Directory workspace, {
    LocalAcpSessionRef? restore,
  }) => _exclusive(() async {
    if (_session != null) {
      throw const LocalAcpException(LocalAcpFailure.busy);
    }
    final cwd = _workspace(workspace);
    if (restore != null &&
        (restore.agent != agent ||
            restore.cwd != cwd ||
            restore.sessionId.isEmpty)) {
      throw const LocalAcpException(LocalAcpFailure.sessionUnavailable);
    }
    if (restore != null && !supportsLoad) {
      throw const LocalAcpException(LocalAcpFailure.unsupported);
    }
    if (_account.state == LocalAcpAuthState.unknown) await _refreshAccount();
    _requireAccount();
    final generation = _authorization._generation;
    if (restore != null &&
        (restore.authorizationGeneration != generation ||
            !_authorization._canRestore)) {
      throw const LocalAcpException(LocalAcpFailure.authorizationChanged);
    }
    _opening = true;
    _loading = restore;
    try {
      await _call(
        restore == null ? 'session/new' : 'session/load',
        {
          'cwd': cwd,
          'mcpServers': [],
          if (restore != null) 'sessionId': restore.sessionId,
        },
        apply: (response) {
          final id = restore?.sessionId ?? _text(response['sessionId']);
          if (id == null ||
              (response['sessionId'] != null && response['sessionId'] != id)) {
            throw const LocalAcpException(LocalAcpFailure.protocol);
          }
          _session = (
            agent: agent,
            cwd: cwd,
            sessionId: id,
            authorizationGeneration: generation,
          );
          _loading = null;
          _replaceOptions(response['configOptions']);
        },
      );
      _requireGeneration(generation);
      return _session!;
    } finally {
      _opening = false;
      _loading = null;
    }
  });

  Future<LocalAcpOptions> selectModel(String id) => _select(id, model: true);
  Future<LocalAcpOptions> selectThoughtLevel(String id) =>
      _select(id, model: false);

  Future<LocalAcpOptions> _select(String id, {required bool model}) =>
      _exclusive(() async {
        final session = _requireSession();
        final option = model ? options.model : options.thoughtLevel;
        if (option == null ||
            !option.choices.any((choice) => choice.id == id)) {
          throw const LocalAcpException(LocalAcpFailure.invalidSelection);
        }
        await _setOption(session, option.id, id);
        _requireGeneration(session.authorizationGeneration);
        return options;
      });

  Future<void> _setOption(
    LocalAcpSessionRef session,
    String config,
    String id,
  ) => _call(
    'session/set_config_option',
    {'sessionId': session.sessionId, 'configId': config, 'value': id},
    apply: (response) {
      if (response['configOptions'] is! List) {
        throw const LocalAcpException(LocalAcpFailure.protocol);
      }
      _replaceOptions(response['configOptions']);
    },
  );

  // Both providers can start in an automatic mode. Prefer their user-approval
  // preset so the Work host receives their approval requests.
  Future<void>? _prepareApprovalMode(LocalAcpSessionRef session) {
    final mode = options._mode;
    if (mode == null) {
      if (_requireApprovalMode) {
        throw const LocalAcpException(LocalAcpFailure.unsupported);
      }
      return null;
    }
    final expected = switch (agent) {
      LocalAcpAgent.codex => 'read-only',
      LocalAcpAgent.claudeCode => 'default',
    };
    if (mode.current == expected) return null;
    if (!mode.choices.any((choice) => choice.id == expected)) {
      throw const LocalAcpException(LocalAcpFailure.unsupported);
    }
    return _setOption(session, mode.id, expected).then((_) {
      _requireSession();
      if (options._mode?.current != expected) {
        throw const LocalAcpException(LocalAcpFailure.rejected);
      }
    });
  }

  /// Sends one explicit turn. A failed or disconnected turn is never replayed.
  Future<String> prompt(String text) => _exclusive(() async {
    final session = _requireSession();
    final turn = _turn = Cancellation();
    try {
      if (_prepareApprovalMode(session) case final prepared?) await prepared;
      _requireGeneration(session.authorizationGeneration);
      if (turn.cancelled) return 'cancelled';
      late String stopReason;
      await _call(
        'session/prompt',
        {
          'sessionId': session.sessionId,
          'prompt': [
            {'type': 'text', 'text': text},
          ],
        },
        noDeadline: true,
        apply: (response) {
          stopReason =
              _text(response['stopReason']) ??
              (throw const LocalAcpException(LocalAcpFailure.protocol));
        },
      );
      _requireGeneration(session.authorizationGeneration);
      return stopReason;
    } finally {
      turn.cancel();
      _turn = null;
      _cancelDeadline?.cancel();
    }
  });

  void cancelPrompt() {
    final turn = _turn;
    if (turn == null || turn.cancelled || !connected) return;
    turn.cancel();
    if (!_rpc.hasPrompt) return;
    _rpc.notify('session/cancel', {'sessionId': _session!.sessionId});
    _cancelDeadline = Timer(_timeout, () {
      unawaited(
        _rpc.close(
          const LocalAcpException(
            LocalAcpFailure.timedOut,
            method: 'session/cancel',
          ),
        ),
      );
    });
  }

  Future<void> close() async {
    _authorization._connections.remove(this);
    _cancelDeadline?.cancel();
    _turn?.cancel();
    await _rpc.close();
    unawaited(_updates.close());
    unawaited(_changes.close());
  }

  Future<T> _exclusive<T>(Future<T> Function() action) async {
    if (_invalidated) {
      throw const LocalAcpException(LocalAcpFailure.authorizationChanged);
    }
    if (!connected) {
      throw const LocalAcpException(LocalAcpFailure.disconnected);
    }
    if (_busy) throw const LocalAcpException(LocalAcpFailure.busy);
    _busy = true;
    try {
      return await action();
    } finally {
      _busy = false;
    }
  }

  String _workspace(Directory directory) {
    try {
      final path = _validateWorkspace(directory);
      if (p.isAbsolute(path)) return path;
    } catch (_) {
      throw const LocalAcpException(LocalAcpFailure.workspaceUnavailable);
    }
    throw const LocalAcpException(LocalAcpFailure.workspaceUnavailable);
  }

  LocalAcpSessionRef _requireSession() {
    final session = _session;
    if (session == null) {
      throw const LocalAcpException(LocalAcpFailure.sessionUnavailable);
    }
    if (_workspace(Directory(session.cwd)) != session.cwd) {
      throw const LocalAcpException(LocalAcpFailure.workspaceUnavailable);
    }
    _requireAccount();
    _requireGeneration(session.authorizationGeneration);
    return session;
  }

  void _requireAccount() {
    if (_account.state == LocalAcpAuthState.unauthenticated ||
        (_requireKnownAccount && _account.state == LocalAcpAuthState.unknown)) {
      throw const LocalAcpException(LocalAcpFailure.authenticationRequired);
    }
  }

  Future<Json> _call(
    String method,
    Json params, {
    void Function(Json)? apply,
    Duration? timeout,
    bool noDeadline = false,
  }) async {
    try {
      return await _rpc.call(
        method,
        params,
        noDeadline ? null : timeout ?? _timeout,
        apply,
      );
    } on LocalAcpException catch (error) {
      if (error.failure == LocalAcpFailure.authenticationRequired) {
        _setAccount(LocalAcpAuthState.unauthenticated);
      }
      rethrow;
    }
  }

  void _replaceOptions(Object? raw) {
    if (_account.state == LocalAcpAuthState.unauthenticated || _invalidated) {
      return;
    }
    _options = LocalAcpOptions._read(raw);
    _changed();
  }

  void _changed() {
    if (!_changes.isClosed) _changes.add(null);
  }

  void _transportChanged() {
    if (!connected) _authorization._connections.remove(this);
    _changed();
  }

  void _authorizationChanged({required bool keepObserver}) {
    _account = (state: LocalAcpAuthState.unknown, label: null);
    _options = const LocalAcpOptions._();
    if (keepObserver && _session == null && !_opening) {
      _changed();
      return;
    }
    _invalidated = true;
    _cancelDeadline?.cancel();
    _turn?.cancel();
    _session = null;
    _loading = null;
    unawaited(
      _rpc.close(const LocalAcpException(LocalAcpFailure.authorizationChanged)),
    );
  }

  void _requireGeneration(String generation) {
    if (_invalidated || generation != _authorization._generation) {
      throw const LocalAcpException(LocalAcpFailure.authorizationChanged);
    }
  }

  void _setAccount(
    LocalAcpAuthState state, {
    String? label,
    String? email,
    String? organization,
  }) {
    _authorization._observe(this, (
      state: state,
      email: email,
      label: label,
      organization: organization,
    ));
    _account = (state: state, label: email ?? label);
    if (state == LocalAcpAuthState.unauthenticated) {
      _options = const LocalAcpOptions._();
    }
    _changed();
  }

  void _readAccount(Json row) {
    final state = switch (row['state']) {
      'authenticated' => LocalAcpAuthState.authenticated,
      'unauthenticated' => LocalAcpAuthState.unauthenticated,
      'not_required' => LocalAcpAuthState.notRequired,
      _ => LocalAcpAuthState.unknown,
    };
    final accounts = _array(row['accounts']).whereType<Json>();
    final active = accounts.where((item) => item['active'] == true);
    final account = active.length == 1
        ? active.first
        : accounts.length == 1
        ? accounts.first
        : null;
    _setAccount(
      state,
      email: _text(account?['email']),
      label: _text(account?['label']),
      organization: _text(account?['organization']),
    );
  }

  void _readLegacyAccount(Json row) {
    switch (row['type']) {
      case 'unauthenticated':
        _setAccount(LocalAcpAuthState.unauthenticated);
      case 'chat-gpt':
        _setAccount(
          LocalAcpAuthState.authenticated,
          email: _text(row['email']),
        );
      case 'api-key':
        _setAccount(LocalAcpAuthState.authenticated);
      case 'gateway':
        _setAccount(LocalAcpAuthState.unknown, label: _text(row['name']));
    }
  }

  void _notification(String method, Json params) {
    if (method == 'auth/status_update' && _supportsStatus) {
      _accountPushes++;
      _readAccount(params);
    } else if (method == '_auth/status_update' &&
        _legacyStatus &&
        !_supportsStatus) {
      _accountPushes++;
      final status = _object(params['authStatus']);
      final state = switch (status['kind']) {
        'account' || 'api_key' => LocalAcpAuthState.authenticated,
        'none' => LocalAcpAuthState.unauthenticated,
        _ => LocalAcpAuthState.unknown,
      };
      _setAccount(
        state,
        email: _text(_object(status['account'])['email']),
        label: _text(status['label']),
        organization: _text(_object(status['account'])['organization']),
      );
    } else if (method == 'session/update') {
      final session = _loading ?? _session;
      final update = params['update'];
      if (session == null ||
          session.sessionId != params['sessionId'] ||
          update is! Json) {
        return;
      }
      if (update['sessionUpdate'] == 'config_option_update' &&
          update['configOptions'] is List &&
          _loading == null) {
        _replaceOptions(update['configOptions']);
      }
      _updates.add((session: session, data: update, replay: _loading != null));
    }
  }

  static const _cancelledApproval = {
    'outcome': {'outcome': 'cancelled'},
  };

  Future<Json> _request(String method, Json params) async {
    if (method != 'session/request_permission') {
      throw const LocalAcpException(LocalAcpFailure.unsupported);
    }
    final turn = _turn;
    final approve = _approve;
    final session = _session;
    if (turn == null ||
        turn.cancelled ||
        !_rpc.hasPrompt ||
        approve == null ||
        session == null ||
        session.sessionId != params['sessionId'] ||
        params['toolCall'] is! Json) {
      return _cancelledApproval;
    }
    final offers = _array(params['options']).whereType<Json>().toList();
    final allow = offers
        .where((option) => option['kind'] == 'allow_once')
        .firstOrNull;
    final reject = offers
        .where((option) => option['kind'] == 'reject_once')
        .firstOrNull;
    if (_text(allow?['optionId']) == null) return _cancelledApproval;

    bool approved;
    try {
      _requireSession();
      approved = await Future.any([
        Future<bool>.sync(() => approve(session, params, turn.signal)),
        turn.signal.then((_) => false),
      ]);
      _requireSession();
    } catch (_) {
      approved = false;
    }
    final id = _text((approved ? allow : reject)?['optionId']);
    if (turn.cancelled || !_rpc.hasPrompt || id == null) {
      return _cancelledApproval;
    }
    return {
      'outcome': {'outcome': 'selected', 'optionId': id},
    };
  }
}
