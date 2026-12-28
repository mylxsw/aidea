import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../foundation/glass_fade.dart';
import '../../foundation/glass_scope.dart';
import '../../theme/aidea_theme.dart';
import '../surface/materials.dart';

class AideaHud extends StatelessWidget {
  const AideaHud(this.message, {super.key, this.warning = false, this.action, this.wrapMessage = false});
  final String message;
  final bool warning;
  final Widget? action;
  final bool wrapMessage;
  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: AideaGlassSurface(
      radius: context.aidea.radii.pill,
      padding: action == null
          ? const EdgeInsets.symmetric(horizontal: 16, vertical: 9)
          : const EdgeInsets.fromLTRB(16, 5, 6, 5),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          Icon(
            warning ? LucideIcons.info : LucideIcons.check,
            size: context.aidea.metrics.smallIcon,
            color: warning ? context.colors.caution : context.colors.positive,
          ),
          Flexible(
            child: Text(
              message,
              maxLines: wrapMessage ? null : 1,
              overflow: wrapMessage ? TextOverflow.clip : TextOverflow.ellipsis,
              style: context.type.control,
            ),
          ),
          if (action != null) Flexible(child: action!),
        ],
      ),
    ),
  );
}

class AideaHudController extends ValueNotifier<AideaHud?> {
  AideaHudController() : super(null);
  Timer? _timer;
  void show(
    String message, {
    bool warning = false,
    Widget? action,
    Duration? duration,
    bool wrapMessage = false,
  }) {
    _timer?.cancel();
    value = AideaHud(message, key: UniqueKey(), warning: warning, action: action, wrapMessage: wrapMessage);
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
  static Widget _transition(Widget child, Animation<double> progress) {
    final spring = progress.drive(CurveTween(curve: const Cubic(.3, 1.3, .5, 1)));
    final motion = SlideTransition(
      position: Tween(begin: const Offset(0, -.35), end: Offset.zero).animate(spring),
      child: ScaleTransition(scale: Tween(begin: .96, end: 1.0).animate(spring), child: child),
    );
    // Nested glass has no backdrop filter and ignores the outer GlassFade.
    return Builder(
      builder: (context) => AideaGlassScope.of(context)
          ? FadeTransition(opacity: progress, child: motion)
          : GlassFade.transition(opacity: progress, child: motion),
    );
  }

  final Widget child;
  static AideaHudController of(BuildContext context) => maybeOf(context)!;
  static AideaHudController? maybeOf(BuildContext context) =>
      context.findAncestorWidgetOfExactType<AideaHudOverlay>()?.controller;
  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      child,
      Positioned(
        // The prototype measures from the screen edge: 110 below a phone's
        // status bar area, 64 below a window's title bar.
        top: MediaQuery.sizeOf(context).width < 640
            ? math.max(0, 110 - MediaQuery.paddingOf(context).top)
            : 64,
        left: 16,
        right: 16,
        child: SafeArea(
          child: Center(
            child: ValueListenableBuilder(
              valueListenable: controller,
              builder: (context, hud, _) => AnimatedSwitcher(
                duration: context.aidea.motion.ms(300),
                reverseDuration: context.aidea.motion.ms(180),
                layoutBuilder: (current, outgoing) => Stack(
                  alignment: Alignment.center,
                  children: [
                    for (final old in outgoing)
                      ExcludeFocus(
                        child: ExcludeSemantics(child: IgnorePointer(child: old)),
                      ),
                    ?current,
                  ],
                ),
                transitionBuilder: _transition,
                child: hud == null
                    ? null
                    : IgnorePointer(key: hud.key, ignoring: hud.action == null, child: hud),
              ),
            ),
          ),
        ),
      ),
    ],
  );
}
