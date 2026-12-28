import 'dart:io';

import 'package:askaide/v3/app/services.dart';
import 'package:askaide/v3/scheduling/desktop_host.dart';
import 'package:askaide/v3/security/secret_store.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';

import 'fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'desktop host disposal error still closes shared services once',
    () async {
      final support = await Directory.systemTemp.createTemp(
        'aidea-schedule-shutdown-',
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final closed = <String>[];
      final resources = <Object, String>{};
      DesktopScheduleHost? host;
      var shuttingDown = false;

      void observe(ObjectEvent event) {
        if (event is ObjectCreated && event.object is DesktopScheduleHost) {
          host = event.object as DesktopScheduleHost;
        }
        if (event is ObjectDisposed && resources[event.object] != null) {
          closed.add(resources[event.object]!);
        }
      }

      FlutterMemoryAllocations.instance.addListener(observe);
      messenger.setMockMethodCallHandler(MacSecretStore.channel, (call) async {
        if (shuttingDown &&
            call.method == 'directories' &&
            (call.arguments as List).isEmpty) {
          closed.add('directories');
        }
        return switch (call.method) {
          'appVersion' => '2.0.0',
          'support' => support.path,
          'scheduleTimeZone' => 'Asia/Singapore',
          'directories' => <String>[],
          _ => throw StateError('Unexpected native call ${call.method}'),
        };
      });

      V3AppServices? services;
      try {
        final app = services = await V3AppServices.bootstrap(
          home: support,
          secrets: Memory(),
          client: MockClient(
            (request) async => fail('Unexpected HTTP request'),
          ),
          apiBaseUrl: 'http://127.0.0.1:9',
        );
        await app.credentialsReady;
        final schedules = app.localSchedules!;
        resources.addAll({
          schedules: 'schedules',
          app.agent: 'agent',
          app.capabilities.availability: 'capabilities',
          app.settings: 'settings',
          app.account: 'account',
        });
        schedules.addListener(() {});

        // Use the real host's disposed-state check to fail its next dispose.
        expect(host, isNotNull);
        host!.dispose();
        shuttingDown = true;

        final closing = app.dispose();
        expect(app.dispose(), same(closing));
        await closing.then<void>(
          (_) => fail('Expected the original host disposal error'),
          onError: (Object error, StackTrace stack) {
            expect(
              error,
              isA<FlutterError>().having(
                (error) => error.toString(),
                'disposed host',
                contains('A DesktopScheduleHost was used after being disposed'),
              ),
            );
            expect(stack.toString(), contains('DesktopScheduleHost.dispose'));
          },
        );
        expect(app.dispose(), same(closing));
        expect(closed, hasLength(6));
        expect(closed.first, 'schedules');
        expect(
          closed.sublist(1, 4),
          unorderedEquals(['agent', 'capabilities', 'settings']),
        );
        expect(closed.sublist(4), ['account', 'directories']);
      } finally {
        FlutterMemoryAllocations.instance.removeListener(observe);
        messenger.setMockMethodCallHandler(MacSecretStore.channel, null);
        if (services case final app?) {
          await app.agent.close();
          await app.capabilities.dispose();
          await app.settings.close();
        }
        await support.delete(recursive: true);
      }
    },
    skip: !Platform.isMacOS,
  );
}
