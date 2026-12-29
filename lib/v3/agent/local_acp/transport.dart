part of 'client.dart';

Map<String, String> _agentEnvironment(
  LocalAcpAgent agent,
  Map<String, String> overrides,
  bool inheritEnvironment,
) {
  final inherited = inheritEnvironment
      ? Platform.environment
      : const <String, String>{};
  const common = {
    'HOME',
    'USER',
    'LOGNAME',
    'PROFILE',
    'USERPROFILE',
    'SystemRoot',
    'WINDIR',
    'APPDATA',
    'LOCALAPPDATA',
    'TMPDIR',
    'TMP',
    'TEMP',
    'LANG',
    'LC_ALL',
    'XDG_CONFIG_HOME',
    'XDG_DATA_HOME',
    'XDG_CACHE_HOME',
    'HTTPS_PROXY',
    'HTTP_PROXY',
    'NO_PROXY',
    'SSL_CERT_FILE',
    'NODE_EXTRA_CA_CERTS',
  };
  final native = switch (agent) {
    LocalAcpAgent.codex => const {
      'CODEX_HOME',
      'CODEX_API_KEY',
      'OPENAI_API_KEY',
    },
    LocalAcpAgent.claudeCode => const {
      'CLAUDE_CONFIG_DIR',
      'CLAUDE_CODE_OAUTH_TOKEN',
      'ANTHROPIC_API_KEY',
      'ANTHROPIC_AUTH_TOKEN',
      'ANTHROPIC_BASE_URL',
    },
  };
  final separator = Platform.isWindows ? ';' : ':';
  final home = overrides['HOME'] ?? inherited['HOME'];
  final env = {
    for (final key in {...common, ...native}) key: ?inherited[key],
    ...overrides,
  };
  env['PATH'] = [
    ...(overrides['PATH'] ?? inherited['PATH'] ?? '')
        .split(separator)
        .where(p.isAbsolute),
    if (Platform.isMacOS && inheritEnvironment) ...[
      ?(home == null ? null : p.join(home, '.local', 'bin')),
      '/opt/homebrew/bin',
      '/usr/local/bin',
      '/usr/bin',
      '/bin',
    ],
  ].join(separator);
  if (Platform.isWindows) env.remove('Path');
  return env;
}

// Resolve first, so the OS cannot fall back to the current project or shell.
String? _findExecutable(String executable, Map<String, String> environment) {
  if (p.isAbsolute(executable)) {
    if (Platform.isWindows && p.extension(executable).toLowerCase() != '.exe') {
      return null;
    }
    // Let the OS distinguish a missing explicit executable from a sandbox denial.
    return executable;
  }
  if (p.basename(executable) != executable || executable.isEmpty) return null;
  final name = Platform.isWindows && !executable.toLowerCase().endsWith('.exe')
      ? '$executable.exe'
      : executable;
  for (final directory in environment['PATH']!.split(
    Platform.isWindows ? ';' : ':',
  )) {
    if (!p.isAbsolute(directory)) continue;
    final path = p.join(directory, name);
    if (File(path).existsSync()) return path;
  }
  return null;
}

typedef _Pending = ({
  Completer<Json> result,
  String method,
  void Function(Json)? apply,
});

final class _AcpTransport {
  _AcpTransport(this._process, this._notify, this._request, this._changed) {
    _process.stdin.done
        .then<void>((_) {}, onError: (Object _) => _lost())
        .ignore();
    _process.stderr.drain<void>().ignore();
    _stdout = _process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(_read, onError: (Object _) => _badFrame(), onDone: _lost);
  }

  final Process _process;
  final void Function(String, Json) _notify;
  final Future<Json> Function(String, Json) _request;
  final void Function() _changed;
  final _pending = <int, _Pending>{};
  final _incoming = <Object>{};
  late final StreamSubscription<String> _stdout;
  Future<void>? _closing;
  LocalAcpException? _failure;
  int _id = 0;

  bool get connected => _failure == null;
  bool get hasPrompt =>
      _pending.values.any((request) => request.method == 'session/prompt');

  Future<Json> call(
    String method,
    Json params,
    Duration? timeout,
    void Function(Json)? apply,
  ) async {
    if (_failure case final failure?) throw failure;
    final id = ++_id;
    final result = Completer<Json>();
    _pending[id] = (result: result, method: method, apply: apply);
    final timer = timeout == null
        ? null
        : Timer(timeout, () {
            unawaited(
              close(
                LocalAcpException(LocalAcpFailure.timedOut, method: method),
              ),
            );
          });
    try {
      _send({'id': id, 'method': method, 'params': params});
      return await result.future;
    } finally {
      timer?.cancel();
      _pending.remove(id);
    }
  }

  void notify(String method, Json params) =>
      _send({'method': method, 'params': params});

  void _send(Json row) {
    if (!connected) return;
    try {
      _process.stdin.writeln(jsonEncode({'jsonrpc': '2.0', ...row}));
    } catch (_) {
      _lost();
    }
  }

  void _read(String line) {
    if (!connected) return;
    try {
      final row = jsonDecode(line);
      if (row is! Json || row['jsonrpc'] != '2.0') {
        _badFrame();
        return;
      }
      final id = row['id'];
      if (row['method'] case final String method) {
        final params = _object(row['params']);
        if (id == null) {
          _notify(method, params);
        } else if ((id is String || id is int) && _incoming.add(id)) {
          unawaited(_respond(id, method, params));
        } else {
          _badFrame();
        }
      } else if (_pending.remove(id) case final pending?) {
        if (row['error'] case {'code': final int code}) {
          pending.result.completeError(
            LocalAcpException(
              switch (code) {
                -32000 => LocalAcpFailure.authenticationRequired,
                -32002 => LocalAcpFailure.sessionUnavailable,
                -32601 => LocalAcpFailure.unsupported,
                _ => LocalAcpFailure.rejected,
              },
              method: pending.method,
              rpcCode: code,
            ),
          );
        } else if (row['result'] case final Json result) {
          try {
            pending.apply?.call(result);
            pending.result.complete(result);
          } catch (_) {
            _rejectFrame(pending);
          }
        } else {
          _rejectFrame(pending);
        }
      }
    } catch (_) {
      _badFrame();
    }
  }

  void _rejectFrame(_Pending pending) {
    final failure = LocalAcpException(
      LocalAcpFailure.protocol,
      method: pending.method,
    );
    pending.result.completeError(failure);
    unawaited(close(failure));
  }

  Future<void> _respond(Object id, String method, Json params) async {
    try {
      final result = await _request(method, params);
      _send({'id': id, 'result': result});
    } catch (_) {
      _send({
        'id': id,
        'error': {'code': -32601, 'message': 'Unsupported request'},
      });
    } finally {
      _incoming.remove(id);
    }
  }

  void _badFrame() =>
      unawaited(close(const LocalAcpException(LocalAcpFailure.protocol)));
  void _lost() => unawaited(close());

  Future<void> close([
    LocalAcpException failure = const LocalAcpException(
      LocalAcpFailure.disconnected,
    ),
  ]) {
    if (_closing case final closing?) return closing;
    _failure = failure;
    for (final pending in _pending.values) {
      pending.result.completeError(failure);
    }
    _pending.clear();
    _changed();
    return _closing = _shutdown();
  }

  Future<void> _shutdown() async {
    _process.stdin.close().ignore();
    try {
      await _process.exitCode.timeout(const Duration(milliseconds: 500));
    } on TimeoutException {
      _process.kill();
      try {
        await _process.exitCode.timeout(const Duration(milliseconds: 500));
      } on TimeoutException {
        _process.kill(ProcessSignal.sigkill);
        await _process.exitCode;
      }
    } finally {
      await _stdout.cancel();
    }
  }
}
