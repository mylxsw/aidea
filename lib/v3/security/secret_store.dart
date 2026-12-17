import 'package:flutter/services.dart';

abstract interface class SecretStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class MacSecretStore extends NativeSecretStore {
  static const channel = NativeSecretStore.channel;
}

class NativeSecretStore implements SecretStore {
  NativeSecretStore({this.prefix = ''});
  final String prefix;
  static const channel = MethodChannel('cc.aicode.aidea/v3');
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
  Future<void> delete(String key) async {
    await _call('delete', key);
  }
}
