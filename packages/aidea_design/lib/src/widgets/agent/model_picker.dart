import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../controls/buttons.dart';

import '../../foundation/action.dart';
import '../../foundation/provider_mark.dart';
import '../../theme/aidea_theme.dart';
import '../../tokens/metrics.dart';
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
    // Phones open the prototype's full `models` sheet; wider screens anchor
    // the same panel as a popover.
    void show() => context.aidea.touch && MediaQuery.sizeOf(context).width < 640
        ? showAideaSheet<void>(
            context,
            title: '模型',
            fullScreen: true,
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 20),
            builder: (_) => _PickerMenu(this, phone: true),
          )
        : showAideaPopover<void>(context, width: 380, builder: (_) => _PickerMenu(this));
    if (triggerLabel != null) return AideaButton(triggerLabel!, size: AideaSize.small, onPressed: show);
    return AideaModelPickerPill(provider: model.provider, model: model.name, onPressed: show);
  }
}

class _PickerMenu extends StatefulWidget {
  const _PickerMenu(this.picker, {this.phone = false});
  final AideaModelPicker picker;
  final bool phone;
  @override
  State<_PickerMenu> createState() => _MenuState();
}

class _MenuState extends State<_PickerMenu> {
  final focus = FocusNode();
  final search = TextEditingController();
  bool closing = false;
  final highlightedKey = GlobalKey();
  late final current = widget.picker.model;
  late final level = current.nearest(widget.picker.level);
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
          constraints: const BoxConstraints(minHeight: 52),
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
                        style: t.typography.caption.copyWith(color: t.colors.labelTertiary),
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
    final phone = widget.phone;
    final hintStyle = t.typography.caption.copyWith(color: t.colors.labelTertiary);
    final thinking = Container(
      padding: const EdgeInsets.fromLTRB(14, 9, 14, 10),
      decoration: BoxDecoration(
        border: Border(
          top: phone ? BorderSide.none : BorderSide(color: t.colors.separator, width: .5),
          bottom: phone ? BorderSide(color: t.colors.separator, width: .5) : BorderSide.none,
        ),
      ),
      child: Row(
        spacing: 6,
        children: [
          Icon(LucideIcons.gauge, size: 14, color: t.colors.labelTertiary),
          Expanded(
            child: Text(
              current.id.isEmpty
                  ? '请先选择模型'
                  : '${current.name} · $description${count > 1 ? ' · 在输入栏调整思考级别' : ''}',
              style: hintStyle,
            ),
          ),
        ],
      ),
    );
    final list = MouseRegion(
      // A popover opening beneath a stationary cursor is not navigation.
      onHover: pointerMoved ? null : (_) => setState(() => pointerMoved = true),
      child: SingleChildScrollView(
        primary: false,
        child: Column(
          children: [
            if (results.isEmpty)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  spacing: 12,
                  children: [
                    Icon(LucideIcons.search, color: t.colors.labelTertiary),
                    Text('没有匹配的模型', style: hintStyle),
                  ],
                ),
              ),
            for (final (i, m) in results.indexed) ...[
              if (i == 0 || results[i - 1].byok != m.byok || results[i - 1].group != m.group)
                Padding(
                  padding: EdgeInsets.fromLTRB(10, t.touch ? 12 : 10, 10, t.touch ? 6 : 4),
                  child: Row(
                    spacing: 8,
                    children: [
                      Expanded(
                        child: Text(
                          m.group,
                          style: hintStyle.copyWith(fontWeight: FontWeight.w600),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Text(m.byok ? '自有 Key' : '智慧果', style: hintStyle),
                    ],
                  ),
                ),
              row(i, m),
            ],
          ],
        ),
      ),
    );
    final field = AideaTextField(
      controller: search,
      focusNode: focus,
      placeholder: '搜索模型或服务商',
      leading: const Icon(LucideIcons.search),
      clearable: true,
      translucent: true,
      onChanged: (s) {
        final empty = s.trim().isEmpty;
        results = empty ? all : filtered(s);
        highlight(empty ? null : 0);
      },
      onSubmitted: (_) => submit(),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: phone ? 0 : 8,
      children: [
        if (phone) ...[
          Padding(padding: const EdgeInsets.fromLTRB(10, 10, 10, 4), child: field),
          thinking,
          const SizedBox(height: 4),
          Expanded(
            child: Padding(padding: const EdgeInsets.fromLTRB(6, 0, 6, 6), child: list),
          ),
        ] else ...[
          field,
          ConstrainedBox(
            // Keep both footer actions inside the 500 px popover.
            constraints: BoxConstraints(maxHeight: t.touch ? 260 : 300),
            child: list,
          ),
          thinking,
        ],
        Padding(
          padding: phone ? const EdgeInsets.fromLTRB(10, 2, 10, 10) : const EdgeInsets.only(right: 12),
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
