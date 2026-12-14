import 'package:flutter/services.dart';

abstract interface class SecretStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class MacSecretStore implements SecretStore {
  static const channel = MethodChannel('cc.aicode.aidea/v3');
  Future<String?> _call(String method, String key, [String? value]) async {
    try {
      return await channel.invokeMethod<String>(method, {
        'key': key,
        'value': value,
      });
    } catch (_) {
      throw StateError('无法访问 macOS 钥匙串，请解锁后重试');
    }
  }

  @override
  Future<String?> read(String key) => _call('read', key);
  @override
  Future<void> write(String key, String value) async {
    await _call('write', key, value);
  }

  @override
  Future<void> delete(String key) async {
    await _call('delete', key);
  }
}
