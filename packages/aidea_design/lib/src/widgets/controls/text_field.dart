import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show TextInputFormatter;
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../theme/aidea_theme.dart';
import '../../tokens/metrics.dart';
import 'buttons.dart';

class AideaTextField extends StatefulWidget {
  const AideaTextField({
    super.key,
    this.controller,
    this.focusNode,
    this.placeholder,
    this.label,
    this.hint,
    this.error,
    this.leading,
    this.trailing,
    this.obscureText = false,
    this.enabled = true,
    this.clearable = false,
    this.revealable = false,
    this.translucent = false,
    this.onChanged,
    this.onSubmitted,
    this.keyboardType,
    this.inputFormatters,
  });
  final TextEditingController? controller;
  final FocusNode? focusNode;
  final String? placeholder, label, hint, error;
  final Widget? leading, trailing;
  final bool obscureText, enabled, clearable, revealable;

  /// Let the host glass show through, like the prototype's `.fld` search
  /// field. Form fields keep the opaque fill so entry stays legible on cards.
  final bool translucent;
  final ValueChanged<String>? onChanged, onSubmitted;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;
  @override
  State<AideaTextField> createState() => _FieldState();
}

class _FieldState extends State<AideaTextField> {
  bool focused = false, revealed = false;
  final _internal = TextEditingController();
  TextEditingController get controller => widget.controller ?? _internal;
  @override
  void didUpdateWidget(AideaTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled ||
        oldWidget.obscureText != widget.obscureText ||
        !widget.revealable ||
        oldWidget.controller != widget.controller) {
      revealed = false;
    }
  }

  @override
  void dispose() {
    _internal.dispose();
    super.dispose();
  }

  Widget _suffix() {
    if (widget.obscureText && widget.revealable) {
      return AideaIconButton(
        revealed ? LucideIcons.eyeOff : LucideIcons.eye,
        tooltip: revealed ? '隐藏密码' : '显示密码',
        size: AideaSize.small,
        onPressed: () => setState(() => revealed = !revealed),
      );
    }
    if (!widget.clearable) return widget.trailing!;
    return ValueListenableBuilder(
      valueListenable: controller,
      builder: (context, value, _) => value.text.isEmpty
          ? widget.trailing ?? const SizedBox.shrink()
          : AideaIconButton(
              LucideIcons.circleX,
              tooltip: '清除',
              size: AideaSize.small,
              onPressed: () {
                controller.clear();
                widget.onChanged?.call('');
              },
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.aidea, c = t.colors, err = widget.error != null;
    final style = t.typography.body.copyWith(fontSize: t.touch ? 16 : 13, height: 1.25);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        if (widget.label != null)
          Text(widget.label!, style: t.typography.caption.copyWith(fontWeight: FontWeight.w500)),
        Opacity(
          opacity: widget.enabled ? 1 : .48,
          child: IgnorePointer(
            ignoring: !widget.enabled,
            child: Focus(
              descendantsAreFocusable: widget.enabled,
              canRequestFocus: false,
              onFocusChange: (v) => setState(() => focused = v),
              child: AnimatedContainer(
                duration: t.motion.feedback,
                constraints: BoxConstraints(minHeight: t.metrics.control),
                padding: EdgeInsets.symmetric(horizontal: t.touch ? 16 : 12),
                decoration: BoxDecoration(
                  borderRadius: t.radii.pill,
                  color: widget.translucent ? c.fillSecondary : Color.alphaBlend(c.fillSecondary, c.card),
                  boxShadow: focused && widget.enabled
                      ? [
                          err
                              ? BoxShadow(color: c.critical.withValues(alpha: .12), spreadRadius: 3)
                              : c.focusHalo,
                        ]
                      : null,
                ),
                foregroundDecoration: BoxDecoration(
                  borderRadius: t.radii.pill,
                  border: Border.all(
                    width: err
                        ? 1.5
                        : focused
                        ? 2
                        : .5,
                    color: err
                        ? c.critical
                        : focused
                        ? c.accent
                        : c.hairline,
                  ),
                ),
                child: IconTheme(
                  data: IconThemeData(color: c.labelTertiary, size: t.metrics.smallIcon),
                  child: Row(
                    spacing: 8,
                    children: [
                      ?widget.leading,
                      Expanded(
                        child: TextField(
                          controller: controller,
                          textAlignVertical: TextAlignVertical.center,
                          focusNode: widget.focusNode,
                          onChanged: widget.onChanged,
                          onSubmitted: widget.onSubmitted,
                          keyboardType: widget.keyboardType,
                          inputFormatters: widget.inputFormatters,
                          style: style,
                          enabled: widget.enabled,
                          obscureText: widget.obscureText && !revealed,
                          decoration: InputDecoration(
                            // The row already sets the density. Desktop compact density
                            // would shift the centered hint, input and caret down together.
                            visualDensity: VisualDensity.standard,
                            isDense: true,
                            border: InputBorder.none,
                            contentPadding: const EdgeInsets.symmetric(vertical: 4),
                            hintText: widget.placeholder,
                            hintMaxLines: 1,
                            hintStyle: style.copyWith(color: c.labelTertiary),
                          ),
                        ),
                      ),
                      if (widget.clearable ||
                          widget.trailing != null ||
                          widget.obscureText && widget.revealable)
                        _suffix(),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        if (err || widget.hint != null)
          // The prototype's `.field .hint`: half a point under the caption size.
          Text(
            widget.error ?? widget.hint!,
            style: t.typography.caption.copyWith(
              fontSize: t.touch ? 12.5 : 11.5,
              color: err ? c.critical : c.labelTertiary,
            ),
          ),
      ],
    );
  }
}
