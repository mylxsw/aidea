import 'dart:async';

import 'package:flutter/material.dart';

import '../../theme/aidea_theme.dart';
import '../surface/materials.dart';

class AideaHud extends StatelessWidget {
  const AideaHud(this.message, {super.key, this.warning = false, this.action});
  final String message;
  final bool warning;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: AideaGlassSurface(
      radius: context.aidea.radii.pill,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          Icon(
            warning ? Icons.info_outline_rounded : Icons.check_circle_outline_rounded,
            color: warning ? context.colors.caution : context.colors.positive,
          ),
          Flexible(
            child: Text(message, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.type.control),
          ),
          ?action,
        ],
      ),
    ),
  );
}

class AideaHudController extends ValueNotifier<AideaHud?> {
  AideaHudController() : super(null);
  Timer? _timer;
  void show(String message, {bool warning = false, Widget? action, Duration? duration}) {
    _timer?.cancel();
    value = AideaHud(message, warning: warning, action: action);
    _timer = Timer(duration ?? Duration(milliseconds: action == null ? 2600 : 4200), dismiss);
  }

  void dismiss() {
    _timer?.cancel();
    value = null;
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

class AideaHudOverlay extends StatelessWidget {
  const AideaHudOverlay({super.key, required this.controller, required this.child});
  final AideaHudController controller;
  final Widget child;
  static AideaHudController of(BuildContext context) =>
      context.findAncestorWidgetOfExactType<AideaHudOverlay>()!.controller;
  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      child,
      Positioned(
        top: 64,
        left: 16,
        right: 16,
        child: SafeArea(
          child: Center(
            child: ValueListenableBuilder(
              valueListenable: controller,
              builder: (context, hud, _) => hud ?? const SizedBox.shrink(),
            ),
          ),
        ),
      ),
    ],
  );
}
