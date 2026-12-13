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
        child: demo.colorful ? _GlassComparison(args: args, fallback: sample.view) : sample.view,
      );
      final inspector = AideaCard(
        elevated: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 14,
          children: [
            Row(
              children: [
                Text('参数', style: t.typography.heading),
                const Spacer(),
                AideaIconButton(Icons.restart_alt_rounded, tooltip: '重置参数', onPressed: reset),
              ],
            ),
            for (final p in demo.params) _Control(param: p, args: args),
          ],
        ),
      );
      final twoColumns = !demo.full && box.maxWidth >= (t.touch ? 860 : 760);
      return SingleChildScrollView(
        key: ValueKey(tab),
        primary: false,
        padding: EdgeInsets.fromLTRB(narrow ? 16 : 28, narrow ? 16 : 26, narrow ? 16 : 28, 40),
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
                          spacing: 24,
                          runSpacing: 8,
                          children: [
                            for (final p in demo.params)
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
                        _Frame(height: (box.maxHeight - 180).clamp(540.0, 920.0), child: sample.view),
                      ] else if (twoColumns)
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 20,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                spacing: 20,
                                children: [view, code],
                              ),
                            ),
                            SizedBox(width: t.touch ? 314 : 284, child: inspector),
                          ],
                        )
                      else ...[
                        view,
                        inspector,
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
      );
    },
  );
  Widget _states(BuildContext context) {
    final t = context.aidea;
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        for (final (label, settings) in cases)
          AideaSection(
            title: label,
            child: StatefulBuilder(
              builder: (context, update) {
                final item = demo
                    .sample(context, _Args(settings, (k, v) => update(() => settings[k] = v)))
                    .view;
                if (demo.api == 'AideaAppShell') return _Frame(height: 540, child: item);
                return Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(t.radii.card),
                    color: t.colors.bgSecondary,
                    gradient: demo.colorful ? _spectrum : null,
                  ),
                  child: Align(alignment: Alignment.centerLeft, child: item),
                );
              },
            ),
          ),
      ],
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
  const _Stage({required this.demo, required this.child});
  final _Demo demo;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final t = context.aidea;
    return Container(
      constraints: BoxConstraints(minHeight: MediaQuery.sizeOf(context).width < 640 ? 218 : 292),
      decoration: BoxDecoration(
        color: t.colors.bgSecondary,
        gradient: demo.colorful ? _spectrum : null,
        borderRadius: BorderRadius.circular(t.radii.card),
        border: Border.all(width: .5, color: t.colors.hairline),
      ),
      padding: EdgeInsets.all(t.touch ? 16 : 24),
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: demo.full || demo.colorful ? double.infinity : 540),
          child: child,
        ),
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
