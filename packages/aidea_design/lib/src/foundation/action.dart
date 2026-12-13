import 'package:flutter/material.dart';

import '../theme/aidea_theme.dart';

/// Shared pointer, keyboard, focus and accessibility behavior. A static row
/// can keep its own interactive children without becoming a disabled button.
class AideaAction extends StatefulWidget {
  const AideaAction({
    super.key,
    required this.child,
    this.onPressed,
    this.radius,
    this.selected,
    this.label,
    this.disabled = false,
    this.scale = true,
  });
  final VoidCallback? onPressed;
  final BorderRadius? radius;
  final String? label;
  final bool? selected;
  final bool disabled, scale;
  final Widget child;
  @override
  State<AideaAction> createState() => _ActionState();
}

class _ActionState extends State<AideaAction> {
  bool hover = false, pressed = false, focused = false;
  @override
  Widget build(BuildContext context) {
    final t = context.aidea, c = t.colors;
    final enabled = !widget.disabled && widget.onPressed != null;
    final action = enabled ? widget.onPressed : null;
    final radius = widget.radius ?? t.radii.pill;
    return Semantics(
      button: widget.onPressed != null || widget.disabled ? true : null,
      enabled: widget.disabled ? false : null,
      selected: widget.selected,
      label: widget.label,
      child: FocusableActionDetector(
        enabled: enabled,
        mouseCursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
        onShowHoverHighlight: (v) => setState(() => hover = v),
        onShowFocusHighlight: (v) => setState(() => focused = v),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              action?.call();
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: action,
          onTapDown: enabled ? (_) => setState(() => pressed = true) : null,
          onTapUp: enabled ? (_) => setState(() => pressed = false) : null,
          onTapCancel: enabled ? () => setState(() => pressed = false) : null,
          child: AnimatedScale(
            scale: widget.scale && enabled && pressed ? 0.97 : 1,
            duration: t.motion.ms(100),
            child: AnimatedContainer(
              duration: t.motion.feedback,
              foregroundDecoration: BoxDecoration(
                borderRadius: radius,
                border: enabled && focused ? Border.all(width: 2, color: c.accent) : null,
                color: enabled && pressed
                    ? c.pressed
                    : enabled && hover
                    ? c.hover
                    : Colors.transparent,
              ),
              child: widget.disabled
                  ? Opacity(opacity: .38, child: IgnorePointer(child: widget.child))
                  : widget.child,
            ),
          ),
        ),
      ),
    );
  }
}
