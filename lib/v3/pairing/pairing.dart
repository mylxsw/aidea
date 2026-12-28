import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data' show BytesBuilder;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_agent_harness/harness.dart' show Json, newId;
import 'package:path/path.dart' as p;

import '../settings/store.dart';

part 'client.dart';
part 'loopback.dart';

enum PairingError {
  invalidRequest,
  wrongCode,
  attemptsExhausted,
  expired,
  cancelled,
  occupied,
  awaitingConfirmation,
  disabled,
  unauthorized,
  revoked,
  unavailable,
}

final class PairingException implements Exception {
  const PairingException(this.reason);

  final PairingError reason;

  @override
  String toString() => 'PairingException(${reason.name})';
}

enum PairingPhase { awaitingComputer, ready, paired, revocationPending }

/// Supplied by a trusted identity resolver, never by the remote request.
typedef PairingProfile = ({String subject, String generation, String? account});

typedef PairingAddress = ({String host, int port, String deviceId});
typedef PairingProject = ({String id, String name});
typedef PairedPhone = ({String pairingId, String deviceId});
typedef PairedComputer = ({
  PairingAddress address,
  String pairingId,
  PairingPhase phase,
});

final _devicePattern = RegExp(r'^[0-9a-f]{64}$');
final _codePattern = RegExp(r'^[0-9]{6}$');
final _idPattern = RegExp(r'^[a-zA-Z0-9_-]{1,96}$');
final _offerLifetime = const Duration(minutes: 5);
final _random = Random.secure();

String _scopedAttempt(String offerId, String nonce) => '$offerId-$nonce';

bool _validAddress(PairingAddress address) =>
    address.host.isNotEmpty &&
    address.host.length <= 253 &&
    address.port > 0 &&
    address.port <= 65535 &&
    _devicePattern.hasMatch(address.deviceId);

List<Object?> _profile(PairingProfile identity) => [
  identity.subject,
  identity.generation,
  identity.account,
];

Never _reject(PairingError reason) => throw PairingException(reason);

final class PairingOffer {
  const PairingOffer._(this.id, this.address, this.code, this.expiresAt);

  final String id;
  final PairingAddress address;
  final String code;
  final DateTime expiresAt;

  Uri get qr => Uri(
    scheme: 'aidea-pair',
    host: 'pair',
    queryParameters: {
      'v': '1',
      'id': id,
      'host': address.host,
      'port': '${address.port}',
      'device': address.deviceId,
      'code': code,
      'expires': '${expiresAt.millisecondsSinceEpoch}',
    },
  );

  static PairingOffer fromQr(Uri uri) {
    final parts = uri.queryParametersAll;
    if (uri.scheme != 'aidea-pair' ||
        uri.authority != 'pair' ||
        uri.path.isNotEmpty ||
        uri.hasFragment ||
        parts.length != 7 ||
        parts.values.any((values) => values.length != 1)) {
      _reject(PairingError.invalidRequest);
    }
    final fields = uri.queryParameters;
    final id = fields['id'] ?? '';
    final code = fields['code'] ?? '';
    final port = int.tryParse(fields['port'] ?? '') ?? 0;
    final expiry = int.tryParse(fields['expires'] ?? '');
    final address = (
      host: fields['host'] ?? '',
      port: port,
      deviceId: fields['device'] ?? '',
    );
    if (fields['v'] != '1' ||
        !_idPattern.hasMatch(id) ||
        !_codePattern.hasMatch(code) ||
        !_validAddress(address) ||
        expiry == null ||
        expiry < 0 ||
        expiry > 8640000000000000) {
      _reject(PairingError.invalidRequest);
    }
    return PairingOffer._(
      id,
      address,
      code,
      DateTime.fromMillisecondsSinceEpoch(expiry, isUtc: true),
    );
  }
}

/// The host's explicitly published catalog. The resource identity must bind
/// the current directory grant and change on replacement or reauthorization.
final class PairingDirectory {
  const PairingDirectory(
    this.name,
    this.canonicalPath,
    this.resourceId, {
    this.account,
  });

  final String name;
  final String canonicalPath;
  final String resourceId;
  final String? account;
}

final class PairingHostOptions {
  const PairingHostOptions({
    required this.deviceId,
    required this.identity,
    required this.peerIdentity,
    required this.directory,
    this.now = DateTime.now,
  });

  /// SHA-256 fingerprint of the verified TLS certificate.
  final String deviceId;
  final PairingProfile? Function() identity;
  final PairingProfile? Function(String deviceId) peerIdentity;
  final PairingDirectory? Function(String projectId) directory;
  final DateTime Function() now;
}

enum PairingInvitationPhase {
  available,
  awaitingComputer,
  awaitingPhone,
  cancelled,
  expired,
  completed,
}

/// A current projection of the server's invitation. Terminal phases carry
/// the deadline but contain neither credentials nor pending peer details.
typedef PairingInvitation = ({
  PairingInvitationPhase phase,
  PairingOffer? offer,
  PairedPhone? attempt,
  DateTime expiresAt,
});

final class _Invite {
  _Invite(this.offer, this.owner);
  final PairingOffer offer;
  final PairingProfile owner;
  var guesses = 0;
  String? attempt;
  String? device;
  PairingProfile? identity;
  Map<String, String>? projects;
  Future<PairingPhase>? finishing;
}

/// Desktop authority for pairing. Invites live in one process. Only paired
/// devices and project bindings survive a normal restart.
final class LocalPairingHost extends ChangeNotifier {
  LocalPairingHost(File file, this._options) : _store = AtomicJson(file) {
    if (!_devicePattern.hasMatch(_options.deviceId)) {
      throw ArgumentError('Expected a TLS device identity');
    }
  }

  final AtomicJson _store;
  final PairingHostOptions _options;
  final _revoking = <String>{};
  _Invite? _invite;
  PairingInvitation? _terminalInvitation;
  Timer? _inviteTimer;
  int? _previousCode;
  bool _enabled = false;
  bool _closed = false;
  int _enableRevision = 0;
  Future<void>? _closing;

  String get deviceId => _options.deviceId;
  bool get enabled => _enabled && !_closed;

  void setEnabled(bool value) {
    if (_closed) _reject(PairingError.disabled);
    if (_enabled == value) return;
    if (value) _owner();
    _enabled = value;
    _enableRevision++;
    _clearInvitation();
    notifyListeners();
  }

  PairingOffer offer(PairingAddress address) {
    final owner = _readyOwner();
    if (!_validAddress(address) || address.deviceId != deviceId) {
      _reject(PairingError.invalidRequest);
    }
    final lastCode = _previousCode;
    final draw = _random.nextInt(lastCode == null ? 1000000 : 999999);
    final code = lastCode != null && draw >= lastCode ? draw + 1 : draw;
    _previousCode = code;
    final offer = PairingOffer._(
      newId(),
      address,
      code.toString().padLeft(6, '0'),
      _options.now().toUtc().add(_offerLifetime),
    );
    _clearInvitation();
    _invite = _Invite(offer, owner);
    _watchExpiry(offer);
    notifyListeners();
    return offer;
  }

  PairingInvitation? get invitation {
    if (!enabled) return null;
    final invite = _invite;
    if (invite == null) return _terminalInvitation;
    final terminal = _inactivePhase(invite);
    if (terminal != null) return _terminal(invite, terminal);
    final id = invite.attempt;
    final device = invite.device;
    return (
      phase: id == null
          ? PairingInvitationPhase.available
          : invite.projects == null
          ? PairingInvitationPhase.awaitingComputer
          : PairingInvitationPhase.awaitingPhone,
      offer: invite.offer,
      attempt: id == null || device == null
          ? null
          : (pairingId: id, deviceId: device),
      expiresAt: invite.offer.expiresAt,
    );
  }

  PairingInvitationPhase? _inactivePhase(_Invite invite) {
    if (!_options.now().isBefore(invite.offer.expiresAt)) {
      return PairingInvitationPhase.expired;
    }
    return _live(invite) ? null : PairingInvitationPhase.cancelled;
  }

  PairingInvitation _terminal(_Invite invite, PairingInvitationPhase phase) => (
    phase: phase,
    offer: null,
    attempt: null,
    expiresAt: invite.offer.expiresAt,
  );

  void _clearInvitation() {
    _inviteTimer?.cancel();
    _inviteTimer = null;
    _invite = null;
    _terminalInvitation = null;
  }

  void _endInvitation(_Invite invite, PairingInvitationPhase phase) {
    _clearInvitation();
    _terminalInvitation = _terminal(invite, phase);
  }

  void _watchExpiry(PairingOffer offer) {
    _inviteTimer = Timer(offer.expiresAt.difference(_options.now()), () {
      if (_invite?.offer != offer) return;
      refreshInvitation();
      if (_invite?.offer == offer) _watchExpiry(offer);
    });
  }

  /// Called by the expiry timer and when the application authority changes.
  void refreshInvitation() {
    final invite = _invite;
    if (invite == null || _closed) return;
    final phase = _inactivePhase(invite);
    if (phase == null) return;
    _endInvitation(invite, phase);
    notifyListeners();
  }

  String? get pendingAttempt => incomingAttempt?.pairingId;

  PairedPhone? get incomingAttempt {
    final invite = _invite;
    if (!enabled ||
        invite == null ||
        !_live(invite) ||
        invite.projects != null) {
      return null;
    }
    final attempt = invite.attempt;
    final device = invite.device;
    return attempt == null || device == null
        ? null
        : (pairingId: attempt, deviceId: device);
  }

  /// Explicit desktop selection. No unselected project enters the grant.
  void confirm(String attempt, Iterable<String> projectIds) {
    final invite = _attempt(attempt);
    if (invite.projects != null) _reject(PairingError.occupied);
    final ids = projectIds.toSet();
    if (ids.isEmpty || ids.length > 64) _reject(PairingError.invalidRequest);
    final projects = <String, String>{};
    for (final id in ids) {
      final binding = _project(id, invite.owner);
      if (binding == null) _reject(PairingError.unauthorized);
      projects[id] = binding.$2;
    }
    invite.projects = projects;
    notifyListeners();
  }

  /// Cancel this prompt only. A cancel racing finalization also removes the
  /// published grant for that exact attempt if it committed first.
  Future<void> cancel(String offerId) async {
    final invite = _invite;
    if (invite != null && invite.offer.id == offerId) {
      _endInvitation(invite, PairingInvitationPhase.cancelled);
      notifyListeners();
    }
    final owner = _owner();
    final rows = _store.readLatest();
    for (final entry in rows.entries) {
      if (entry.value case final Json row
          when row['offer'] == offerId && _owns(row, owner)) {
        await revoke(entry.key);
      }
    }
  }

  List<PairingProject> offerableProjects(Iterable<String> ids) {
    final owner = _options.identity();
    if (!enabled || owner == null) return const [];
    return List.unmodifiable([
      for (final id in ids.toSet())
        if (_project(id, owner) case (final directory, _))
          (id: id, name: directory.name),
    ]);
  }

  List<PairedPhone> listDevices() {
    final owner = _options.identity();
    if (owner == null || _closed) return const [];
    return List.unmodifiable([
      for (final entry in _store.readLatest().entries)
        if (entry.value case final Json row
            when _owns(row, owner) && !_revoking.contains(entry.key))
          (pairingId: entry.key, deviceId: row['peer'] as String),
    ]);
  }

  Future<void> revoke(String pairingId) async {
    final owner = _owner();
    final row = _store.readLatest()[pairingId];
    if (row is! Json || !_owns(row, owner)) _reject(PairingError.revoked);
    await _delete(pairingId);
  }

  Future<void> _delete(String pairingId) async {
    _revoking.add(pairingId);
    try {
      await _store.update((data) => data.remove(pairingId));
      _revoking.remove(pairingId);
    } finally {
      // If a durable removal failed, keep denying this ID until retried.
      if (!_closed) notifyListeners();
    }
  }

  PairingProfile _owner() =>
      _options.identity() ?? _reject(PairingError.unauthorized);

  PairingProfile _readyOwner() {
    if (!enabled) _reject(PairingError.disabled);
    return _owner();
  }

  PairingProfile _peer(String device, PairingProfile owner) {
    final identity = _options.peerIdentity(device);
    if (identity == null || identity.account != owner.account) {
      _reject(PairingError.unauthorized);
    }
    return identity;
  }

  bool _live(_Invite invite) =>
      enabled &&
      _options.now().isBefore(invite.offer.expiresAt) &&
      _options.identity() == invite.owner &&
      (invite.device == null ||
          _options.peerIdentity(invite.device!) == invite.identity);

  _Invite _currentInvite() {
    final owner = _readyOwner();
    final invite = _invite;
    if (invite == null) {
      _reject(
        _terminalInvitation?.phase == PairingInvitationPhase.expired
            ? PairingError.expired
            : PairingError.cancelled,
      );
    }
    if (!_options.now().isBefore(invite.offer.expiresAt)) {
      _reject(PairingError.expired);
    }
    if (invite.owner != owner || !_live(invite)) {
      _reject(PairingError.unauthorized);
    }
    return invite;
  }

  _Invite _attempt(String attempt, [String? device]) {
    final invite = _currentInvite();
    if (invite.attempt != attempt ||
        (device != null && invite.device != device)) {
      _reject(PairingError.unauthorized);
    }
    return invite;
  }

  PairingPhase _accept(String device, String id, String offerId, String code) {
    final owner = _readyOwner();
    final identity = _peer(device, owner);
    final invite = _currentInvite();
    if (offerId != invite.offer.id) {
      _reject(PairingError.expired);
    }
    if (invite.attempt == null && !id.startsWith(_scopedAttempt(offerId, ''))) {
      _reject(PairingError.invalidRequest);
    }
    if (invite.attempt != null &&
        (invite.attempt != id || invite.device != device)) {
      _reject(PairingError.occupied);
    }
    if (_store.readLatest().containsKey(id)) _reject(PairingError.occupied);
    if (invite.guesses >= 5) _reject(PairingError.attemptsExhausted);
    if (code != invite.offer.code) {
      invite.guesses++;
      _reject(
        invite.guesses == 5
            ? PairingError.attemptsExhausted
            : PairingError.wrongCode,
      );
    }
    if (invite.attempt == id) return _phase(invite);
    invite
      ..attempt = id
      ..device = device
      ..identity = identity;
    notifyListeners();
    return PairingPhase.awaitingComputer;
  }

  PairingPhase _phase(_Invite invite) => invite.projects == null
      ? PairingPhase.awaitingComputer
      : PairingPhase.ready;

  bool _owns(Json row, PairingProfile owner) =>
      row['host'] == deviceId &&
      listEquals(row['owner'] as List?, _profile(owner));

  bool _belongs(
    Json row,
    String device,
    PairingProfile owner,
    PairingProfile peer,
  ) =>
      _owns(row, owner) &&
      row['peer'] == device &&
      listEquals(row['identity'] as List?, _profile(peer));

  Json? _grant(String id, String device) {
    final owner = _readyOwner();
    final peer = _peer(device, owner);
    final row = _store.readLatest()[id];
    return row is Json &&
            !_revoking.contains(id) &&
            _belongs(row, device, owner, peer)
        ? row
        : null;
  }

  (PairingDirectory, String)? _project(String id, PairingProfile owner) {
    if (!_idPattern.hasMatch(id)) return null;
    try {
      final directory = _options.directory(id);
      if (directory == null ||
          (directory.account != null && directory.account != owner.account) ||
          directory.name.trim().isEmpty ||
          directory.name.length > 160 ||
          directory.resourceId.isEmpty ||
          !p.isAbsolute(directory.canonicalPath) ||
          Directory(directory.canonicalPath).resolveSymbolicLinksSync() !=
              directory.canonicalPath) {
        return null;
      }
      return (
        directory,
        jsonEncode([
          directory.canonicalPath,
          directory.resourceId,
          directory.account,
        ]),
      );
    } on FileSystemException {
      return null;
    }
  }

  Future<PairingPhase> _finish(String device, String id) async {
    if (_grant(id, device) != null) return PairingPhase.paired;
    final invite = _attempt(id, device);
    final projects = invite.projects;
    if (projects == null) _reject(PairingError.awaitingConfirmation);
    return invite.finishing ??= _commitInvite(
      device,
      id,
      invite,
      projects,
    ).whenComplete(() => invite.finishing = null);
  }

  Future<PairingPhase> _commitInvite(
    String device,
    String id,
    _Invite invite,
    Map<String, String> projects,
  ) async {
    final revision = _enableRevision;
    bool current() =>
        identical(_invite, invite) &&
        _enableRevision == revision &&
        _live(invite) &&
        projects.entries.every(
          (e) => _project(e.key, invite.owner)?.$2 == e.value,
        );

    var committed = false;
    await _store.update(
      (data) {
        if (!current()) _reject(PairingError.cancelled);
        if (data.containsKey(id)) _reject(PairingError.occupied);
        // A fresh pairing replaces only this device under this owner.
        data.removeWhere(
          (key, value) =>
              value is Json &&
              _owns(value, invite.owner) &&
              value['peer'] == device,
        );
        data[id] = {
          'offer': invite.offer.id,
          'host': deviceId,
          'owner': _profile(invite.owner),
          'peer': device,
          'identity': _profile(invite.identity!),
          'projects': projects,
        };
      },
      canCommit: current,
      onCommitted: () {
        committed = true;
        _endInvitation(invite, PairingInvitationPhase.completed);
      },
    );
    if (!committed || _grant(id, device) == null) {
      _reject(PairingError.cancelled);
    }
    if (!_closed) notifyListeners();
    return PairingPhase.paired;
  }

  Future<void> _cancelPeer(String device, String id) async {
    final owner = _readyOwner();
    final peer = _peer(device, owner);
    final invite = _invite;
    if (invite != null && invite.attempt == id) {
      if (invite.device != device ||
          invite.owner != owner ||
          invite.identity != peer) {
        _reject(PairingError.unauthorized);
      }
      _endInvitation(invite, PairingInvitationPhase.cancelled);
      notifyListeners();
    }
    final row = _store.readLatest()[id];
    if (row is Json) {
      // A different identity must not acknowledge a grant it cannot remove.
      if (!_belongs(row, device, owner, peer)) {
        _reject(PairingError.unauthorized);
      }
      await _delete(id);
    }
  }

  List<PairingProject> _projects(String device, String id) {
    final owner = _readyOwner();
    final grant = _grant(id, device) ?? _reject(PairingError.revoked);
    return [
      for (final entry in (grant['projects'] as Json).entries)
        if (_project(entry.key, owner) case (
          final directory,
          final binding,
        ) when binding == entry.value)
          (id: entry.key, name: directory.name),
    ];
  }

  FutureOr<Json> _dispatch(String device, Json request) {
    final method = request['method'];
    final id = request['attempt'];
    if (request['v'] != 1 || id is! String || !_idPattern.hasMatch(id)) {
      _reject(PairingError.invalidRequest);
    }
    switch (method) {
      case 'invitation':
        _peer(device, _readyOwner());
        final invite = _currentInvite();
        return {
          'offer': invite.offer.id,
          if (invite.device == device) 'attempt': ?invite.attempt,
        };
      case 'accept':
        final code = request['code'];
        final offer = request['offer'];
        if (code is! String ||
            !_codePattern.hasMatch(code) ||
            offer is! String ||
            !_idPattern.hasMatch(offer)) {
          _reject(PairingError.invalidRequest);
        }
        return {'phase': _accept(device, id, offer, code).name};
      case 'status':
        if (_grant(id, device) != null) {
          return {'phase': PairingPhase.paired.name};
        }
        if (request['paired'] == true) _reject(PairingError.revoked);
        return {'phase': _phase(_attempt(id, device)).name};
      case 'finish':
        return _finish(device, id).then((phase) => {'phase': phase.name});
      case 'cancel':
        return _cancelPeer(device, id).then((_) => <String, Object?>{});
      case 'projects':
        return {
          'projects': [
            for (final project in _projects(device, id))
              {'id': project.id, 'name': project.name},
          ],
        };
      default:
        _reject(PairingError.invalidRequest);
    }
  }

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    _closed = true;
    _clearInvitation();
    await _store.close();
    super.dispose();
  }
}
