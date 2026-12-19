import 'dart:math' as math;

import 'package:flutter/gestures.dart' show kPrimaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../theme/aidea_theme.dart';
import '../../foundation/action.dart';
import '../../tokens/metrics.dart';
import '../surface/materials.dart';
import '../controls/indicators.dart';
import '../agent/tasks.dart';
import '../controls/buttons.dart';
import '../controls/lists.dart';

class AideaResponsiveBuilder extends StatelessWidget {
  const AideaResponsiveBuilder({super.key, required this.builder});
  final Widget Function(BuildContext, AideaViewportClass, AideaDensity) builder;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => builder(
      context,
      AideaViewportClass.fromWidth(box.hasBoundedWidth ? box.maxWidth : MediaQuery.sizeOf(context).width),
      context.aidea.density,
    ),
  );
}

class AideaPageContainer extends StatelessWidget {
  const AideaPageContainer({
    super.key,
    required this.child,
    this.maxWidth = 760,
    this.controller,
    this.padding,
  });
  final Widget child;
  final double maxWidth;
  final ScrollController? controller;
  final EdgeInsetsGeometry? padding;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => SingleChildScrollView(
      controller: controller,
      padding:
          MediaQuery.paddingOf(context) +
          (padding ?? EdgeInsets.symmetric(horizontal: box.maxWidth < 640 ? 16 : 28, vertical: 20)).resolve(
            Directionality.of(context),
          ),
      child: MediaQuery.removePadding(
        context: context,
        removeTop: true,
        removeBottom: true,
        removeLeft: true,
        removeRight: true,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: SizedBox(width: double.infinity, child: child),
          ),
        ),
      ),
    ),
  );
}

class AideaFloatingToolbar extends StatelessWidget {
  const AideaFloatingToolbar({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) =>
      AideaGlassSurface(radius: context.aidea.radii.pill, padding: const EdgeInsets.all(3), child: child);
}

class AideaNavItem extends StatelessWidget {
  const AideaNavItem(
    this.title, {
    super.key,
    this.iconColor,
    required this.icon,
    this.selected = false,
    this.trailing,
    required this.onPressed,
  });
  final String title;
  final IconData icon;
  final Color? iconColor;
  final bool selected;
  final Widget? trailing;
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) => AideaButtonListItem(
    title,
    selected: selected,
    onPressed: onPressed,
    leading: Icon(icon, color: iconColor ?? context.colors.accent),
    trailing: trailing,
  );
}

/// The menu replaces the task marker on hover or keyboard focus.
class AideaConversationRow extends StatefulWidget {
  const AideaConversationRow(
    this.title, {
    super.key,
    required this.onPressed,
    this.onMore,
    this.status,
    this.progress,
    this.selected = false,
    this.subtitle,
    this.menuOpen = false,
    this.moreKey,
    this.moreTooltip = '更多',
  });
  final String title;
  final VoidCallback onPressed;
  final VoidCallback? onMore;
  final AideaTaskStatus? status;
  final double? progress;
  final String? subtitle;
  final bool selected, menuOpen;
  final String moreTooltip;
  final Key? moreKey;
  @override
  State<AideaConversationRow> createState() => _ConversationRowState();
}

class _ConversationRowState extends State<AideaConversationRow> {
  bool hover = false, focus = false;
  @override
  Widget build(BuildContext context) {
    final t = context.aidea;
    final marker = switch (widget.status) {
      AideaTaskStatus.running => AideaProgressRing(
        value: widget.progress == 0 ? null : widget.progress,
        size: 12,
      ),
      AideaTaskStatus.waitingConfirm => Container(
        width: 7,
        height: 7,
        decoration: BoxDecoration(color: t.colors.accent, shape: BoxShape.circle),
      ),
      AideaTaskStatus.paused => Icon(LucideIcons.pause, size: 12, color: t.colors.labelTertiary),
      _ => null,
    };
    final more = widget.onMore != null && (hover || focus || widget.menuOpen || t.touch);
    return MouseRegion(
      onEnter: (_) => setState(() => hover = true),
      onExit: (_) => setState(() => hover = false),
      child: Focus(
        canRequestFocus: false,
        onFocusChange: (value) => setState(() => focus = value),
        child: AideaButtonListItem(
          widget.title,
          subtitle: widget.subtitle,
          selected: widget.selected,
          onPressed: widget.onPressed,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!more && marker != null) Semantics(label: widget.status!.label, child: marker),
              // Keep the keyboard action in the focus traversal order while its visual is hidden.
              if (widget.onMore != null)
                ClipRect(
                  key: const ValueKey('more'),
                  child: Align(
                    widthFactor: more ? 1 : 0,
                    child: AideaIconButton(
                      LucideIcons.ellipsis,
                      key: widget.moreKey,
                      tooltip: widget.moreTooltip,
                      size: AideaSize.small,
                      onPressed: widget.onMore,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class AideaSidebar extends StatelessWidget {
  const AideaSidebar({super.key, this.header, this.footer, required this.child});
  final Widget? header, footer;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final t = context.aidea;
    final drawer = context.dependOnInheritedWidgetOfExactType<_DrawerScope>();
    // The footer stays at the bottom while the list scrolls above it.
    final contents = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        ?header,
        Expanded(child: SingleChildScrollView(primary: false, child: child)),
        if (footer != null) ...[Divider(height: .5, thickness: .5, color: t.colors.separator), footer!],
      ],
    );
    final bleed = drawer?.bleed;
    return AideaGlassSurface(
      tier: AideaGlassTier.thick,
      radius: bleed != null
          ? const BorderRadius.horizontal(right: Radius.circular(28))
          : drawer != null
          ? const BorderRadius.horizontal(left: Radius.circular(44), right: Radius.circular(28))
          : BorderRadius.circular(t.touch ? 22 : 12),
      padding: drawer != null
          ? const EdgeInsets.all(12) + (bleed ?? EdgeInsets.zero)
          : t.touch
          ? const EdgeInsets.all(10)
          : const EdgeInsets.fromLTRB(8, 0, 8, 8),
      child: t.touch
          // Too short for header and footer (landscape, keyboard): scroll it
          // all. The tree stays the same so the search field keeps its focus.
          ? LayoutBuilder(
              builder: (context, box) => SingleChildScrollView(
                primary: false,
                child: SizedBox(
                  height: math.max(box.maxHeight, MediaQuery.textScalerOf(context).scale(360)),
                  child: contents,
                ),
              ),
            )
          : contents,
    );
  }
}

class _DrawerScope extends InheritedWidget {
  const _DrawerScope({required super.child, this.bleed});

  /// System insets a full-height phone drawer paints under. Null when floating.
  final EdgeInsets? bleed;
  @override
  bool updateShouldNotify(_DrawerScope oldWidget) => bleed != oldWidget.bleed;
}

class _Handle extends StatefulWidget {
  const _Handle(this.onDelta, {this.divider = true});
  static const width = 10.0;
  final ValueChanged<double> onDelta;
  final bool divider;
  @override
  State<_Handle> createState() => _HandleState();
}

class _HandleState extends State<_Handle> {
  bool hovering = false, dragging = false;
  @override
  Widget build(BuildContext context) {
    final active = hovering || dragging;
    return MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      onEnter: (_) => setState(() => hovering = true),
      onExit: (_) => setState(() => hovering = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: (_) => setState(() => dragging = true),
        onHorizontalDragUpdate: (event) => widget.onDelta(event.delta.dx),
        onHorizontalDragEnd: (_) => setState(() => dragging = false),
        onHorizontalDragCancel: () => setState(() => dragging = false),
        child: SizedBox(
          width: _Handle.width,
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (widget.divider) VerticalDivider(width: .5, thickness: .5, color: context.colors.separator),
              IgnorePointer(
                child: AnimatedContainer(
                  duration: context.aidea.motion.feedback,
                  width: active ? 4 : 2,
                  height: active ? 46 : 28,
                  decoration: BoxDecoration(
                    borderRadius: context.aidea.radii.pill,
                    color: active ? context.colors.accent : context.colors.separator,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class AideaSplitPane extends StatefulWidget {
  const AideaSplitPane({
    super.key,
    required this.child,
    required this.panel,
    this.initialWidth = 500,
    this.minWidth = 260,
    this.minContentWidth = 340,
    this.overlayDivider = false,
  });
  final Widget child, panel;

  /// Retain a full pointer target without reserving its width in the desktop layout.
  final bool overlayDivider;
  final double initialWidth, minWidth, minContentWidth;
  @override
  State<AideaSplitPane> createState() => _SplitPaneState();
}

class _SplitPaneState extends State<AideaSplitPane> {
  double? draggedWidth;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final divider = widget.overlayDivider ? context.aidea.metrics.hairline : _Handle.width;
      final max = box.maxWidth - widget.minContentWidth - divider;
      final actual = max >= widget.minWidth
          ? (draggedWidth ?? widget.initialWidth).clamp(widget.minWidth, max)
          : null;
      return Stack(
        fit: StackFit.expand,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: widget.child),
              if (actual != null) ...[
                SizedBox(width: divider),
                SizedBox(
                  width: actual,
                  child: ColoredBox(color: context.colors.bgSecondary, child: widget.panel),
                ),
              ],
            ],
          ),
          if (actual != null)
            Positioned(
              right: actual + (divider - _Handle.width) / 2,
              top: 0,
              bottom: 0,
              child: _Handle(
                (delta) => setState(() => draggedWidth = (actual - delta).clamp(widget.minWidth, max)),
              ),
            ),
        ],
      );
    },
  );
}

/// The shell owns its window chrome. The content slot always has a finite
/// height and may scroll independently from either side panel.
class AideaAppShell extends StatefulWidget {
  const AideaAppShell({
    super.key,
    required this.child,
    this.sidebar,
    this.toolbar,
    this.wrapToolbar = true,
    this.onWindowDrag,
    this.extendBody = false,
    this.dock,
    this.inspector,
    this.initialSidebarWidth = 236,
    this.sidebarHasToggle = false,
    this.onNewConversation,
    this.inspectorFraction,
    this.sidebarVisible = true,
    this.inspectorVisible = false,
    this.onTasks,
    this.tasksKey,
    this.moreKey,
    this.taskProgress,
    this.taskCount = 0,
    this.onMore,
  });
  final Widget child;
  final AideaSidebar? sidebar;
  final Widget? toolbar, dock, inspector;

  /// Set to false for a toolbar composed of separate glass capsules.
  final bool wrapToolbar;

  /// Starts a native window drag only on unoccupied toolbar space.
  final ValueChanged<Offset>? onWindowDrag;

  /// Custom scroll containers can opt in and consume MediaQuery padding.
  /// Page containers and scroll views already extend behind the chrome.
  final bool extendBody;
  final double initialSidebarWidth;
  final bool sidebarHasToggle;
  final VoidCallback? onNewConversation;
  final double? inspectorFraction;
  final bool sidebarVisible, inspectorVisible;
  final VoidCallback? onTasks, onMore;
  final Key? tasksKey, moreKey;
  final double? taskProgress;
  final int taskCount;

  /// Based on the body after Scaffold, keyboard insets and SafeArea have resized it.
  static bool shortDockOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_DockViewport>()?.short ?? false;

  static AideaAppShellState of(BuildContext context) =>
      context.findAncestorStateOfType<AideaAppShellState>()!;

  /// Tracks both split panes and overlays, even if the content width stays the same.
  static bool inspectorOpenOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_InspectorVisibility>()!.open;

  @override
  AideaAppShellState createState() => AideaAppShellState();
}

class _DockViewport extends InheritedWidget {
  const _DockViewport({required this.short, required super.child});
  final bool short;
  @override
  bool updateShouldNotify(_DockViewport oldWidget) => short != oldWidget.short;
}

class _InspectorVisibility extends InheritedWidget {
  const _InspectorVisibility({required this.open, required super.child});
  final bool open;

  @override
  bool updateShouldNotify(_InspectorVisibility oldWidget) => open != oldWidget.open;
}

/// Clips to the box grown by [insets], so an overlay can cover the safe area.
class _OutsetClipper extends CustomClipper<Rect> {
  const _OutsetClipper(this.insets);
  final EdgeInsets insets;
  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(-insets.left, -insets.top, size.width + insets.right, size.height + insets.bottom);
  @override
  bool shouldReclip(_OutsetClipper old) => old.insets != insets;
}

class AideaAppShellState extends State<AideaAppShell> {
  final _drawerScope = FocusScopeNode(debugLabel: 'AIdea drawer');
  final _inspectorScope = FocusScopeNode(debugLabel: 'AIdea inspector');
  FocusScopeNode? _activePanel;
  FocusNode? _previousFocus;
  late double _width = widget.initialSidebarWidth;
  late bool _pinned = widget.sidebarVisible, _split = widget.inspectorVisible;
  bool _drawer = false, _inspecting = false;
  bool _desktop = false, _canSplit = false;
  // Keep drafts, selection and scroll position when a split is inserted or removed.
  final _bodyKey = GlobalKey(), _dockKey = GlobalKey(), _toolsKey = GlobalKey();
  double? _dockHeight, _toolsHeight;
  bool _measurementPending = false;
  Size _available = Size.zero;
  // System insets removed by the SafeArea below; the modal scrim paints into them.
  EdgeInsets _systemInsets = EdgeInsets.zero;
  Size? _shortDockSize;
  Object? _shortDockOwner;

  /// Called after layout when the body cannot fit even its compact content.
  /// Latch for this window size so the extra room does not undo the request.
  void requestShortDock(Object owner) {
    _shortDockOwner = owner;
    if (_shortDockSize != _available) setState(() => _shortDockSize = _available);
  }

  void releaseShortDock(Object owner) {
    if (!mounted || _shortDockOwner != owner) return;
    setState(() {
      _shortDockOwner = null;
      _shortDockSize = null;
    });
  }

  // Chrome may grow after attachment changes, wrapping or a text scale change.
  // Keep its intrinsic size out of the scrolling child's layout constraints.
  void _measureChrome() {
    if (_measurementPending) return;
    _measurementPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measurementPending = false;
      if (!mounted) return;
      final dock = _dockKey.currentContext?.size?.height;
      final tools = _toolsKey.currentContext?.size?.height;
      if (dock != _dockHeight || tools != _toolsHeight) {
        setState(() {
          _dockHeight = dock;
          _toolsHeight = tools;
        });
      }
    });
  }

  Widget _measure(GlobalKey key, Widget child) => NotificationListener<SizeChangedLayoutNotification>(
    onNotification: (_) {
      _measureChrome();
      return true;
    },
    child: SizeChangedLayoutNotifier(key: key, child: child),
  );
  bool get drawerOpen => _drawer || _inspecting;
  bool get sidebarOpen => _desktop ? _pinned : _drawer;
  bool get inspectorOpen => widget.inspector != null && (_canSplit ? _split : _inspecting);
  void toggleSidebar() => showSidebar(!sidebarOpen);
  void showSidebar(bool open) => setState(() {
    if (_desktop) {
      _pinned = open;
    } else {
      _drawer = open;
      _inspecting = false;
    }
  });
  void toggleInspector() => showInspector(!inspectorOpen);

  // The host may supply the inspector in the same frame as this request.
  void showInspector(bool open) => setState(() {
    if (open) _drawer = false;
    _split = open && _canSplit;
    _inspecting = open && !_canSplit;
  });
  void closeDrawer() {
    if (_drawer || _inspecting) {
      setState(() {
        _drawer = false;
        _inspecting = false;
      });
    }
  }

  // Resolve transitions here as a resize or slot removal can also dismiss
  // the panel. Wait for the new scope and background focus policy to attach.
  void _syncPanelFocus(FocusScopeNode? next) {
    if (next == _activePanel) return;
    if (_activePanel == null) _previousFocus = FocusManager.instance.primaryFocus;
    _activePanel = next;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _activePanel != next) return;
      if (next != null) {
        next.requestFocus();
      } else {
        final previous = _previousFocus;
        _previousFocus = null;
        if (previous != null && previous.parent != null && previous.canRequestFocus) {
          previous.requestFocus();
        }
      }
    });
  }

  KeyEventResult _panelKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    closeDrawer();
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    _drawerScope.dispose();
    _inspectorScope.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(AideaAppShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sidebarVisible != widget.sidebarVisible) _pinned = widget.sidebarVisible;
    if (oldWidget.inspectorVisible != widget.inspectorVisible) _split = widget.inspectorVisible;
    if (widget.inspector == null) {
      _split = false;
      _inspecting = false;
    }
    if (widget.sidebar == null) _drawer = false;
  }

  @override
  Widget build(BuildContext context) {
    _systemInsets = MediaQuery.paddingOf(context);
    return _buildShell(context);
  }

  Widget _buildShell(BuildContext context) => ColoredBox(
    color: context.colors.bg,
    // A resizing Scaffold already removes this inset from its body. Otherwise
    // shrink the entire viewport once, keeping the scrolling area and dock in sync.
    child: Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: MediaQuery.removeViewInsets(
        context: context,
        removeBottom: true,
        child: SafeArea(child: LayoutBuilder(builder: _layout)),
      ),
    ),
  );

  Widget _toolbar(Widget content) {
    final child = _measure(_toolsKey, content);
    final drag = widget.onWindowDrag;
    if (drag == null) return child;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        Positioned.fill(
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (event) {
              if (event.buttons == kPrimaryMouseButton) drag(event.position);
            },
          ),
        ),
        child,
      ],
    );
  }

  Widget _taskBadge(AideaThemeData t) => Padding(
    padding: EdgeInsets.only(top: 1, left: t.metrics.control - 10),
    child: IgnorePointer(
      child: Container(
        constraints: const BoxConstraints(minWidth: 15, minHeight: 15),
        padding: const EdgeInsets.symmetric(horizontal: 3),
        decoration: BoxDecoration(color: t.colors.critical, borderRadius: t.radii.pill),
        child: Text(
          widget.taskCount > 99 ? '99+' : '${widget.taskCount}',
          textAlign: TextAlign.center,
          style: t.typography.control.copyWith(fontSize: 10, height: 1.5, color: t.colors.onAccent),
        ),
      ),
    ),
  );

  Widget _trailingTools(AideaThemeData t, bool split, bool inspect) => TextFieldTapRegion(
    enabled: !split,
    child: Stack(
      clipBehavior: Clip.none,
      children: [
        AideaFloatingToolbar(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 2,
            children: [
              if (widget.onTasks != null)
                Tooltip(
                  key: widget.tasksKey,
                  message: '任务',
                  child: AideaAction(
                    onPressed: widget.onTasks,
                    child: SizedBox.square(
                      dimension: t.metrics.control,
                      child: Center(
                        child: widget.taskProgress == null
                            ? Icon(LucideIcons.listChecks, size: t.metrics.icon)
                            : AideaProgressRing(value: widget.taskProgress == 0 ? null : widget.taskProgress),
                      ),
                    ),
                  ),
                ),
              if (inspect)
                AideaIconButton(
                  LucideIcons.panelRight,
                  tooltip: '检视面板',
                  active: inspectorOpen,
                  onPressed: toggleInspector,
                ),
              if (widget.onMore != null)
                AideaIconButton(
                  LucideIcons.ellipsis,
                  key: widget.moreKey,
                  tooltip: '更多',
                  onPressed: widget.onMore,
                ),
            ],
          ),
        ),
        // Paint above the glass clip, including when the toolbar is a single circle.
        if (widget.onTasks != null && widget.taskCount > 0) _taskBadge(t),
      ],
    ),
  );

  Widget _layout(BuildContext context, BoxConstraints box) {
    _available = box.biggest;
    final w = box.maxWidth;
    final t = context.aidea;
    final view = AideaViewportClass.fromWidth(w);
    final wide = view == AideaViewportClass.expanded;
    final compact = view == AideaViewportClass.compact;
    if (_desktop != wide) _drawer = false;
    _desktop = wide;
    final side = widget.sidebar != null && wide && _pinned;
    final width = _width.clamp(200.0, math.min(380.0, math.max(200.0, w - 654))).toDouble();
    // Leave room for a touch action between the toolbar and the measured dock
    // even in very short landscape windows with the keyboard open.
    const toolbarInsets = EdgeInsets.fromLTRB(0, 10, 0, 6);
    final controlRow = t.metrics.control + 6; // Three points of glass padding per side.
    final trimToolbar =
        t.touch &&
        _dockHeight != null &&
        box.maxHeight - _dockHeight! < 2 * controlRow + toolbarInsets.vertical;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: side ? 1.0 : 0.0),
      duration: t.motion.drawer,
      curve: Curves.easeOutCubic,
      builder: (context, fraction, _) => _frame(
        context,
        w,
        wide,
        compact,
        width,
        fraction,
        t.touch && (box.maxHeight < 340 || _shortDockSize == _available),
        trimToolbar ? EdgeInsets.zero : toolbarInsets,
      ),
    );
  }

  Widget _frame(
    BuildContext context,
    double w,
    bool wide,
    bool compact,
    double width,
    double fraction,
    bool short,
    EdgeInsets toolbarInsets,
  ) {
    final phone =
        !wide &&
        context.aidea.touch &&
        MediaQuery.sizeOf(context).shortestSide < 600 &&
        widget.sidebar != null &&
        widget.onNewConversation != null;
    final t = context.aidea;
    final left = wide ? (width + (widget.sidebarHasToggle ? 16 : 18)) * fraction : 0.0;
    // Keep the phone inspector mounted across portrait and landscape.
    final split = !phone && !compact && w - left >= 720;
    if (_canSplit != split) _inspecting = false;
    _canSplit = split;
    final inspect = widget.inspector != null;
    final drawer = _drawer && widget.sidebar != null && !wide;
    final inspecting = _inspecting && inspect && !split;
    final modal = drawer || inspecting;
    _syncPanelFocus(
      drawer
          ? _drawerScope
          : inspecting
          ? _inspectorScope
          : null,
    );
    final inset = compact ? 10.0 : 24.0;
    final tools =
        widget.toolbar != null ||
        widget.sidebar != null ||
        inspect ||
        widget.onTasks != null ||
        widget.onMore != null;
    _measureChrome();
    final safe = EdgeInsets.only(
      top: tools ? (_toolsHeight ?? t.metrics.control + 20) : 0,
      bottom: widget.dock == null ? 0 : (_dockHeight ?? 120),
    );
    final underlap = widget.extendBody || widget.child is AideaPageContainer || widget.child is ScrollView;
    Widget content = Stack(
      key: _bodyKey,
      fit: StackFit.expand,
      children: [
        if (underlap)
          MediaQuery(
            data: MediaQuery.of(context).copyWith(padding: safe),
            child: widget.child,
          )
        else
          Padding(padding: safe, child: widget.child),
        if (widget.dock != null)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: _measure(
              _dockKey,
              Padding(
                padding: short
                    ? EdgeInsets.symmetric(horizontal: inset, vertical: 2)
                    : EdgeInsets.fromLTRB(inset, 8, inset, compact ? 18 : 16),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 700),
                    child: _DockViewport(short: short, child: widget.dock!),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
    if (inspect && split && _split) {
      content = AideaSplitPane(
        overlayDivider: widget.inspectorFraction != null,
        initialWidth: widget.inspectorFraction == null
            ? math.min(500, (w - left) * .45)
            : w * widget.inspectorFraction!,
        panel: MediaQuery(
          data: MediaQuery.of(context).copyWith(padding: EdgeInsets.only(top: safe.top)),
          child: widget.inspector!,
        ),
        child: content,
      );
    }
    final system = _systemInsets;
    final frame = ClipRect(
      clipper: _OutsetClipper(system),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            left: left,
            child: ExcludeFocus(
              excluding: modal,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  content,
                  if (tools)
                    Positioned(
                      left: 0,
                      right: 0,
                      top: 0,
                      child: _toolbar(
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            widget.sidebarHasToggle && wide && _pinned
                                ? 0
                                : widget.sidebarHasToggle &&
                                      Theme.of(context).platform == TargetPlatform.macOS
                                ? AideaSpacing.macWindowControls
                                : 12,
                            toolbarInsets.top,
                            12,
                            toolbarInsets.bottom,
                          ),
                          child: Row(
                            spacing: 8,
                            children: [
                              // A mouse down outside the editor normally clears focus
                              // before the button's tap can remember it for dismissal.
                              if (widget.sidebar != null && !(widget.sidebarHasToggle && wide && _pinned))
                                TextFieldTapRegion(
                                  enabled: !wide,
                                  child: Stack(
                                    clipBehavior: Clip.none,
                                    children: [
                                      AideaFloatingToolbar(
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          spacing: 2,
                                          children: [
                                            AideaIconButton(
                                              LucideIcons.panelLeft,
                                              tooltip: sidebarOpen ? '收起侧栏' : '打开侧栏',
                                              onPressed: toggleSidebar,
                                            ),
                                            if (!phone && widget.onNewConversation != null)
                                              AideaIconButton(
                                                LucideIcons.squarePen,
                                                tooltip: '新对话',
                                                onPressed: widget.onNewConversation,
                                              ),
                                          ],
                                        ),
                                      ),
                                      if (phone && widget.taskCount > 0)
                                        Positioned(top: 0, left: 0, child: _taskBadge(t)),
                                    ],
                                  ),
                                ),
                              Expanded(
                                child: widget.toolbar == null
                                    ? const SizedBox.shrink()
                                    : widget.wrapToolbar
                                    ? AideaFloatingToolbar(child: widget.toolbar!)
                                    : widget.toolbar!,
                              ),
                              // Phones reach tasks through the drawer; its badge sits on the toggle.
                              if (phone)
                                AideaFloatingToolbar(
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    spacing: 2,
                                    children: [
                                      if (inspect)
                                        AideaIconButton(
                                          LucideIcons.panelRight,
                                          tooltip: '检视面板',
                                          active: inspectorOpen,
                                          onPressed: toggleInspector,
                                        ),
                                      if (widget.onMore != null)
                                        AideaIconButton(
                                          LucideIcons.ellipsis,
                                          key: widget.moreKey,
                                          tooltip: '更多',
                                          onPressed: widget.onMore,
                                        ),
                                      AideaIconButton(
                                        LucideIcons.squarePen,
                                        tooltip: '新对话',
                                        onPressed: widget.onNewConversation,
                                      ),
                                    ],
                                  ),
                                )
                              else if (inspect || widget.onTasks != null || widget.onMore != null)
                                _trailingTools(t, split, inspect),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (wide && widget.sidebar != null && fraction > 0) ...[
            Positioned(
              left: left - width - (widget.sidebarHasToggle ? 8 : 10),
              top: 8,
              bottom: 8,
              width: width,
              child: ExcludeFocus(excluding: modal || !_pinned, child: widget.sidebar!),
            ),
            Positioned(
              left: left - (widget.sidebarHasToggle ? 8 : 10),
              top: 8,
              bottom: 8,
              child: _Handle(
                (dx) => setState(() => _width = (width + dx).clamp(200.0, math.min(380.0, w - 654))),
                divider: false,
              ),
            ),
          ],
          if (modal)
            Positioned(
              left: -system.left,
              top: -system.top,
              right: -system.right,
              bottom: -system.bottom,
              child: ModalBarrier(
                dismissible: true,
                onDismiss: closeDrawer,
                color: drawer ? const Color(0x52000000) : t.colors.scrim,
                semanticsLabel: '收起',
              ),
            ),
          if (!wide && widget.sidebar != null)
            Positioned(
              key: const ValueKey('drawer'),
              left: phone ? -system.left : 8,
              top: phone ? -system.top : 8,
              bottom: phone ? -system.bottom : 8,
              width: math.min(326, w * .84) + (phone ? system.left : 0),
              child: FocusScope(
                node: _drawerScope,
                canRequestFocus: drawer,
                descendantsAreFocusable: drawer,
                onKeyEvent: _panelKey,
                child: ExcludeSemantics(
                  excluding: !drawer,
                  child: IgnorePointer(
                    ignoring: !drawer,
                    child: AnimatedSlide(
                      offset: drawer ? Offset.zero : const Offset(-1.2, 0),
                      curve: AideaMotion.drawerCurve,
                      duration: t.motion.drawer,
                      child: GestureDetector(
                        onHorizontalDragEnd: (e) {
                          if ((e.primaryVelocity ?? 0) < -100) closeDrawer();
                        },
                        child: _DrawerScope(
                          bleed: phone
                              ? EdgeInsets.fromLTRB(system.left, system.top, 0, system.bottom)
                              : null,
                          child: widget.sidebar!,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (inspecting)
            Positioned(
              top: 8,
              bottom: 8,
              right: 8,
              width: math.min(480, w - 16),
              child: FocusScope(
                node: _inspectorScope,
                onKeyEvent: _panelKey,
                child: AideaCard(
                  child: Column(
                    children: [
                      Align(
                        alignment: Alignment.centerLeft,
                        child: AideaIconButton.close(onPressed: closeDrawer),
                      ),
                      Expanded(child: widget.inspector!),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    return _InspectorVisibility(
      open: inspectorOpen,
      child: PopScope(
        canPop: !modal || !t.touch,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && modal && t.touch) closeDrawer();
        },
        child: frame,
      ),
    );
  }
}
