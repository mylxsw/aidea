import 'package:flutter/material.dart';

import '../../foundation/action.dart';
import '../../foundation/provider_mark.dart';
import '../../theme/aidea_theme.dart';
import '../controls/selection.dart';
import '../controls/text_field.dart';
import '../overlays/presentation.dart';
import 'composer.dart';

enum AideaReasoning {
  off('关'),
  minimal('最少'),
  low('低'),
  medium('中'),
  high('高'),
  always('始终思考');

  const AideaReasoning(this.label);
  final String label;
}

class AideaModelOption {
  const AideaModelOption(
    this.id,
    this.name,
    this.provider, {
    this.byok = false,
    this.levels = const [],
    this.vendor,
  });
  final String id, name;
  final String? vendor;
  final AideaProvider provider;
  final bool byok;
  final List<AideaReasoning> levels;
  AideaReasoning? nearest(AideaReasoning? requested) {
    if (levels.isEmpty) return null;
    if (requested == null || requested == AideaReasoning.always) return levels.first;
    int distance(AideaReasoning x) => (x.index - requested.index).abs();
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
  });
  final List<AideaModelOption> models;
  final AideaModelOption model;
  final AideaReasoning? level;
  final ValueChanged<AideaModelSelection> onChanged;
  @override
  Widget build(BuildContext context) => AideaModelPickerPill(
    provider: model.provider,
    model: model.name,
    thinking: model.nearest(level)?.label,
    onPressed: () => showAideaPopover<void>(context, width: 380, builder: (_) => _PickerMenu(this)),
  );
}

class _PickerMenu extends StatefulWidget {
  const _PickerMenu(this.picker);
  final AideaModelPicker picker;
  @override
  State<_PickerMenu> createState() => _MenuState();
}

class _MenuState extends State<_PickerMenu> {
  final focus = FocusNode();
  String query = '';
  late var current = widget.picker.model;
  late var level = current.nearest(widget.picker.level);
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !context.aidea.touch) focus.requestFocus();
    });
  }

  @override
  void dispose() {
    focus.dispose();
    super.dispose();
  }

  void select(AideaModelOption model, AideaReasoning? requested) {
    setState(() {
      current = model;
      level = model.nearest(requested);
    });
    widget.picker.onChanged((model: model, level: level));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.aidea;
    final groups = <({bool byok, String vendor}), List<AideaModelOption>>{};
    for (final m in widget.picker.models) {
      final vendor = m.vendor ?? m.provider.label;
      if ('$vendor ${m.name} ${m.id}'.toLowerCase().contains(query)) {
        (groups[(byok: m.byok, vendor: vendor)] ??= []).add(m);
      }
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        AideaTextField(
          focusNode: focus,
          placeholder: '搜索模型',
          leading: const Icon(Icons.search),
          clearable: true,
          onChanged: (s) => setState(() => query = s.trim().toLowerCase()),
          onSubmitted: (_) {
            if (groups.isNotEmpty) {
              select(groups.values.first.first, level);
              Navigator.pop(context);
            }
          },
        ),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 330),
          child: SingleChildScrollView(
            primary: false,
            child: Column(
              children: [
                if (groups.isEmpty) Text('没有匹配的模型', style: t.typography.caption),
                for (final byok in [false, true])
                  for (final group in groups.entries.where((g) => g.key.byok == byok)) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 10, 10, 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              group.key.vendor,
                              style: t.typography.caption,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Text(byok ? '自有 Key · BYOK' : 'AIdea · 智慧果', style: t.typography.caption),
                        ],
                      ),
                    ),
                    for (final m in group.value)
                      AideaAction(
                        selected: m.id == current.id,
                        onPressed: () => select(m, level),
                        radius: BorderRadius.circular(t.radii.row),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          constraints: BoxConstraints(minHeight: t.touch ? 48 : 36),
                          decoration: BoxDecoration(
                            color: m.id == current.id ? t.colors.accentTint : null,
                            borderRadius: BorderRadius.circular(t.radii.row),
                          ),
                          child: Row(
                            spacing: 8,
                            children: [
                              AideaProviderMark(m.provider),
                              Expanded(
                                child: Text(
                                  m.name,
                                  style: t.typography.body,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (m.id == current.id) Icon(Icons.check, color: t.colors.accentInk),
                            ],
                          ),
                        ),
                      ),
                  ],
              ],
            ),
          ),
        ),
        const Divider(height: 1),
        Row(
          children: [
            Text('思考级别', style: t.typography.control),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                current.name,
                style: t.typography.caption,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.end,
              ),
            ),
          ],
        ),
        if (current.levels.length < 2)
          Text(level?.label ?? '该模型不支持思考', style: t.typography.caption)
        else
          AideaSegmentedControl(
            items: {for (final l in current.levels) l: l.label},
            value: level!,
            expanded: true,
            style: AideaSegmentStyle.flat,
            onChanged: (v) => select(current, v),
          ),
      ],
    );
  }
}
