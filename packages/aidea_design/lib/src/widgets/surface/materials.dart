import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../foundation/glass_fade.dart';
import '../../foundation/glass_scope.dart';
import '../../foundation/action.dart';
import '../../theme/aidea_theme.dart';
import '../../tokens/metrics.dart';

class AideaGlassSurface extends StatelessWidget {
  const AideaGlassSurface({
    super.key,
    required this.child,
    this.tier = AideaGlassTier.regular,
    this.radius,
    this.oval = false,
    this.padding = EdgeInsets.zero,
  }) : _overlay = false;

  const AideaGlassSurface.overlay({
    super.key,
    required this.child,
    this.tier = AideaGlassTier.thick,
    this.radius,
    this.padding = EdgeInsets.zero,
  }) : _overlay = true,
       oval = false;

  final bool _overlay;
  final AideaGlassTier tier;
  final BorderRadius? radius;
  final bool oval;
  final EdgeInsetsGeometry padding;
  final Widget child;

  // CSS saturate(190%) on the sampled backdrop only. Never filter foreground text.
  static ui.ImageFilter _filter(double sigma, [double opacity = 1]) {
    const s = AideaGlassSpec.saturation, r = .213 * (1 - s), g = .715 * (1 - s), b = .072 * (1 - s);
    return ui.ImageFilter.compose(
      outer: ColorFilter.matrix([
        r + s,
        g,
        b,
        0,
        0,
        r,
        g + s,
        b,
        0,
        0,
        r,
        g,
        b + s,
        0,
        0,
        0,
        0,
        0,
        opacity,
        0,
      ]),
      inner: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.clamp),
    );
  }

  static final _filters = {
    for (final tier in AideaGlassTier.values) tier: _filter(const AideaThemeData().glass(tier).blur),
  };
  @override
  Widget build(BuildContext context) {
    final t = context.aidea, spec = t.glass(tier), c = t.colors;
    final nested = AideaGlassScope.of(context);
    final shape = radius ?? BorderRadius.circular(t.radii.multi);
    Widget body = ColoredBox(
      color: nested
          ? c.glassLens
          : t.reducedTransparency
          ? spec.solid
          : spec.tint,
      child: AideaGlassScope(
        child: Padding(padding: padding, child: child),
      ),
    );
    final fade = nested ? null : GlassFade.of(context);
    final blur = !nested && !t.reducedTransparency;
    if (blur && fade == null) {
      body = BackdropFilter(filter: _filters[tier]!, child: body);
    }
    Widget clip(Widget content) =>
        oval ? ClipOval(child: content) : ClipRRect(borderRadius: shape, child: content);
    final surface = CustomPaint(
      painter: nested ? null : _GlassShadow(oval, shape, spec),
      foregroundPainter: nested
          ? null
          : _Rim(
              oval,
              shape,
              _overlay ? c.overlayRim : c.glassRim,
              tier == AideaGlassTier.clear || (_overlay && c.isDark)
                  ? Colors.transparent
                  : c.glassRimSecondary,
              _overlay ? c.overlayEdge : c.glassEdge,
              _overlay ? c.overlayInnerEdge : Colors.transparent,
            ),
      child: clip(body),
    );
    if (fade == null) return surface;
    return Stack(
      fit: StackFit.passthrough,
      clipBehavior: Clip.none,
      children: [
        if (blur)
          Positioned.fill(
            child: clip(
              AnimatedBuilder(
                animation: fade,
                builder: (_, _) => BackdropFilter(
                  // Blend the sampled backdrop in with the same curve as the rim and tint.
                  filter: fade.value == 1 ? _filters[tier]! : _filter(spec.blur, fade.value),
                  child: const SizedBox.expand(),
                ),
              ),
            ),
          ),
        FadeTransition(opacity: fade, child: surface),
      ],
    );
  }
}

// Clip against the original silhouette. BlurStyle.outer alone would cut
// against the translated shadow and leave a hard band below the surface.
class _GlassShadow extends CustomPainter {
  const _GlassShadow(this.oval, this.radius, this.spec);
  final bool oval;
  final BorderRadius radius;
  final AideaGlassSpec spec;
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final r = oval ? RRect.fromRectXY(rect, size.width / 2, size.height / 2) : radius.toRRect(rect);
    canvas.save();
    canvas.clipPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(rect.inflate(90))
        ..addRRect(r),
    );
    for (final shadow in spec.shadow) {
      canvas.drawRRect(r.shift(shadow.offset), shadow.toPaint());
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_GlassShadow old) =>
      oval != old.oval ||
      radius != old.radius ||
      spec.tier != old.spec.tier ||
      spec.colors.brightness != old.spec.colors.brightness;
}

class _Rim extends CustomPainter {
  const _Rim(this.oval, this.radius, this.top, this.bottom, this.edge, this.innerEdge);
  final bool oval;
  final BorderRadius radius;
  final Color top, bottom, edge, innerEdge;
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final r = oval ? RRect.fromRectXY(rect, size.width / 2, size.height / 2) : radius.toRRect(rect);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = .5
      ..color = edge;
    if (edge.a != 0) canvas.drawRRect(r.inflate(.25), stroke);
    if (innerEdge.a != 0) canvas.drawRRect(r.deflate(.25), stroke..color = innerEdge);
    // Subtract the shifted silhouette, just like two CSS inset shadows.
    // This follows the top and bottom arcs without lighting vertical edges.
    final silhouette = Path()..addRRect(r);
    canvas.save();
    canvas.clipPath(silhouette);
    for (final (offset, color) in [(1.0, top), (-1.0, bottom)]) {
      if (color.a == 0) continue;
      canvas.drawPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(rect.inflate(2))
          ..addRRect(r.shift(Offset(0, offset))),
        Paint()..color = color,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Rim old) =>
      old.oval != oval ||
      old.radius != radius ||
      old.top != top ||
      old.bottom != bottom ||
      old.edge != edge ||
      old.innerEdge != innerEdge;
}

class AideaCard extends StatelessWidget {
  const AideaCard({
    super.key,
    required this.child,
    this.onPressed,
    this.selected = false,
    this.padding = const EdgeInsets.all(AideaSpacing.s4),
    this.elevated = true,
    this.border,
    this.tint,
    this.shadows,
    this.radius,
  });
  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onPressed;
  final bool selected, elevated;
  final Border? border;
  final Color? tint;
  final List<BoxShadow>? shadows;

  /// Overrides the card radius for prototype tiles with a fixed corner, such
  /// as the 16 pt welcome starters.
  final double? radius;
  @override
  Widget build(BuildContext context) {
    final t = context.aidea, c = t.colors, r = BorderRadius.circular(radius ?? t.radii.card);
    final card = DecoratedBox(
      decoration: BoxDecoration(
        color: tint == null ? c.card : Color.alphaBlend(tint!, c.card),
        borderRadius: r,
        boxShadow: elevated ? shadows ?? c.cardShadow : null,
      ),
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: r,
          border:
              border ??
              Border.all(width: selected ? 2 : t.metrics.hairline, color: selected ? c.accent : c.hairline),
        ),
        child: ClipRRect(
          borderRadius: r,
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
    return onPressed == null
        ? card
        : AideaAction(radius: r, onPressed: onPressed, selected: selected, child: card);
  }
}

class AideaSection extends StatelessWidget {
  const AideaSection({super.key, required this.title, required this.child, this.trailing});
  final String title;
  final Widget child;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(6, 4, 6, 6),
        child: Row(
          children: [
            Expanded(
              child: Text(title, style: context.type.caption.copyWith(fontWeight: FontWeight.w600)),
            ),
            ?trailing,
          ],
        ),
      ),
      child,
    ],
  );
}

abstract interface class AideaGroupedRow {
  double dividerInset(BuildContext context);
}

class AideaGroupScope extends InheritedWidget {
  const AideaGroupScope({super.key, required super.child});
  @override
  bool updateShouldNotify(AideaGroupScope oldWidget) => false;
}

class AideaGroupedSurface extends StatelessWidget {
  const AideaGroupedSurface({super.key, required this.children, this.inset = 14});
  final List<Widget> children;
  final double inset;
  @override
  Widget build(BuildContext context) => AideaGroupScope(
    child: AideaCard(
      padding: EdgeInsets.zero,
      elevated: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, child) in children.indexed) ...[
            if (i != 0)
              Divider(
                indent: child is AideaGroupedRow ? (child as AideaGroupedRow).dividerInset(context) : inset,
                height: .5,
                thickness: .5,
                color: context.colors.separator,
              ),
            child,
          ],
        ],
      ),
    ),
  );
}
