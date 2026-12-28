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
  Future<void> Function()? _cancelSelection;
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
    // The view is invalid immediately, but closing it may still request
    // cancellation of the original owner's unfinished attempt.
    _display.value = _entry;
  }

  PairedComputer? _select(PairingAddress address) {
    if (_closed) throw const PairingException(PairingError.disabled);
    _authorityChanged();
    final saved = _client
        .listDevices()
        .where((device) => device.address.deviceId == address.deviceId)
        .firstOrNull;
    _retainCancellation(
      _address?.deviceId == address.deviceId ? _handle : null,
      saved,
    );
    return saved;
  }

  void _retainCancellation(PairingAttempt? handle, PairedComputer? saved) {
    _handle = handle;
    final cancelSaved = saved != null && saved.phase != PairingPhase.paired
        ? _client.captureCancellation(saved.address.deviceId, saved.pairingId)
        : null;
    _cancelSelection = handle == null
        ? cancelSaved
        : () async {
            await handle.cancel();
            // Manual lookup can fail while the new handle still has a
            // provisional ID. The previously selected request may be live.
            if (cancelSaved != null && handle.id != saved!.pairingId) {
              await cancelSaved();
            }
          };
  }

  /// Address and optional invitation were obtained from the trusted
  /// transport's caller. This service does not discover or enroll peers.
  Future<void> accept(
    PairingAddress address, {
    required String code,
    String? offerId,
  }) async {
    final saved = _select(address);
    await _run(address, () {
      final handle = _client.beginAccept(address, code: code, offerId: offerId);
      _retainCancellation(handle, saved);
      return handle.result;
    });
  }

  /// Read the selected computer's persisted attempt, including after reopen.
  /// A fresh status observation supersedes an earlier in-flight response.
  Future<void> resume(PairingAddress address) async {
    final saved = _select(address);
    await _run(
      address,
      () => _client.refresh(address, expectedAttempt: saved?.pairingId),
      previous: saved,
    );
  }

  Future<void> confirm() {
    _authorityChanged();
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
    final cancelSelection = _cancelSelection;
    final state = _display.value;
    _operation = Object();
    _address = null;
    _handle = null;
    _cancelSelection = null;
    _display.value = (
      deviceId: state.deviceId,
      attemptId: null,
      phase: null,
      problem: PairingError.cancelled,
      busy: false,
    );
    if (state.phase != PairingPhase.paired) await cancelSelection?.call();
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
