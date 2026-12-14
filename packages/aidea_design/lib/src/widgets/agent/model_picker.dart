import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../controls/buttons.dart';

import '../../foundation/action.dart';
import '../../foundation/provider_mark.dart';
import '../../theme/aidea_theme.dart';
import '../controls/selection.dart';
import '../controls/text_field.dart';
import '../overlays/presentation.dart';
import 'composer.dart';

enum AideaReasoning {
  off('关闭', 0),
  minimal('最少', .5),
  low('低', 1),
  auto('自动', 1.5),
  medium('中', 2),
  enabled('开启', 2),
  high('高', 3),
  always('始终开启', 2);

  const AideaReasoning(this.label, this.weight);
  final String label;
  final double weight;
}

class AideaModelOption {
  const AideaModelOption(
    this.id,
    this.name,
    this.provider, {
    this.byok = false,
    this.levels = const [],
    this.vendor,
    this.tag,
    this.contextWindow,
    this.vision = false,
    this.tools = true,
    this.isDefault = false,
  });
  final String id, name;
  final String? vendor, tag, contextWindow;
  final bool vision, tools, isDefault;
  String get group => vendor ?? provider.label;
  String get subtitle => [
    ?tag,
    ?contextWindow,
    if (vision) '看图',
    if (levels.isNotEmpty) levels.length == 1 ? '始终思考' : '可调思考',
    if (!tools) '无工具',
  ].join(' · ');
  final AideaProvider provider;
  final bool byok;
  final List<AideaReasoning> levels;
  AideaReasoning? nearest(AideaReasoning? requested) {
    if (levels.isEmpty) return null;
    if (levels.contains(requested)) return requested;
    final weight = requested?.weight ?? AideaReasoning.medium.weight;
    double distance(AideaReasoning x) => (x.weight - weight).abs();
    return levels.reduce((a, b) => distance(a) <= distance(b) ? a : b);
  }
}

typedef AideaModelSelection = ({AideaModelOption model, AideaReasoning? level});

class AideaModelPicker extends StatelessWidget {
  const AideaModelPicker({
    super.key,
    required this.models,
    required this.model,
    this.level,
    required this.onChanged,
    this.onManage,
    this.triggerLabel,
  });
  final List<AideaModelOption> models;
  final AideaModelOption model;
  final AideaReasoning? level;
  final ValueChanged<AideaModelSelection> onChanged;
  final VoidCallback? onManage;
  final String? triggerLabel;
  @override
  Widget build(BuildContext context) {
    void show() => showAideaPopover<void>(context, width: 380, builder: (_) => _PickerMenu(this));
    if (triggerLabel != null) return AideaButton(triggerLabel!, onPressed: show);
    final reasoning = model.nearest(level);
    return AideaModelPickerPill(
      provider: model.provider,
      model: model.name,
      thinking: reasoning == null || reasoning == AideaReasoning.off || model.levels.length == 1
          ? null
          : '思考 ${reasoning.label}',
      onPressed: show,
    );
  }
}

class _PickerMenu extends StatefulWidget {
  const _PickerMenu(this.picker);
  final AideaModelPicker picker;
  @override
  State<_PickerMenu> createState() => _MenuState();
}

class _MenuState extends State<_PickerMenu> {
  final focus = FocusNode();
  final search = TextEditingController();
  bool closing = false;
  final highlightedKey = GlobalKey();
  late final current = widget.picker.model;
  late var level = current.nearest(widget.picker.level);
  late List<AideaModelOption> results = filtered('');
  int highlighted = 0;

  // The same flattened order drives group headers, focus and submission,
  // including identically named models billed to different channels.
  List<AideaModelOption> filtered(String input) {
    final query = input.trim().toLowerCase();
    final groups = <({bool byok, String vendor}), List<AideaModelOption>>{};
    for (final m in widget.picker.models) {
      if ('${m.group} ${m.name} ${m.id}'.toLowerCase().contains(query)) {
        (groups[(byok: m.byok, vendor: m.group)] ??= []).add(m);
      }
    }
    return [
      for (final byok in [false, true])
        for (final g in groups.entries)
          if (g.key.byok == byok) ...g.value,
    ];
  }

  @override
  void initState() {
    super.initState();
    focus.onKeyEvent = (_, event) {
      if (event is KeyUpEvent || results.isEmpty) return KeyEventResult.ignored;
      // Leave composition keys to the input method until text is committed.
      if (!search.value.composing.isCollapsed) return KeyEventResult.ignored;
      final key = event.logicalKey;
      if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
        if (event is KeyDownEvent) choose(highlighted);
        return KeyEventResult.handled;
      }
      if (key != LogicalKeyboardKey.arrowDown && key != LogicalKeyboardKey.arrowUp) {
        return KeyEventResult.ignored;
      }
      highlight((highlighted + (key == LogicalKeyboardKey.arrowDown ? 1 : -1)) % results.length);
      return KeyEventResult.handled;
    };
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !context.aidea.touch) focus.requestFocus();
    });
  }

  @override
  void dispose() {
    search.dispose();
    focus.dispose();
    super.dispose();
  }

  void highlight(int index) {
    setState(() => highlighted = index);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = highlightedKey.currentContext;
      if (target != null) Scrollable.ensureVisible(target, alignment: .5);
    });
  }

  void choose(int index) {
    if (closing || index >= results.length) return;
    closing = true;
    final model = results[index];
    Navigator.pop(context);
    widget.picker.onChanged((model: model, level: model.nearest(level ?? widget.picker.level)));
  }

  Widget row(int index, AideaModelOption m) {
    final t = context.aidea;
    final selected = m.id == current.id && m.byok == current.byok && m.group == current.group;
    final active = index == highlighted;
    return Focus(
      canRequestFocus: false,
      onFocusChange: (focused) {
        if (focused) highlight(index);
      },
      child: AideaAction(
        selected: selected,
        onPressed: () => choose(index),
        radius: BorderRadius.circular(t.radii.row),
        child: Container(
          key: active ? highlightedKey : null,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          constraints: BoxConstraints(minHeight: t.touch ? 54 : 46),
          decoration: BoxDecoration(
            color: active ? t.colors.accentTint : null,
            borderRadius: BorderRadius.circular(t.radii.row),
          ),
          child: Row(
            spacing: 8,
            children: [
              AideaProviderMark(m.provider),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(m.name, style: t.typography.control, overflow: TextOverflow.ellipsis),
                        ),
                        if (m.isDefault)
                          Container(
                            margin: const EdgeInsets.only(left: 6),
                            padding: const EdgeInsets.symmetric(horizontal: 5),
                            decoration: BoxDecoration(color: t.colors.accentTint, borderRadius: t.radii.pill),
                            child: Text(
                              '默认',
                              style: t.typography.caption.copyWith(color: t.colors.accentInk),
                            ),
                          ),
                      ],
                    ),
                    if (m.subtitle.isNotEmpty)
                      Text(
                        m.subtitle,
                        style: t.typography.caption,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ),
              ),
              if (selected) Icon(Icons.check, color: t.colors.accentInk),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.aidea;
    final count = current.levels.length;
    final description = switch (count) {
      0 => '该模型不支持思考',
      1 => '该模型始终思考',
      _ => '支持 $count 档',
    };
    final thinking = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Row(
          spacing: 8,
          children: [
            Text('思考级别', style: t.typography.control),
            Expanded(
              child: Text(
                '${current.name} · $description',
                style: t.typography.caption,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.end,
              ),
            ),
          ],
        ),
        if (count < 2)
          Center(child: Text(level?.label ?? '不支持', style: t.typography.caption))
        else
          AideaSegmentedControl(
            items: {for (final l in current.levels) l: l.label},
            value: level!,
            expanded: true,
            style: AideaSegmentStyle.flat,
            onChanged: (v) {
              setState(() => level = v);
              widget.picker.onChanged((model: current, level: v));
            },
          ),
      ],
    );
    final phone = t.touch && MediaQuery.sizeOf(context).width < 640;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        AideaTextField(
          controller: search,
          focusNode: focus,
          placeholder: '搜索模型或服务商',
          leading: const Icon(Icons.search),
          clearable: true,
          onChanged: (s) {
            results = filtered(s);
            highlight(0);
          },
          onSubmitted: (_) => choose(highlighted),
        ),
        if (phone) thinking,
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 330),
          child: SingleChildScrollView(
            primary: false,
            child: Column(
              children: [
                if (results.isEmpty) Text('没有匹配的模型', style: t.typography.caption),
                for (final (i, m) in results.indexed) ...[
                  if (i == 0 || results[i - 1].byok != m.byok || results[i - 1].group != m.group)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 10, 10, 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              m.group,
                              style: t.typography.caption,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Text(m.byok ? '自有 Key · BYOK' : 'AIdea · 智慧果', style: t.typography.caption),
                        ],
                      ),
                    ),
                  row(i, m),
                ],
              ],
            ),
          ),
        ),
        const Divider(height: 1),
        if (!phone) thinking,
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: AideaButton(
                '管理模型与服务商',
                leading: const Icon(Icons.settings_outlined),
                role: AideaButtonRole.text,
                onPressed: widget.picker.onManage == null
                    ? null
                    : () {
                        Navigator.pop(context);
                        widget.picker.onManage!();
                      },
              ),
            ),
            Text('${widget.picker.models.length} 个可用', style: t.typography.caption),
          ],
        ),
      ],
    );
  }
}
