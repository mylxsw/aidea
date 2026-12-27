import 'dart:async';
import 'dart:convert';

import 'package:askaide/v3/ui/desktop.dart';
import 'package:flutter/material.dart';

const qaComputer = (
  id: 'mac',
  name: 'QA Mac',
  status: '在线 · 局域网',
  online: true,
);
const qaOffline = (
  id: 'offline',
  name: 'QA iMac',
  status: '离线 · 昨天',
  online: false,
);
const qaPhone = (
  id: 'phone',
  name: 'QA iPhone',
  status: '已连接 · 局域网',
  online: true,
);
const qaProject = (id: 'reports', name: 'QA 晨报');

class ControlledPhoneAccess implements PhoneAccessPresentation {
  ControlledPhoneAccess({this.mobile = false, ImageProvider? qr})
    : qr =
          qr ??
          MemoryImage(
            base64Decode(
              'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aBoAAAAAASUVORK5CYII=',
            ),
          ) {
    publish();
  }

  final bool mobile;
  final ImageProvider qr;
  @override
  final ValueNotifier<PhoneAccessOverview> overview = ValueNotifier(
    const PhoneAccessOverview(scope: 1),
  );
  final revoked = <String>[], confirmed = <String>[];
  Set<String>? approvedProjects;
  bool sharing = false, pending = false, denyCamera = false;
  bool desktopPrompt = false, waitingForPhone = false;
  bool projectError = false, projectEmpty = false;
  bool stopScanError = false;
  bool scanError = false, acceptError = false, confirmError = false;
  Object scope = 1;
  PhoneAccessInvite? invite;
  DateTime? inviteExpiry;
  ControlledPhonePairing? lastAttempt;
  Completer<void>? acceptGate, scanGate, confirmGate;
  Completer<void>? stopScanGate;
  Completer<List<PhoneAccessProject>>? projectGate;
  int loads = 0;
  void publish({List<PhoneAccessPeer>? devices}) {
    overview.value = PhoneAccessOverview(
      scope: scope,
      sharing: sharing,
      invite: invite,
      waitingForPhone: waitingForPhone,
      request: desktopPrompt
          ? (id: 'request', name: 'QA 请求', projects: [qaProject])
          : null,
      lan: sharing ? '192.0.2.10' : null,
      nearby: mobile ? [qaComputer] : [],
      devices:
          devices ??
          (mobile ? [qaComputer, qaOffline] : [qaPhone])
              .where((peer) => !revoked.contains(peer.id))
              .toList(),
      revocationPending: pending,
    );
  }

  @override
  Future<void> setSharing(bool enabled) async {
    sharing = enabled;
    if (!enabled) {
      invite = null;
      desktopPrompt = false;
      waitingForPhone = false;
    }
    publish();
  }

  @override
  Future<void> createInvite() async {
    if (!sharing) throw StateError('共享未开启');
    waitingForPhone = false;
    invite = (
      qr: qr,
      code: '123456',
      expiresAt: inviteExpiry ?? DateTime.now().add(const Duration(minutes: 5)),
    );
    publish();
  }

  @override
  Future<void> cancelInvite() async {
    invite = null;
    desktopPrompt = false;
    waitingForPhone = false;
    publish();
  }

  @override
  Future<void> confirmRequest(String id, Set<String> projects) async {
    approvedProjects = projects;
    confirmed.add(id);
    desktopPrompt = false;
    waitingForPhone = true;
    publish();
  }

  @override
  Future<void> revoke(String deviceId) async {
    revoked.add(deviceId);
    if (deviceId == 'offline') pending = true;
    publish();
  }

  @override
  ControlledPhonePairing startPairing() =>
      lastAttempt = ControlledPhonePairing(this);

  @override
  Future<List<PhoneAccessProject>> listProjects(String deviceId) async {
    loads++;
    if (projectError) throw StateError('Fixture project query unavailable');
    if (projectGate case final gate?) return gate.future;
    return projectEmpty ? [] : [qaProject];
  }
}

class ControlledPhonePairing implements PhonePairingPresentation {
  ControlledPhonePairing(this.owner);

  final ControlledPhoneAccess owner;
  @override
  final ValueNotifier<PhonePairDisplay> display = ValueNotifier((
    phase: PhonePairPhase.entry,
    problem: null,
    deviceId: null,
  ));
  int cancellations = 0, scanStops = 0, _scanGeneration = 0;
  int acceptCalls = 0;

  void show(
    PhonePairPhase phase, {
    PhonePairProblem? problem,
    String? deviceId,
  }) {
    display.value = (phase: phase, problem: problem, deviceId: deviceId);
  }

  @override
  Future<void> accept({
    String? deviceId,
    required String address,
    required String code,
  }) async {
    acceptCalls++;
    show(PhonePairPhase.connecting);
    await owner.acceptGate?.future;
    if (cancellations != 0) return;
    if (owner.acceptError) throw StateError('Unexpected fixture failure');
    if (deviceId == null && address != 'qa-mac') {
      show(PhonePairPhase.entry, problem: PhonePairProblem.unreachable);
    } else if (code != '123456') {
      show(PhonePairPhase.entry, problem: PhonePairProblem.wrongCode);
    } else {
      show(PhonePairPhase.awaitingComputer);
    }
  }

  @override
  Future<void> scan() async {
    final generation = ++_scanGeneration;
    if (owner.scanError) throw StateError('Unexpected fixture failure');
    if (owner.denyCamera) {
      show(PhonePairPhase.entry, problem: PhonePairProblem.cameraDenied);
      return;
    }
    show(PhonePairPhase.scanning);
    if (owner.scanGate case final gate?) {
      await gate.future;
      if (generation == _scanGeneration) {
        show(PhonePairPhase.awaitingComputer);
      }
    }
  }

  @override
  Future<void> stopScan() async {
    scanStops++;
    await owner.stopScanGate?.future;
    if (owner.stopScanError) throw StateError('Fixture camera stop failed');
    _scanGeneration++;
    show(PhonePairPhase.entry);
  }

  @override
  Future<void> confirm() async {
    await owner.confirmGate?.future;
    if (cancellations != 0) return;
    if (owner.confirmError) throw StateError('Unexpected fixture failure');
    show(PhonePairPhase.paired, deviceId: 'mac');
  }

  @override
  Future<void> cancel() async {
    cancellations++;
    _scanGeneration++;
    show(PhonePairPhase.entry, problem: PhonePairProblem.cancelled);
  }
}
