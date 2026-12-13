part of 'gallery.dart';

const _warning = _Param('warning', '警告', [false, true]);
const _checked = _Param('checked', '勾选', [true, false]);
const _action = _Param('action', '操作按钮', [false, true]);
const _header = _Param('title', '标题', ['模型', '设置']);

final _overlays = [
  _Demo('抽屉', 'AideaSheet', Icons.vertical_align_bottom, [_header], (context, a) {
    final title = a.get(_header);
    return (
      view: AideaButton(
        '打开$title',
        onPressed: () => showAideaSheet<void>(
          context,
          title: title,
          builder: (context) => AideaButtonList(
            items: [
              for (final p in AideaProvider.values.take(4))
                AideaButtonListItem(
                  p.label,
                  leading: AideaProviderMark(p),
                  onPressed: () => Navigator.pop(context),
                  checked: p == AideaProvider.claude,
                ),
            ],
          ),
        ),
      ),
      code:
          "showAideaSheet<void>(context,\n  title: '$title',\n  builder: (context) => const Text('选择模型'),\n)",
    );
  }, aliases: '模态 sheet'),
  _Demo('确认弹窗', 'AideaDialog', Icons.chat_bubble_outline, [_danger], (context, a) {
    final danger = a.get(_danger), action = danger ? '删除' : '归档';
    final title = '$action这段对话？', message = danger ? '删除后无法恢复。' : '稍后可以在归档中找到。';
    return (
      view: AideaButton(
        '打开弹窗',
        onPressed: () async {
          final result = await showAideaDialog(
            context,
            title: title,
            message: message,
            confirm: action,
            danger: danger,
          );
          if (context.mounted && result == true) _notice(context, '已$action');
        },
      ),
      code:
          """showAideaDialog(context,
  title: '$title',
  message: '$message',
  confirm: '$action',
  danger: $danger,
)""",
    );
  }),
  _Demo('菜单', 'AideaMenu', Icons.more_horiz_rounded, [_checked, _danger], (context, a) {
    final checked = a.get(_checked), danger = a.get(_danger);
    return (
      view: Builder(
        builder: (anchor) => AideaButton(
          '操作',
          trailing: const Icon(Icons.expand_more),
          onPressed: () async {
            final v = await showAideaMenu<String>(
              anchor,
              items: [
                const AideaMenuEntry.header('对话'),
                AideaMenuEntry('置顶', value: 'pin', icon: Icons.push_pin_outlined, checked: checked),
                const AideaMenuEntry('复制', value: 'copy', icon: Icons.copy_rounded, shortcut: '⌘C'),
                const AideaMenuEntry.divider(),
                AideaMenuEntry('删除', value: 'delete', icon: Icons.delete_outline, danger: danger),
              ],
            );
            if (!anchor.mounted || v == null) return;
            if (v == 'pin') {
              a.set(_checked, !checked);
            } else {
              _notice(context, v == 'copy' ? '选择了复制' : '选择了删除');
            }
          },
        ),
      ),
      code:
          """showAideaMenu<String>(context, items: [
  const AideaMenuEntry.header('对话'),
  const AideaMenuEntry('置顶', value: 'pin', checked: $checked),
  const AideaMenuEntry('复制', value: 'copy', shortcut: '⌘C'),
  const AideaMenuEntry.divider(),
  const AideaMenuEntry('删除', value: 'delete', danger: $danger),
])""",
    );
  }),
  _Demo('浮层', 'AideaPopover', Icons.picture_in_picture_outlined, [_provider], (context, a) {
    final p = a.get(_provider);
    return (
      view: Builder(
        builder: (anchor) => AideaButton(
          '查看厂商',
          onPressed: () => showAideaPopover<void>(
            anchor,
            builder: (_) => AideaButtonListItem(p.label, leading: AideaProviderMark(p), checked: true),
          ),
        ),
      ),
      code:
          """showAideaPopover<void>(context,
  builder: (_) => const AideaButtonListItem('${p.label}',
    leading: AideaProviderMark(AideaProvider.${p.name}), checked: true),
)""",
    );
  }),
  _Demo('浮动提示', 'AideaHud', Icons.notifications_none_rounded, [_warning, _action], (context, a) {
    final warn = a.get(_warning), action = a.get(_action), label = warn ? '网络不可用' : '已保存';
    return (
      view: AideaButton(
        '显示提示',
        onPressed: () {
          final hud = AideaHudOverlay.of(context);
          hud.show(
            label,
            warning: warn,
            action: action
                ? AideaButton(
                    '知道了',
                    role: AideaButtonRole.text,
                    size: AideaSize.small,
                    onPressed: hud.dismiss,
                  )
                : null,
          );
        },
      ),
      code:
          """AideaHudOverlay.of(context).show(
  '$label', warning: $warn,
  action: ${action ? "AideaButton('知道了', onPressed: AideaHudOverlay.of(context).dismiss)" : "null"},
)""",
    );
  }, aliases: 'AideaHudOverlay AideaHudController'),
];
