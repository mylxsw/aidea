import 'dart:ui' as ui;

import 'package:flutter/material.dart';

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
  });
  final AideaGlassTier tier;
  final BorderRadius? radius;
  final bool oval;
  final EdgeInsetsGeometry padding;
  final Widget child;

  // CSS saturate(190%) on the sampled backdrop only. Never filter foreground text.
  static ui.ImageFilter _filter(double sigma) {
    const s = AideaGlassSpec.saturation, r = .213 * (1 - s), g = .715 * (1 - s), b = .072 * (1 - s);
    return ui.ImageFilter.compose(
      outer: const ColorFilter.matrix([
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
        1,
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
    if (!nested && !t.reducedTransparency) {
      body = BackdropFilter(filter: _filters[tier]!, child: body);
    }
    final clip = oval ? ClipOval(child: body) : ClipRRect(borderRadius: shape, child: body);
    if (nested) return clip;
    return CustomPaint(
      painter: _GlassShadow(oval, shape, spec),
      foregroundPainter: _Rim(oval, shape, c.glassRim, c.glassRimSecondary, c.glassEdge),
      child: clip,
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
  const _Rim(this.oval, this.radius, this.top, this.bottom, this.edge);
  final bool oval;
  final BorderRadius radius;
  final Color top, bottom, edge;
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final r = oval ? RRect.fromRectXY(rect, size.width / 2, size.height / 2) : radius.toRRect(rect);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = .5
      ..color = edge;
    canvas.drawRRect(r.inflate(.25), stroke);
    stroke
      ..strokeWidth = 1
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [top, top.withValues(alpha: 0), bottom.withValues(alpha: 0), bottom],
        stops: const [0, .45, .55, 1],
      ).createShader(rect);
    canvas.drawRRect(r.deflate(.5), stroke);
  }

  @override
  bool shouldRepaint(_Rim old) =>
      old.oval != oval || old.radius != radius || old.top != top || old.bottom != bottom || old.edge != edge;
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
  });
  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onPressed;
  final bool selected, elevated;
  final Border? border;
  @override
  Widget build(BuildContext context) {
    final t = context.aidea, c = t.colors, r = BorderRadius.circular(t.radii.card);
    final card = DecoratedBox(
      decoration: BoxDecoration(color: c.card, borderRadius: r, boxShadow: elevated ? c.cardShadow : null),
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

class AideaGroupedSurface extends StatelessWidget {
  const AideaGroupedSurface({super.key, required this.children, this.inset = 14});
  final List<Widget> children;
  final double inset;
  @override
  Widget build(BuildContext context) => AideaCard(
    padding: EdgeInsets.zero,
    elevated: false,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, child) in children.indexed) ...[
          if (i != 0) Divider(indent: inset, height: .5, thickness: .5, color: context.colors.separator),
          child,
        ],
      ],
    ),
  );
}
