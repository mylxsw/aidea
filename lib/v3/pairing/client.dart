part of 'pairing.dart';

/// An authenticated transport selects the desktop from [PairingAddress] and
/// must verify its device identity before sending the request.
typedef PairingTransport =
    Future<Json> Function(PairingAddress address, Json request);

final class PairingClientOptions {
  const PairingClientOptions({required this.identity, required this.transport});

  final PairingProfile? Function() identity;
  final PairingTransport transport;
}

/// The UI can cancel this exact attempt before the first socket reply.
final class PairingAttempt {
  const PairingAttempt._(this._state, this.result, this._cancel);

  final _ClientAttempt _state;

  /// The request ID. For manual entry it is provisional until the desktop
  /// identifies the invitation. Hold this handle itself for cancellation.
  String get id => _state.id;
  final Future<PairedComputer> result;
  final Future<void> Function() _cancel;

  Future<void> cancel() => _cancel();
}

final class _ClientAttempt {
  _ClientAttempt(this.address, this.owner, this.id);

  final PairingAddress address;
  final PairingProfile owner;
  String id;
  Future<void>? cancellation;
  bool get cancelled => cancellation != null;
}

/// Mobile pairing state is isolated by verified local identity. TLS secrets
/// remain in the transport. Pending attempts and removals survive app reopen.
final class LocalPairingClient extends ChangeNotifier {
  LocalPairingClient(File file, this._options) : _store = AtomicJson(file);

  final AtomicJson _store;
  final PairingClientOptions _options;
  final _starting = <String, _ClientAttempt>{};
  final _removing = <(String, String), Object>{};
  final _removalRequests = <(String, String), Future<void>>{};
  bool _closed = false;
  Future<void>? _closing;

  PairingProfile _owner() {
    if (_closed) _reject(PairingError.disabled);
    return _options.identity() ?? _reject(PairingError.unauthorized);
  }

  bool _owns(Json row, PairingProfile identity) =>
      listEquals(row['owner'] as List?, _profile(identity));

  List<PairedComputer> listDevices() {
    final identity = _options.identity();
    if (identity == null || _closed) return const [];
    return List.unmodifiable([
      for (final entry in _store.readLatest().entries)
        if (entry.value case final Json row when _owns(row, identity))
          _view(row),
    ]);
  }

  PairingAddress _address(Json row) => (
    host: row['host'] as String,
    port: row['port'] as int,
    deviceId: row['device'] as String,
  );

  PairedComputer _view(Json row) => (
    address: _address(row),
    pairingId: row['attempt'] as String,
    phase: PairingPhase.values.byName(row['phase'] as String),
  );

  Json _entry(String device, PairingProfile identity) {
    final row = _store.readLatest()[_key(device, identity)];
    if (row is! Json || !_owns(row, identity)) _reject(PairingError.revoked);
    return row;
  }

  String _key(String device, PairingProfile identity) =>
      jsonEncode([device, ..._profile(identity)]);

  Future<PairedComputer> accept(
    PairingAddress address, {
    required String code,
    String? offerId,
  }) async => beginAccept(address, code: code, offerId: offerId).result;

  PairingAttempt beginAccept(
    PairingAddress address, {
    required String code,
    String? offerId,
  }) {
    if (!_validAddress(address) ||
        !_codePattern.hasMatch(code) ||
        (offerId != null && !_idPattern.hasMatch(offerId))) {
      _reject(PairingError.invalidRequest);
    }
    final owner = _owner();
    final key = _key(address.deviceId, owner);
    final previous = _store.readLatest()[key] as Json?;
    if (_starting.containsKey(key) ||
        (previous != null &&
            _view(previous).phase != PairingPhase.awaitingComputer)) {
      _reject(PairingError.occupied);
    }
    final previousId = previous?['attempt'] as String?;
    final previousOffer = previous?['offer'] as String?;
    final nonce = newId();
    var id = nonce;
    if (offerId != null) {
      id = previousOffer == offerId
          ? previousId!
          : _scopedAttempt(offerId, nonce);
    }
    final attempt = _starting[key] = _ClientAttempt(address, owner, id);
    return PairingAttempt._(
      attempt,
      _accept(key, attempt, code, offerId, previous, nonce),
      () => _cancelStart(key, attempt),
    );
  }

  Future<PairedComputer> _accept(
    String key,
    _ClientAttempt state,
    String code,
    String? offerId,
    Json? previous,
    String nonce,
  ) async {
    final address = state.address;
    final owner = state.owner;
    final previousId = previous?['attempt'] as String?;
    final previousOffer = previous?['offer'] as String?;
    var sent = state.id == previousId;
    try {
      // Give callers a chance to cancel before any request is sent.
      await Future<void>.value();
      if (state.cancelled) _reject(PairingError.cancelled);
      if (offerId == null || (previousId != null && previousOffer != offerId)) {
        final response = await _request(address, owner, 'invitation', state.id);
        if (state.cancelled) _reject(PairingError.cancelled);
        final current = response['offer'];
        if (current is! String || !_idPattern.hasMatch(current)) {
          _reject(PairingError.invalidRequest);
        }
        if (offerId != null && offerId != current) {
          _reject(PairingError.expired);
        }
        offerId = current;
        // For older rows, a matching request observed on the host is the
        // only evidence that this device already accepted this invitation.
        final sameOffer =
            previousOffer == current ||
            (previousOffer == null && response['attempt'] == previousId);
        state.id = previousId != null && sameOffer
            ? previousId
            : _scopedAttempt(current, nonce);
        sent = state.id == previousId;
      }
      final attempt = state.id;
      final replacing = previousId != null && previousId != attempt;
      bool canCommit() =>
          !_closed &&
          !state.cancelled &&
          _options.identity() == owner &&
          (!replacing || !_removing.containsKey((key, previousId)));
      final row = {
        'owner': _profile(owner),
        'host': address.host,
        'port': address.port,
        'device': address.deviceId,
        'attempt': attempt,
        'offer': offerId,
        'phase': PairingPhase.awaitingComputer.name,
      };
      // Record before sending so the same device can cancel on a lost reply.
      await _store.update((data) {
        final existing = data[key] as Json?;
        if (existing?['attempt'] != previousId ||
            (existing != null &&
                existing['phase'] != PairingPhase.awaitingComputer.name)) {
          _reject(PairingError.occupied);
        }
        data[key] = row;
      }, canCommit: canCommit);
      if (state.cancelled) _reject(PairingError.cancelled);
      final ticket = _view(_entry(address.deviceId, owner));
      if (ticket.pairingId != attempt ||
          ticket.phase != PairingPhase.awaitingComputer) {
        _reject(PairingError.cancelled);
      }
      try {
        sent = true;
        final response = await _request(address, owner, 'accept', attempt, {
          'code': code,
          'offer': offerId,
        });
        return await _savePhase(address, owner, attempt, _phase(response));
      } on PairingException catch (error) {
        if (!state.cancelled &&
            _options.identity() == owner &&
            error.reason != PairingError.unavailable &&
            (previousId != attempt ||
                error.reason == PairingError.expired ||
                error.reason == PairingError.cancelled)) {
          await _forget(key, attempt, ifPhase: PairingPhase.awaitingComputer);
        }
        rethrow;
      }
    } finally {
      try {
        await state.cancellation;
        if (state.cancelled && !_closed) {
          final attempt = state.id;
          final current = _store.readLatest()[key] as Json?;
          if (current?['attempt'] == attempt &&
              current?['phase'] == PairingPhase.revocationPending.name) {
            if (sent) {
              await _syncRemoval(_view(current!), owner);
            } else {
              await _forget(
                key,
                attempt,
                ifPhase: PairingPhase.revocationPending,
              );
            }
          }
        }
      } finally {
        _starting.remove(key);
      }
    }
  }

  Future<PairedComputer> refresh(
    PairingAddress address, {
    String? expectedAttempt,
  }) async {
    final owner = _owner();
    final key = _key(address.deviceId, owner);
    final ticket = _view(_entry(address.deviceId, owner));
    if (expectedAttempt != null && ticket.pairingId != expectedAttempt) {
      _reject(PairingError.cancelled);
    }
    if (ticket.phase == PairingPhase.revocationPending) {
      // Let an in-flight accept settle before synchronizing its cancellation.
      if (!_starting.containsKey(key)) {
        await _syncRemoval(ticket, owner, override: address);
      }
      _reject(PairingError.revoked);
    }
    if (_removing.containsKey((key, ticket.pairingId))) {
      _reject(PairingError.cancelled);
    }
    try {
      final phase = _phase(
        await _request(address, owner, 'status', ticket.pairingId, {
          if (ticket.phase == PairingPhase.paired) 'paired': true,
        }),
      );
      return await _savePhase(address, owner, ticket.pairingId, phase);
    } on PairingException catch (error) {
      await _forgetEndedAttempt(ticket, owner, error.reason);
      rethrow;
    }
  }

  Future<PairedComputer> confirm(
    PairingAddress address, {
    String? expectedAttempt,
  }) async {
    final owner = _owner();
    final key = _key(address.deviceId, owner);
    final ticket = _view(_entry(address.deviceId, owner));
    if (expectedAttempt != null && ticket.pairingId != expectedAttempt) {
      _reject(PairingError.cancelled);
    }
    if (ticket.phase == PairingPhase.revocationPending ||
        _removing.containsKey((key, ticket.pairingId))) {
      _reject(PairingError.cancelled);
    }
    if (ticket.phase == PairingPhase.awaitingComputer) {
      _reject(PairingError.awaitingConfirmation);
    }
    try {
      final phase = _phase(
        await _request(address, owner, 'finish', ticket.pairingId),
      );
      return await _savePhase(address, owner, ticket.pairingId, phase);
    } on PairingException catch (error) {
      await _forgetEndedAttempt(ticket, owner, error.reason);
      rethrow;
    }
  }

  /// Immediately removes local access. An offline removal remains visible as
  /// pending and is retried ahead of any new pairing with the same computer.
  Future<void> cancel(String deviceId, {String? expectedAttempt}) async {
    if (expectedAttempt == null) return revoke(deviceId);
    await captureCancellation(deviceId, expectedAttempt)();
  }

  /// Capture the verified owner now so cancellation can still be recorded
  /// if that owner signs out before the caller closes the pairing flow.
  Future<void> Function() captureCancellation(String deviceId, String id) {
    final owner = _owner();
    final key = _key(deviceId, owner);
    return () => _cancelAttempt(key, owner, id);
  }

  Future<void> revoke(String deviceId) async {
    final owner = _owner();
    final key = _key(deviceId, owner);
    if (_starting[key] case final state?) {
      return _cancelAttempt(key, owner, state.id, unfinishedOnly: false);
    }
    final ticket = _view(_entry(deviceId, owner));
    final removal = await _markRemoval(key, ticket.pairingId);
    if (removal != null) await _syncRemoval(removal, owner);
  }

  Future<void> _cancelStart(String key, _ClientAttempt state) =>
      _cancelAttempt(key, state.owner, state.id);

  Future<void> _cancelAttempt(
    String key,
    PairingProfile owner,
    String id, {
    bool unfinishedOnly = true,
  }) async {
    if (_closed) return;
    final active = _starting[key];
    if (active != null && active.id == id) {
      await (active.cancellation ??= _markRemoval(
        key,
        id,
        unfinishedOnly: unfinishedOnly,
      ));
      return;
    }
    final removal = await _markRemoval(key, id, unfinishedOnly: unfinishedOnly);
    if (removal != null) await _syncRemoval(removal, owner);
  }

  Future<PairedComputer?> _markRemoval(
    String key,
    String attempt, {
    bool unfinishedOnly = false,
  }) async {
    final target = (key, attempt);
    final marker = _removing[target] = Object();
    try {
      PairedComputer? removal;
      await _store.update((data) {
        final row = data[key] as Json?;
        if (row == null ||
            row['attempt'] != attempt ||
            (unfinishedOnly && row['phase'] == PairingPhase.paired.name)) {
          return;
        }
        final pending = Json.of(row)
          ..['phase'] = PairingPhase.revocationPending.name;
        data[key] = pending;
        removal = _view(pending);
      });
      if (removal != null && !_closed) notifyListeners();
      return removal;
    } finally {
      if (identical(_removing[target], marker)) _removing.remove(target);
    }
  }

  Future<void> _syncRemoval(
    PairedComputer ticket,
    PairingProfile owner, {
    PairingAddress? override,
  }) {
    if (_closed || _options.identity() != owner) return Future.value();
    final key = _key(ticket.address.deviceId, owner);
    final attempt = ticket.pairingId;
    final target = (key, attempt);
    // Register before dispatch so cancellation and refresh share a request,
    // even across view reopen or when the same owner signs back in.
    return _removalRequests.putIfAbsent(
      target,
      () =>
          Future<void>.microtask(() async {
            if (_closed || _options.identity() != owner) return;
            final row = _store.readLatest()[key] as Json?;
            if (row?['attempt'] != attempt ||
                row?['phase'] != PairingPhase.revocationPending.name) {
              return;
            }
            try {
              await _request(
                override ?? ticket.address,
                owner,
                'cancel',
                attempt,
              );
            } on PairingException {
              // Failure leaves the durable removal pending for the next refresh.
              return;
            }
            await _forget(
              key,
              attempt,
              ifPhase: PairingPhase.revocationPending,
            );
          }).whenComplete(() {
            _removalRequests.remove(target);
          }),
    );
  }

  Future<List<PairingProject>> listProjects(PairingAddress address) async {
    final owner = _owner();
    final key = _key(address.deviceId, owner);
    final ticket = _view(_entry(address.deviceId, owner));
    final target = (key, ticket.pairingId);
    if (_removing.containsKey(target) || ticket.phase != PairingPhase.paired) {
      _reject(PairingError.unauthorized);
    }
    final Json response;
    try {
      response = await _request(address, owner, 'projects', ticket.pairingId);
    } on PairingException catch (error) {
      await _forgetEndedAttempt(ticket, owner, error.reason);
      rethrow;
    }
    final current = _view(_entry(address.deviceId, owner));
    if (_removing.containsKey(target) ||
        current.pairingId != ticket.pairingId ||
        current.phase != PairingPhase.paired) {
      _reject(PairingError.revoked);
    }
    final projects = response['projects'];
    if (projects is! List || projects.length > 64) {
      _reject(PairingError.invalidRequest);
    }
    return List.unmodifiable([for (final item in projects) _readProject(item)]);
  }

  PairingProject _readProject(Object? item) {
    if (item case {
      'id': final String id,
      'name': final String name,
    } when _idPattern.hasMatch(id) && name.isNotEmpty && name.length <= 160) {
      return (id: id, name: name);
    }
    _reject(PairingError.invalidRequest);
  }

  PairingPhase _phase(Json response) =>
      PairingPhase.values
          .take(3)
          .where((p) => p.name == response['phase'])
          .firstOrNull ??
      _reject(PairingError.invalidRequest);

  Future<Json> _request(
    PairingAddress address,
    PairingProfile owner,
    String method,
    String attempt, [
    Json data = const {},
  ]) async {
    if (_owner() != owner) _reject(PairingError.unauthorized);
    if (!_validAddress(address)) _reject(PairingError.invalidRequest);
    final response = await _options
        .transport(address, {
          'v': 1,
          'method': method,
          'attempt': attempt,
          ...data,
        })
        .timeout(
          const Duration(seconds: 10),
          onTimeout: () => _reject(PairingError.unavailable),
        );
    if (_owner() != owner) _reject(PairingError.unauthorized);
    return response;
  }

  Future<PairedComputer> _savePhase(
    PairingAddress address,
    PairingProfile owner,
    String id,
    PairingPhase phase,
  ) async {
    final key = _key(address.deviceId, owner);
    bool current() {
      if (_closed ||
          _options.identity() != owner ||
          _removing.containsKey((key, id))) {
        return false;
      }
      final row = _store.readLatest()[key] as Json?;
      return row?['attempt'] == id &&
          row?['phase'] != PairingPhase.revocationPending.name;
    }

    var saved = false;
    await _store.update(
      (data) {
        if (!current()) _reject(PairingError.cancelled);
        final row = data[key] as Json;
        // Out-of-order responses must not regress an acknowledged phase.
        final previous = _view(row).phase;
        data[key] = Json.of(row)
          ..['host'] = address.host
          ..['port'] = address.port
          ..['phase'] = (phase.index < previous.index ? previous : phase).name;
      },
      canCommit: current,
      onCommitted: () => saved = true,
    );
    if (!saved || !current()) _reject(PairingError.cancelled);
    notifyListeners();
    return _view(_entry(address.deviceId, owner));
  }

  Future<void> _forgetEndedAttempt(
    PairedComputer ticket,
    PairingProfile owner,
    PairingError error,
  ) async {
    if (_closed || _options.identity() != owner) return;
    if (error == PairingError.expired ||
        error == PairingError.cancelled ||
        error == PairingError.revoked) {
      await _forget(
        _key(ticket.address.deviceId, owner),
        ticket.pairingId,
        ifPhase: ticket.phase,
      );
    }
  }

  Future<void> _forget(
    String key,
    String id, {
    required PairingPhase ifPhase,
  }) async {
    if (_closed) return;
    await _store.update((data) {
      final row = data[key] as Json?;
      if (row?['attempt'] == id && row?['phase'] == ifPhase.name) {
        data.remove(key);
      }
    });
    if (!_closed) notifyListeners();
  }

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    _closed = true;
    await _store.close();
    super.dispose();
  }
}
