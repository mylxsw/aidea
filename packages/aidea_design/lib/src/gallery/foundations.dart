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
    LucideIcons.layers,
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
              const Icon(LucideIcons.layers),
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
    LucideIcons.palette,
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
        view: LayoutBuilder(
          builder: (context, box) {
            final compact = box.maxWidth < 344;
            final columns = compact
                ? (box.maxWidth >= 218 ? 2 : 1)
                : ((box.maxWidth + 8) / 176).floor().clamp(1, 5);
            return Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final e in colors)
                  SizedBox(
                    width: (box.maxWidth - 8 * (columns - 1)) / columns,
                    child: AideaCard(
                      elevated: false,
                      padding: const EdgeInsets.all(8),
                      child: Flex(
                        direction: compact ? Axis.vertical : Axis.horizontal,
                        crossAxisAlignment: compact ? CrossAxisAlignment.stretch : CrossAxisAlignment.center,
                        mainAxisSize: MainAxisSize.min,
                        spacing: 8,
                        children: [
                          Container(
                            width: 32,
                            height: compact ? 22 : 32,
                            decoration: BoxDecoration(
                              color: e.value,
                              borderRadius: BorderRadius.circular(9),
                              border: Border.all(width: .5, color: context.colors.hairline),
                            ),
                          ),
                          Flexible(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(e.key, style: context.type.caption),
                                ),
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
            );
          },
        ),
        code: 'AideaTheme.of(context).colors.${colors.first.key}',
      );
    },
    aliases: 'AideaTheme AideaThemeData tokens 颜色',
    full: true,
  ),
  _Demo('排版', 'AideaTypography', LucideIcons.heading, [_font], (context, a) {
    final t = context.type, v = a.get(_font);
    return (
      view: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 12,
        children: [
          Text(v, style: t.mono.copyWith(color: context.colors.labelSecondary)),
          Text(
            'AIdea 个人智能体\n12,345.67',
            textAlign: TextAlign.center,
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
        ],
      ),
      code:
          """Text('AIdea 个人智能体',
  style: AideaTheme.of(context).typography.$v.copyWith(
    fontFeatures: AideaTypography.tabularFigures,
  ),
)""",
    );
  }, aliases: '字体 typography'),
  _Demo('间距与尺寸', 'AideaSpacing', LucideIcons.ruler, [_measure], (context, a) {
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
  _Demo('动效', 'AideaMotion', LucideIcons.blend, [_motion, _index], (context, a) {
    final reduced = a.get(_motion), i = a.get(_index);
    return (
      view: AideaTheme(
        data: context.aidea.copyWith(reducedMotion: reduced),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 16,
          children: [
            AideaSegmentedControl(items: _segments, value: i, onChanged: (v) => a.set(_index, v)),
            Text(reduced || context.aidea.reducedMotion ? '0 ms' : '420 ms', style: context.type.mono),
          ],
        ),
      ),
      code:
          '''AideaTheme(
  data: AideaTheme.of(context).copyWith(reducedMotion: $reduced),
  child: AideaSegmentedControl<int>(items: $_segmentsCode, value: $i, onChanged: (v) {}),
)''',
    );
  }),
  _Demo('厂商标识', 'AideaProviderMark', LucideIcons.network, [_provider], (context, a) {
    final provider = a.get(_provider);
    return (
      view: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 12,
        children: [
          for (final size in context.aidea.touch ? [24.0, 32.0, 36.0] : [20.0, 28.0, 36.0])
            AideaProviderMark(provider, size: size),
          Flexible(child: Text(provider.label, style: context.type.control)),
        ],
      ),
      code: 'AideaProviderMark(AideaProvider.${provider.name})',
    );
  }, aliases: AideaProvider.values.map((p) => p.label).join(' ')),
  _Demo('内容卡片', 'AideaCard', LucideIcons.rectangleHorizontal, [_selected, _shadow], (context, a) {
    final selected = a.get(_selected), shadow = a.get(_shadow);
    return (
      view: AideaCard(
        selected: selected,
        elevated: shadow,
        onPressed: () => a.set(_selected, !selected),
        child: Row(
          spacing: 12,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(LucideIcons.calendar),
            Flexible(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('京都五日行程', style: context.type.heading),
                  Text('11 月 20 – 24 日', style: context.type.caption),
                ],
              ),
            ),
            if (selected) Icon(LucideIcons.check, color: context.colors.accent),
          ],
        ),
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
  _Demo('分区与分组', 'AideaSection', LucideIcons.rows3, [_checkValue], (context, a) {
    final v = a.get(_checkValue);
    return (
      view: AideaSection(
        title: '通知',
        child: AideaGroupedSurface(
          children: [
            AideaButtonListItem(
              '任务完成',
              leading: AideaSettingIcon(LucideIcons.bell, color: context.colors.critical),
              trailing: AideaSwitch(value: v, onChanged: (next) => a.set(_checkValue, next)),
            ),
            const AideaButtonListItem(
              '声音',
              leading: AideaSettingIcon(LucideIcons.volume2, color: Color(0xff007aff)),
              value: '默认',
              chevron: true,
            ),
          ],
        ),
      ),
      code:
          """AideaSection(
  title: '通知',
  child: AideaGroupedSurface(children: [
    AideaButtonListItem('任务完成',leading:AideaSettingIcon(LucideIcons.bell,color:context.colors.critical), trailing: AideaSwitch(value: $v, onChanged: (v) {})),
    const AideaButtonListItem('声音',leading:AideaSettingIcon(LucideIcons.volume2,color:Color(0xff007aff)), value: '默认', chevron: true),
  ]),
)""",
    );
  }, aliases: 'AideaGroupedSurface AideaSettingIcon 分割线'),
];

class _GlassComparison extends StatelessWidget {
  const _GlassComparison({required this.args});
  final _Args args;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final t = context.aidea;
      final stack = box.maxWidth < 500;
      final nested = args.get(_nested);
      final width = stack ? box.maxWidth : (box.maxWidth - 24) / 3;
      return Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          for (final tier in AideaGlassTier.values)
            SizedBox(
              width: width,
              child: AideaAction(
                radius: BorderRadius.circular(t.radii.multi),
                selected: tier == args.get(_tier),
                onPressed: () => args.set(_tier, tier),
                child: AideaGlassSurface(
                  tier: tier,
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: stack ? 10 : 20,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        spacing: 6,
                        children: [
                          Text(['透明', '常规', '厚'][tier.index], style: t.typography.heading),
                          const Spacer(),
                          if (tier == args.get(_tier)) const Icon(LucideIcons.circleCheck, size: 16),
                        ],
                      ),
                      Text(
                        ['地图与图片上的标签', '工具栏、输入栏与提示', '侧栏、菜单与弹层'][tier.index],
                        style: t.typography.caption.copyWith(color: t.colors.label),
                      ),
                      if (nested)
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

class _GlassMetrics extends StatelessWidget {
  const _GlassMetrics(this.tier);
  final AideaGlassTier tier;
  @override
  Widget build(BuildContext context) {
    final t = context.aidea, spec = t.glass(tier);
    return AideaGroupedSurface(
      children: [
        AideaButtonListItem(
          '模糊半径',
          leading: const Icon(LucideIcons.blend),
          value: t.reducedTransparency ? '0 pt' : '${spec.blur.round()} pt',
        ),
        AideaButtonListItem(
          '饱和度',
          leading: const Icon(LucideIcons.contrast),
          value: t.reducedTransparency ? '100%' : '${(AideaGlassSpec.saturation * 100).round()}%',
        ),
        AideaButtonListItem(
          '表面不透明度',
          leading: const Icon(LucideIcons.droplet),
          value: t.reducedTransparency ? '100%' : '${(spec.tint.a * 100).round()}%',
        ),
      ],
    );
  }
}
