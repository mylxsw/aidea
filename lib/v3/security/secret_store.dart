import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

abstract interface class SecretStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key, {bool interactive = true});
}

class KeychainUnavailable extends StateError {
  KeychainUnavailable() : super('无法访问 macOS 钥匙串，请授权后重试');
}

/// One cache per running app. A pending read is shared by all its callers.
/// A denial is remembered separately so only the retry button can prompt.
class MacSecretStore extends ChangeNotifier implements SecretStore {
  static const channel = MethodChannel('cc.aicode.aidea/v3');
  final _reads = <String, Future<String?>>{};
  final _blocked = <String>{};
  bool _closed = false;
  bool _retrying = false;
  bool get retrying => _retrying;
  bool get hasBlockedKeys => _blocked.isNotEmpty;
  bool isBlocked(String key) => _blocked.contains(key);
  List<String> get blockedKeys => List.unmodifiable(_blocked);

  Future<String?> _call(
    String method,
    String key, {
    String? value,
    bool interactive = false,
  }) async {
    if (_closed) throw StateError('凭据存储已关闭');
    try {
      return await channel.invokeMethod<String>(method, {
        'key': key,
        'value': value,
        'interactive': interactive,
      });
    } catch (_) {
      throw KeychainUnavailable();
    }
  }

  @override
  Future<String?> read(String key) {
    if (_closed) return Future.error(StateError('凭据存储已关闭'));
    if (_reads[key] case final pending?) return pending;
    if (_blocked.contains(key)) return Future.error(KeychainUnavailable());
    return _load(key);
  }

  Future<String?> _load(String key, {bool interactive = false}) {
    late final Future<String?> request;
    request = _call('read', key, interactive: interactive).then(
      (value) {
        // A late result may belong to a previous login or provider revision.
        if (_reads[key] != request) throw StateError('凭据已更改，请重试');
        if (value == null) _reads.remove(key);
        if (_blocked.remove(key)) notifyListeners();
        return value;
      },
      onError: (Object error) {
        if (_reads[key] == request) {
          _reads.remove(key);
          if (_blocked.add(key)) notifyListeners();
        }
        throw error;
      },
    );
    return _reads[key] = request;
  }

  // Each click grants at most one interactive lookup, even with several
  // unavailable servers. Retrying must never resubmit a chat or a tool call.
  Future<void> retry(String key) async {
    if (_closed || _retrying || !_blocked.contains(key)) return;
    _retrying = true;
    notifyListeners();
    try {
      await _load(key, interactive: true);
    } finally {
      _retrying = false;
      if (!_closed) notifyListeners();
    }
  }

  void invalidateWhere(bool Function(String key) matches) {
    _reads.removeWhere((key, _) => matches(key));
    final count = _blocked.length;
    _blocked.removeWhere(matches);
    if (count != _blocked.length) notifyListeners();
  }

  void clear() => invalidateWhere((_) => true);

  @override
  Future<void> write(String key, String value) async {
    _reads.remove(key);
    await _call('write', key, value: value, interactive: true);
    invalidateWhere((k) => k == key);
  }

  @override
  Future<void> delete(String key, {bool interactive = true}) async {
    _reads.remove(key);
    await _call('delete', key, interactive: interactive);
    invalidateWhere((k) => k == key);
  }

  @override
  void dispose() {
    _closed = true;
    _reads.clear();
    _blocked.clear();
    super.dispose();
  }
}

// Mobile runners never trigger macOS interactive authorization or cache reads.
class NativeSecretStore implements SecretStore {
  NativeSecretStore({this.prefix = ''});
  final String prefix;
  static const channel = MacSecretStore.channel;
  Future<String?> _call(String method, String key, [String? value]) async {
    try {
      return await channel.invokeMethod<String>(method, {
        'key': '$prefix$key',
        'value': value,
      });
    } catch (_) {
      throw StateError('无法访问系统安全存储，请解锁后重试');
    }
  }

  @override
  Future<String?> read(String key) => _call('read', key);
  @override
  Future<void> write(String key, String value) async {
    await _call('write', key, value);
  }

  @override
  Future<void> delete(String key, {bool interactive = true}) async {
    await _call('delete', key);
  }
}
