import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/aidea_theme.dart';
import '../../tokens/metrics.dart';
import '../surface/materials.dart';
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
  const AideaPageContainer({super.key, required this.child, this.maxWidth = 760, this.padding});
  final Widget child;
  final double maxWidth;
  final EdgeInsetsGeometry? padding;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => SingleChildScrollView(
      padding: padding ?? EdgeInsets.symmetric(horizontal: box.maxWidth < 640 ? 16 : 28, vertical: 24),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: SizedBox(width: double.infinity, child: child),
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
    required this.icon,
    this.selected = false,
    this.trailing,
    required this.onPressed,
  });
  final String title;
  final IconData icon;
  final bool selected;
  final Widget? trailing;
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) => AideaButtonListItem(
    title,
    selected: selected,
    onPressed: onPressed,
    leading: Icon(icon, color: context.colors.accent),
    trailing: trailing,
  );
}

class AideaSidebar extends StatelessWidget {
  const AideaSidebar({super.key, this.header, this.footer, required this.child});
  final Widget? header, footer;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final t = context.aidea;
    final drawer = _DrawerScope.of(context);
    return AideaGlassSurface(
      tier: AideaGlassTier.thick,
      radius: drawer
          ? const BorderRadius.horizontal(left: Radius.circular(44), right: Radius.circular(28))
          : BorderRadius.circular(t.touch ? 22 : 12),
      padding: EdgeInsets.all(
        drawer
            ? 12
            : t.touch
            ? 10
            : 8,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          ?header,
          Expanded(child: SingleChildScrollView(primary: false, child: child)),
          if (footer != null) ...[Divider(height: .5, thickness: .5, color: t.colors.separator), footer!],
        ],
      ),
    );
  }
}

class _DrawerScope extends InheritedWidget {
  const _DrawerScope({required super.child});
  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_DrawerScope>() != null;
  @override
  bool updateShouldNotify(_DrawerScope oldWidget) => false;
}

class _Handle extends StatelessWidget {
  const _Handle(this.onDelta, {this.divider = true});
  static const width = 10.0;
  final ValueChanged<double> onDelta;
  final bool divider;
  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.resizeColumn,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragUpdate: (d) => onDelta(d.delta.dx),
      child: SizedBox(
        width: width,
        child: divider
            ? Center(child: VerticalDivider(width: .5, thickness: .5, color: context.colors.separator))
            : null,
      ),
    ),
  );
}

class AideaSplitPane extends StatefulWidget {
  const AideaSplitPane({
    super.key,
    required this.child,
    required this.panel,
    this.initialWidth = 500,
    this.minWidth = 260,
    this.minContentWidth = 340,
  });
  final Widget child, panel;
  final double initialWidth, minWidth, minContentWidth;
  @override
  State<AideaSplitPane> createState() => _SplitPaneState();
}

class _SplitPaneState extends State<AideaSplitPane> {
  late double width = widget.initialWidth;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final max = box.maxWidth - widget.minContentWidth - _Handle.width;
      final actual = max >= widget.minWidth ? width.clamp(widget.minWidth, max) : null;
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: widget.child),
          if (actual != null) ...[
            _Handle((delta) => setState(() => width = (actual - delta).clamp(widget.minWidth, max))),
            SizedBox(
              width: actual,
              child: ColoredBox(color: context.colors.bgSecondary, child: widget.panel),
            ),
          ],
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
    this.dock,
    this.inspector,
    this.initialSidebarWidth = 236,
    this.sidebarVisible = true,
    this.inspectorVisible = true,
  });
  final Widget child;
  final AideaSidebar? sidebar;
  final Widget? toolbar, dock, inspector;
  final double initialSidebarWidth;
  final bool sidebarVisible, inspectorVisible;
  static AideaAppShellState of(BuildContext context) =>
      context.findAncestorStateOfType<AideaAppShellState>()!;
  @override
  AideaAppShellState createState() => AideaAppShellState();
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
  bool get sidebarOpen => _desktop ? _pinned : _drawer;
  bool get inspectorOpen => _canSplit ? _split : _inspecting;
  void toggleSidebar() => showSidebar(!sidebarOpen);
  void showSidebar(bool open) => setState(() {
    if (_desktop) {
      _pinned = open;
    } else {
      _drawer = open;
      _inspecting = false;
    }
  });
  void toggleInspector() => setState(() {
    if (_canSplit) {
      _split = !_split;
    } else {
      _inspecting = !_inspecting;
      _drawer = false;
    }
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
    if (widget.inspector == null) _inspecting = false;
    if (widget.sidebar == null) _drawer = false;
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: context.colors.bg,
    child: SafeArea(child: LayoutBuilder(builder: _layout)),
  );
  Widget _layout(BuildContext context, BoxConstraints box) {
    final t = context.aidea, w = box.maxWidth;
    final view = AideaViewportClass.fromWidth(w);
    final wide = view == AideaViewportClass.expanded;
    final compact = view == AideaViewportClass.compact;
    if (_desktop != wide) _drawer = false;
    _desktop = wide;
    final side = widget.sidebar != null && wide && _pinned;
    final width = _width.clamp(200.0, math.min(380.0, math.max(200.0, w - 654))).toDouble();
    final left = side ? width + 18 : 0.0;
    final split = !compact && w - left >= 720;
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
    final inset = compact ? 10.0 : 16.0;
    Widget content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: widget.child),
        if (widget.dock != null)
          Padding(
            padding: EdgeInsets.fromLTRB(inset, 6, inset, compact ? 24 : 16),
            child: Center(
              child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 700), child: widget.dock),
            ),
          ),
      ],
    );
    if (inspect && split && _split) {
      content = AideaSplitPane(
        initialWidth: math.min(500, (w - left) * .42),
        panel: widget.inspector!,
        child: content,
      );
    }
    final tools = widget.toolbar != null || widget.sidebar != null || inspect;
    return ClipRect(
      child: Stack(
        children: [
          Positioned.fill(
            left: left,
            child: ExcludeFocus(
              excluding: modal,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (tools)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
                      child: Row(
                        spacing: 8,
                        children: [
                          // A mouse down outside the editor normally clears focus
                          // before the button's tap can remember it for dismissal.
                          if (widget.sidebar != null)
                            TextFieldTapRegion(
                              enabled: !wide,
                              child: AideaFloatingToolbar(
                                child: AideaIconButton(
                                  Icons.view_sidebar_outlined,
                                  tooltip: sidebarOpen ? '收起侧栏' : '打开侧栏',
                                  onPressed: toggleSidebar,
                                ),
                              ),
                            ),
                          Expanded(
                            child: widget.toolbar == null
                                ? const SizedBox.shrink()
                                : AideaFloatingToolbar(child: widget.toolbar!),
                          ),
                          if (inspect)
                            TextFieldTapRegion(
                              enabled: !split,
                              child: AideaFloatingToolbar(
                                child: AideaIconButton(
                                  Icons.vertical_split_outlined,
                                  tooltip: '检视面板',
                                  active: inspectorOpen,
                                  onPressed: toggleInspector,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  Expanded(child: content),
                ],
              ),
            ),
          ),
          if (side) ...[
            Positioned(
              left: 8,
              top: 8,
              bottom: 8,
              width: width,
              child: ExcludeFocus(excluding: modal, child: widget.sidebar!),
            ),
            Positioned(
              left: width + 8,
              top: 8,
              bottom: 8,
              child: _Handle(
                (dx) => setState(() => _width = (width + dx).clamp(200.0, math.min(380.0, w - 654))),
                divider: false,
              ),
            ),
          ],
          if (modal)
            Positioned.fill(
              child: ModalBarrier(
                dismissible: true,
                onDismiss: closeDrawer,
                color: t.colors.scrim,
                semanticsLabel: '收起',
              ),
            ),
          if (!wide && widget.sidebar != null)
            Positioned(
              key: const ValueKey('drawer'),
              left: 8,
              top: 8,
              bottom: 8,
              width: math.min(326, w * .84),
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
                        child: _DrawerScope(child: widget.sidebar!),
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
  }
}
