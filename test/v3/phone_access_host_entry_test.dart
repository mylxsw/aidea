import 'dart:io';

import 'package:askaide/v3/app/bootstrap.dart' as product;
import 'package:askaide/v3/app/services.dart';
import 'package:askaide/v3/pairing/pairing.dart';
import 'package:askaide/v3/pairing/phone_access_host.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';

import 'fixture.dart';

void main() {
  testWidgets('desktop settings render the app-owned invitation and expiry', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1240, 820);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final root = Directory.systemTemp.createTempSync('aidea-phone-access-ui-');
    final deviceId = 'a' * 64;
    var now = DateTime.now();
    final services = (await tester.runAsync(
      () => V3AppServices.bootstrap(
        directory: Directory('${root.path}/support'),
        home: root,
        secrets: Memory(),
        client: MockClient((_) => throw StateError('Isolated fixture')),
        apiBaseUrl: 'http://127.0.0.1:9',
        phoneAccessHost: (_, _) => PhoneAccessHostOptions(
          pairing: PairingHostOptions(
            deviceId: deviceId,
            identity: () => (subject: 'mac', generation: '1', account: 'qa'),
            peerIdentity: (_) => null,
            directory: (_) => null,
            now: () => now,
          ),
          securityContext: SecurityContext(withTrustedRoots: false),
          projectIds: () => const [],
        ),
      ),
    ))!;
    final originalServices = product.services;
    product.services = Future.value(services);
    addTearDown(() async {
      product.services = originalServices;
      await services.dispose();
      await root.delete(recursive: true);
    });

    await tester.pumpWidget(const product.AideaApp());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('设置').hitTestable().first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('手机访问').hitTestable().first);
    await tester.pumpAndSettle();
    expect(find.text('当前环境暂不可用'), findsNothing);
    expect(find.text('允许手机访问'), findsOneWidget);

    // Exercise the host notifications through the same app-owned service.
    // Native loopback verification covers the listener and the phone peer.
    final host = services.pairingHost!;
    final address = (host: '127.0.0.1', port: 1, deviceId: deviceId);
    final qr = find.byWidgetPredicate(
      (widget) => widget is Image && widget.semanticLabel == '配对二维码',
    );
    host.setEnabled(true);
    host.offer(address);
    await tester.pumpAndSettle();
    expect(qr, findsOneWidget);
    expect(tester.widget<Image>(qr).image, isA<MemoryImage>());

    now = now.add(const Duration(minutes: 5));
    host.refreshInvitation();
    await tester.pumpAndSettle();
    expect(qr, findsNothing);
    expect(find.text('配对二维码已过期'), findsOneWidget);
    expect(find.text('重新生成'), findsOneWidget);

    final replacement = host.offer(address);
    await tester.pumpAndSettle();
    expect(qr, findsOneWidget);
    await host.cancel(replacement.id);
    await tester.pumpAndSettle();
    expect(qr, findsNothing);
    expect(find.text('配对二维码已过期'), findsNothing);
    expect(find.text('生成配对码'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
