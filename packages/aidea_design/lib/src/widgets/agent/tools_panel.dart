import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../foundation/action.dart';
import '../../theme/aidea_theme.dart';
import '../../tokens/metrics.dart';
import '../controls/buttons.dart';
import '../controls/indicators.dart';
import '../controls/selection.dart';

/// One switchable tool in [AideaToolsPanel].
@immutable
class AideaToolOption {
  const AideaToolOption(
    this.id,
    this.name, {
    required this.description,
    required this.icon,
    this.enabled = true,
    this.confirms = false,
  });
  final String id, name, description;
  final IconData icon;
  final bool enabled;

  /// The tool asks before it runs. The panel marks it “需确认”.
  final bool confirms;
}

/// The composer's tool panel from the prototype's `toolsPanel`: one switch row
/// per tool, an approval note and a link to the tool settings. The same
/// content fills the desktop popover and the phone sheet.
class AideaToolsPanel extends StatelessWidget {
  const AideaToolsPanel({
    super.key,
    required this.tools,
    required this.onChanged,
    this.unavailable,
    this.onSettings,
  });
  final List<AideaToolOption> tools;
  final void Function(AideaToolOption tool, bool enabled) onChanged;

  /// Replaces the approval note with a warning and dims the rows, e.g. when
  /// the current model cannot call tools.
  final String? unavailable;
  final VoidCallback? onSettings;
  @override
  Widget build(BuildContext context) {
    final t = context.aidea, c = t.colors;
    final off = unavailable != null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Opacity(
          opacity: off ? .4 : 1,
          child: IgnorePointer(
            ignoring: off,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final tool in tools)
                  _ToolRow(tool, on: tool.enabled && !off, onChanged: (v) => onChanged(tool, v)),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          child: Text(
            unavailable ?? '标“需确认”的工具执行前会先问你',
            style: t.typography.caption.copyWith(
              fontSize: t.touch ? 13 : 11.5,
              height: 1.5,
              color: off ? c.caution : c.labelTertiary,
            ),
          ),
        ),
        if (onSettings != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: AideaButton(
                '工具与审批设置',
                size: AideaSize.small,
                role: AideaButtonRole.text,
                leading: const Icon(LucideIcons.settings),
                onPressed: onSettings,
              ),
            ),
          ),
      ],
    );
  }
}

class _ToolRow extends StatelessWidget {
  const _ToolRow(this.tool, {required this.on, required this.onChanged});
  final AideaToolOption tool;
  final bool on;
  final ValueChanged<bool> onChanged;
  @override
  Widget build(BuildContext context) {
    final t = context.aidea, c = t.colors;
    final radius = BorderRadius.circular(12);
    // The whole row is the switch, as in the prototype's `role="switch"` row.
    return Semantics(
      toggled: on,
      child: AideaAction(
        scale: false,
        radius: radius,
        label: [tool.name, if (tool.confirms) '需确认', tool.description].join('，'),
        hoverColor: c.glassLens,
        onPressed: () => onChanged(!on),
        child: Container(
          constraints: BoxConstraints(minHeight: t.touch ? 52 : 0),
          padding: EdgeInsets.symmetric(horizontal: 10, vertical: t.touch ? 10 : 8),
          child: Row(
            spacing: 11,
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(color: c.fillSecondary, borderRadius: BorderRadius.circular(9)),
                child: Icon(tool.icon, size: t.metrics.smallIcon, color: c.label),
              ),
              Expanded(
                child: ExcludeSemantics(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        spacing: 6,
                        children: [
                          Flexible(
                            child: Text(
                              tool.name,
                              style: t.typography.control,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (tool.confirms) const AideaBadge('需确认', subtle: true),
                        ],
                      ),
                      Text(
                        tool.description,
                        style: t.typography.caption.copyWith(
                          fontSize: t.touch ? 13 : 11.5,
                          color: c.labelTertiary,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ),
              ExcludeSemantics(
                child: IgnorePointer(
                  child: AideaSwitch(value: on, onChanged: (_) {}),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
