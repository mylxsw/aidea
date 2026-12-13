part of 'gallery.dart';

const _swatch = _Param('palette', '色组', ['全部', '文字', '背景', '玻璃', '强调']);
const _font = _Param('style', '样式', ['display', 'title', 'heading', 'body', 'control', 'caption', 'mono']);
const _measure = _Param('token', '尺寸', ['spacing', 'radii', 'metrics']);
const _motion = _Param('reducedMotion', '减少动态效果', [false, true]);
const _shadow = _Param('elevated', '阴影', [true, false]);

final _foundations = [
  _Demo(
    '玻璃材质',
    'AideaGlassSurface',
    Icons.layers_outlined,
    [_tier, _nested],
    (context, a) {
      final tier = a.get(_tier), nested = a.get(_nested), t = context.aidea;
      final label = ['透明', '常规', '厚'][tier.index];
      final core = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          Row(
            spacing: 8,
            children: [
              const Icon(Icons.layers_outlined),
              Expanded(child: Text(label, style: t.typography.heading)),
            ],
          ),
          Text('${tier.name}  /  ${t.glass(tier).blur.round()} pt', style: t.typography.mono),
          if (nested)
            AideaGlassSurface(
              radius: t.radii.pill,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Text('内衬', style: t.typography.control),
            ),
        ],
      );
      return (
        view: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 220),
          child: AideaGlassSurface(tier: tier, padding: const EdgeInsets.all(20), child: core),
        ),
        code:
            """AideaGlassSurface(
  tier: AideaGlassTier.${tier.name},
  padding: const EdgeInsets.all(AideaSpacing.s5),
  child: ${nested ? "const AideaGlassSurface(child: Text('内衬'))" : "const Text('$label')"},
)""",
      );
    },
    aliases: 'AideaGlassTier AideaGlassSpec AideaGlassScope clear regular thick',
    colorful: true,
  ),
  _Demo(
    '语义色',
    'AideaColors',
    Icons.palette_outlined,
    [_swatch],
    (context, a) {
      final filter = a.get(_swatch);
      final colors = context.colors.swatches.entries.where(
        (e) => switch (filter) {
          '玻璃' => e.key.startsWith('glass'),
          '背景' => ['bg', 'bgSecondary', 'card', 'page', 'bubble', 'code'].contains(e.key),
          '文字' => e.key.startsWith('label') || e.key == 'icon',
          '强调' =>
            e.key.startsWith('accent') ||
                ['positive', 'critical', 'caution', 'blue', 'purple'].contains(e.key),
          _ => true,
        },
      );
      return (
        view: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final e in colors)
              SizedBox(
                width: 170,
                child: AideaCard(
                  elevated: false,
                  padding: const EdgeInsets.all(8),
                  child: Row(
                    spacing: 8,
                    children: [
                      Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: e.value,
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(width: .5, color: context.colors.hairline),
                        ),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(e.key, style: context.type.caption),
                            Text(
                              '#${e.value.toARGB32().toRadixString(16).padLeft(8, '0').toUpperCase()}',
                              style: context.type.mono,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
        code: 'AideaTheme.of(context).colors.${colors.first.key}',
      );
    },
    aliases: 'AideaTheme AideaThemeData tokens 颜色',
    full: true,
  ),
  _Demo('排版', 'AideaTypography', Icons.title_rounded, [_font], (context, a) {
    final t = context.type, v = a.get(_font);
    return (
      view: Text(
        'AIdea 个人智能体\n12,345.67',
        style: [
          t.display,
          t.title,
          t.heading,
          t.body,
          t.control,
          t.caption,
          t.mono,
        ][_font.options.indexOf(v)].copyWith(fontFeatures: AideaTypography.tabularFigures),
      ),
      code:
          """Text('AIdea 个人智能体',
  style: AideaTheme.of(context).typography.$v.copyWith(
    fontFeatures: AideaTypography.tabularFigures,
  ),
)""",
    );
  }, aliases: '字体 typography'),
  _Demo('间距与尺寸', 'AideaSpacing', Icons.straighten_outlined, [_measure], (context, a) {
    final v = a.get(_measure), t = context.aidea, r = t.radii, m = t.metrics;
    final values = switch (v) {
      'radii' => {
        'card': r.card,
        'sheet': r.sheet,
        'menu': r.menu,
        'multi': r.multi,
        'composer': r.composer,
        'control': r.control,
      },
      'metrics' => {'control': m.control, 'small': m.small, 'fontSize': m.fontSize, 'hairline': m.hairline},
      _ => {for (final s in AideaSpacing.values) 's${s ~/ 4}': s},
    };
    return (
      view: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 12,
        children: [
          for (final e in values.entries)
            Row(
              spacing: 12,
              children: [
                SizedBox(width: 84, child: Text(e.key, style: t.typography.mono)),
                Container(
                  width: e.value.clamp(.5, 64),
                  height: 16,
                  decoration: BoxDecoration(color: t.colors.accent, borderRadius: BorderRadius.circular(4)),
                ),
                Flexible(child: Text('${e.value} pt', style: t.typography.caption)),
              ],
            ),
        ],
      ),
      code: v == 'spacing'
          ? 'const EdgeInsets.all(AideaSpacing.s4)'
          : 'AideaTheme.of(context).$v.${values.keys.first}',
    );
  }, aliases: 'AideaRadii AideaControlMetrics AideaDensity 圆角 密度'),
  _Demo('动效', 'AideaMotion', Icons.animation_rounded, [_motion, _index], (context, a) {
    final reduced = a.get(_motion), i = a.get(_index);
    return (
      view: AideaTheme(
        data: context.aidea.copyWith(reducedMotion: reduced),
        child: AideaSegmentedControl(items: _segments, value: i, onChanged: (v) => a.set(_index, v)),
      ),
      code:
          '''AideaTheme(
  data: AideaTheme.of(context).copyWith(reducedMotion: $reduced),
  child: AideaSegmentedControl<int>(items: $_segmentsCode, value: $i, onChanged: (v) {}),
)''',
    );
  }),
  _Demo('厂商标识', 'AideaProviderMark', Icons.hub_outlined, [_provider], (context, a) {
    final provider = a.get(_provider);
    return (
      view: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 12,
        children: [
          for (final size in [20.0, 28.0, 36.0]) AideaProviderMark(provider, size: size),
          Flexible(child: Text(provider.label, style: context.type.control)),
        ],
      ),
      code: 'AideaProviderMark(AideaProvider.${provider.name})',
    );
  }, aliases: AideaProvider.values.map((p) => p.label).join(' ')),
  _Demo('内容卡片', 'AideaCard', Icons.crop_16_9_rounded, [_selected, _shadow], (context, a) {
    final selected = a.get(_selected), shadow = a.get(_shadow);
    return (
      view: AideaCard(
        selected: selected,
        elevated: shadow,
        onPressed: () => a.set(_selected, !selected),
        child: Text('京都五日行程', style: context.type.heading),
      ),
      code:
          """AideaCard(
  selected: $selected,
  elevated: $shadow,
  onPressed: () {},
  child: const Text('京都五日行程'),
)""",
    );
  }),
  _Demo('分区与分组', 'AideaSection', Icons.table_rows_outlined, [_checkValue], (context, a) {
    final v = a.get(_checkValue);
    return (
      view: AideaSection(
        title: '通知',
        child: AideaGroupedSurface(
          children: [
            AideaButtonListItem(
              '任务完成',
              trailing: AideaSwitch(value: v, onChanged: (next) => a.set(_checkValue, next)),
            ),
            const AideaButtonListItem('声音', value: '默认', chevron: true),
          ],
        ),
      ),
      code:
          """AideaSection(
  title: '通知',
  child: AideaGroupedSurface(children: [
    AideaButtonListItem('任务完成', trailing: AideaSwitch(value: $v, onChanged: (v) {})),
    const AideaButtonListItem('声音', value: '默认', chevron: true),
  ]),
)""",
    );
  }, aliases: 'AideaGroupedSurface 分割线'),
];

/// Tap a sample to inspect that tier. Narrow widths use the current sample.
class _GlassComparison extends StatelessWidget {
  const _GlassComparison({required this.args, required this.fallback});
  final _Args args;
  final Widget fallback;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      if (box.maxWidth < 490) return fallback;
      final t = context.aidea;
      final current = args.get(_tier);
      return Row(
        spacing: 12,
        children: [
          for (final tier in AideaGlassTier.values)
            Expanded(
              child: AideaAction(
                selected: tier == current,
                radius: BorderRadius.circular(t.radii.multi),
                onPressed: () => args.set(_tier, tier),
                child: AideaGlassSurface(
                  tier: tier,
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 18,
                    children: [
                      Row(
                        children: [
                          Icon(
                            [
                              Icons.wb_sunny_outlined,
                              Icons.layers_outlined,
                              Icons.view_sidebar_outlined,
                            ][tier.index],
                            size: 21,
                          ),
                          const Spacer(),
                          if (tier == current) const Icon(Icons.check_circle_outline_rounded, size: 18),
                        ],
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 4,
                        children: [
                          Text(['透明', '常规', '厚'][tier.index], style: t.typography.title),
                          Text('${tier.name}  /  ${t.glass(tier).blur.round()} pt', style: t.typography.mono),
                        ],
                      ),
                      if (args.get(_nested))
                        AideaGlassSurface(
                          radius: t.radii.pill,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          child: Text('内衬', style: t.typography.control),
                        ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
}
