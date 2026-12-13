import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/aidea_theme.dart';
import '../../tokens/metrics.dart';
import '../../foundation/action.dart';
import '../../foundation/provider_mark.dart';
import '../surface/materials.dart';
import '../controls/buttons.dart';

class AideaModelPickerPill extends StatelessWidget {
  const AideaModelPickerPill({
    super.key,
    required this.provider,
    required this.model,
    this.thinking,
    required this.onPressed,
  });
  final AideaProvider provider;
  final String model;
  final String? thinking;
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) {
    final t = context.aidea;
    return AideaGlassSurface(
      radius: t.radii.pill,
      padding: const EdgeInsets.all(3),
      child: AideaAction(
        onPressed: onPressed,
        child: Container(
          constraints: BoxConstraints(maxWidth: 280, minHeight: t.metrics.control),
          padding: const EdgeInsets.fromLTRB(6, 0, 10, 0),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 7,
            children: [
              AideaProviderMark(provider),
              Flexible(
                flex: 3,
                child: Text(model, style: t.typography.control, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
              if (thinking != null)
                Flexible(
                  flex: 2,
                  child: Text(
                    thinking!,
                    style: t.typography.caption,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              Icon(Icons.keyboard_arrow_down_rounded, color: t.colors.labelTertiary, size: 14),
            ],
          ),
        ),
      ),
    );
  }
}

/// Physical keyboard shortcut for sending. Shift+Enter always inserts a newline.
enum AideaSendMode { enter, modifierEnter }

class AideaComposer extends StatefulWidget {
  const AideaComposer({
    super.key,
    this.controller,
    required this.onSend,
    this.sendMode = AideaSendMode.enter,
    this.onStop,
    this.busy = false,
    this.dragging = false,
    this.onDrop,
    this.onAttach,
    this.attachments = const [],
    this.onRemove,
    this.quote,
    this.onClearQuote,
    this.tools = false,
    this.thinking = false,
    this.onTools,
    this.onThinking,
    this.placeholder = '给 AIdea 发送消息',
  });
  final TextEditingController? controller;
  final ValueChanged<String> onSend;
  final AideaSendMode sendMode;
  final ValueChanged<String>? onDrop, onRemove;
  final VoidCallback? onAttach, onStop, onClearQuote;
  final bool busy, dragging, tools, thinking;
  final ValueChanged<bool>? onTools, onThinking;
  final String? quote;
  final String placeholder;
  final List<String> attachments;
  @override
  State<AideaComposer> createState() => _ComposerState();
}

class _ComposerState extends State<AideaComposer> {
  final _internal = TextEditingController();
  TextEditingController get controller => widget.controller ?? _internal;
  @override
  void dispose() {
    _internal.dispose();
    super.dispose();
  }

  bool _composing(TextEditingValue value) => value.composing.isValid && !value.composing.isCollapsed;

  bool _canSend(TextEditingValue value) =>
      !widget.busy && !_composing(value) && (value.text.trim().isNotEmpty || widget.attachments.isNotEmpty);

  void _send() {
    if (!_canSend(controller.value)) return;
    final text = controller.text.trim();
    controller.clear();
    widget.onSend(text);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    if (event is KeyUpEvent || (key != LogicalKeyboardKey.enter && key != LogicalKeyboardKey.numpadEnter)) {
      return KeyEventResult.ignored;
    }
    final value = controller.value;
    final keyboard = HardwareKeyboard.instance;
    if (_composing(value) || keyboard.isAltPressed) return KeyEventResult.ignored;
    final modified = keyboard.isMetaPressed || keyboard.isControlPressed;
    final needsModifier = widget.sendMode == AideaSendMode.modifierEnter;
    if (keyboard.isShiftPressed || (!modified && needsModifier)) {
      final range = value.selection.isValid
          ? value.selection
          : TextSelection.collapsed(offset: value.text.length);
      controller.value = value
          .replaced(range, '\n')
          .copyWith(
            selection: TextSelection.collapsed(offset: range.start + 1),
            composing: TextRange.empty,
          );
      return KeyEventResult.handled;
    }
    if (modified && !needsModifier) return KeyEventResult.ignored;
    if (event is KeyDownEvent) _send();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.aidea, c = t.colors, r = BorderRadius.circular(t.radii.composer);
    return DragTarget<String>(
      onWillAcceptWithDetails: (_) => widget.onDrop != null,
      onAcceptWithDetails: (d) => widget.onDrop?.call(d.data),
      builder: (context, items, _) => DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: r,
          border: widget.dragging || items.isNotEmpty ? Border.all(color: c.accent, width: 2) : null,
        ),
        child: AideaGlassSurface(
          radius: r,
          padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 2,
            children: [
              if (widget.attachments.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8, bottom: 6),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final file in widget.attachments)
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 240),
                          child: AideaCard(
                            elevated: false,
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              spacing: 6,
                              children: [
                                Icon(Icons.description_rounded, color: c.blue),
                                Flexible(
                                  child: Text(
                                    file,
                                    style: t.typography.caption,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                if (widget.onRemove != null)
                                  AideaIconButton(
                                    Icons.close,
                                    tooltip: '移除 $file',
                                    size: AideaSize.small,
                                    onPressed: () => widget.onRemove!(file),
                                  ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              if (widget.quote != null)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(color: c.glassLens, borderRadius: BorderRadius.circular(12)),
                  child: Row(
                    spacing: 8,
                    children: [
                      const Icon(Icons.format_quote_rounded),
                      Expanded(
                        child: Text(
                          widget.quote!,
                          style: t.typography.caption,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (widget.onClearQuote != null)
                        AideaIconButton(
                          Icons.close_rounded,
                          tooltip: '取消引用',
                          size: AideaSize.small,
                          onPressed: widget.onClearQuote,
                        ),
                    ],
                  ),
                ),
              Focus(
                canRequestFocus: false,
                onKeyEvent: _onKey,
                child: TextField(
                  controller: controller,
                  minLines: 1,
                  maxLines: 6,
                  style: t.typography.body.copyWith(fontSize: t.touch ? 16 : 14, height: 1.5),
                  decoration: InputDecoration(
                    isDense: true,
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.fromLTRB(4, 10, 4, 6),
                    hintText: widget.placeholder,
                    hintStyle: TextStyle(color: c.labelTertiary),
                  ),
                ),
              ),
              Row(
                spacing: 2,
                children: [
                  if (widget.onAttach != null)
                    AideaIconButton(Icons.add_rounded, tooltip: '添加附件', onPressed: widget.onAttach),
                  if (widget.onTools != null)
                    AideaIconButton(
                      Icons.tune_rounded,
                      tooltip: '工具',
                      active: widget.tools,
                      onPressed: () => widget.onTools!(!widget.tools),
                    ),
                  if (widget.onThinking != null)
                    AideaIconButton(
                      Icons.auto_awesome_outlined,
                      tooltip: '思考',
                      active: widget.thinking,
                      onPressed: () => widget.onThinking!(!widget.thinking),
                    ),
                  const Spacer(),
                  ValueListenableBuilder(
                    valueListenable: controller,
                    builder: (context, value, _) {
                      final busy = widget.busy;
                      final enabled = busy ? widget.onStop != null : _canSend(value);
                      return AideaAction(
                        label: busy ? '停止' : '发送',
                        onPressed: enabled ? (busy ? widget.onStop : _send) : null,
                        child: Container(
                          width: t.touch ? 38 : 32,
                          height: t.touch ? 38 : 32,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: !enabled
                                ? c.fill
                                : busy
                                ? c.label
                                : c.accentFill,
                          ),
                          child: Icon(
                            busy ? Icons.stop_rounded : Icons.arrow_upward_rounded,
                            size: 18,
                            color: !enabled
                                ? c.labelTertiary
                                : busy
                                ? c.bg
                                : c.onAccent,
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
