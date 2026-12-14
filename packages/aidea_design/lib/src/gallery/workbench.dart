part of 'gallery.dart';

const _spectrum = LinearGradient(
  begin: Alignment(-1, -.58),
  end: Alignment(1, .58),
  colors: [Color(0xfff09a5e), Color(0xfff5c96a), Color(0xfff27ba8), Color(0xff6fa8e8)],
  stops: [0, .3, .6, 1],
);

class _Workbench extends StatelessWidget {
  const _Workbench({
    super.key,
    required this.demo,
    required this.tab,
    required this.onTab,
    required this.args,
    required this.reset,
  });
  final _Demo demo;
  final _Tab tab;
  final ValueChanged<_Tab> onTab;
  final _Args args;
  final VoidCallback reset;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final t = context.aidea;
      final narrow = box.maxWidth < 600;
      final sandbox = demo.api == 'AideaAppShell';
      final tabs = AideaSegmentedControl<_Tab>(
        items: const {_Tab.preview: '预览', _Tab.states: '状态', _Tab.code: '用法与代码'},
        value: tab,
        onChanged: onTab,
        style: AideaSegmentStyle.flat,
        expanded: narrow,
      );
      final title = Wrap(
        spacing: 12,
        runSpacing: 2,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(demo.title, style: t.typography.display),
          Text(demo.api, style: t.typography.mono.copyWith(color: t.colors.labelSecondary)),
        ],
      );
      final sample = demo.sample(context, args);
      final code = _Code(sample.code);
      final view = _Stage(
        demo: demo,
        child: demo.colorful ? _GlassComparison(args: args) : sample.view,
      );
      final inspector = AideaGroupedSurface(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 10, 8),
            child: Row(
              children: [
                Text('参数', style: t.typography.heading),
                const Spacer(),
                AideaIconButton(Icons.restart_alt_rounded, tooltip: '重置参数', onPressed: reset),
              ],
            ),
          ),
          for (final p in demo.params)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: 16, vertical: p.read(args.values) is bool ? 9 : 12),
              child: _Control(param: p, args: args),
            ),
        ],
      );
      final twoColumns = !demo.full && box.maxWidth >= (t.touch ? 790 : 760);
      return SingleChildScrollView(
        key: ValueKey(tab),
        primary: false,
        padding:
            MediaQuery.paddingOf(context) +
            EdgeInsets.fromLTRB(narrow ? 16 : 28, narrow ? 16 : 26, narrow ? 16 : 28, 40),

        child: MediaQuery.removePadding(
          context: context,
          removeTop: true,
          removeBottom: true,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: sandbox ? 1500 : 1120),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 20,
                children: [
                  if (narrow || box.maxWidth < 720) ...[
                    title,
                    tabs,
                  ] else
                    Row(
                      spacing: 16,
                      children: [
                        Expanded(child: title),
                        tabs,
                      ],
                    ),
                  switch (tab) {
                    _Tab.preview => Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 20,
                      children: [
                        if (sandbox) ...[
                          Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 16,
                            runSpacing: 8,
                            children: [
                              AideaIconButton(
                                Icons.open_in_full_rounded,
                                tooltip: '全屏预览',
                                onPressed: () {
                                  Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                      builder: (context) => Scaffold(
                                        backgroundColor: context.colors.bg,
                                        resizeToAvoidBottomInset: true,
                                        body: _Sandbox(
                                          side: args.get(_side),
                                          panel: args.get(_panel),
                                          dock: args.get(_dock),
                                          fullscreen: true,
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                              for (final p in demo.params)
                                if (narrow)
                                  AideaIconButton(
                                    switch (p.name) {
                                      'sidebar' => Icons.view_sidebar_outlined,
                                      'inspector' => Icons.vertical_split_outlined,
                                      _ => Icons.keyboard_outlined,
                                    },
                                    style: AideaIconButtonStyle.subtle,
                                    tooltip: p.label,
                                    active: p.read(args.values) as bool,
                                    onPressed: () => args.change(p.name, !(p.read(args.values) as bool)),
                                  )
                                else
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    spacing: 8,
                                    children: [
                                      Text(p.label, style: t.typography.caption),
                                      AideaSwitch(
                                        label: p.label,
                                        value: p.read(args.values) as bool,
                                        onChanged: (v) => args.change(p.name, v),
                                      ),
                                    ],
                                  ),
                            ],
                          ),
                          _Frame(
                            height: (box.maxHeight - (narrow ? 245 : 208)).clamp(500.0, 920.0),
                            child: sample.view,
                          ),
                        ] else if (twoColumns)
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 20,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  spacing: 20,
                                  children: [view, if (demo.colorful) _GlassMetrics(args.get(_tier)), code],
                                ),
                              ),
                              SizedBox(width: t.touch ? 284 : 280, child: inspector),
                            ],
                          )
                        else ...[
                          view,
                          Align(
                            alignment: Alignment.topCenter,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 560),
                              child: inspector,
                            ),
                          ),
                          if (demo.colorful) _GlassMetrics(args.get(_tier)),
                          if (!narrow) code,
                        ],
                      ],
                    ),
                    _Tab.states => _states(context),
                    _Tab.code => Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 24,
                      children: [
                        code,
                        AideaSection(
                          title: '参数 · API',
                          child: AideaGroupedSurface(
                            children: [
                              for (final p in demo.params)
                                Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    spacing: 4,
                                    children: [
                                      Wrap(
                                        spacing: 12,
                                        children: [
                                          Text(
                                            demo.argument(p),
                                            style: t.typography.mono.copyWith(fontWeight: FontWeight.w600),
                                          ),
                                          Text(p.label, style: t.typography.caption),
                                        ],
                                      ),
                                      Text(demo.description(p, args.values), style: t.typography.caption),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  },
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
  Widget _states(BuildContext context) {
    if (demo.api == 'AideaButton') {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          for (final role in AideaButtonRole.values)
            AideaSection(
              title: role.name,
              child: AideaCard(
                elevated: false,
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    for (final size in AideaSize.values)
                      AideaButton(
                        size == AideaSize.small ? '小号' : '常规',
                        role: role,
                        size: size,
                        onPressed: () => _notice(context, role.name),
                      ),
                    AideaButton(
                      '带图标',
                      role: role,
                      leading: const Icon(Icons.add_rounded),
                      onPressed: () => _notice(context, role.name),
                    ),
                    AideaButton('禁用', role: role, onPressed: null),
                    AideaButton('加载中', role: role, onPressed: () {}, loading: true),
                  ],
                ),
              ),
            ),
        ],
      );
    }
    final cases = <(String, _Values)>[];
    for (final (i, p) in demo.params.indexed) {
      for (final option in i == 0 ? p.options : p.options.skip(1)) {
        cases.add(('${p.label} · ${_name(option)}', {p.name: option}));
      }
    }
    return LayoutBuilder(
      builder: (context, box) {
        final large = demo.full || demo.api == 'AideaColors';
        final columns = large || box.maxWidth < 680
            ? 1
            : (box.maxWidth >= 980 && !demo.api.startsWith('AideaTask') && !_agent.contains(demo) ? 3 : 2);
        return Wrap(
          spacing: 16,
          runSpacing: 16,
          children: [
            for (final (label, settings) in cases)
              SizedBox(
                width: (box.maxWidth - (columns - 1) * 16) / columns,
                child: AideaSection(
                  title: label,
                  child: StatefulBuilder(
                    builder: (context, update) {
                      final item = demo
                          .sample(context, _Args(settings, (k, v) => update(() => settings[k] = v)))
                          .view;
                      if (demo.api == 'AideaAppShell') return _Frame(height: 610, child: item);
                      return _Stage(demo: demo, compact: true, child: item);
                    },
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _Frame extends StatelessWidget {
  const _Frame({required this.height, required this.child});
  final double height;
  final Widget child;
  @override
  Widget build(BuildContext context) => AideaCard(
    padding: EdgeInsets.zero,
    child: SizedBox(height: height, child: child),
  );
}

class _Stage extends StatelessWidget {
  const _Stage({required this.demo, required this.child, this.compact = false});
  final bool compact;
  final _Demo demo;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final t = context.aidea;
    final material = demo.colorful;
    final floating =
        const {
          'AideaMotion',
          'AideaSidebar',
          'AideaFloatingToolbar',
          'AideaButtonGroup',
          'AideaIconButton',
          'AideaSegmentedControl',
          'AideaModelPickerPill',
          'AideaModelPicker',
          'AideaComposer',
          'AideaButton',
        }.contains(demo.api) ||
        _overlays.contains(demo);
    final narrow = MediaQuery.sizeOf(context).width < 640;
    final surface = BoxDecoration(
      color: t.colors.bgSecondary,
      borderRadius: BorderRadius.circular(t.radii.card),
      gradient: material ? _spectrum : null,
    );
    final minHeight = compact
        ? 94.0
        : material
        ? 126.0
        : narrow
        ? 168.0
        : 220.0;
    return Container(
      decoration: surface,
      foregroundDecoration: BoxDecoration(
        borderRadius: surface.borderRadius,
        border: Border.all(width: .5, color: t.colors.hairline),
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (demo.api == 'AideaAuthCard')
            Positioned.fill(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(t.radii.card),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    for (final (center, color) in [
                      (
                        const Alignment(-.64, -.76),
                        t.colors.isDark ? const Color(0x38ff8c3c) : const Color(0x6bffb05c),
                      ),
                      (
                        const Alignment(.76, -.56),
                        t.colors.isDark ? const Color(0x24ff468c) : const Color(0x38ff5ea0),
                      ),
                      (
                        const Alignment(.4, .84),
                        t.colors.isDark ? const Color(0x293c8cff) : const Color(0x385cb6ff),
                      ),
                      if (!t.colors.isDark) (const Alignment(-.84, .76), const Color(0x4dffd65a)),
                    ])
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: RadialGradient(
                            center: center,
                            radius: .62,
                            colors: [color, color.withAlpha(0)],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          if (floating)
            Positioned.fill(
              child: ExcludeSemantics(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(t.radii.card),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Opacity(
                        opacity: t.colors.isDark ? .46 : .5,
                        child: const FittedBox(
                          fit: BoxFit.cover,
                          alignment: Alignment(0, .2),
                          child: SizedBox(width: 520, height: 330, child: _MapPreview()),
                        ),
                      ),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              t.colors.accent.withValues(alpha: .13),
                              t.colors.bg.withValues(alpha: .44),
                              t.colors.blue.withValues(alpha: .14),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          Container(
            constraints: BoxConstraints(minHeight: minHeight),
            padding: EdgeInsets.all(
              compact || narrow
                  ? 14
                  : material
                  ? 16
                  : 24,
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: demo.full || material ? double.infinity : 540),
                child: demo.api == 'AideaTextField' ? AideaCard(elevated: false, child: child) : child,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Control extends StatelessWidget {
  const _Control({required this.param, required this.args});
  final _Param param;
  final _Args args;
  @override
  Widget build(BuildContext context) {
    final t = context.aidea, p = param, value = p.read(args.values);
    void change(Object v) => args.change(p.name, v);
    final label = Text(p.label, style: t.typography.body);
    if (value is bool) {
      return Row(
        children: [
          Expanded(child: label),
          AideaSwitch(label: p.label, value: value, onChanged: change),
        ],
      );
    }
    final values = {for (final v in p.options) v: _name(v)};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        label,
        if (values.length <= 3 && values.values.every((s) => s.length <= 7))
          AideaSegmentedControl<Object>(
            items: values,
            value: value,
            onChanged: change,
            size: AideaSize.small,
            style: AideaSegmentStyle.flat,
            expanded: true,
          )
        else
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final e in values.entries)
                AideaChip(e.value, selected: e.key == value, onPressed: () => change(e.key)),
            ],
          ),
      ],
    );
  }
}

class _Code extends StatelessWidget {
  const _Code(this.code);
  final String code;
  Future<void> copy(BuildContext context) async {
    final hud = AideaHudOverlay.of(context);
    try {
      await Clipboard.setData(ClipboardData(text: code));
      if (context.mounted) hud.show('已复制代码');
    } on PlatformException {
      if (context.mounted) hud.show('复制失败，请手动选择代码', warning: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.aidea;
    return AideaCard(
      elevated: false,
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
            child: Row(
              children: [
                Icon(Icons.code_rounded, size: 16, color: t.colors.labelSecondary),
                const SizedBox(width: 6),
                Text('Dart', style: t.typography.control),
                const Spacer(),
                AideaButton(
                  '复制代码',
                  size: AideaSize.small,
                  role: AideaButtonRole.text,
                  leading: const Icon(Icons.copy_rounded),
                  onPressed: () => copy(context),
                ),
              ],
            ),
          ),
          Container(
            color: t.colors.code,
            padding: const EdgeInsets.all(16),
            child: SelectableText(code, style: t.typography.mono),
          ),
        ],
      ),
    );
  }
}
