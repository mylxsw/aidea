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
    this.busy = false,
    this.scale = true,
    this.hoverColor,
    this.pressColor,
  });
  final VoidCallback? onPressed;
  final BorderRadius? radius;
  final Color? hoverColor, pressColor;
  final String? label;
  final bool? selected;
  final bool disabled, busy, scale;
  final Widget child;
  @override
  State<AideaAction> createState() => _ActionState();
}

class _ActionState extends State<AideaAction> {
  bool hover = false, pressed = false, focused = false;
  @override
  Widget build(BuildContext context) {
    final t = context.aidea, c = t.colors;
    // A passive row leaves its children's actions available. Explicitly
    // unavailable actions block the entire subtree, including keyboard focus.
    final unavailable = widget.disabled || widget.busy;
    final enabled = !unavailable && widget.onPressed != null;
    final action = enabled ? widget.onPressed : null;
    final radius = widget.radius ?? t.radii.pill;
    return Semantics(
      container: unavailable,
      excludeSemantics: unavailable && widget.label != null,
      button: widget.onPressed != null || unavailable ? true : null,
      enabled: unavailable ? false : null,
      value: widget.busy ? '加载中' : null,
      selected: widget.selected,
      label: widget.label,
      child: FocusableActionDetector(
        enabled: enabled,
        descendantsAreFocusable: !unavailable,
        descendantsAreTraversable: !unavailable,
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
              duration: t.motion.ms(pressed ? 70 : 150),
              decoration: BoxDecoration(
                borderRadius: radius,
                boxShadow: enabled && focused ? [c.focusHalo] : null,
              ),
              foregroundDecoration: BoxDecoration(
                borderRadius: radius,
                border: enabled && focused ? Border.all(width: 2, color: c.accent) : null,
                color: enabled && pressed
                    ? widget.pressColor ?? c.pressed
                    : enabled && hover
                    ? widget.hoverColor ?? c.hover
                    : Colors.transparent,
              ),
              child: IgnorePointer(
                ignoring: unavailable,
                child: Opacity(opacity: widget.disabled ? .38 : 1, child: widget.child),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
