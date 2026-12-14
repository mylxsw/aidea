part of 'gallery.dart';

class _Param<T extends Object> {
  const _Param(this.name, this.label, this.options);
  final String name, label;
  final List<T> options;
  T read(Map<String, Object> values) => (values[name] ?? options.first) as T;
}

typedef _Values = Map<String, Object>;
typedef _Sample = ({Widget view, String code});
typedef _BuildSample = _Sample Function(BuildContext, _Args);

class _Args {
  _Args(this.values, this.change);
  final _Values values;
  final void Function(String, Object) change;
  T get<T extends Object>(_Param<T> param) => param.read(values);
  void set<T extends Object>(_Param<T> param, T value) => change(param.name, value);
}

class _Demo {
  const _Demo(
    this.title,
    this.api,
    this.icon,
    this.params,
    this.sample, {
    this.aliases = '',
    this.colorful = false,
    this.full = false,
  });
  final String title, api, aliases;
  final IconData icon;
  final bool colorful, full;
  final List<_Param> params;
  final _BuildSample sample;
  // Some playground toggles add a slot or disable a callback. Document
  // the actual Dart argument rather than treating each toggle as a bool.
  String argument(_Param p) => switch ((api, p.name)) {
    ('AideaModelPickerPill', 'level') => 'thinking',
    ('AideaIconButton', 'selected') => 'active',
    ('AideaTextField', 'disabled') => 'enabled',
    ('AideaTextField', 'verification') => 'trailing',
    ('AideaRadio' || 'AideaChip', 'value') => 'selected',
    ('AideaSwitch' || 'AideaCheckbox' || 'AideaSegmentedControl' || 'AideaChoiceGroup', 'disabled') =>
      'onChanged',
    ('AideaIconButton' || 'AideaChip' || 'AideaRadio' || 'AideaFloatingToolbar', 'disabled') => 'onPressed',
    ('AideaProgressBar', 'progress') => 'value',
    ('AideaGlassSurface', 'nested') => 'child',
    ('AideaColors', 'palette') => 'swatches',
    ('AideaSpacing', 'token') => 'spacing / radii / metrics',
    ('AideaTypography', 'style') => 'typography',
    _ => p.name,
  };

  String description(_Param p, _Values values) {
    final field = argument(p);
    if (field == 'onPressed' || field == 'onChanged') return 'callback?  ·  null 时禁用';
    if (const {'leading', 'trailing', 'child', 'action', 'dock', 'sidebar', 'inspector'}.contains(field)) {
      return 'Widget?';
    }
    if (field == 'starters') return 'List<AideaStarter>';
    if (field == 'attachments' || field == 'prompts') return 'List<String>';
    if (field == 'error' || field == 'quote' || field == 'thinking' && api != 'AideaComposer') {
      return 'String?';
    }
    final v = p.read(values);
    if (v is bool) return 'bool  ·  ${field == 'enabled' ? !v : v}';
    return p.options.map(_name).join('   /   ');
  }

  bool matches(String text) => '$title $api $aliases'.toLowerCase().contains(text.trim().toLowerCase());
}

const _disabled = _Param('disabled', '禁用', [false, true]);
const _selected = _Param('selected', '选中', [false, true]);
const _size = _Param('size', '尺寸', AideaSize.values);
const _provider = _Param('provider', '厂商', AideaProvider.values);
const _icon = _Param('leading', '前置图标', [true, false]);
const _progress = _Param('progress', '进度', [.6, .25, 1.0]);
const _status = _Param('status', '任务状态', AideaTaskStatus.values);
const _danger = _Param('danger', '危险操作', [false, true]);
const _style = _Param('style', '样式', AideaSegmentStyle.values);
const _role = _Param('role', '角色', AideaButtonRole.values);
const _loading = _Param('loading', '加载中', [false, true]);
const _expanded = _Param('expanded', '铺满宽度', [false, true]);
const _tier = _Param('tier', '材质', [AideaGlassTier.regular, AideaGlassTier.clear, AideaGlassTier.thick]);
const _nested = _Param('nested', '嵌套玻璃', [false, true]);
const _grouped = _Param('grouped', '分组', [true, false]);
const _error = _Param('error', '错误提示', [false, true]);
const _index = _Param('value', '当前选项', [0, 1, 2]);
const _segments = {0: '全部', 1: '进行中', 2: '已完成'};
const _segmentsCode = "{0: '全部', 1: '进行中', 2: '已完成'}";
const _groupStyle = _Param('style', '排列', AideaButtonGroupStyle.values);
const _vertical = _Param('direction', '方向', Axis.values);
const _equal = _Param('equalWidth', '等宽', [false, true]);
const _iconStyle = _Param('style', '样式', AideaIconButtonStyle.values);
const _checkValue = _Param('value', '开启', [true, false]);
const _count = _Param('count', '数量', [3, 12, 99]);
const _keycap = _Param('keys', '快捷键', ['⌘K', 'Ctrl K', 'Esc']);
const _result = _Param('status', '状态', AideaStatus.values);
const _trailing = _Param('trailing', '后置图标', [false, true]);
const _codeField = _Param('verification', '验证码', [false, true]);
const _secret = _Param('obscureText', '密码', [false, true]);

String _name(Object value) => switch (value) {
  AideaSendMode.enter => 'Enter',
  AideaSendMode.modifierEnter => '⌘/Ctrl+Enter',
  AideaTaskStatus s => s.label,
  AideaProvider p => p.label,
  Enum e => e.name,
  bool v => v ? '开' : '关',
  _ => value.toString(),
};
String _callback(bool disabled) => disabled ? 'null' : '() {}';
void _notice(BuildContext context, String text) => AideaHudOverlay.of(context).show(text);

final _catalog = <String, List<_Demo>>{
  '设计基础': _foundations,
  '布局框架': _layout,
  '基础控件': _controls,
  '弹层与反馈': _overlays,
  'Personal Agent': _agent,
  '对话与设置': _personal,
};

final _controls = [
  _Demo(
    '按钮',
    'AideaButton',
    Icons.smart_button_outlined,
    [_role, _size, _icon, _trailing, _loading, _disabled, _expanded],
    (context, a) {
      final role = a.get(_role),
          size = a.get(_size),
          loading = a.get(_loading),
          disabled = a.get(_disabled),
          expanded = a.get(_expanded),
          icon = a.get(_icon),
          trailing = a.get(_trailing);
      final label = role == AideaButtonRole.danger ? '删除对话' : '新建对话';
      final symbol = role == AideaButtonRole.danger ? Icons.delete_outline : Icons.add_rounded;
      return (
        view: AideaButton(
          label,
          onPressed: () => _notice(context, label),
          role: role,
          size: size,
          leading: icon ? Icon(symbol) : null,
          trailing: trailing ? const Icon(Icons.arrow_forward_rounded) : null,
          disabled: disabled,
          loading: loading,
          expanded: expanded,
        ),
        code: [
          'AideaButton(',
          "  '$label',",
          '  role: AideaButtonRole.${role.name},',
          '  size: AideaSize.${size.name},',
          if (icon)
            "  leading: const Icon(Icons.${role == AideaButtonRole.danger ? 'delete_outline' : 'add_rounded'}),",
          if (trailing) '  trailing: const Icon(Icons.arrow_forward_rounded),',
          '  loading: $loading,',
          '  disabled: $disabled,',
          '  expanded: $expanded,',
          '  onPressed: () {},',
          ')',
        ].join('\n'),
      );
    },
    aliases: 'button primary danger',
  ),
  _Demo('图标按钮', 'AideaIconButton', Icons.add_circle_outline, [_iconStyle, _size, _selected, _disabled], (
    context,
    a,
  ) {
    final style = a.get(_iconStyle),
        active = a.get(_selected),
        size = a.get(_size),
        disabled = a.get(_disabled);
    final close = style == AideaIconButtonStyle.close;
    final title = close ? '关闭' : '收藏';
    return (
      view: AideaIconButton(
        close ? Icons.close_rounded : Icons.star_outline_rounded,
        tooltip: title,
        onPressed: disabled ? null : () => a.set(_selected, !active),
        style: style,
        active: active,
        size: size,
      ),
      code:
          """AideaIconButton(
  Icons.${close ? 'close_rounded' : 'star_outline_rounded'},
  tooltip: '$title',
  style: AideaIconButtonStyle.${style.name},
  active: $active,
  size: AideaSize.${size.name},
  onPressed: ${_callback(disabled)},
)""",
    );
  }),
  _Demo('按钮组', 'AideaButtonGroup', Icons.view_week_outlined, [_groupStyle, _vertical, _equal], (context, a) {
    final style = a.get(_groupStyle), axis = a.get(_vertical), equal = a.get(_equal);
    return (
      view: AideaButtonGroup(
        style: style,
        direction: axis,
        equalWidth: equal,
        children: [
          for (final label in ['编辑', '分享']) AideaButton(label, onPressed: () => _notice(context, label)),
        ],
      ),
      code:
          """AideaButtonGroup(
  style: AideaButtonGroupStyle.${style.name},
  direction: Axis.${axis.name},
  equalWidth: $equal,
  children: [
    AideaButton('编辑', onPressed: () {}),
    AideaButton('分享', onPressed: () {}),
  ],
)""",
    );
  }),
  _Demo(
    '按钮列表',
    'AideaButtonList',
    Icons.format_list_bulleted_rounded,
    [_grouped, _selected, _danger, _checkValue],
    (context, a) {
      final grouped = a.get(_grouped),
          selected = a.get(_selected),
          danger = a.get(_danger),
          value = a.get(_checkValue);
      return (
        view: AideaButtonList(
          grouped: grouped,
          items: [
            AideaButtonListItem(
              'Claude',
              leading: const AideaProviderMark(AideaProvider.claude),
              subtitle: '默认模型',
              value: 'Sonnet 5.5',
              checked: selected,
              selected: selected,
              onPressed: () => a.set(_selected, !selected),
            ),
            AideaButtonListItem(
              '消息提醒',
              leading: const Icon(Icons.notifications_none),
              trailing: AideaSwitch(value: value, onChanged: (v) => a.set(_checkValue, v)),
            ),
            AideaButtonListItem(
              '清空记录',
              danger: danger,
              leading: const Icon(Icons.delete_outline),
              chevron: true,
              onPressed: () => _notice(context, '清空记录'),
            ),
          ],
        ),
        code:
            """AideaButtonList(
  grouped: $grouped,
  items: [
    AideaButtonListItem('Claude', subtitle: '默认模型', value:'Sonnet 5.5',
      leading: const AideaProviderMark(AideaProvider.claude),
      checked: $selected, selected: $selected, onPressed: () {}),
    AideaButtonListItem('消息提醒', leading: const Icon(Icons.notifications_none),
      trailing: AideaSwitch(value: $value, onChanged: (v) {})),
    AideaButtonListItem('清空记录', danger: $danger,
      leading: const Icon(Icons.delete_outline), chevron: true, onPressed: () {}),
  ],
)""",
      );
    },
    aliases: 'AideaButtonListItem 设置',
  ),
  _Demo('分段控制', 'AideaSegmentedControl', Icons.view_carousel_outlined, [_style, _size, _index, _disabled], (
    context,
    a,
  ) {
    final style = a.get(_style), size = a.get(_size), index = a.get(_index), disabled = a.get(_disabled);
    return (
      view: AideaSegmentedControl<int>(
        items: _segments,
        value: index,
        onChanged: disabled ? null : (i) => a.set(_index, i),
        style: style,
        size: size,
      ),
      code:
          '''AideaSegmentedControl<int>(
  items: $_segmentsCode,
  value: $index,
  style: AideaSegmentStyle.${style.name},
  size: AideaSize.${size.name},
  onChanged: ${disabled ? 'null' : '(i) {}'},
)''',
    );
  }),
  _Demo('输入框', 'AideaTextField', Icons.text_fields_rounded, [_error, _disabled, _icon, _secret, _codeField], (
    context,
    a,
  ) {
    final error = a.get(_error),
        enabled = !a.get(_disabled),
        icon = a.get(_icon),
        verification = a.get(_codeField),
        secret = !verification && a.get(_secret);
    final hint = verification
        ? '验证码'
        : secret
        ? '输入密码'
        : '搜索对话';
    final glyph = verification
        ? 'sms_outlined'
        : secret
        ? 'key_rounded'
        : 'search_rounded';
    return (
      view: AideaTextField(
        key: ValueKey(hint),
        placeholder: hint,
        enabled: enabled,
        obscureText: secret,
        revealable: secret,
        clearable: !secret && !verification,
        error: error ? '请输入有效内容' : null,
        leading: icon
            ? Icon(
                verification
                    ? Icons.sms_outlined
                    : secret
                    ? Icons.key_rounded
                    : Icons.search_rounded,
              )
            : null,
        trailing: verification
            ? const _CodeRequest()
            : secret
            ? null
            : const AideaKeycap('⌘K'),
      ),
      code:
          """AideaTextField(
  placeholder: '$hint', enabled: $enabled,
  obscureText: $secret, revealable: $secret, clearable: ${!secret && !verification},
  leading: ${icon ? 'const Icon(Icons.$glyph)' : 'null'},
  trailing: ${verification
              ? "AideaButton('获取验证码', size: AideaSize.small, onPressed: () {})"
              : secret
              ? 'null'
              : "const AideaKeycap('⌘K')"},
  error: ${error ? "'请输入有效内容'" : 'null'},
)""",
    );
  }, aliases: '搜索 密码'),
  for (final (title, api, icon) in [
    ('开关', 'AideaSwitch', Icons.toggle_on_outlined),
    ('复选框', 'AideaCheckbox', Icons.check_circle_outline),
    ('单选框', 'AideaRadio', Icons.radio_button_checked),
    ('标签', 'AideaChip', Icons.sell_outlined),
  ])
    _Demo(title, api, icon, [_checkValue, _disabled], (context, a) {
      final v = a.get(_checkValue), disabled = a.get(_disabled);
      void toggle(bool next) => a.set(_checkValue, next);
      final callback = disabled ? null : () => toggle(!v);
      final view = switch (api) {
        'AideaSwitch' => AideaSwitch(value: v, onChanged: disabled ? null : toggle),
        'AideaCheckbox' => AideaCheckbox(value: v, onChanged: disabled ? null : toggle),
        'AideaRadio' => AideaRadio(selected: v, onPressed: disabled ? null : () => toggle(true)),
        _ => AideaChip('深度思考', selected: v, onPressed: callback),
      };
      final code = switch (api) {
        'AideaRadio' => 'AideaRadio(selected: $v, onPressed: ${_callback(disabled)})',
        'AideaChip' => "AideaChip('深度思考', selected: $v, onPressed: ${_callback(disabled)})",
        _ => '$api(value: $v, onChanged: ${disabled ? 'null' : '(value) {}'})',
      };
      final example = switch (api) {
        'AideaChip' => view,
        'AideaRadio' => AideaGroupedSurface(
          children: [
            AideaButtonListItem('跟随系统', trailing: view, disabled: disabled, onPressed: () => toggle(true)),
            AideaButtonListItem(
              '简体中文',
              trailing: AideaRadio(selected: !v, onPressed: disabled ? null : () => toggle(false)),
              disabled: disabled,
              onPressed: () => toggle(false),
            ),
          ],
        ),
        _ => AideaGroupedSurface(
          children: [
            AideaButtonListItem(
              api == 'AideaSwitch' ? '任务完成时通知' : '保留对话记录',
              trailing: view,
              disabled: disabled,
              onPressed: callback,
            ),
          ],
        ),
      };
      return (view: example, code: code);
    }),
  _Demo('选项组', 'AideaChoiceGroup', Icons.grid_view_outlined, [_index, _disabled], (context, a) {
    final index = a.get(_index), disabled = a.get(_disabled);
    return (
      view: AideaChoiceGroup<int>(
        items: _segments,
        value: index,
        onChanged: disabled ? null : (i) => a.set(_index, i),
      ),
      code:
          '''AideaChoiceGroup<int>(
  items: $_segmentsCode,
  value: $index,
  onChanged: ${disabled ? 'null' : '(i) {}'},
)''',
    );
  }),
  _Demo('徽章与计数', 'AideaBadge', Icons.looks_3_outlined, [_count, _keycap], (context, a) {
    final n = a.get(_count), key = a.get(_keycap);
    return (
      view: AideaGroupedSurface(
        children: [
          AideaButtonListItem('任务', leading: const Icon(Icons.checklist_rounded), trailing: AideaBadge('$n')),
          AideaButtonListItem('最近对话', leading: const Icon(Icons.forum_outlined), trailing: AideaCountPill(n)),
          AideaButtonListItem('搜索', leading: const Icon(Icons.search), trailing: AideaKeycap(key)),
        ],
      ),
      code:
          """Wrap(
  spacing: AideaSpacing.s4,
  children: [AideaBadge('$n'), AideaCountPill($n), AideaKeycap('$key')],
)""",
    );
  }, aliases: 'AideaCountPill AideaKeycap 快捷键'),
  _Demo('状态标记', 'AideaStatusBadge', Icons.circle_outlined, [_result], (context, a) {
    final s = a.get(_result), label = ['已连接', '失败', '等待中', '未启用'][s.index];
    return (
      view: AideaGroupedSurface(
        children: [AideaButtonListItem('对话服务', trailing: AideaStatusBadge(label, status: s))],
      ),
      code: "AideaStatusBadge('$label', status: AideaStatus.${s.name})",
    );
  }),
  _Demo('进度', 'AideaProgressBar', Icons.donut_large, [_progress], (context, a) {
    final p = a.get(_progress);
    return (
      view: Row(
        spacing: 12,
        children: [
          AideaProgressRing(value: p),
          Expanded(child: AideaProgressBar(value: p)),
        ],
      ),
      code:
          '''Row(
  spacing: AideaSpacing.s3,
  children: [
    AideaProgressRing(value: $p),
    Expanded(child: AideaProgressBar(value: $p)),
  ],
)''',
    );
  }, aliases: 'AideaProgressRing 进度环'),
];

class _CodeRequest extends StatefulWidget {
  const _CodeRequest();
  @override
  State<_CodeRequest> createState() => _CodeRequestState();
}

class _CodeRequestState extends State<_CodeRequest> {
  Timer? timer;
  int remaining = 0;
  void start() {
    setState(() => remaining = 60);
    timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      setState(() => remaining--);
      if (remaining == 0) timer.cancel();
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AideaButton(
    remaining == 0 ? '获取验证码' : '${remaining}s',
    size: AideaSize.small,
    role: AideaButtonRole.text,
    onPressed: remaining == 0 ? start : null,
  );
}
