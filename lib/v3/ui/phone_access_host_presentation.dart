part of 'desktop.dart';

class _DesktopPhoneAccessPage extends StatefulWidget {
  const _DesktopPhoneAccessPage({super.key, required this.host});

  final LocalPhoneAccessHost host;

  @override
  State<_DesktopPhoneAccessPage> createState() =>
      _DesktopPhoneAccessPageState();
}

class _DesktopPhoneAccessPageState extends State<_DesktopPhoneAccessPage> {
  late final _access = _HostPhoneAccessPresentation(widget.host);

  @override
  Widget build(BuildContext context) =>
      _PhoneAccessPreferences(client: false, access: _access);

  @override
  void dispose() {
    _access.dispose();
    super.dispose();
  }
}

class _HostPhoneAccessPresentation implements PhoneAccessPresentation {
  _HostPhoneAccessPresentation(this._host) {
    _host.addListener(_update);
    _update();
  }

  final LocalPhoneAccessHost _host;
  final _overview = ValueNotifier(const PhoneAccessOverview(scope: 0));
  PhoneAccessInvite? _invite;
  String? _inviteId;

  @override
  ValueListenable<PhoneAccessOverview> get overview => _overview;

  void _update() {
    final invitation = _host.invitation;
    final offer = invitation?.offer;
    if (offer?.id != _inviteId) {
      _invite = offer == null
          ? null
          : (
              qr: _qr(offer.qr.toString()),
              code: offer.code,
              expiresAt: offer.expiresAt,
            );
      _inviteId = offer?.id;
    }
    final phase = invitation?.phase;
    final request = phase == PairingInvitationPhase.awaitingComputer
        ? invitation?.attempt
        : null;
    String deviceName(String id) => '手机 · ${id.substring(0, 8)}';
    _overview.value = PhoneAccessOverview(
      scope: _host.scope,
      canShare: _host.canShare,
      sharing: _host.sharing,
      invite: _invite,
      request: request == null
          ? null
          : (
              id: request.pairingId,
              name: deviceName(request.deviceId),
              projects: _host.projects,
            ),
      waitingForPhone: phase == PairingInvitationPhase.awaitingPhone,
      inviteExpired: phase == PairingInvitationPhase.expired,
      devices: [
        for (final device in _host.devices)
          (
            id: device.pairingId,
            name: deviceName(device.deviceId),
            status: '已配对',
            online: false,
          ),
      ],
    );
  }

  MemoryImage _qr(String payload) {
    final code = QrImage(
      QrCode.fromData(data: payload, errorCorrectLevel: QrErrorCorrectLevel.M),
    );
    const quietZone = 4;
    const pixelsPerModule = 4;
    final size = (code.moduleCount + 2 * quietZone) * pixelsPerModule;
    final bitmap = image.Image(width: size, height: size)
      ..clear(image.ColorRgb8(255, 255, 255));
    final ink = image.ColorRgb8(0, 0, 0);
    for (var row = 0; row < code.moduleCount; row++) {
      for (var col = 0; col < code.moduleCount; col++) {
        if (code.isDark(row, col)) {
          final x = (col + quietZone) * pixelsPerModule;
          final y = (row + quietZone) * pixelsPerModule;
          image.fillRect(
            bitmap,
            x1: x,
            y1: y,
            x2: x + pixelsPerModule - 1,
            y2: y + pixelsPerModule - 1,
            color: ink,
          );
        }
      }
    }
    return MemoryImage(image.encodePng(bitmap));
  }

  @override
  Future<void> setSharing(bool enabled) => _host.setSharing(enabled);
  @override
  Future<void> createInvite() => _host.createInvite();
  @override
  Future<void> cancelInvite() => _host.cancelInvite();
  @override
  Future<void> confirmRequest(String id, Set<String> projects) =>
      _host.confirmRequest(id, projects);
  @override
  Future<void> revoke(String deviceId) => _host.revoke(deviceId);

  @override
  PhonePairingPresentation startPairing() =>
      throw UnsupportedError('Desktop pairing uses the host invitation');
  @override
  Future<List<PhoneAccessProject>> listProjects(String deviceId) async =>
      throw UnsupportedError('Desktop settings do not read peer projects');

  void dispose() {
    _host.removeListener(_update);
    _overview.dispose();
  }
}
