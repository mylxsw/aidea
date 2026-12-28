import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'pairing.dart';

/// Explicit configuration for a loopback account and project catalog. The
/// application has no default certificates, trusted phones or project list.
final class PhoneAccessHostOptions {
  const PhoneAccessHostOptions({
    required this.pairing,
    required this.securityContext,
    required this.projectIds,
  });

  final PairingHostOptions pairing;
  final SecurityContext securityContext;
  final Iterable<String> Function() projectIds;
}

/// The application-owned service for the desktop Phone Access settings.
final class LocalPhoneAccessHost extends ChangeNotifier {
  LocalPhoneAccessHost(
    this._host,
    this._options,
    this._authorityChanges, {
    int Function()? accountRevision,
  }) : _accountRevision = accountRevision,
       _authority = (
         profile: _options.pairing.identity(),
         revision: accountRevision?.call(),
       ) {
    _host.addListener(_changed);
    _authorityChanges.addListener(_authorityChanged);
  }

  final LocalPairingHost _host;
  final PhoneAccessHostOptions _options;
  final Listenable _authorityChanges;
  final int Function()? _accountRevision;
  ({PairingProfile? profile, int? revision}) _authority;
  Object _scope = Object();
  LoopbackPairingServer? _server;
  Future<void> _operations = Future.value();
  Future<void>? _closing;

  Object get scope => _scope;
  bool get canShare => _authority.profile != null && _closing == null;
  bool get sharing => _host.enabled;
  PairingInvitation? get invitation => _host.invitation;
  List<PairedPhone> get devices => _host.listDevices();
  List<PairingProject> get projects =>
      _host.offerableProjects(_options.projectIds());

  void _changed() {
    if (_closing == null) notifyListeners();
  }

  void _authorityChanged() {
    final authority = (
      profile: _options.pairing.identity(),
      revision: _accountRevision?.call(),
    );
    if (_authority == authority || _closing != null) return;
    _authority = authority;
    _scope = Object();
    // Queue the listener teardown before publishing the new scope. A new
    // explicit enable must run after the old listener and its sockets close.
    _enqueue(_stop).ignore();
    if (_host.enabled) {
      // This also clears active invitations and any terminal result.
      _host.setEnabled(false);
    } else {
      _changed();
    }
  }

  Future<void> _enqueue(Future<void> Function() action) {
    final operation = _operations.then((_) => action());
    _operations = operation.then<void>((_) {}, onError: (Object _) {});
    return operation;
  }

  Future<void> setSharing(bool enabled) {
    if (_closing != null) {
      return Future.error(const PairingException(PairingError.disabled));
    }
    final scope = _scope;
    return _enqueue(() async {
      if (_closing != null || scope != _scope) {
        throw const PairingException(PairingError.cancelled);
      }
      if (!enabled) {
        _host.setEnabled(false);
        await _stop();
        return;
      }
      if (!canShare) {
        throw const PairingException(PairingError.unauthorized);
      }
      if (_server != null) return;
      final listener = await LoopbackPairingServer.bind(
        _host,
        _options.securityContext,
      );
      try {
        if (_closing != null || scope != _scope) {
          throw const PairingException(PairingError.cancelled);
        }
        _server = listener;
        _host.setEnabled(true);
      } catch (_) {
        _server = null;
        await listener.close();
        rethrow;
      }
    });
  }

  Future<void> createInvite() async {
    final address = _server?.address;
    if (_closing != null || !sharing || address == null) {
      throw const PairingException(PairingError.disabled);
    }
    _host.offer(address);
  }

  Future<void> cancelInvite() async {
    if (_closing != null) return;
    if (invitation?.offer case final offer?) await _host.cancel(offer.id);
  }

  Future<void> confirmRequest(String id, Set<String> projects) async {
    if (_closing != null ||
        !this.projects
            .map((project) => project.id)
            .toSet()
            .containsAll(projects)) {
      throw const PairingException(PairingError.unauthorized);
    }
    _host.confirm(id, projects);
  }

  Future<void> revoke(String pairingId) => _host.revoke(pairingId);

  Future<void> _stop() async {
    final server = _server;
    _server = null;
    await server?.close();
  }

  Future<void> close() {
    if (_closing case final pending?) return pending;
    final completion = Completer<void>();
    _closing = completion.future;
    completion.complete(_close());
    return completion.future;
  }

  Future<void> _close() async {
    _host.removeListener(_changed);
    _authorityChanges.removeListener(_authorityChanged);
    _host.setEnabled(false);
    await _operations;
    try {
      await _stop();
    } finally {
      super.dispose();
    }
  }
}
