import 'dart:io';

import 'package:askaide/v3/pairing/pairing.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const _desktop = (subject: 'desktop', generation: '1', account: 'alice');
  testWidgets('the host publishes expiry without another request', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync('aidea-offer-clock-');
    final device = 'a' * 64;
    final host = LocalPairingHost(
      File('${directory.path}/phones.json'),
      PairingHostOptions(
        deviceId: device,
        identity: () => _desktop,
        peerIdentity: (_) => null,
        directory: (_) => null,
        now: tester.binding.clock.now,
      ),
    );
    final changes = <PairingInvitationPhase?>[];
    host.addListener(() => changes.add(host.invitation?.phase));
    try {
      host.setEnabled(true);
      host.offer((host: '127.0.0.1', port: 1, deviceId: device));
      await tester.pump(const Duration(minutes: 4, seconds: 59));
      expect(host.invitation?.phase, PairingInvitationPhase.available);
      await tester.pump(const Duration(seconds: 1));
      expect(changes.last, PairingInvitationPhase.expired);
      expect(host.invitation?.offer, isNull);
    } finally {
      await host.close();
      directory.deleteSync(recursive: true);
    }
  });
}
