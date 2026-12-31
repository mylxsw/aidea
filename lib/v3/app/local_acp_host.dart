import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../agent/local_acp/client.dart';
import '../security/secret_store.dart';

/// The sole macOS host for Settings and Work. No model router is injected.
final class LocalAcpHost extends ChangeNotifier {
  LocalAcpHost(
    this._profile,
    this._validateWorkspace,
    this._syncDirectories, {
    MethodChannel storage = MacSecretStore.channel,
    Directory? helpers,
  }) : _storage = storage,
       _helpers =
           helpers ??
           Directory(
             p.normalize(
               p.join(
                 Platform.resolvedExecutable,
                 '..',
                 '..',
                 'Helpers',
                 'LocalACP',
               ),
             ),
           );

  final Directory _profile, _helpers;
  final String Function(Directory) _validateWorkspace;
  final Future<void> Function() _syncDirectories;
  final MethodChannel _storage;
  final _providers = {
    for (final agent in LocalAcpAgent.values) agent: _Provider(agent),
  };
  String? _workspace;
  Future<void>? _closing;
  bool _disposed = false;
  bool _changingWorkspace = false;
  int _epoch = 0;

  String? get workspace => _workspace;

  LocalAcpStatus status(LocalAcpAgent agent) {
    final provider = _providers[agent]!;
    final settings = provider.settings;
    final client = settings?.connected == true
        ? settings
        : provider.work ?? settings;
    return (
      account: client?.account,
      version: client?.version,
      failure: provider.failure,
    );
  }

  LocalAcpClient? work(LocalAcpAgent agent) => _providers[agent]!.work;

  Future<LocalAcpStatus> refresh(LocalAcpAgent agent) async {
    if (_disposed) throw const LocalAcpException(LocalAcpFailure.disconnected);
    final provider = _providers[agent]!;
    if (provider.refreshing case final existing?) return existing;
    final future = _refresh(agent, provider);
    provider.refreshing = future;
    try {
      return await future;
    } finally {
      if (provider.refreshing == future) provider.refreshing = null;
    }
  }

  Future<LocalAcpStatus> _refresh(
    LocalAcpAgent agent,
    _Provider provider,
  ) async {
    final epoch = _epoch;
    try {
      if (provider.settings?.connected != true) {
        await provider.settings?.close();
        final client = await _connect(agent, provider);
        if (_disposed || epoch != _epoch) {
          await client.close();
          throw const LocalAcpException(LocalAcpFailure.authorizationChanged);
        }
        provider.settings = client;
        client.changes.listen((_) => _changed());
      }
      await provider.settings!.refreshAccount();
      if (epoch == _epoch && !_disposed) provider.failure = null;
    } on LocalAcpException catch (error) {
      if (epoch == _epoch) provider.failure = error.failure;
    }
    _changed();
    return status(agent);
  }

  Future<void> logout(LocalAcpAgent agent) async {
    await refresh(agent);
    final provider = _providers[agent]!;
    final client = provider.settings;
    if (client == null) {
      throw const LocalAcpException(LocalAcpFailure.disconnected);
    }
    provider.reference = null;
    await client.logout();
    _changed();
  }

  Future<void> selectWorkspace(
    String? directory, {
    bool remember = true,
  }) async {
    if (_disposed) throw const LocalAcpException(LocalAcpFailure.disconnected);
    if (_changingWorkspace) throw const LocalAcpException(LocalAcpFailure.busy);
    if (_workspace == directory) return;
    _changingWorkspace = true;
    final previous = _workspace;
    try {
      await _releaseWork();
      _workspace = directory;
      await _syncDirectories();
      if (remember &&
          directory != null &&
          await _storage.invokeMethod<bool>(
                'rememberAcpDirectory',
                directory,
              ) !=
              true) {
        throw const LocalAcpException(LocalAcpFailure.workspaceUnavailable);
      }
      _changed();
    } catch (_) {
      _workspace = previous;
      await _syncDirectories();
      rethrow;
    } finally {
      _changingWorkspace = false;
    }
  }

  Future<void> revokeWorkspace() async {
    if (_disposed) throw const LocalAcpException(LocalAcpFailure.disconnected);
    if (_changingWorkspace) throw const LocalAcpException(LocalAcpFailure.busy);
    final path = _workspace;
    if (path == null) return;
    _changingWorkspace = true;
    try {
      await _releaseWork();
      final revoked = await _storage.invokeMethod<bool>(
        'revokeDirectory',
        path,
      );
      if (revoked != true) {
        throw const LocalAcpException(LocalAcpFailure.workspaceUnavailable);
      }
      _workspace = null;
      await _syncDirectories();
      _changed();
    } finally {
      _changingWorkspace = false;
    }
  }

  bool canResume(LocalAcpAgent agent) {
    final provider = _providers[agent]!;
    final reference = provider.reference;
    return reference != null && provider.authorization.canRestore(reference);
  }

  bool canLogout(LocalAcpAgent agent) =>
      _providers[agent]!.settings?.supportsLogout ?? false;

  Future<LocalAcpClient> openWork(
    LocalAcpAgent agent, {
    bool resume = false,
    LocalAcpApproval? approve,
    void Function(LocalAcpUpdate)? onUpdate,
  }) async {
    final provider = _providers[agent]!;
    if (provider.opening) throw const LocalAcpException(LocalAcpFailure.busy);
    final epoch = _epoch;
    final path = _workspace;
    provider.opening = true;
    LocalAcpClient? client;
    try {
      final current = await refresh(agent);
      if (current.failure case final failure?) throw LocalAcpException(failure);
      if (current.account?.state != LocalAcpAuthState.authenticated &&
          current.account?.state != LocalAcpAuthState.notRequired) {
        throw const LocalAcpException(LocalAcpFailure.authenticationRequired);
      }
      await _requireAccess(path, epoch);
      final reference = resume ? provider.reference : null;
      if (resume && !canResume(agent)) {
        throw const LocalAcpException(LocalAcpFailure.sessionUnavailable);
      }
      await closeWork(agent);
      await _requireAccess(path, epoch);
      client = await _connect(
        agent,
        provider,
        approve: (session, request, cancel) async {
          await _requireAccess(path, epoch);
          final allowed =
              await approve?.call(session, request, cancel) ?? false;
          await _requireAccess(path, epoch);
          return allowed;
        },
      );
      final pending = <LocalAcpUpdate>[];
      var opened = false;
      if (onUpdate != null) {
        client.updates.listen((update) {
          if (opened) {
            onUpdate(update);
          } else {
            pending.add(update);
          }
        });
      }
      await _requireAccess(path, epoch);
      final referenceNow = await client.open(
        Directory(path!),
        restore: reference,
      );
      await _requireAccess(path, epoch);
      if (client.session != referenceNow) {
        throw const LocalAcpException(LocalAcpFailure.authorizationChanged);
      }
      provider.reference = resume ? reference : null;
      provider.work = client;
      opened = true;
      if (onUpdate != null) pending.forEach(onUpdate);
      client.changes.listen((_) {
        if (provider.work == client && !client!.connected) {
          final reference = client.session;
          provider.reference =
              reference != null && provider.authorization.canRestore(reference)
              ? reference
              : null;
        }
        _changed();
      });
      return client;
    } catch (_) {
      await client?.close();
      rethrow;
    } finally {
      provider.opening = false;
      _changed();
    }
  }

  Future<String> prompt(LocalAcpAgent agent, String text) async {
    final epoch = _epoch;
    final path = _workspace;
    final client = work(agent);
    if (client == null) {
      throw const LocalAcpException(LocalAcpFailure.sessionUnavailable);
    }
    await _requireAccess(path, epoch);
    return client.prompt(text);
  }

  Future<void> closeWork(LocalAcpAgent agent) async {
    final provider = _providers[agent]!;
    final work = provider.work;
    provider.work = null;
    if (work != null) {
      provider.reference =
          work.session != null &&
              provider.authorization.canRestore(work.session!)
          ? work.session
          : null;
      await work.close();
    }
    _changed();
  }

  /// Called at the product credential boundary even when the provider label is unchanged.
  void invalidateAccounts() {
    _epoch++;
    for (final provider in _providers.values) {
      provider.authorization.invalidate();
      provider.reference = null;
    }
    _changed();
  }

  Future<void> _releaseWork() async {
    _epoch++;
    for (final provider in _providers.values) {
      provider.authorization.invalidate();
      provider.reference = null;
    }
    await Future.wait(LocalAcpAgent.values.map(closeWork));
  }

  Future<void> _requireAccess(String? path, int epoch) async {
    if (_disposed ||
        epoch != _epoch ||
        _changingWorkspace ||
        path == null ||
        path != _workspace ||
        await _storage.invokeMethod<bool>('workspaceAccess', path) != true) {
      throw const LocalAcpException(LocalAcpFailure.workspaceUnavailable);
    }
    if (_disposed || epoch != _epoch || path != _workspace) {
      throw const LocalAcpException(LocalAcpFailure.workspaceUnavailable);
    }
  }

  Future<LocalAcpClient> _connect(
    LocalAcpAgent agent,
    _Provider provider, {
    LocalAcpApproval? approve,
  }) async {
    String helper(String path) => p.join(_helpers.path, path);
    final codex = agent == LocalAcpAgent.codex;
    final program = helper(codex ? 'node' : 'claude/claude-agent-acp');
    final engine = helper(codex ? 'codex/bin/codex' : 'claude/claude');
    final script = p.normalize(
      p.join(
        _helpers.path,
        '..',
        '..',
        'Resources',
        'LocalACP',
        'codex-acp.mjs',
      ),
    );
    if (![
      program,
      engine,
      if (codex) script,
    ].every((file) => File(file).existsSync())) {
      throw const LocalAcpException(LocalAcpFailure.notInstalled);
    }
    final config = await Directory(
      p.join(_profile.path, 'LocalACP', agent.name),
    ).create(recursive: true);
    return LocalAcpClient.connect(
      agent,
      authorization: provider.authorization,
      validateWorkspace: _validateWorkspace,
      approve: approve,
      executable: program,
      arguments: [
        if (codex) ...['--jitless', script],
      ],
      inheritEnvironment: false,
      requireApprovalMode: true,
      requireKnownAccount: true,
      environment: {
        'PATH': '/usr/bin:/bin',
        'HOME': config.path,
        if (codex) ...{
          'CODEX_HOME': config.path,
          'CODEX_PATH': engine,
        } else ...{
          'CLAUDE_CONFIG_DIR': config.path,
          'CLAUDE_CODE_EXECUTABLE': engine,
          'CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC': '1',
          'DISABLE_AUTOUPDATER': '1',
        },
      },
    );
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    _disposed = true;
    try {
      await _releaseWork();
    } finally {
      try {
        await Future.wait(
          _providers.values.map((provider) async {
            final settings = provider.settings;
            provider.settings = null;
            await settings?.close();
          }),
        );
      } finally {
        super.dispose();
      }
    }
  }
}

typedef LocalAcpStatus = ({
  LocalAcpAccount? account,
  String? version,
  LocalAcpFailure? failure,
});

final class _Provider {
  _Provider(LocalAcpAgent agent) : authorization = LocalAcpAuthorization(agent);

  final LocalAcpAuthorization authorization;
  LocalAcpClient? settings, work;
  LocalAcpSessionRef? reference;
  LocalAcpFailure? failure;
  Future<LocalAcpStatus>? refreshing;
  bool opening = false;
}
