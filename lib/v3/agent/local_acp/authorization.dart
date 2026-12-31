part of 'client.dart';

typedef _Identity = ({
  LocalAcpAuthState state,
  String? email,
  String? label,
  String? organization,
});

/// Share one authorization object per installed provider across Settings and
/// Work. A new object starts a new generation and rejects old saved references.
final class LocalAcpAuthorization {
  LocalAcpAuthorization(this.agent);

  final LocalAcpAgent agent;
  final _connections = <LocalAcpClient>{};
  String _generation = newId();
  _Identity? _identity;
  bool _changing = false;

  /// Call at the host's credential boundary, including external account
  /// changes that are known to the host but not reported by the adapter.
  void invalidate() => _rotate();

  bool canRestore(LocalAcpSessionRef reference) =>
      reference.agent == agent &&
      reference.authorizationGeneration == _generation &&
      _canRestore;

  bool get _canRestore => switch (_identity) {
    (
      state: LocalAcpAuthState.notRequired,
      email: _,
      label: _,
      organization: _,
    ) =>
      true,
    (
      state: LocalAcpAuthState.authenticated,
      email: String _,
      label: _,
      organization: _,
    ) =>
      true,
    _ => false,
  };

  void _rotate({LocalAcpClient? observer, _Identity? next}) {
    _identity = next;
    _generation = newId();
    for (final connection in _connections.toList()) {
      connection._authorizationChanged(keepObserver: connection == observer);
    }
  }

  void _observe(LocalAcpClient source, _Identity next) {
    final previous = _identity;
    if (previous == null) {
      _identity = next;
      return;
    }
    final sameIdentity =
        previous.state == next.state &&
        previous.organization == next.organization &&
        (previous.email != null || next.email != null
            ? previous.email == next.email
            : next.state != LocalAcpAuthState.authenticated ||
                  previous.label == next.label);
    if (sameIdentity) {
      _identity = next;
    } else {
      _rotate(observer: source, next: next);
    }
  }
}
