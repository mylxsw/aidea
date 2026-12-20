import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../foundation/glass_fade.dart';
import '../../theme/aidea_theme.dart';
import '../../tokens/metrics.dart';
import '../surface/materials.dart';
import '../controls/buttons.dart';
import '../controls/lists.dart';
import '../controls/indicators.dart';

/// Retain Material dialog focus, insets and barrier behavior for custom glass dialogs.
/// [useSafeArea] false lets a full-bleed panel paint under the system bars;
/// the panel then has to keep its own content out of them.
Future<T?> showAideaGlassDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool useSafeArea = true,
}) {
  final navigator = Navigator.of(context, rootNavigator: true);
  return navigator.push(
    _GlassDialogRoute<T>(
      context: context,
      builder: builder,
      barrierColor: context.colors.scrim,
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
  });

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (Theme.of(context).platform != TargetPlatform.macOS) {
      return super.buildTransitions(context, animation, secondaryAnimation, child);
    }
    final progress = animation.drive(CurveTween(curve: Curves.easeOut));
    return GlassFade(
      opacity: progress,
      child: ScaleTransition(scale: Tween(begin: .96, end: 1.0).animate(progress), child: child),
    );
  }
}

Future<T?> _present<T>(BuildContext context, WidgetBuilder builder, {bool sheet = false, Alignment? origin}) {
  final theme = context.aidea;
  final anchored = origin != null;
  final duration = sheet
      ? theme.motion.sheet
      : anchored
      ? theme.motion.ms(220)
      : theme.motion.toggle;
  final captured = InheritedTheme.capture(from: context, to: Navigator.of(context).context);
  Widget page(BuildContext context) {
    if (!anchored) return builder(context);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (ModalRoute.isCurrentOf(context) == true) Navigator.pop(context);
        },
      },
      child: Focus(autofocus: true, skipTraversal: true, child: builder(context)),
    );
  }

  return showGeneralDialog<T>(
    context: context,
    useRootNavigator: false,
    requestFocus: true,
    barrierDismissible: true,
    barrierLabel: '关闭',
    barrierColor: anchored ? Colors.transparent : theme.colors.scrim,
    transitionDuration: duration,
    pageBuilder: (context, _, _) => captured.wrap(
      Material(
        type: MaterialType.transparency,
        child: DefaultTextStyle(
          style: theme.typography.body,
          child: SafeArea(
            // Phone sheets float at the prototype's screen insets; their body
            // supplies the home-indicator clearance instead of lifting the rim.
            top: !(sheet && theme.touch && MediaQuery.sizeOf(context).width < 640),
            bottom: !(sheet && theme.touch && MediaQuery.sizeOf(context).width < 640),
            child: Padding(
              padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
              child: Builder(builder: page),
            ),
          ),
        ),
      ),
    ),
    transitionBuilder: (context, animation, _, child) {
      final curved = animation.drive(
        CurveTween(
          curve: animation.status == AnimationStatus.reverse ? Curves.easeOutCubic : AideaMotion.sheetCurve,
        ),
      );
      if (sheet && MediaQuery.sizeOf(context).width < 640) {
        return SlideTransition(
          position: Tween(begin: const Offset(0, 1), end: Offset.zero).animate(curved),
          child: child,
        );
      }
      return GlassFade.transition(
        opacity: animation,
        child: ScaleTransition(
          alignment: origin ?? Alignment.center,
          scale: Tween(
            begin: anchored
                ? .94
                : sheet
                ? .96
                : 1.06,
            end: 1.0,
          ).animate(curved),
          child: child,
        ),
      );
    },
  );
}

/// Present a state-owned sheet when its header and body share controllers.
Future<T?> showAideaSheetBuilder<T>(BuildContext context, WidgetBuilder builder) =>
    _present<T>(context, builder, sheet: true);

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
  sheet: true,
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
    final content = Padding(padding: padding, child: child);
    return AideaGlassSurface(
      tier: tier,
      radius: shape,
      child: context.colors.isDark
          ? DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                borderRadius: shape,
                border: Border.all(color: Colors.white.withValues(alpha: .13)),
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.white.withValues(alpha: .09), Colors.transparent],
                  stops: const [0, .08],
                ),
              ),
              child: content,
            )
          : content,
    );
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
        final dismiss = drag >= 60 || (e.primaryVelocity ?? 0) > 650;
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
        child: Text(widget.title, style: t.typography.heading, maxLines: 1, overflow: TextOverflow.ellipsis),
      );
      return Align(
        alignment: compact ? Alignment.bottomCenter : Alignment.center,
        child: Padding(
          padding: phone
              ? EdgeInsets.fromLTRB(8, top, 8, 8)
              : EdgeInsets.symmetric(horizontal: 8, vertical: compact ? 8 : 30),
          child: AnimatedContainer(
            duration: _tracking ? Duration.zero : t.motion.toggle,
            curve: Curves.easeOutCubic,
            transform: Matrix4.translationValues(0, drag <= 60 ? drag : 60 + (drag - 60) * .58, 0),
            child: SizedBox(
              width: compact ? double.infinity : widget.width,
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
                          padding: widget.padding ?? EdgeInsets.fromLTRB(20, 8, 20, compact ? 28 : 20),
                          child: widget.child,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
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
    void choose(bool result) => onResult != null ? onResult!(result) : Navigator.of(context).pop(result);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: SizedBox(
          width: 300,
          child: AideaOverlaySurface(
            tier: AideaGlassTier.thick,
            radius: BorderRadius.circular(context.aidea.touch ? 30 : 22),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(18, 20, 18, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(title, textAlign: TextAlign.center, style: context.type.heading),
                  const SizedBox(height: 6),
                  Text(
                    message,
                    textAlign: TextAlign.center,
                    style: context.type.body.copyWith(color: context.colors.labelSecondary),
                  ),
                  const SizedBox(height: 16),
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
              Divider(indent: 8, endIndent: 8, thickness: .5, height: 10, color: context.colors.separator)
            else if (e.value == null)
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 6, 10, 4),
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
                                color: context.colors.blue.withValues(alpha: .16),
                              ),
                              child: Icon(e.icon, color: context.colors.blue, size: 17),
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
                                    fontFamily: 'monospace',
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
                          fontWeight: FontWeight.w600,
                          fontSize: context.aidea.touch ? 13 : 11,
                        ),
                      ),
              )
            else
              AideaButtonListItem(
                e.label,
                subtitle: e.subtitle,
                leading: Icon(e.icon ?? LucideIcons.circle),
                trailing: e.shortcut == null ? null : AideaKeycap(e.shortcut!),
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
  alignRight: alignRight,
);

Future<T?> _anchored<T>(BuildContext anchor, double width, WidgetBuilder builder, {bool? alignRight}) {
  final box = anchor.findRenderObject()! as RenderBox;
  final overlay = Navigator.of(anchor).overlay!.context.findRenderObject()!;
  final rect = box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
  final padding = MediaQuery.paddingOf(anchor);
  final right = alignRight ?? rect.center.dx > overlay.paintBounds.center.dx;
  final above = rect.center.dy > overlay.paintBounds.center.dy;
  return _present<T>(
    anchor,
    (context) => CustomSingleChildLayout(
      delegate: _Placement(rect.shift(Offset(-padding.left, -padding.top)), width, right, above),
      child: Builder(builder: builder),
    ),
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
    final y = !above && anchor.bottom + 8 + childSize.height <= size.height - 10
        ? anchor.bottom + 8
        : anchor.top - 8 - childSize.height;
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
