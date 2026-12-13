import 'package:flutter/material.dart';

import '../../theme/aidea_theme.dart';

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
    this.onChanged,
    this.onSubmitted,
  });
  final TextEditingController? controller;
  final FocusNode? focusNode;
  final String? placeholder, label, hint, error;
  final Widget? leading, trailing;
  final bool obscureText, enabled;
  final ValueChanged<String>? onChanged, onSubmitted;
  @override
  State<AideaTextField> createState() => _FieldState();
}

class _FieldState extends State<AideaTextField> {
  bool focused = false;
  @override
  Widget build(BuildContext context) {
    final t = context.aidea, c = t.colors, err = widget.error != null;
    final style = t.typography.body.copyWith(fontSize: t.touch ? 16 : 13, height: 1.25);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        if (widget.label != null) Text(widget.label!, style: t.typography.caption),
        Focus(
          canRequestFocus: false,
          onFocusChange: (v) => setState(() => focused = v),
          child: AnimatedContainer(
            duration: t.motion.feedback,
            constraints: BoxConstraints(minHeight: t.metrics.control),
            padding: EdgeInsets.symmetric(horizontal: t.touch ? 16 : 12),
            decoration: BoxDecoration(
              borderRadius: t.radii.pill,
              color: Color.alphaBlend(c.fillSecondary, c.card),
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
                      controller: widget.controller,
                      focusNode: widget.focusNode,
                      onChanged: widget.onChanged,
                      onSubmitted: widget.onSubmitted,
                      style: style,
                      enabled: widget.enabled,
                      obscureText: widget.obscureText,
                      decoration: InputDecoration.collapsed(
                        hintText: widget.placeholder,
                        hintStyle: style.copyWith(color: c.labelTertiary),
                      ),
                    ),
                  ),
                  ?widget.trailing,
                ],
              ),
            ),
          ),
        ),
        if (err || widget.hint != null)
          Text(
            widget.error ?? widget.hint!,
            style: t.typography.caption.copyWith(color: err ? c.critical : c.labelSecondary),
          ),
      ],
    );
  }
}
