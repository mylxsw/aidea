import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../theme/aidea_theme.dart';
import '../../tokens/metrics.dart';
import '../../foundation/provider_mark.dart';
import '../controls/buttons.dart';
import '../controls/selection.dart';
import '../controls/text_field.dart';
import '../surface/materials.dart';

enum AideaConnection {
  missing('未配置'),
  connected('已连接'),
  checking('检测中'),
  failed('异常');

  const AideaConnection(this.label);
  final String label;
}

class _Connection extends StatelessWidget {
  const _Connection(this.status, this.test);
  final AideaConnection status;
  final VoidCallback? test;
  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Wrap(
      spacing: 10,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 5,
          children: [
            Icon(
              LucideIcons.circle,
              size: 7,
              color: switch (status) {
                AideaConnection.missing => c.labelTertiary,
                AideaConnection.connected => c.positive,
                AideaConnection.checking => c.caution,
                AideaConnection.failed => c.critical,
              },
            ),
            Text(status.label, style: context.type.caption),
          ],
        ),
        AideaButton(
          '测试连接',
          size: AideaSize.small,
          loading: status == AideaConnection.checking,
          onPressed: status == AideaConnection.checking ? null : test,
        ),
      ],
    );
  }
}

/// The host owns persistence. Never feed a masked placeholder back as a key.
class AideaProviderCard extends StatelessWidget {
  const AideaProviderCard({
    super.key,
    required this.provider,
    required this.status,
    required this.onChanged,
    required this.onTest,
    this.name,
    this.error,
    this.fields = const [],
  });
  final AideaProvider provider;
  final AideaConnection status;
  final ValueChanged<String> onChanged;
  final VoidCallback? onTest;
  final String? name, error;
  final List<Widget> fields;
  @override
  Widget build(BuildContext context) => AideaCard(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        Row(
          spacing: 8,
          children: [
            AideaProviderMark(provider),
            Expanded(child: Text(name ?? provider.label, style: context.type.heading)),
          ],
        ),
        AideaTextField(
          key: ValueKey((provider, name)),
          placeholder: status == AideaConnection.connected ? '••••••••' : 'API Key',
          obscureText: true,
          revealable: true,
          onChanged: onChanged,
          error: error,
        ),
        ...fields,
        _Connection(status, onTest),
      ],
    ),
  );
}

class AideaCapabilityCard extends StatefulWidget {
  const AideaCapabilityCard(
    this.title, {
    super.key,
    required this.enabled,
    required this.onChanged,
    this.tags = const [],
    this.status,
    this.onTest,
    this.tools,
    this.icon = LucideIcons.wrench,
  });
  final String title;
  final IconData icon;
  final bool enabled;
  final ValueChanged<bool>? onChanged;
  final List<String> tags;
  final AideaConnection? status;
  final VoidCallback? onTest;
  final List<String>? tools;
  @override
  State<AideaCapabilityCard> createState() => _CapabilityState();
}

class _CapabilityState extends State<AideaCapabilityCard> {
  bool open = false;
  @override
  Widget build(BuildContext context) {
    final t = context.aidea;
    return AideaCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 10,
        children: [
          Row(
            spacing: 12,
            children: [
              Icon(widget.icon),
              Expanded(child: Text(widget.title, style: t.typography.control)),
              AideaSwitch(value: widget.enabled, onChanged: widget.onChanged, label: widget.title),
            ],
          ),
          Wrap(
            spacing: 6,
            runSpacing: 5,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final tag in widget.tags)
                Container(
                  decoration: BoxDecoration(color: t.colors.fillSecondary, borderRadius: t.radii.pill),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  child: Text(tag, style: t.typography.caption),
                ),
              if (widget.tools != null)
                AideaButton(
                  '${widget.tools!.length} 个工具',
                  size: AideaSize.small,
                  trailing: Icon(open ? LucideIcons.chevronUp : LucideIcons.chevronDown),
                  onPressed: () => setState(() => open = !open),
                ),
            ],
          ),
          if (widget.status != null) _Connection(widget.status!, widget.onTest),
          if (open && widget.tools != null)
            for (final tool in widget.tools!) Text(tool, style: t.typography.mono),
        ],
      ),
    );
  }
}
