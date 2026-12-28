import 'dart:convert';
import 'dart:io';

import 'package:askaide/v3/app/services.dart';
import 'package:askaide/v3/security/secret_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'fixture.dart';

void main() {
  testWidgets(
    'normal macOS bootstrap creates the native scheduler for an isolated profile',
    (tester) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      await tester.runAsync(() async {
        final support = await Directory.systemTemp.createTemp(
          'aidea-native-schedule-',
        );
        messenger.setMockMethodCallHandler(MacSecretStore.channel, (
          call,
        ) async {
          return switch (call.method) {
            'appVersion' => '2.0.0',
            'support' => support.path,
            'scheduleTimeZone' => 'Asia/Singapore',
            'directories' => <String>[],
            _ => throw StateError('Unexpected native call ${call.method}'),
          };
        });
        try {
          final services = await V3AppServices.bootstrap(
            home: support,
            secrets: Memory(),
            apiBaseUrl: 'http://127.0.0.1:9',
          );
          try {
            await services.credentialsReady;
            expect(services.localSchedules, isNotNull);
            expect(services.localSchedules!.list(), isEmpty);
            final device = File(
              p.join(
                support.path,
                'AIdea',
                'V3',
                'local-schedules',
                'device.json',
              ),
            );
            expect(jsonDecode(await device.readAsString())['id'], isNotEmpty);
          } finally {
            await services.dispose();
          }
        } finally {
          messenger.setMockMethodCallHandler(MacSecretStore.channel, null);
          await support.delete(recursive: true);
        }
      });
    },
    skip: !Platform.isMacOS,
  );
}
