import 'package:flutter/foundation.dart';

import 'pairing.dart';

/// The selected mobile pairing operation. Other computers remain in the
/// pairing ledger, but only this selection can update the current display.
typedef PhoneAccessClientDisplay = ({
  String? deviceId,
  String? attemptId,
  PairingPhase? phase,
  PairingError? problem,
  bool busy,
});

final class LocalPhoneAccessClient {
  LocalPhoneAccessClient(this._client, this._identity, this._authorityChanges)
    : _owner = _identity() {
    _authorityChanges.addListener(_authorityChanged);
  }

  final LocalPairingClient _client;
  final PairingProfile? Function() _identity;
  final Listenable _authorityChanges;
  final _display = ValueNotifier<PhoneAccessClientDisplay>(_entry);
  static const PhoneAccessClientDisplay _entry = (
    deviceId: null,
    attemptId: null,
    phase: null,
    problem: null,
    busy: false,
  );

  PairingProfile? _owner;
  PairingAddress? _address;
  PairingAttempt? _handle;
  Object _operation = Object();
  bool _closed = false;

  ValueListenable<PhoneAccessClientDisplay> get display => _display;

  void _authorityChanged() {
    final identity = _identity();
    if (_closed || identity == _owner) return;
    _owner = identity;
    _operation = Object();
    _address = null;
    _handle = null;
    _display.value = _entry;
  }

  /// Address and optional invitation were obtained from the trusted
  /// transport's caller. This service does not discover or enroll peers.
  Future<void> accept(
    PairingAddress address, {
    required String code,
    String? offerId,
  }) {
    _handle = null;
    return _run(address, () {
      _handle = _client.beginAccept(address, code: code, offerId: offerId);
      return _handle!.result;
    });
  }

  /// Read the selected computer's persisted attempt, including after reopen.
  /// A fresh status observation supersedes an earlier in-flight response.
  Future<void> resume(PairingAddress address) {
    final saved = _client
        .listDevices()
        .where((device) => device.address.deviceId == address.deviceId)
        .firstOrNull;
    if (_address?.deviceId != address.deviceId ||
        _handle?.id != saved?.pairingId) {
      _handle = null;
    }
    return _run(
      address,
      () => _client.refresh(address, expectedAttempt: saved?.pairingId),
      previous: saved,
    );
  }

  Future<void> confirm() {
    final address = _address;
    final state = _display.value;
    final attemptId = state.attemptId;
    if (address == null ||
        attemptId == null ||
        state.busy ||
        state.phase != PairingPhase.ready) {
      return Future.error(
        PairingException(state.problem ?? PairingError.awaitingConfirmation),
      );
    }
    return _run(
      address,
      () => _client.confirm(address, expectedAttempt: attemptId),
      previous: (
        address: address,
        pairingId: attemptId,
        phase: PairingPhase.ready,
      ),
    );
  }

  Future<void> cancel() async {
    if (_closed) return;
    _authorityChanged();
    final address = _address;
    final handle = _handle;
    final state = _display.value;
    _operation = Object();
    _address = null;
    _handle = null;
    _display.value = (
      deviceId: state.deviceId,
      attemptId: null,
      phase: null,
      problem: PairingError.cancelled,
      busy: false,
    );
    if (state.phase == PairingPhase.paired || address == null) return;
    if (handle != null) {
      await handle.cancel();
    } else if (state.attemptId case final id?) {
      await _client.cancel(address.deviceId, expectedAttempt: id);
    }
  }

  Future<void> _run(
    PairingAddress address,
    Future<PairedComputer> Function() request, {
    PairedComputer? previous,
  }) async {
    if (_closed) throw const PairingException(PairingError.disabled);
    _authorityChanged();
    final operation = _operation = Object();
    final owner = _owner;
    _address = address;
    bool current() =>
        !_closed && identical(_operation, operation) && _identity() == owner;

    void publish({
      PairedComputer? ticket,
      PairingError? problem,
      bool busy = false,
    }) {
      if (!current()) return;
      _display.value = (
        deviceId: address.deviceId,
        attemptId: ticket?.pairingId,
        phase: ticket?.phase,
        problem: problem,
        busy: busy,
      );
    }

    publish(ticket: previous, busy: true);
    if (!current()) return;
    try {
      publish(ticket: await request());
    } on PairingException catch (error) {
      publish(
        ticket: error.reason == PairingError.unavailable ? previous : null,
        problem: error.reason,
      );
    } catch (_) {
      if (!current()) return;
      publish(ticket: previous);
      rethrow;
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _authorityChanges.removeListener(_authorityChanged);
    _display.dispose();
  }
}
