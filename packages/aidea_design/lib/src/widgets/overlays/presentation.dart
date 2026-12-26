import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../foundation/glass_fade.dart';
import '../../theme/aidea_theme.dart';
import '../../tokens/colors.dart';
import '../../tokens/metrics.dart';
import '../surface/materials.dart';
import '../controls/buttons.dart';
import '../controls/lists.dart';

/// Retain Material dialog focus, insets and barrier behavior for custom glass dialogs.
/// [useSafeArea] false lets a full-bleed panel paint under the system bars;
/// the panel then has to keep its own content out of them.
Future<T?> showAideaGlassDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool useSafeArea = true,
}) {
  final navigator = Navigator.of(context, rootNavigator: true);
  final theme = context.aidea;
  return navigator.push(
    _GlassDialogRoute<T>(
      context: context,
      builder: builder,
      barrierColor: theme.colors.scrim,
      animationStyle: AnimationStyle(duration: theme.motion.sheet),
      themes: InheritedTheme.capture(from: context, to: navigator.context),
      useSafeArea: useSafeArea,
    ),
  );
}

class _GlassDialogRoute<T> extends DialogRoute<T> {
  _GlassDialogRoute({
    required super.context,
    required super.builder,
    super.barrierColor,
    super.themes,
    super.useSafeArea,
    super.animationStyle,
  });

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (transitionDuration == Duration.zero) return child;
    return _OverlayTransition.sheet.build(context, animation, child);
  }
}

enum _OverlayTransition {
  menu(220, 160, .94, AideaMotion.selectorCurve),
  popover(250, 180, .97, AideaMotion.selectorCurve, offset: -6),
  sheet(320, 220, .96, AideaMotion.sheetCurve, offset: 10),
  dialog(250, 180, 1.06, AideaMotion.selectorCurve);

  const _OverlayTransition(this.milliseconds, this.fade, this.scale, this.curve, {this.offset = 0});
  final int milliseconds, fade;
  final double scale, offset;
  final Curve curve;

  Widget build(
    BuildContext context,
    Animation<double> animation,
    Widget child, {
    Alignment alignment = Alignment.center,
  }) {
    final reverse = animation.status == AnimationStatus.reverse;
    final ratio = fade / milliseconds;
    final opacity = animation.drive(
      CurveTween(
        curve: reverse
            ? Interval(1 - ratio, 1, curve: Curves.ease.flipped)
            : Interval(0, ratio, curve: Curves.ease),
      ),
    );
    final progress = animation.drive(CurveTween(curve: reverse ? Curves.ease : curve));
    Widget content = ScaleTransition(
      alignment: alignment,
      scale: Tween(begin: scale, end: 1.0).animate(progress),
      child: child,
    );
    if (offset != 0) {
      content = AnimatedBuilder(
        animation: progress,
        child: content,
        builder: (_, child) =>
            Transform.translate(offset: Offset(0, offset * (1 - progress.value)), child: child),
      );
    }
    return GlassFade.transition(opacity: opacity, child: content);
  }
}

Future<T?> _present<T>(
  BuildContext context,
  WidgetBuilder builder, {
  required _OverlayTransition transition,
  Alignment? origin,
}) {
  final theme = context.aidea;
  final anchored = origin != null;
  final sheet = transition == _OverlayTransition.sheet;
  final dismissible = transition != _OverlayTransition.dialog;
  final duration = theme.motion.ms(transition.milliseconds);
  final captured = InheritedTheme.capture(from: context, to: Navigator.of(context).context);

  return showGeneralDialog<T>(
    context: context,
    useRootNavigator: false,
    requestFocus: true,
    barrierDismissible: dismissible,
    barrierLabel: dismissible ? '关闭' : null,
    barrierColor: anchored ? Colors.transparent : theme.colors.scrim,
    transitionDuration: duration,
    pageBuilder: (context, animation, _) {
      final phone = theme.touch && MediaQuery.sizeOf(context).width < 640;
      Widget page = CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () {
            if (ModalRoute.isCurrentOf(context) == true) Navigator.of(context).maybePop();
          },
        },
        child: Focus(
          autofocus: true,
          skipTraversal: true,
          includeSemantics: false,
          child: Builder(builder: builder),
        ),
      );
      if (!anchored) {
        // Phone sheets supply their own screen-edge and home-indicator insets.
        page = SafeArea(top: !(sheet && phone), bottom: !(sheet && phone), child: page);
      }
      if (sheet && phone && duration != Duration.zero) {
        page = _PhoneSheetMotion(animation: animation, child: page);
      }
      return captured.wrap(
        Material(
          type: MaterialType.transparency,
          child: DefaultTextStyle(
            style: theme.typography.body,
            child: Padding(
              padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
              child: page,
            ),
          ),
        ),
      );
    },
    transitionBuilder: (context, animation, _, child) {
      if (duration == Duration.zero || sheet && theme.touch && MediaQuery.sizeOf(context).width < 640) {
        return child;
      }
      return transition.build(context, animation, child, alignment: origin ?? Alignment.center);
    },
  );
}

class _PhoneSheetMotion extends InheritedWidget {
  const _PhoneSheetMotion({required this.animation, required super.child});

  final Animation<double> animation;

  @override
  bool updateShouldNotify(_PhoneSheetMotion oldWidget) => oldWidget.animation != animation;
}

/// Present a state-owned sheet when its header and body share controllers.
Future<T?> showAideaSheetBuilder<T>(BuildContext context, WidgetBuilder builder) =>
    _present<T>(context, builder, transition: _OverlayTransition.sheet);

Future<T?> showAideaSheet<T>(
  BuildContext context, {
  required String title,
  required WidgetBuilder builder,
  Widget? trailing,
  Widget? header,
  double width = 480,
  bool fullScreen = false,
  EdgeInsets? padding,
}) => _present<T>(
  context,
  (context) => AideaSheet(
    title: title,
    width: width,
    trailing: trailing,
    header: header,
    fullScreen: fullScreen,
    padding: padding,
    child: Builder(builder: builder),
  ),
  transition: _OverlayTransition.sheet,
);

/// Draw inside the glass so its rim follows the same fade as the content.
class AideaOverlaySurface extends StatelessWidget {
  const AideaOverlaySurface({
    super.key,
    required this.child,
    this.radius,
    this.padding = EdgeInsets.zero,
    this.tier = AideaGlassTier.thick,
  });
  final Widget child;
  final BorderRadius? radius;
  final EdgeInsetsGeometry padding;
  final AideaGlassTier tier;
  @override
  Widget build(BuildContext context) {
    final shape = radius ?? BorderRadius.circular(context.aidea.radii.multi);
    return AideaGlassSurface.overlay(tier: tier, radius: shape, padding: padding, child: child);
  }
}

class AideaSheet extends StatefulWidget {
  const AideaSheet({
    super.key,
    required this.title,
    required this.child,
    this.trailing,
    this.header,
    this.width = 480,
    this.onClose,
    this.fullScreen = false,
    this.padding,
  });

  /// Fill the phone sheet's content area (models, search, artifacts).
  /// The child owns scrolling in this mode.
  final bool fullScreen;

  /// Body padding. Defaults to the prototype's `.sb`: 8 20 20, 28 below on
  /// phones. List panels such as models and tools use 0 10 20.
  final EdgeInsets? padding;
  final Widget child;
  final Widget? trailing;

  /// Replace the centered title with an interactive header, e.g. search.
  final Widget? header;
  final String title;
  final double width;
  final VoidCallback? onClose;
  @override
  State<AideaSheet> createState() => _SheetState();
}

class _SheetState extends State<AideaSheet> {
  double drag = 0;
  bool _dragCancelled = false, _tracking = false;
  void close() => widget.onClose != null ? widget.onClose!() : Navigator.of(context).pop();

  void _cancelDrag() {
    _dragCancelled = true;
    setState(() {
      drag = 0;
      _tracking = false;
    });
  }

  Widget _dragArea(Widget child) => Listener(
    // An accepted drag can report onVerticalDragEnd even on pointer cancellation.
    onPointerCancel: (_) => _cancelDrag(),
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragStart: (_) {
        _dragCancelled = false;
        _tracking = true;
      },
      onVerticalDragUpdate: (e) {
        if (!_dragCancelled) setState(() => drag = math.max(0, drag + e.delta.dy));
      },
      onVerticalDragEnd: (e) {
        if (_dragCancelled) return;
        final dismiss = drag > 110 || (e.primaryVelocity ?? 0) > 600;
        if (!dismiss || widget.onClose != null) _cancelDrag();
        if (dismiss) close();
      },
      onVerticalDragCancel: _cancelDrag,
      child: child,
    ),
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final t = context.aidea, compact = box.maxWidth < 640;
      final phone = compact && t.touch;
      final top = math.max(54.0, MediaQuery.viewPaddingOf(context).top - 5);
      final height = math.max(0.0, box.maxHeight - top - 8);
      final radius = compact && t.touch
          ? const BorderRadius.vertical(top: Radius.circular(38), bottom: Radius.circular(46))
          : BorderRadius.circular(t.radii.sheet);
      final title = Center(
        heightFactor: 1,
        child: Text(
          widget.title,
          style: t.typography.heading.copyWith(fontWeight: FontWeight.w700),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      );
      Widget panel = AnimatedContainer(
        duration: _tracking ? Duration.zero : t.motion.toggle,
        curve: Curves.easeOutCubic,
        transform: Matrix4.translationValues(0, drag, 0),
        child: SizedBox(
          width: phone ? double.infinity : widget.width,
          height: phone && widget.fullScreen ? height : null,
          child: AideaOverlaySurface(
            tier: AideaGlassTier.thick,
            radius: radius,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (t.touch)
                  _dragArea(
                    SizedBox(
                      height: 18,
                      width: double.infinity,
                      child: Center(
                        child: Container(
                          width: 36,
                          height: 5,
                          decoration: BoxDecoration(
                            color: t.colors.labelTertiary.withValues(alpha: .5),
                            borderRadius: t.radii.pill,
                          ),
                        ),
                      ),
                    ),
                  ),
                Padding(
                  padding: EdgeInsets.fromLTRB(12, t.touch ? 4 : 12, 12, 8),
                  child: Row(
                    spacing: 8,
                    children: [
                      AideaIconButton.close(onPressed: close),
                      Expanded(
                        child:
                            widget.header ??
                            (t.touch
                                ? _dragArea(
                                    ConstrainedBox(
                                      constraints: BoxConstraints(minHeight: t.metrics.control),
                                      child: title,
                                    ),
                                  )
                                : title),
                      ),
                      if (widget.header == null || widget.trailing != null)
                        widget.trailing ?? SizedBox(width: t.metrics.control),
                    ],
                  ),
                ),
                if (phone && widget.fullScreen)
                  Expanded(
                    child: Padding(padding: widget.padding ?? EdgeInsets.zero, child: widget.child),
                  )
                else
                  Flexible(
                    child: SingleChildScrollView(
                      padding: widget.padding ?? EdgeInsets.fromLTRB(20, 8, 20, phone ? 28 : 20),
                      child: widget.child,
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
      final motion = context.dependOnInheritedWidgetOfExactType<_PhoneSheetMotion>();
      if (phone && motion != null) {
        panel = AnimatedBuilder(
          animation: motion.animation,
          child: panel,
          builder: (_, child) {
            final curve = motion.animation.status == AnimationStatus.reverse
                ? Curves.ease
                : AideaMotion.sheetCurve;
            return FractionalTranslation(
              translation: Offset(0, 1.1 * (1 - curve.transform(motion.animation.value))),
              child: child,
            );
          },
        );
      }
      return Align(
        alignment: phone ? Alignment.bottomCenter : Alignment.center,
        child: Padding(
          padding: phone
              ? EdgeInsets.fromLTRB(8, top, 8, 8)
              : const EdgeInsets.symmetric(horizontal: 8, vertical: 30),
          child: panel,
        ),
      );
    },
  );
}

Future<bool?> showAideaDialog(
  BuildContext context, {
  required String title,
  required String message,
  String confirm = '确定',
  bool danger = false,
}) => _present<bool>(
  context,
  (_) => AideaDialog(title: title, message: message, confirm: confirm, danger: danger),
  transition: _OverlayTransition.dialog,
);

class AideaDialog extends StatelessWidget {
  const AideaDialog({
    super.key,
    required this.title,
    required this.message,
    this.confirm = '确定',
    this.danger = false,
    this.onResult,
  });
  final String title, message, confirm;
  final bool danger;
  final ValueChanged<bool>? onResult;
  @override
  Widget build(BuildContext context) {
    final theme = context.aidea;
    final touch = theme.touch;
    void choose(bool? result) {
      final callback = onResult;
      if (callback != null) {
        callback(result ?? false);
      } else {
        Navigator.of(context).pop(result);
      }
    }

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: SizedBox(
          width: 300,
          child: AideaOverlaySurface(
            radius: BorderRadius.circular(touch ? 30 : 22),
            child: Stack(
              children: [
                SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(18, touch ? 48 : 44, 18, 16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: Text(
                          title,
                          textAlign: TextAlign.center,
                          style: context.type.body.copyWith(fontSize: 16, fontWeight: FontWeight.w700),
                        ),
                      ),
                      const SizedBox(height: 6),
                      if (message.isNotEmpty) ...[
                        Text(
                          message,
                          textAlign: TextAlign.center,
                          style: context.type.body.copyWith(
                            color: context.colors.labelSecondary,
                            fontSize: touch ? 14 : 13,
                            height: 1.55,
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],
                      AideaButtonGroup(
                        equalWidth: true,
                        children: [
                          AideaButton('取消', onPressed: () => choose(false)),
                          AideaButton(
                            confirm,
                            role: danger ? AideaButtonRole.danger : AideaButtonRole.primary,
                            onPressed: () => choose(true),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                Positioned(left: 10, top: 10, child: AideaIconButton.close(onPressed: () => choose(null))),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class AideaMenuEntry<T> {
  const AideaMenuEntry(
    this.label, {
    required this.value,
    this.icon,
    this.shortcut,
    this.subtitle,
    this.checked = false,
    this.danger = false,
    this.disabled = false,
  }) : divider = false;
  const AideaMenuEntry.header(this.label, {this.subtitle, this.icon})
    : value = null,
      shortcut = null,
      checked = false,
      danger = false,
      disabled = true,
      divider = false;
  const AideaMenuEntry.divider()
    : label = '',
      subtitle = null,
      value = null,
      icon = null,
      shortcut = null,
      checked = false,
      danger = false,
      disabled = true,
      divider = true;
  final String label;
  final T? value;
  final IconData? icon;
  final String? shortcut, subtitle;
  final bool checked, danger, disabled, divider;
}

class AideaMenu<T> extends StatelessWidget {
  const AideaMenu({super.key, required this.items, required this.onSelected});
  final List<AideaMenuEntry<T>> items;
  final ValueChanged<T> onSelected;
  @override
  Widget build(BuildContext context) => AideaOverlaySurface(
    tier: AideaGlassTier.thick,
    radius: BorderRadius.circular(context.aidea.radii.menu),
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(5),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final e in items)
            if (e.divider)
              Divider(indent: 8, endIndent: 8, thickness: .5, height: 10.5, color: context.colors.separator)
            else if (e.value == null)
              Padding(
                padding: e.subtitle == null
                    ? const EdgeInsets.fromLTRB(10, 6, 10, 4)
                    : const EdgeInsets.fromLTRB(10, 8, 10, 6),
                child: e.subtitle != null
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 10,
                        children: [
                          if (e.icon != null)
                            Container(
                              width: 30,
                              height: 30,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(8),
                                color: AideaColors.starterReport.withValues(alpha: .16),
                              ),
                              child: Icon(
                                e.icon,
                                color: AideaColors.starterReport,
                                size: context.aidea.metrics.smallIcon,
                              ),
                            ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  e.label,
                                  style: context.type.control,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                SelectableText(
                                  e.subtitle!,
                                  style: context.type.caption.copyWith(
                                    fontFamily: 'Menlo',
                                    fontSize: 11,
                                    height: 1.45,
                                    color: context.colors.labelSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      )
                    : Text(
                        e.label,
                        style: context.type.caption.copyWith(
                          color: context.colors.labelTertiary,
                          fontWeight: FontWeight.w600,
                          fontSize: context.aidea.touch ? 13 : 11,
                        ),
                      ),
              )
            else
              AideaButtonListItem.menu(
                e.label,
                subtitle: e.subtitle,
                leading: e.icon == null ? null : Icon(e.icon),
                trailing: e.shortcut == null || context.aidea.touch
                    ? null
                    : Text(
                        e.shortcut!,
                        style: context.type.caption.copyWith(
                          color: context.colors.labelTertiary,
                          fontSize: 11,
                          letterSpacing: .22,
                        ),
                      ),
                danger: e.danger,
                disabled: e.disabled,
                checked: e.checked,
                onPressed: () => onSelected(e.value as T),
              ),
        ],
      ),
    ),
  );
}

class AideaPopover extends StatelessWidget {
  const AideaPopover({super.key, required this.child, this.padding = const EdgeInsets.all(12)});
  final Widget child;
  final EdgeInsets padding;
  @override
  Widget build(BuildContext context) => AideaOverlaySurface(
    tier: AideaGlassTier.thick,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 500),
      child: SingleChildScrollView(padding: padding, child: child),
    ),
  );
}

Future<T?> showAideaMenu<T>(
  BuildContext anchor, {
  required List<AideaMenuEntry<T>> items,
  double width = 220,
  bool? alignRight,
}) => _anchored<T>(
  anchor,
  width,
  (context) => AideaMenu<T>(
    items: items,
    onSelected: (v) {
      if (ModalRoute.isCurrentOf(context) == true) Navigator.of(context).pop(v);
    },
  ),
  transition: _OverlayTransition.menu,
  alignRight: alignRight,
);
Future<T?> showAideaPopover<T>(
  BuildContext anchor, {
  required WidgetBuilder builder,
  double width = 360,
  bool? alignRight,
  EdgeInsets padding = const EdgeInsets.all(12),
}) => _anchored<T>(
  anchor,
  width,
  (context) => AideaPopover(
    padding: padding,
    child: Builder(builder: builder),
  ),
  transition: _OverlayTransition.popover,
  alignRight: alignRight,
);

Future<T?> _anchored<T>(
  BuildContext anchor,
  double width,
  WidgetBuilder builder, {
  required _OverlayTransition transition,
  bool? alignRight,
}) {
  final box = anchor.findRenderObject();
  final overlay = Navigator.of(anchor).overlay?.context.findRenderObject();
  if (box is! RenderBox ||
      !box.attached ||
      !box.hasSize ||
      overlay is! RenderBox ||
      !overlay.attached ||
      !overlay.hasSize ||
      overlay.size.isEmpty) {
    return Future<T?>.value();
  }
  Rect anchorRect() => MatrixUtils.transformRect(box.getTransformTo(overlay), Offset.zero & box.size);
  final rect = anchorRect();
  final right = alignRight ?? rect.center.dx > overlay.size.width / 2;
  final above = rect.center.dy > overlay.size.height / 2;
  return _present<T>(
    anchor,
    (context) {
      final padding = MediaQuery.paddingOf(context);
      return SafeArea(
        child: LayoutBuilder(
          builder: (_, constraints) {
            final current = box.attached && box.hasSize ? anchorRect() : rect;
            return CustomSingleChildLayout(
              delegate: _Placement(current.shift(Offset(-padding.left, -padding.top)), width, right, above),
              child: Builder(builder: builder),
            );
          },
        ),
      );
    },
    transition: transition,
    origin: Alignment(
      ((right ? rect.right : rect.left) / overlay.paintBounds.width * 2 - 1).clamp(-1.0, 1.0),
      ((above ? rect.top : rect.bottom) / overlay.paintBounds.height * 2 - 1).clamp(-1.0, 1.0),
    ),
  );
}

class _Placement extends SingleChildLayoutDelegate {
  const _Placement(this.anchor, this.width, this.right, this.above);
  final bool right, above;
  final Rect anchor;
  final double width;
  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    // Prefer a scrollable menu on one side of its anchor to covering the trigger.
    final height = constraints.maxHeight;
    final available = math.max(anchor.top, height - anchor.bottom) - 18;
    final limit = math.max(0.0, height - 20);
    return BoxConstraints.tightFor(width: math.min(width, math.max(0, constraints.maxWidth - 20)))
        .copyWith(maxHeight: available < 96 ? limit : math.min(limit, available));
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final belowFits = anchor.bottom + 8 + childSize.height <= size.height - 10;
    final aboveFits = anchor.top - 8 - childSize.height >= 10;
    final y = belowFits && (!above || !aboveFits) ? anchor.bottom + 8 : anchor.top - 8 - childSize.height;
    return Offset(
      (right ? anchor.right - childSize.width : anchor.left).clamp(
        10,
        math.max(10.0, size.width - childSize.width - 10),
      ),
      y.clamp(10, math.max(10.0, size.height - childSize.height - 10)),
    );
  }

  @override
  bool shouldRelayout(_Placement oldDelegate) =>
      anchor != oldDelegate.anchor ||
      width != oldDelegate.width ||
      right != oldDelegate.right ||
      above != oldDelegate.above;
}
