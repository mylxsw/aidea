import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:aidea_design/aidea_design.dart';

import '../foundation/action.dart';

part 'catalog.dart';
part 'foundations.dart';
part 'layout.dart';
part 'agent.dart';
part 'personal.dart';
part 'overlays.dart';
part 'workbench.dart';

enum _Viewport {
  full('Full', Icons.fit_screen_outlined, null),
  desktop('Desktop', Icons.desktop_mac_outlined, Size(1400, 900)),
  tablet('Tablet', Icons.tablet_mac_outlined, Size(820, 1100)),
  mobile('Mobile', Icons.phone_iphone_rounded, Size(393, 852));

  const _Viewport(this.label, this.icon, this.size);
  final String label;
  final IconData icon;
  final Size? size;
}

enum _Tab { preview, states, code }

/// A self-contained workbench. Its navigator keeps example routes, scrims
/// and anchor coordinates inside the simulated viewport.
class AideaDesignGallery extends StatefulWidget {
  const AideaDesignGallery({super.key, this.initialComponent = 'AideaGlassSurface', this.initialTheme});

  /// Supported names for deep links to [initialComponent].
  static Iterable<String> get components => _catalog.values.expand((group) => group).map((demo) => demo.api);

  final String initialComponent;
  final AideaThemeData? initialTheme;
  @override
  State<AideaDesignGallery> createState() => _GalleryState();
}

class _GalleryState extends State<AideaDesignGallery> {
  final _search = TextEditingController();
  final _focus = FocusNode();
  final _hud = AideaHudController();
  final _shell = GlobalKey<AideaAppShellState>();
  final _navigator = GlobalKey<NavigatorState>();
  final _settings = <_Demo, _Values>{};
  late _Demo _current = _catalog.values
      .expand((group) => group)
      .firstWhere((d) => d.api == widget.initialComponent, orElse: () => _controls.first);
  _Tab _tab = _Tab.preview;
  _Viewport _viewport = _Viewport.full;
  late AideaThemeData _theme = widget.initialTheme ?? const AideaThemeData();
  _Values get _values => _settings.putIfAbsent(_current, () => {});
  @override
  void dispose() {
    _search.dispose();
    _focus.dispose();
    _hud.dispose();
    super.dispose();
  }

  void _find() {
    if (_navigator.currentState?.canPop() ?? false) return;
    _shell.currentState?.showSidebar(true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focus.requestFocus();
      _search.selection = TextSelection(baseOffset: 0, extentOffset: _search.text.length);
    });
  }

  void _select(_Demo demo) {
    if (_focus.hasFocus) _focus.unfocus();
    _shell.currentState?.closeDrawer();
    setState(() {
      _current = demo;
      _tab = _Tab.preview;
    });
  }

  @override
  Widget build(BuildContext context) {
    final simulation = _viewport.size;
    final auto = _theme.density == AideaDensity.auto;
    final data = simulation != null && auto
        ? _theme.copyWith(density: _viewport == _Viewport.desktop ? AideaDensity.pointer : AideaDensity.touch)
        : _theme;
    final media = MediaQuery.of(context);
    final panel = AideaTheme(
      data: data,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyK, meta: true): _find,
          const SingleActivator(LogicalKeyboardKey.keyK, control: true): _find,
        },
        child: Focus(
          autofocus: true,
          child: AideaHudOverlay(
            controller: _hud,
            child: Navigator(
              key: _navigator,
              pages: [
                MaterialPage<void>(
                  child: Material(
                    color: data.colors.bg,
                    child: Builder(builder: _buildPanel),
                  ),
                ),
              ],
              onDidRemovePage: (_) {},
            ),
          ),
        ),
      ),
    );
    return ColoredBox(
      color: data.colors.bgSecondary,
      child: LayoutBuilder(
        builder: (context, box) {
          final frame = simulation ?? box.biggest;
          return Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: SizedBox.fromSize(
                size: frame,
                child: ClipRect(
                  child: MediaQuery(
                    data: media.copyWith(
                      size: frame,
                      padding: simulation == null ? media.padding : EdgeInsets.zero,
                    ),
                    child: panel,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildPanel(BuildContext context) {
    final t = context.aidea;
    final visible = <String, List<_Demo>>{
      for (final e in _catalog.entries)
        e.key: e.value
            .where(
              (d) =>
                  d.matches(_search.text) || e.key.toLowerCase().contains(_search.text.trim().toLowerCase()),
            )
            .toList(),
    }..removeWhere((k, v) => v.isEmpty);
    return AideaAppShell(
      key: _shell,
      extendBody: true,
      wrapToolbar: false,
      sidebar: AideaSidebar(
        header: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 8, 6, 0),
              child: Row(
                spacing: 8,
                children: [
                  Image.asset('assets/aidea.webp', package: 'aidea_design', width: 30, height: 30),
                  Text('AIdea', style: t.typography.heading),
                  Text(
                    'V3',
                    style: t.typography.caption.copyWith(color: t.colors.accent, fontWeight: FontWeight.w700),
                  ),
                  const Spacer(),
                  if (MediaQuery.sizeOf(context).width < 1024)
                    AideaIconButton.close(onPressed: () => _shell.currentState?.closeDrawer()),
                ],
              ),
            ),
            AideaTextField(
              controller: _search,
              focusNode: _focus,
              placeholder: '搜索组件',
              leading: const Icon(Icons.search_rounded),
              trailing: _search.text.isEmpty
                  ? AideaKeycap(Theme.of(context).platform == TargetPlatform.macOS ? '⌘K' : 'Ctrl K')
                  : AideaIconButton(
                      Icons.close_rounded,
                      tooltip: '清除搜索',
                      size: AideaSize.small,
                      onPressed: () => setState(_search.clear),
                    ),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) {
                if (visible.isNotEmpty) _select(visible.values.first.first);
              },
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            if (visible.isEmpty)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text('没有匹配的组件', style: t.typography.caption),
              ),
            for (final e in visible.entries)
              AideaSection(
                title: e.key,
                child: AideaButtonList(
                  grouped: false,
                  items: [
                    for (final demo in e.value)
                      AideaButtonListItem(
                        demo.title,
                        leading: Icon(
                          demo.icon,
                          color: demo == _current ? t.colors.accent : t.colors.labelSecondary,
                        ),
                        selected: demo == _current,
                        onPressed: () => _select(demo),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
      toolbar: LayoutBuilder(builder: _toolbar),
      child: _Workbench(
        key: ValueKey(_current.api),
        demo: _current,
        tab: _tab,
        onTab: (tab) => setState(() => _tab = tab),
        args: _Args(_values, (k, v) => setState(() => _values[k] = v)),
        reset: () => setState(() => _values.clear()),
      ),
    );
  }

  Widget _toolbar(BuildContext context, BoxConstraints box) {
    final t = context.aidea;
    final wide = box.maxWidth >= (t.touch ? 700 : 590);
    final dark = _theme.brightness == Brightness.dark;
    final density = _theme.density;
    final reduced = _theme.reducedTransparency;
    void appearance() =>
        setState(() => _theme = _theme.copyWith(brightness: dark ? Brightness.light : Brightness.dark));
    void transparency() => setState(() => _theme = _theme.copyWith(reducedTransparency: !reduced));
    Widget capsule(List<Widget> items) => AideaFloatingToolbar(
      child: Row(mainAxisSize: MainAxisSize.min, spacing: 2, children: items),
    );
    final mode = AideaIconButton(
      dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
      tooltip: dark ? 'Light' : 'Dark',
      onPressed: appearance,
    );
    final input = _selector<AideaDensity>(wide, '输入密度', Icons.touch_app_outlined, density, {
      AideaDensity.auto: 'Auto',
      AideaDensity.pointer: 'Pointer',
      AideaDensity.touch: 'Touch',
    }, (v) => setState(() => _theme = _theme.copyWith(density: v)));
    final viewport = _selector<_Viewport>(wide, '视口模拟', _viewport.icon, _viewport, {
      for (final v in _Viewport.values) v: v.label,
    }, (v) => setState(() => _viewport = v));
    return Row(
      spacing: 8,
      children: [
        if (box.maxWidth > (wide ? (t.touch ? 760 : 640) : 4 * t.metrics.control + 132))
          AideaFloatingToolbar(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: SizedBox(
                height: t.metrics.control,
                child: Center(child: Text('设计系统', style: t.typography.control)),
              ),
            ),
          ),
        const Spacer(),
        capsule([
          mode,
          if (wide) ...[
            _toolbarDivider(context),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text('降低透明度', style: t.typography.caption),
            ),
            AideaSwitch(label: '降低透明度', value: reduced, onChanged: (_) => transparency()),
            const SizedBox(width: 6),
          ] else
            AideaIconButton(
              Icons.blur_off_rounded,
              tooltip: '降低透明度',
              active: reduced,
              onPressed: transparency,
            ),
        ]),
        capsule([input, if (wide) _toolbarDivider(context), viewport]),
      ],
    );
  }

  Widget _toolbarDivider(BuildContext context) => Container(
    width: .5,
    height: 18,
    margin: const EdgeInsets.symmetric(horizontal: 4),
    color: context.colors.separator,
  );

  Widget _selector<T>(
    bool wide,
    String title,
    IconData icon,
    T value,
    Map<T, String> options,
    ValueChanged<T> change,
  ) => Builder(
    builder: (context) {
      Future<void> choose() async {
        final result = await showAideaMenu<T>(
          context,
          items: [
            AideaMenuEntry.header(title),
            for (final e in options.entries) AideaMenuEntry(e.value, value: e.key, checked: e.key == value),
          ],
        );
        if (mounted && result != null) change(result);
      }

      return wide
          ? AideaAction(
              onPressed: choose,
              child: Container(
                height: context.aidea.metrics.control,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 7,
                  children: [
                    Icon(icon, size: context.aidea.metrics.smallIcon),
                    Text(options[value]!, style: context.type.control),
                    Icon(Icons.keyboard_arrow_down_rounded, size: 14, color: context.colors.labelSecondary),
                  ],
                ),
              ),
            )
          : AideaIconButton(icon, tooltip: title, onPressed: choose);
    },
  );
}
