import 'package:askaide/v3/security/secret_store.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'keychain bridge read/update/delete, fail closed and mask errors',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final data = <String, String>{};
      messenger.setMockMethodCallHandler(MacSecretStore.channel, (call) async {
        final args = call.arguments as Map;
        final String key = args['key'];
        if (key == 'locked') {
          throw PlatformException(code: '-34018', message: 'private-value');
        }
        switch (call.method) {
          case 'write':
            data[key] = args['value'];
          case 'read':
            return data[key];
          case 'delete':
            data.remove(key);
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(MacSecretStore.channel, null),
      );
      final store = MacSecretStore();
      await store.write('test', 'one');
      expect(await store.read('test'), 'one');
      await store.write('test', 'two');
      expect(await store.read('test'), 'two');
      await store.delete('test');
      expect(await store.read('test'), isNull);
      await expectLater(
        store.write('locked', 'private-value'),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            isNot(contains('private-value')),
          ),
        ),
      );
      expect(data, isEmpty);
    },
  );
}
