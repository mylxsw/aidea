import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../controls/buttons.dart';

import '../../foundation/action.dart';
import '../../foundation/provider_mark.dart';
import '../../theme/aidea_theme.dart';
import '../../tokens/metrics.dart';
import '../controls/selection.dart';
import '../controls/text_field.dart';
import '../overlays/presentation.dart';
import 'composer.dart';
import '../../../reasoning.dart';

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
  AideaReasoning? nearest(AideaReasoning? requested) => levels.nearest(requested);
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
  late final all = filtered('');
  late final currentIndex = all.indexWhere(isCurrent);
  late List<AideaModelOption> results = all;
  // Only an explicit search or navigation creates a candidate to submit.
  int? highlighted;
  bool pointerMoved = false;

  bool isCurrent(AideaModelOption m) =>
      current.id.isNotEmpty &&
      m.byok == current.byok &&
      m.provider == current.provider &&
      m.group == current.group &&
      m.id == current.id;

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
        if (event is KeyDownEvent) submit();
        return KeyEventResult.handled;
      }
      if (key != LogicalKeyboardKey.arrowDown && key != LogicalKeyboardKey.arrowUp) {
        return KeyEventResult.ignored;
      }
      final down = key == LogicalKeyboardKey.arrowDown;
      final from = highlighted ?? currentIndex;
      if (from < 0) {
        highlight(down ? 0 : results.length - 1);
      } else {
        highlight((from + (down ? 1 : -1)) % results.length);
      }
      return KeyEventResult.handled;
    };
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!context.aidea.touch) focus.requestFocus();
      revealHighlight();
    });
  }

  @override
  void dispose() {
    search.dispose();
    focus.dispose();
    super.dispose();
  }

  void revealHighlight() {
    final target = highlightedKey.currentContext;
    if (target != null) Scrollable.ensureVisible(target, alignment: .5);
  }

  void highlight(int? index) {
    setState(() => highlighted = index);
    WidgetsBinding.instance.addPostFrameCallback((_) => revealHighlight());
  }

  void submit() {
    if (results.isEmpty || !search.value.composing.isCollapsed) return;
    final index = highlighted;
    choose(index == null ? null : results[index]);
  }

  void choose(AideaModelOption? model) {
    if (closing) return;
    closing = true;
    Navigator.pop(context);
    if (model == null) return;
    widget.picker.onChanged((model: model, level: model.nearest(level)));
  }

  Widget row(int index, AideaModelOption m) {
    final t = context.aidea;
    final selected = isCurrent(m);
    final active = index == (highlighted ?? currentIndex);
    return Focus(
      canRequestFocus: false,
      onFocusChange: (focused) {
        if (focused) highlight(index);
      },
      child: AideaAction(
        selected: selected,
        onPressed: () => choose(m),
        radius: BorderRadius.circular(12),
        hoverColor: active || !pointerMoved ? Colors.transparent : t.colors.glassLens,
        child: Container(
          key: active ? highlightedKey : null,
          padding: EdgeInsets.symmetric(horizontal: 10, vertical: t.touch ? 10 : 7),
          constraints: BoxConstraints(minHeight: t.touch ? 64 : 52),
          decoration: BoxDecoration(
            color: active ? t.colors.glassLens : null,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            spacing: 10,
            children: [
              AideaProviderMark(m.provider, size: 28),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            m.name,
                            maxLines: 1,
                            style: t.typography.control,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (m.isDefault)
                          Container(
                            margin: const EdgeInsets.only(left: 6),
                            padding: const EdgeInsets.symmetric(horizontal: 5),
                            decoration: BoxDecoration(
                              color: t.colors.fill,
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(
                              '默认',
                              style: t.typography.caption.copyWith(
                                color: t.colors.labelSecondary,
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                              ),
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
              if (selected) Icon(LucideIcons.check, color: t.colors.accentInk),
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
    final empty = current.id.isEmpty;
    final thinking = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Row(
            spacing: 6,
            children: [
              Icon(LucideIcons.gauge, size: 14, color: t.colors.labelSecondary),
              Text(
                '思考级别',
                style: t.typography.control.copyWith(
                  fontSize: t.touch ? 13 : 12,
                  color: t.colors.labelSecondary,
                ),
              ),
              Expanded(
                child: Text(
                  empty ? '请先选择模型' : '${current.name} · $description',
                  maxLines: 1,
                  style: t.typography.caption,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                ),
              ),
            ],
          ),
          if (count < 2)
            AideaSegmentedControl(
              items: {
                0: empty
                    ? '未选择模型'
                    : count == 1
                    ? '始终开启'
                    : '不支持',
              },
              value: 0,
              expanded: true,
              style: AideaSegmentStyle.flat,
              onChanged: null,
            )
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
      ),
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
          leading: const Icon(LucideIcons.search),
          clearable: true,
          onChanged: (s) {
            final empty = s.trim().isEmpty;
            results = empty ? all : filtered(s);
            highlight(empty ? null : 0);
          },
          onSubmitted: (_) => submit(),
        ),
        if (phone) ...[thinking, const Divider(height: 1)],
        ConstrainedBox(
          // Keep both footer actions inside the 500 px popover.
          constraints: BoxConstraints(maxHeight: t.touch ? 260 : 300),
          // A popover opening beneath a stationary cursor is not navigation.
          child: MouseRegion(
            onHover: pointerMoved ? null : (_) => setState(() => pointerMoved = true),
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
        ),
        const Divider(height: 1),
        if (!phone) ...[thinking, const Divider(height: 1)],
        Padding(
          padding: const EdgeInsets.only(right: 12),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: AideaButton(
                  '管理模型与服务商',
                  size: AideaSize.small,
                  leading: const Icon(LucideIcons.settings),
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
        ),
      ],
    );
  }
}
