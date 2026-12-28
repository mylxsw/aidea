import 'dart:math' as math;

import 'package:flutter/gestures.dart' show kPrimaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../theme/aidea_theme.dart';
import '../../foundation/action.dart';
import '../../tokens/metrics.dart';
import '../surface/materials.dart';
import '../overlays/presentation.dart';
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
  const AideaFloatingToolbar({super.key, required this.child, this.padding = const EdgeInsets.all(3)});
  final Widget child;
  final EdgeInsetsGeometry padding;
  @override
  Widget build(BuildContext context) =>
      AideaGlassSurface(radius: context.aidea.radii.pill, padding: padding, child: child);
}

class AideaNavItem extends StatelessWidget {
  const AideaNavItem(
    this.title, {
    super.key,
    this.iconColor,
    required this.icon,
    this.selected = false,
    this.wrapTitle = false,
    this.trailing,
    required this.onPressed,
  });
  final String title;
  final IconData icon;
  final Color? iconColor;
  final bool selected, wrapTitle;
  final Widget? trailing;
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) => AideaButtonListItem(
    title,
    selected: selected,
    wrapTitle: wrapTitle,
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
    final phone = AideaAppShell.edgeToEdge(context);
    final more = widget.onMore != null && !phone && (hover || focus || widget.menuOpen || t.touch);
    return Semantics(
      customSemanticsActions: widget.onMore == null
          ? null
          : {CustomSemanticsAction(label: '对话操作'): widget.onMore!},
      child: GestureDetector(
        onLongPress: widget.onMore,
        onSecondaryTap: widget.onMore,
        child: MouseRegion(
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
    final safe = drawer?.safeInsets;
    return AideaGlassSurface(
      tier: AideaGlassTier.thick,
      radius: drawer != null
          ? const BorderRadius.horizontal(left: Radius.circular(44), right: Radius.circular(28))
          : BorderRadius.circular(t.touch ? 22 : 12),
      // The phone drawer floats outside SafeArea. Keep its design padding as
      // a minimum, growing only where system chrome would cover its contents.
      padding: safe != null
          ? EdgeInsets.fromLTRB(
              math.max(12, safe.left),
              math.max(50, safe.top),
              12,
              math.max(18, safe.bottom),
            )
          : drawer != null
          ? const EdgeInsets.all(12)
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
  const _DrawerScope({required super.child, this.safeInsets});

  /// System insets remaining inside the floating phone drawer's edges.
  /// Null for nonphone drawers, whose bounds already respect SafeArea.
  final EdgeInsets? safeInsets;
  @override
  bool updateShouldNotify(_DrawerScope oldWidget) => safeInsets != oldWidget.safeInsets;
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
    this.normalDock,
    this.inspector,
    this.inspectorOwnsHeader = false,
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
    this.dockFade = true,
    this.scrollUnderToolbar = true,
    this.minimumReadableBodyHeight = 0,
    this.useInlineAttachments = false,
    this.hasDockAttachments = false,
  });
  final Widget child;
  final AideaSidebar? sidebar;
  final Widget? toolbar, dock, inspector;

  /// A non-interactive copy of the ordinary dock for measuring its current content.
  final Widget? normalDock;

  /// Phones dissolve scrolling content into the page behind the glass dock,
  /// like the prototype's chat pane. Static content such as an empty state
  /// has nothing underneath the dock and opts out.
  final bool dockFade;

  /// Keep the toolbar fade over an underlapping body.
  final bool scrollUnderToolbar;

  /// When the measured chrome leaves less space, compact the editor and keep
  /// the body clear of the toolbar and dock, without hiding dock controls.
  final double minimumReadableBodyHeight;

  /// Lets the dock move attachments into its input controls when space is short.
  final bool useInlineAttachments, hasDockAttachments;

  /// The overlay inspector supplies its own header and dismissal action.
  /// Defaults to the shell's generic close button; split panes are unaffected.
  final bool inspectorOwnsHeader;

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

  /// Whether the dock should use a scrollable, single-line editor.
  static bool compactEditorOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_DockViewport>()?.compactEditor ?? false;

  /// Whether the dock should put attachments with its input controls.
  static bool inlineAttachmentsOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_DockViewport>()?.inlineAttachments ?? false;

  /// Phones lay out their body and chrome edge to edge, measured from the
  /// screen like the prototype. Hosts above the shell use this to opt
  /// their content into scrolling under the status bar and home indicator.
  static bool edgeToEdge(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return context.aidea.touch &&
        size.shortestSide < 600 &&
        AideaViewportClass.fromWidth(size.width - MediaQuery.paddingOf(context).horizontal) !=
            AideaViewportClass.expanded;
  }

  static AideaAppShellState of(BuildContext context) =>
      context.findAncestorStateOfType<AideaAppShellState>()!;

  /// Tracks both split panes and overlays, even if the content width stays the same.
  static bool inspectorOpenOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_InspectorVisibility>()!.open;

  @override
  AideaAppShellState createState() => AideaAppShellState();
}

class _DockViewport extends InheritedWidget {
  const _DockViewport({
    required this.short,
    required this.compactEditor,
    this.inlineAttachments = false,
    required super.child,
  });
  final bool short, compactEditor, inlineAttachments;
  @override
  bool updateShouldNotify(_DockViewport oldWidget) =>
      short != oldWidget.short ||
      compactEditor != oldWidget.compactEditor ||
      inlineAttachments != oldWidget.inlineAttachments;
}

class _InspectorVisibility extends InheritedWidget {
  const _InspectorVisibility({required this.open, required super.child});
  final bool open;

  @override
  bool updateShouldNotify(_InspectorVisibility oldWidget) => open != oldWidget.open;
}

/// The prototype's phone `.edgefade` and `.botfade`: content scrolling under
/// the translucent toolbar or dock dissolves into the page background.
class _ChromeFade extends StatelessWidget {
  const _ChromeFade({required this.bottom});
  final bool bottom;
  @override
  Widget build(BuildContext context) {
    final bg = context.colors.bg;
    return IgnorePointer(
      child: DecoratedBox(
        key: ValueKey(bottom ? 'dock-fade' : 'toolbar-fade'),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: bottom ? Alignment.bottomCenter : Alignment.topCenter,
            end: bottom ? Alignment.topCenter : Alignment.bottomCenter,
            colors: bottom
                ? [bg, bg.withValues(alpha: .88), bg.withValues(alpha: 0)]
                : [bg, bg, bg.withValues(alpha: .9), bg.withValues(alpha: 0)],
            stops: bottom ? const [0, .45, 1] : const [0, .52, .76, 1],
          ),
        ),
      ),
    );
  }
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
  final _normalDockKey = GlobalKey();
  double? _dockHeight, _toolsHeight;
  bool _measurementPending = false;
  Size _available = Size.zero;
  // System insets around the shell. Phones keep their vertical insets inside
  // the frame and place content under them; otherwise SafeArea removes them
  // and only the modal scrim paints into them.
  EdgeInsets _systemInsets = EdgeInsets.zero;
  bool _phone = false;
  Size? _shortDockSize;
  Object? _shortDockOwner;
  double? _normalDockContentHeight, _toolbarContentHeight;
  double _dockVerticalPadding = 0, _toolbarVerticalPadding = 0;
  bool _measureNormalDock = false;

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
      // The independent normal layout keeps tracking draft and attachment
      // changes while the live dock is constrained by the keyboard.
      final normalDock =
          _normalDockKey.currentContext?.size?.height ??
          (_measureNormalDock && dock != null ? dock - _dockVerticalPadding : _normalDockContentHeight);
      final toolbarContent = tools == null ? null : tools - _toolbarVerticalPadding;
      if (dock != _dockHeight ||
          tools != _toolsHeight ||
          normalDock != _normalDockContentHeight ||
          toolbarContent != _toolbarContentHeight) {
        setState(() {
          _dockHeight = dock;
          _toolsHeight = tools;
          _normalDockContentHeight = normalDock;
          _toolbarContentHeight = toolbarContent;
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
      // A resize can switch panels underneath an active dialog or popover.
      final canFocus = ModalRoute.isCurrentOf(context) != false;
      if (next != null) {
        if (canFocus) next.requestFocus();
      } else {
        final previous = _previousFocus;
        _previousFocus = null;
        if (canFocus && previous != null && previous.parent != null && previous.canRequestFocus) {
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
    _phone = AideaAppShell.edgeToEdge(context);
    return _buildShell(context);
  }

  // Vertical system insets that the phone frame covers instead of avoiding.
  EdgeInsets get _bleed =>
      _phone ? EdgeInsets.only(top: _systemInsets.top, bottom: _systemInsets.bottom) : EdgeInsets.zero;

  Widget _buildShell(BuildContext context) {
    final data = MediaQuery.of(context);
    return ColoredBox(
      color: context.colors.bg,
      // A resizing Scaffold already removes the keyboard inset from its body.
      // Otherwise shrink the entire viewport once, keeping the scrolling area
      // and dock in sync. Then apply the safe area like SafeArea would, except
      // for the vertical insets of an edge-to-edge phone frame.
      child: Padding(
        padding: EdgeInsets.only(bottom: data.viewInsets.bottom) + data.padding - _bleed,
        child: MediaQuery(
          data: data
              .removeViewInsets(removeBottom: true)
              .removePadding(removeLeft: true, removeTop: true, removeRight: true, removeBottom: true),
          child: LayoutBuilder(builder: _layout),
        ),
      ),
    );
  }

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

  Widget _trailingTools(AideaThemeData t, bool split, bool inspect, EdgeInsetsGeometry padding) =>
      TextFieldTapRegion(
        enabled: !split,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            AideaFloatingToolbar(
              padding: padding,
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
                                : AideaProgressRing(
                                    value: widget.taskProgress == 0 ? null : widget.taskProgress,
                                  ),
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
    final phone = _phone;
    // The prototype's capsule starts at screen y=56 on an iPhone (59 - 3),
    // not at a negative offset inside a hard-clipped SafeArea.
    final toolbarTop = phone ? math.max(8.0, _systemInsets.top - 3) : 0.0;
    final toolbarInsets = EdgeInsets.fromLTRB(0, phone ? 0 : 10, 0, 6);
    final regularDockPadding =
        8.0 +
        (phone
            ? 0.0
            : compact
            ? 18.0
            : 16.0);
    final normalChromeTop =
        toolbarTop + toolbarInsets.vertical + (_toolbarContentHeight ?? t.metrics.control);
    final normalChromeBottom = (phone ? 24.0 : 0.0) + regularDockPadding + (_normalDockContentHeight ?? 120);
    final readableTop = phone ? math.max(_topFadeHeight, normalChromeTop + 14) : normalChromeTop;
    final readableBottom = phone && widget.dockFade && widget.extendBody
        ? math.max(_bottomFadeHeight, normalChromeBottom)
        : normalChromeBottom;
    final minimum = widget.minimumReadableBodyHeight;
    final requiredHeight = readableTop + readableBottom + minimum;
    final platformView = View.of(context);
    final keyboard = platformView.viewInsets.bottom / platformView.devicePixelRatio;
    final needsReadingSpace = minimum > 0 && box.maxHeight < requiredHeight;
    final screen = MediaQuery.sizeOf(context);
    final portraitPhone = phone && screen.height >= screen.width;
    final canFold = widget.useInlineAttachments && widget.hasDockAttachments;
    // A portrait phone has room for its ordinary dock. Only fold the files
    // when their cards would push it up into the toolbar.
    final foldedFiles = portraitPhone && canFold && needsReadingSpace;
    // Keep the files inline after dismissal if the ordinary dock would
    // still cover the reply, for example with multiple wrapped file names.
    final inlineFiles = !portraitPhone && canFold && (needsReadingSpace || (phone && keyboard > 0));
    final protectReadingSpace = inlineFiles || (!portraitPhone && needsReadingSpace);
    // If a phone can fit the normal dock with its keyboard hidden, transition
    // straight to the short dock when space runs out. Otherwise the compact
    // editor also belongs in the keyboard-hidden layout.
    final shortForReading = phone && protectReadingSpace && box.maxHeight + keyboard >= requiredHeight;
    final short =
        t.touch &&
        ((phone && inlineFiles) ||
            box.maxHeight - _bleed.vertical < 340 ||
            _shortDockSize == _available ||
            shortForReading);
    final controlRow = t.metrics.control + (phone ? 4 : 6);
    final trimToolbar =
        t.touch &&
        _dockHeight != null &&
        box.maxHeight - _dockHeight! - toolbarTop < 2 * controlRow + toolbarInsets.vertical;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: side ? 1.0 : 0.0),
      duration: t.motion.drawer,
      curve: Curves.easeOutCubic,
      builder: (context, fraction, _) => _frame(
        context,
        w,
        wide,
        compact,
        phone,
        width,
        fraction,
        short,
        protectReadingSpace,
        foldedFiles || inlineFiles || (short && widget.useInlineAttachments && keyboard > 0),
        trimToolbar ? EdgeInsets.zero : toolbarInsets,
        // With no status bar to clear, reclaim the phone's outer gap too. Under
        // a status bar the toolbar stays at its ordinary position.
        trimToolbar && _systemInsets.top == 0 ? 0.0 : toolbarTop,
      ),
    );
  }

  static const _topFadeHeight = 126.0, _bottomFadeHeight = 150.0;

  Widget _frame(
    BuildContext context,
    double w,
    bool wide,
    bool compact,
    bool phone,
    double width,
    double fraction,
    bool short,
    bool protectReadingSpace,
    bool inlineAttachments,
    EdgeInsets toolbarInsets,
    double toolbarTop,
  ) {
    final phoneNavigation = phone && widget.sidebar != null && widget.onNewConversation != null;
    final t = context.aidea;
    final system = _systemInsets - _bleed;
    final glassPadding = EdgeInsets.all(phone ? 2 : 3);
    // The phone dock is 24 points from the screen or keyboard edge. Very
    // short viewports use compact controls above the remaining safe inset.
    final dockBottom = phone ? (short ? _systemInsets.bottom : 24.0) : 0.0;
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
    final inset = phone || compact ? 10.0 : 24.0;
    final tools =
        widget.toolbar != null ||
        widget.sidebar != null ||
        inspect ||
        widget.onTasks != null ||
        widget.onMore != null;
    final underlap =
        !protectReadingSpace &&
        (widget.extendBody || widget.child is AideaPageContainer || widget.child is ScrollView);
    final topFade = phone && tools && !protectReadingSpace && widget.scrollUnderToolbar;
    final bottomFade = phone && widget.dock != null && widget.dockFade && underlap;
    final dockPadding = short || protectReadingSpace
        ? EdgeInsets.symmetric(horizontal: inset, vertical: 2)
        : EdgeInsets.fromLTRB(
            inset,
            8,
            inset,
            phone
                ? 0
                : compact
                ? 18
                : 16,
          );
    _dockVerticalPadding = dockPadding.vertical;
    _toolbarVerticalPadding = toolbarInsets.vertical;
    _measureNormalDock = !short && !protectReadingSpace;
    _measureChrome();
    final safe = EdgeInsets.only(
      top: tools
          ? math.max(
              topFade && underlap && !short ? 112 : 0,
              toolbarTop + (_toolsHeight ?? t.metrics.control + (phone ? 4 + toolbarInsets.vertical : 20)),
            )
          : 0,
      bottom: widget.dock == null
          ? (phone ? _systemInsets.bottom : 0)
          : math.max(bottomFade && !short ? 200 : 0, dockBottom + (_dockHeight ?? 120)),
    );
    Widget content = Stack(
      key: _bodyKey,
      fit: StackFit.expand,
      clipBehavior: phone ? Clip.none : Clip.hardEdge,
      children: [
        // Keep the body mounted when keyboard or text size changes underlap.
        Padding(
          padding: underlap ? EdgeInsets.zero : safe,
          child: MediaQuery(
            data: underlap ? MediaQuery.of(context).copyWith(padding: safe) : MediaQuery.of(context),
            child: widget.child,
          ),
        ),
        if (bottomFade)
          const Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: _bottomFadeHeight,
            child: _ChromeFade(bottom: true),
          ),
        if (widget.normalDock case final normalDock? when widget.minimumReadableBodyHeight > 0)
          Positioned(
            left: inset,
            right: inset,
            bottom: 0,
            child: Offstage(
              child: TickerMode(
                enabled: false,
                child: ExcludeFocus(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 700),
                      child: _measure(
                        _normalDockKey,
                        _DockViewport(short: false, compactEditor: false, child: normalDock),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        if (widget.dock != null)
          Positioned(
            left: 0,
            right: 0,
            bottom: dockBottom,
            child: _measure(
              _dockKey,
              Padding(
                padding: dockPadding,
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 700),
                    child: _DockViewport(
                      short: short,
                      compactEditor: protectReadingSpace,
                      inlineAttachments: inlineAttachments,
                      child: widget.dock!,
                    ),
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
                key: const ValueKey('shell-chrome'),
                fit: StackFit.expand,
                clipBehavior: phone ? Clip.none : Clip.hardEdge,
                children: [
                  content,
                  if (topFade)
                    Positioned(
                      left: 0,
                      right: 0,
                      top: 0,
                      height: math.max(_topFadeHeight, safe.top + 14),
                      child: const _ChromeFade(bottom: false),
                    ),
                  if (tools)
                    Positioned(
                      left: 0,
                      right: 0,
                      top: toolbarTop,
                      child: _toolbar(
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            widget.sidebarHasToggle && wide && _pinned
                                ? 0
                                : widget.sidebarHasToggle &&
                                      Theme.of(context).platform == TargetPlatform.macOS
                                ? AideaSpacing.macWindowControls
                                : phone
                                ? 14
                                : 12,
                            toolbarInsets.top,
                            phone ? 14 : 12,
                            toolbarInsets.bottom,
                          ),
                          child: Row(
                            spacing: phone ? 10 : 8,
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
                                        padding: glassPadding,
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          spacing: 2,
                                          children: [
                                            AideaIconButton(
                                              LucideIcons.panelLeft,
                                              tooltip: sidebarOpen ? '收起侧栏' : '打开侧栏',
                                              onPressed: toggleSidebar,
                                            ),
                                            if (!phoneNavigation && widget.onNewConversation != null)
                                              AideaIconButton(
                                                LucideIcons.squarePen,
                                                tooltip: '新对话',
                                                onPressed: widget.onNewConversation,
                                              ),
                                          ],
                                        ),
                                      ),
                                      if (phoneNavigation && widget.taskCount > 0)
                                        Positioned(top: 0, left: 0, child: _taskBadge(t)),
                                    ],
                                  ),
                                ),
                              Expanded(
                                child: widget.toolbar == null
                                    ? const SizedBox.shrink()
                                    : widget.wrapToolbar
                                    ? AideaFloatingToolbar(padding: glassPadding, child: widget.toolbar!)
                                    : widget.toolbar!,
                              ),
                              // Phones reach tasks through the drawer; its badge sits on the toggle.
                              if (phoneNavigation)
                                AideaFloatingToolbar(
                                  padding: glassPadding,
                                  child: AideaIconButton(
                                    LucideIcons.squarePen,
                                    tooltip: '新对话',
                                    onPressed: widget.onNewConversation,
                                  ),
                                )
                              else if (inspect || widget.onTasks != null || widget.onMore != null)
                                _trailingTools(t, split, inspect, glassPadding),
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
              left: phone ? 8 - system.left : 8,
              top: phone ? 8 - system.top : 8,
              bottom: phone ? 8 - system.bottom : 8,
              width: math.min(326, (w + (phone ? system.horizontal : 0)) * .84),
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
                          safeInsets: phone
                              ? EdgeInsets.fromLTRB(
                                  math.max(0, _systemInsets.left - 8),
                                  math.max(0, _systemInsets.top - 8),
                                  0,
                                  math.max(0, _systemInsets.bottom - 8),
                                )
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
              top: phone ? math.max(54, _systemInsets.top - 5) : 8,
              bottom: 8,
              right: 8,
              width: math.min(480, w - 16),
              child: FocusScope(
                node: _inspectorScope,
                onKeyEvent: _panelKey,
                child: phone
                    ? AideaOverlaySurface(
                        radius: const BorderRadius.vertical(
                          top: Radius.circular(38),
                          bottom: Radius.circular(46),
                        ),
                        child: Column(
                          children: [
                            GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onVerticalDragEnd: (event) {
                                if ((event.primaryVelocity ?? 0) > 650) closeDrawer();
                              },
                              child: SizedBox(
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
                            if (!widget.inspectorOwnsHeader)
                              Align(
                                alignment: Alignment.centerLeft,
                                child: AideaIconButton.close(onPressed: closeDrawer),
                              ),
                            Expanded(child: widget.inspector!),
                          ],
                        ),
                      )
                    : AideaCard(
                        child: Column(
                          children: [
                            if (!widget.inspectorOwnsHeader)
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
