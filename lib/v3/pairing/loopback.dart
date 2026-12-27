part of 'pairing.dart';

const _loopbackProtocol = 'aidea-pairing/1';
const _wireTimeout = Duration(seconds: 3);
// A reply can contain 64 project IDs and labels, including JSON escapes.
const _maxFrameBytes = 80 * 1024;

String pairingDeviceId(X509Certificate certificate) =>
    sha256.convert(certificate.der).toString();

/// Integration transport for two isolated local identities. Its API cannot
/// be configured to listen on a LAN/WAN interface.
final class LoopbackPairingServer {
  LoopbackPairingServer._(this._listener, this._host) {
    _subscription = _listener.listen(_handle, onError: (Object _) {});
  }

  static Future<LoopbackPairingServer> bind(
    LocalPairingHost host,
    SecurityContext context,
  ) async {
    context.setAlpnProtocols([_loopbackProtocol], true);
    final listener = await SecureServerSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
      context,
      requireClientCertificate: true,
      supportedProtocols: [_loopbackProtocol],
    );
    return LoopbackPairingServer._(listener, host);
  }

  final LocalPairingHost _host;
  final SecureServerSocket _listener;
  late final StreamSubscription<SecureSocket> _subscription;
  final _connections = <SecureSocket>{};
  Future<void>? _closing;

  PairingAddress get address => (
    host: InternetAddress.loopbackIPv4.address,
    port: _listener.port,
    deviceId: _host.deviceId,
  );

  Future<void> _handle(SecureSocket socket) async {
    final certificate = socket.peerCertificate;
    if (_closing != null ||
        _connections.length >= 16 ||
        certificate == null ||
        socket.selectedProtocol != _loopbackProtocol) {
      socket.destroy();
      return;
    }
    _connections.add(socket);
    try {
      final request = await _readFrame(socket).timeout(_wireTimeout);
      final device = pairingDeviceId(certificate);
      if (_closing != null) return;
      final Json envelope;
      try {
        final dispatched = _host._dispatch(device, request);
        envelope = {
          'result': dispatched is Future<Json> ? await dispatched : dispatched,
        };
      } on PairingException catch (e) {
        await _writeFrame(socket, {'error': e.reason.name});
        return;
      }
      await _writeFrame(socket, envelope);
    } catch (_) {
      // A transport failure or malformed frame never changes identity.
    } finally {
      socket.destroy();
      _connections.remove(socket);
    }
  }

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    await _subscription.cancel();
    for (final socket in _connections) {
      socket.destroy();
    }
    await _listener.close();
  }
}

PairingTransport loopbackPairingTransport(SecurityContext context) =>
    (address, request) async {
      if (address.host != InternetAddress.loopbackIPv4.address) {
        _reject(PairingError.unavailable);
      }
      SecureSocket? socket;
      try {
        socket = await SecureSocket.connect(
          InternetAddress.loopbackIPv4,
          address.port,
          context: context,
          timeout: _wireTimeout,
          supportedProtocols: [_loopbackProtocol],
        );
        final peer = socket.peerCertificate;
        if (peer == null ||
            socket.selectedProtocol != _loopbackProtocol ||
            pairingDeviceId(peer) != address.deviceId) {
          _reject(PairingError.unauthorized);
        }
        // No code, offer identifier or request is sent before pin verification.
        await _writeFrame(socket, request);
        final envelope = await _readFrame(socket).timeout(_wireTimeout);
        if (envelope['result'] case final Json result) return result;
        final error = PairingError.values
            .where((value) => value.name == envelope['error'])
            .firstOrNull;
        _reject(error ?? PairingError.invalidRequest);
      } on PairingException {
        rethrow;
      } on HandshakeException {
        _reject(PairingError.unauthorized);
      } on SocketException {
        _reject(PairingError.unavailable);
      } on TimeoutException {
        _reject(PairingError.unavailable);
      } finally {
        socket?.destroy();
      }
    };

Future<Json> _readFrame(Socket socket) async {
  final buffer = BytesBuilder(copy: false);
  await for (final chunk in socket) {
    final newline = chunk.indexOf(10);
    final length = newline < 0 ? chunk.length : newline;
    if (buffer.length + length > _maxFrameBytes) {
      _reject(PairingError.invalidRequest);
    }
    buffer.add(newline < 0 ? chunk : chunk.sublist(0, newline));
    if (newline >= 0) {
      try {
        if (jsonDecode(utf8.decode(buffer.takeBytes())) case final Json value) {
          return value;
        }
      } on FormatException {
        _reject(PairingError.invalidRequest);
      }
      _reject(PairingError.invalidRequest);
    }
  }
  _reject(PairingError.unavailable);
}

Future<void> _writeFrame(Socket socket, Json frame) async {
  final bytes = utf8.encode(jsonEncode(frame));
  if (bytes.length > _maxFrameBytes) _reject(PairingError.invalidRequest);
  socket.add([...bytes, 10]);
  await socket.flush().timeout(_wireTimeout);
}
