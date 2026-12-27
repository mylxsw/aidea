part of 'desktop.dart';

class _MobilePhoneAccessPresentation implements PhoneAccessPresentation {
  _MobilePhoneAccessPresentation(
    this.service,
    this.ledger,
    this.configuration,
    this.authorityChanges,
  ) : _profile = configuration.identity() {
    authorityChanges.addListener(_updateOverview);
    ledger.addListener(_updateOverview);
    service.display.addListener(_updatePairing);
    _updateOverview();
    _syncPendingRevocations();
  }

  final LocalPhoneAccessClient service;
  final LocalPairingClient ledger;
  final PhoneAccessClientConfiguration configuration;
  final Listenable authorityChanges;
  PairingProfile? _profile;
  Object _scope = Object();
  bool get _available =>
      _profile != null && configuration.identity() == _profile;
  final _overview = ValueNotifier(const PhoneAccessOverview(scope: 0));
  _MobilePairingPresentation? _active;
  Timer? _revocationRetry;

  @override
  ValueListenable<PhoneAccessOverview> get overview => _overview;

  void _updateOverview() {
    final profile = configuration.identity();
    final authorityChanged = profile != _profile;
    if (authorityChanged) {
      _profile = profile;
      _scope = Object();
      _active?.stopPolling();
    }
    final available = _available;
    final devices = available
        ? ledger.listDevices().where(
            (device) => configuration.trustedComputers.contains(device.address),
          )
        : const <PairedComputer>[];
    _overview.value = PhoneAccessOverview(
      scope: _scope,
      available: available,
      devices: [
        for (final device in devices)
          if (device.phase == PairingPhase.paired)
            (
              id: device.address.deviceId,
              name: device.address.host,
              status: '已配对',
              online: true,
            ),
      ],
      revocationPending: devices.any(
        (device) => device.phase == PairingPhase.revocationPending,
      ),
    );
    if (authorityChanged) _syncPendingRevocations();
    _scheduleRevocationRetry();
  }

  void _scheduleRevocationRetry() {
    if (!_overview.value.revocationPending) {
      _revocationRetry?.cancel();
      _revocationRetry = null;
      return;
    }
    _revocationRetry ??= Timer(const Duration(seconds: 3), () {
      _revocationRetry = null;
      _syncPendingRevocations();
      _scheduleRevocationRetry();
    });
  }

  void _syncPendingRevocations() {
    final pending = ledger.listDevices().where(
      (device) =>
          device.phase == PairingPhase.revocationPending &&
          configuration.trustedComputers.contains(device.address),
    );
    for (final device in pending) {
      unawaited(
        _syncRevocation(
          device.address,
          device.pairingId,
        ).catchError((Object _) {}),
      );
    }
  }

  final _revocations = <(Object, String, String), Future<void>>{};

  Future<void> _syncRevocation(PairingAddress address, String attempt) {
    return _trackRevocation(
      address.deviceId,
      attempt,
      () => _retryRevocation(address, attempt),
    );
  }

  Future<void> _trackRevocation(
    String deviceId,
    String attempt,
    Future<void> Function() revoke,
  ) {
    final key = (_scope, deviceId, attempt);
    return _revocations.putIfAbsent(
      key,
      () => revoke().whenComplete(() {
        _revocations.remove(key);
      }),
    );
  }

  Future<void> _retryRevocation(PairingAddress address, String attempt) async {
    try {
      await ledger.refresh(address, expectedAttempt: attempt);
    } on PairingException {
      // A revoked attempt is reported as terminal even after sync succeeds.
      // A failed transport keeps the revocation pending on the client.
    }
  }

  Future<void> flushRevocation(PairingAddress address) async {
    final pending = ledger
        .listDevices()
        .where(
          (device) =>
              device.address == address &&
              device.phase == PairingPhase.revocationPending,
        )
        .firstOrNull;
    if (pending != null) await _syncRevocation(address, pending.pairingId);
  }

  void _updatePairing() => _active?.update(service.display.value);

  PairingAddress? resolve(String? deviceId, String address) {
    final entered = address.toLowerCase();
    final matches = configuration.trustedComputers.where((target) {
      if (deviceId != null) return target.deviceId == deviceId;
      final host = target.host.toLowerCase();
      final qualified = host.contains(':') ? '[$host]' : host;
      return entered == host || entered == '$qualified:${target.port}';
    }).toSet();
    return matches.length == 1 ? matches.single : null;
  }

  @override
  PhonePairingPresentation startPairing() {
    if (!_available) throw const PairingException(PairingError.disabled);
    _active?.stopPolling();
    return _active = _MobilePairingPresentation(this, _scope);
  }

  @override
  Future<List<PhoneAccessProject>> listProjects(String deviceId) {
    final address = resolve(deviceId, '');
    if (!_available || address == null) {
      throw const PairingException(PairingError.unauthorized);
    }
    return ledger.listProjects(address);
  }

  @override
  Future<void> revoke(String deviceId) {
    final device = ledger
        .listDevices()
        .where((device) => device.address.deviceId == deviceId)
        .firstOrNull;
    if (device == null) return ledger.revoke(deviceId);
    return _trackRevocation(
      deviceId,
      device.pairingId,
      () => ledger.revoke(deviceId),
    );
  }

  @override
  Future<void> setSharing(bool enabled) =>
      throw UnsupportedError('Sharing is managed by the desktop');
  @override
  Future<void> createInvite() =>
      throw UnsupportedError('Invitations are created by the desktop');
  @override
  Future<void> cancelInvite() =>
      throw UnsupportedError('Invitations are cancelled by the desktop');
  @override
  Future<void> confirmRequest(String id, Set<String> projects) =>
      throw UnsupportedError('Project access is approved by the desktop');

  void dispose() {
    authorityChanges.removeListener(_updateOverview);
    ledger.removeListener(_updateOverview);
    _revocationRetry?.cancel();
    if (_active case final attempt?
        when attempt.display.value.phase != PhonePairPhase.paired) {
      unawaited(attempt.cancel().catchError((Object _) {}));
    }
    _active = null;
    service.display.removeListener(_updatePairing);
    _overview.dispose();
  }
}

class _MobilePairingPresentation implements PhonePairingPresentation {
  _MobilePairingPresentation(this.presentation, this.scope);

  final _MobilePhoneAccessPresentation presentation;
  final Object scope;
  final _display = ValueNotifier<PhonePairDisplay>((
    phase: PhonePairPhase.entry,
    problem: null,
    deviceId: null,
  ));
  PairingAddress? _address;
  Timer? _poll;
  Future<void>? _statusCheck;
  bool _confirming = false;

  @override
  ValueListenable<PhonePairDisplay> get display => _display;

  LocalPhoneAccessClient get _service => presentation.service;
  bool get _current =>
      identical(presentation._active, this) &&
      presentation._available &&
      presentation._scope == scope;

  @override
  Future<void> scan() async {
    if (_current) {
      _display.value = (
        phase: PhonePairPhase.entry,
        problem: PhonePairProblem.cameraDenied,
        deviceId: null,
      );
    }
  }

  @override
  Future<void> stopScan() async {}

  @override
  Future<void> accept({
    String? deviceId,
    required String address,
    required String code,
  }) async {
    if (!_current) return;
    final target = presentation.resolve(deviceId, address);
    if (target == null) {
      _display.value = (
        phase: PhonePairPhase.entry,
        problem: PhonePairProblem.unreachable,
        deviceId: null,
      );
      return;
    }
    await presentation.flushRevocation(target);
    if (!_current) return;
    _address = target;
    await _service.accept(target, code: code);
    _schedulePoll();
  }

  void stopPolling() => _poll?.cancel();

  bool get _waitingOnInvitation =>
      _display.value.phase == PhonePairPhase.awaitingComputer ||
      _display.value.phase == PhonePairPhase.readyToConfirm;

  void _schedulePoll() {
    stopPolling();
    final address = _address;
    if (!_current || _confirming || address == null || !_waitingOnInvitation) {
      return;
    }
    _poll = Timer(const Duration(seconds: 1), () async {
      if (!_current) return;
      final check = _statusCheck = _refreshStatus(address);
      await check;
      _statusCheck = null;
      _schedulePoll();
    });
  }

  Future<void> _refreshStatus(PairingAddress address) async {
    try {
      await _service.resume(address);
    } catch (_) {
      if (_current && !_confirming && _waitingOnInvitation) {
        _display.value = (
          phase: _display.value.phase,
          problem: PhonePairProblem.unreachable,
          deviceId: address.deviceId,
        );
      }
    }
  }

  void update(PhoneAccessClientDisplay source) {
    if (!_current ||
        source.deviceId == null ||
        _address?.deviceId != source.deviceId) {
      return;
    }
    final phase = switch (source.phase) {
      PairingPhase.awaitingComputer => PhonePairPhase.awaitingComputer,
      PairingPhase.ready => PhonePairPhase.readyToConfirm,
      PairingPhase.paired => PhonePairPhase.paired,
      _ => source.busy ? PhonePairPhase.connecting : PhonePairPhase.entry,
    };
    final current = _display.value;
    // The service clears busy before rethrowing an unexpected submission
    // failure. Keep the connecting phase until the sheet handles the error.
    if (!source.busy &&
        source.phase == null &&
        source.problem == null &&
        current.phase == PhonePairPhase.connecting &&
        current.deviceId == source.deviceId) {
      return;
    }
    // A resume or confirm keeps the current visible phase while it is in flight.
    if (source.busy &&
        phase == current.phase &&
        source.deviceId == current.deviceId) {
      return;
    }
    // A recoverable status result must not end a queued confirmation.
    // Terminal results still take precedence and are shown immediately.
    if (_confirming &&
        _statusCheck != null &&
        phase == PhonePairPhase.readyToConfirm &&
        phase == current.phase) {
      return;
    }
    // If an unexpected confirmation error restores the service's previous
    // phase, let the sheet present the new exception and retain its retry.
    if (_confirming &&
        !source.busy &&
        phase == PhonePairPhase.readyToConfirm &&
        phase == current.phase &&
        current.problem == PhonePairProblem.unreachable &&
        source.problem == null) {
      return;
    }
    _display.value = (
      phase: phase,
      problem: switch (source.problem) {
        null => null,
        PairingError.wrongCode => PhonePairProblem.wrongCode,
        PairingError.attemptsExhausted => PhonePairProblem.limited,
        PairingError.expired => PhonePairProblem.expired,
        PairingError.cancelled => PhonePairProblem.cancelled,
        PairingError.unauthorized ||
        PairingError.revoked ||
        PairingError.disabled ||
        PairingError.occupied => PhonePairProblem.unauthorized,
        _ => PhonePairProblem.unreachable,
      },
      deviceId: source.deviceId,
    );
  }

  @override
  Future<void> confirm() async {
    if (!_current || _confirming) return;
    final selected = _service.display.value;
    stopPolling();
    _confirming = true;
    try {
      await _statusCheck;
      final latest = _service.display.value;
      if (!_current ||
          latest.deviceId != selected.deviceId ||
          latest.attemptId != selected.attemptId ||
          latest.phase != PairingPhase.ready) {
        return;
      }
      await _service.confirm();
    } finally {
      _confirming = false;
      _schedulePoll();
    }
  }

  @override
  Future<void> cancel() async {
    stopPolling();
    if (!identical(presentation._active, this)) return;
    presentation._active = null;
    if (_address != null) await _service.cancel();
  }
}
