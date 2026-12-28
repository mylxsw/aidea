import 'dart:io';

import 'package:askaide/v3/app/services.dart';
import 'package:askaide/v3/pairing/pairing.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';

import 'fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final failAccessClose in [false, true]) {
    test(
      failAccessClose
          ? 'phone access disposal error still closes the mobile pairing client'
          : 'mobile shutdown closes both clients once',
      () async {
        final support = await Directory.systemTemp.createTemp(
          'aidea-mobile-pairing-shutdown-',
        );
        addTearDown(() => support.delete(recursive: true));

        final app = await V3AppServices.bootstrap(
          mobileBase: support,
          version: '2.0.0',
          secrets: Memory(),
          client: MockClient((_) async => fail('Unexpected HTTP request')),
          apiBaseUrl: 'http://127.0.0.1:9',
          pairingClient: (_) => PairingClientOptions(
            identity: () =>
                (subject: 'phone', generation: '1', account: 'test-account'),
            transport: (_, _) async => fail('Unexpected pairing request'),
          ),
        );
        await app.credentialsReady;
        final pairing = app.pairingClient!;
        final accessDisplay = app.phoneAccessClient!.display as ChangeNotifier;
        addTearDown(() => pairing.close());

        final closed = <Object>[];
        void observe(ObjectEvent event) {
          if (event is ObjectDisposed &&
              (identical(event.object, accessDisplay) ||
                  identical(event.object, pairing))) {
            closed.add(event.object);
          }
        }

        pairing.addListener(() {});
        accessDisplay.addListener(() {});
        if (failAccessClose) {
          // Cause the real client's notifier disposal to throw during shutdown.
          accessDisplay.dispose();
        }
        FlutterMemoryAllocations.instance.addListener(observe);
        addTearDown(
          () => FlutterMemoryAllocations.instance.removeListener(observe),
        );

        final closing = app.dispose();
        expect(app.dispose(), same(closing));
        if (failAccessClose) {
          await closing.then<void>(
            (_) => fail('Expected the phone access disposal error'),
            onError: (Object error, StackTrace stack) {
              expect(
                error,
                isA<FlutterError>().having(
                  (error) => error.toString(),
                  'disposed notifier',
                  contains('was used after being disposed'),
                ),
              );
              expect(
                stack.toString(),
                contains('LocalPhoneAccessClient.close'),
              );
            },
          );
          expect(closed, [pairing]);
        } else {
          await closing;
          expect(closed, [accessDisplay, pairing]);
        }
        expect(app.dispose(), same(closing));
      },
    );
  }
}
