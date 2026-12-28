import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../theme/aidea_theme.dart';
import '../../tokens/metrics.dart';
import '../../foundation/action.dart';
import '../../foundation/provider_mark.dart';
import '../surface/materials.dart';
import '../layout/layout.dart';
import '../controls/buttons.dart';
import '../overlays/presentation.dart';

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
  Widget build(BuildContext context) =>
      _ToolbarPill(leading: AideaProviderMark(provider), label: model, dropdown: true, onPressed: onPressed);
}

class AideaWorkspacePill extends StatelessWidget {
  const AideaWorkspacePill(this.label, {super.key, required this.tooltip, required this.onPressed});
  final String label, tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: _ToolbarPill(
      leading: Icon(LucideIcons.folder, size: context.aidea.touch ? 24 : 20),
      label: label,
      onPressed: onPressed,
    ),
  );
}

class _ToolbarPill extends StatelessWidget {
  const _ToolbarPill({
    required this.leading,
    required this.label,
    this.dropdown = false,
    required this.onPressed,
  });
  final Widget leading;
  final String label;
  final bool dropdown;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final t = context.aidea;
    // The capsule has a fixed height. Like a system navigation bar, stop
    // scaling the label once its line box would be cut off.
    final style = t.typography.control;
    final maxScale = (t.metrics.control - 4) / ((style.fontSize ?? 16) * (style.height ?? 1.2));
    return AideaAction(
      onPressed: onPressed,
      child: AideaFloatingToolbar(
        padding: EdgeInsets.all(t.touch && MediaQuery.sizeOf(context).width < 640 ? 2 : 3),
        child: Container(
          height: t.metrics.control,
          constraints: const BoxConstraints(maxWidth: 280),
          padding: const EdgeInsets.fromLTRB(6, 0, 10, 0),
          child: LayoutBuilder(
            builder: (context, box) {
              // Keep the picker usable when both tool groups occupy a phone toolbar.
              if (box.maxWidth < (dropdown ? 84 : 52)) {
                final icon = Center(widthFactor: 1, child: leading);
                return dropdown ? Tooltip(message: label, child: icon) : icon;
              }
              return Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 7,
                children: [
                  leading,
                  Flexible(
                    child: MediaQuery.withClampedTextScaling(
                      maxScaleFactor: math.max(1, maxScale),
                      child: Text(label, style: style, maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                  ),
                  if (dropdown)
                    Icon(LucideIcons.chevronDown, color: t.colors.labelTertiary, size: t.touch ? 14 : 12),
                ],
              );
            },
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
    this.focusNode,
    required this.onSend,
    this.sendMode = AideaSendMode.enter,
    this.onStop,
    this.busy = false,
    this.enabled = true,
    this.canRequestFocus = true,
    this.sendEnabled = true,
    this.clearOnSend = true,
    this.dragging = false,
    this.onDrop,
    this.onAttach,
    this.onAttachMenu,
    this.onVoice,
    this.listening = false,
    this.attachments = const [],
    this.attachmentName,
    this.inputAction,
    this.onRemove,
    this.measurementOnly = false,
    this.quote,
    this.onClearQuote,
    this.tools = false,
    this.toolCount,
    this.thinking = false,
    this.onTools,
    this.onToolsMenu,
    this.onThinking,
    this.thinkingLevel,
    this.fixedThinking = false,
    this.onThinkingMenu,
    this.placeholder = '给 AIdea 发消息',
  });
  final TextEditingController? controller;
  final FocusNode? focusNode;
  final ValueChanged<String> onSend;
  final AideaSendMode sendMode;
  final ValueChanged<String>? onDrop, onRemove;
  final bool listening;
  final VoidCallback? onVoice, onAttach, onStop, onClearQuote;
  final bool enabled, canRequestFocus;

  /// Supports drafting while a task temporarily blocks submission.
  final bool sendEnabled;

  /// Disable when the owner validates a draft before clearing its controller.
  final bool clearOnSend;
  final bool busy, dragging, tools, thinking;
  final int? toolCount;
  final ValueChanged<bool>? onTools, onThinking;

  /// Anchor the level picker to the same control in compact and labelled layouts.
  final ValueChanged<BuildContext>? onThinkingMenu;

  /// Anchor file and workspace actions to the plus button. Overrides [onAttach].
  final ValueChanged<BuildContext>? onAttachMenu, onToolsMenu;
  final String? thinkingLevel;
  final bool fixedThinking;
  final String? quote;
  final String placeholder;
  final List<String> attachments;

  /// Labels attachments while retaining their original keys.
  final String Function(String)? attachmentName;

  /// An action beside the editor when the dock is constrained.
  final Widget? inputAction;

  /// Mirrors content without sharing the live editor's focus or selection.
  final bool measurementOnly;

  @override
  State<AideaComposer> createState() => _ComposerState();
}

class _ComposerState extends State<AideaComposer> {
  final _internal = TextEditingController();
  TextEditingController get controller => widget.measurementOnly ? _internal : widget.controller ?? _internal;

  TextEditingController? get _measurementSource => widget.measurementOnly ? widget.controller : null;

  @override
  void initState() {
    super.initState();
    _measurementSource?.addListener(_copyDraftText);
    _copyDraftText();
  }

  @override
  void didUpdateWidget(AideaComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    final previous = oldWidget.measurementOnly ? oldWidget.controller : null;
    final source = _measurementSource;
    if (previous == source) return;
    previous?.removeListener(_copyDraftText);
    source?.addListener(_copyDraftText);
    _copyDraftText();
  }

  void _copyDraftText() {
    final text = _measurementSource?.text;
    if (text != null && _internal.text != text) _internal.text = text;
  }

  @override
  void dispose() {
    _measurementSource?.removeListener(_copyDraftText);
    _internal.dispose();
    super.dispose();
  }

  // A dock resize can finish after EditableText has already revealed the
  // selection for the last keystroke. Leave ordinary scrolling alone.
  bool _onEditorResize(SizeChangedLayoutNotification notification) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final focus = widget.focusNode ?? FocusManager.instance.primaryFocus;
      final editor = focus?.context?.findAncestorStateOfType<EditableTextState>();
      if (editor == null || editor.widget.controller != controller) return;
      final shell = context.findAncestorWidgetOfExactType<AideaAppShell>();
      final keepFullLine = (shell?.minimumReadableBodyHeight ?? 0) > 0;
      if (!editor.widget.focusNode.hasFocus && !keepFullLine) return;
      final selection = controller.selection;
      if (!selection.isValid && !keepFullLine) return;
      final position = selection.isValid ? selection.extent : TextPosition(offset: controller.text.length);
      final render = editor.renderEditable;
      final caret = render.getLocalRectForCaret(position);
      if (caret.top < 0 || caret.bottom > render.size.height) {
        editor.bringIntoView(position);
      }
    });
    return false;
  }

  bool _composing(TextEditingValue value) => value.composing.isValid && !value.composing.isCollapsed;

  bool _canSend(TextEditingValue value) =>
      widget.enabled &&
      widget.sendEnabled &&
      !widget.busy &&
      !_composing(value) &&
      (value.text.trim().isNotEmpty || widget.attachments.isNotEmpty);

  void _send() {
    if (!_canSend(controller.value)) return;
    final text = controller.text.trim();
    if (widget.clearOnSend) controller.clear();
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

  Widget _attachButton() => Builder(
    builder: (anchor) => SizedBox.square(
      dimension: anchor.aidea.touch ? 40 : 32,
      child: AideaIconButton(
        LucideIcons.plus,
        tooltip: '添加附件',
        color: anchor.colors.labelSecondary,
        onPressed: widget.onAttachMenu == null ? widget.onAttach : () => widget.onAttachMenu!(anchor),
      ),
    ),
  );

  Widget _attachmentCount() => Builder(
    builder: (anchor) => _ComposerTool(
      title: '附件',
      icon: LucideIcons.paperclip,
      count: widget.attachments.length,
      active: false,
      labels: false,
      onPressed: () => _showAttachments(anchor),
    ),
  );

  static const _cardWidth = 240.0, _cardPadding = 8.0, _cardSpacing = 6.0;

  /// Whether enlarged text leaves a card too narrow to tell its file apart.
  /// The counted entry lists the full names, so it takes over from the cards.
  bool _cardsHideNames(BuildContext context) {
    final t = context.aidea;
    final scaler = MediaQuery.textScalerOf(context);
    if (!t.touch || scaler.scale(14) <= 14 || widget.attachments.isEmpty) return false;
    final remove = widget.onRemove == null ? 0.0 : t.metrics.control + _cardSpacing;
    final available =
        _cardWidth - 2 * _cardPadding - (IconTheme.of(context).size ?? 24) - _cardSpacing - remove;
    var style = DefaultTextStyle.of(context).style.merge(t.typography.caption);
    if (MediaQuery.boldTextOf(context)) style = style.copyWith(fontWeight: FontWeight.bold);
    final painter = TextPainter(textDirection: Directionality.of(context), textScaler: scaler, maxLines: 1);
    final hidden = widget.attachments.any((file) {
      painter.text = TextSpan(text: widget.attachmentName?.call(file) ?? file, style: style);
      painter.layout();
      return painter.width > available;
    });
    painter.dispose();
    return hidden;
  }

  Widget _attachmentCard(BuildContext context, String file) {
    final t = context.aidea;
    final name = widget.attachmentName?.call(file) ?? file;
    return ConstrainedBox(
      key: ValueKey(file),
      constraints: const BoxConstraints(maxWidth: _cardWidth),
      child: AideaCard(
        elevated: false,
        // The 44 pt touch remove button already gives the row its height.
        // Keep the card at 46 pt so wrapped files do not push the dock upward.
        padding: EdgeInsets.symmetric(horizontal: _cardPadding, vertical: t.touch ? 1 : 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: _cardSpacing,
          children: [
            Icon(LucideIcons.fileText, color: t.colors.blue),
            Flexible(
              child: Text(name, style: t.typography.caption, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            if (widget.onRemove != null)
              AideaIconButton(
                LucideIcons.x,
                tooltip: '移除 $name',
                size: t.touch ? AideaSize.regular : AideaSize.small,
                onPressed: () => widget.onRemove!(file),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _showAttachments(BuildContext context) {
    final files = widget.attachments.toList();
    final attachmentName = widget.attachmentName;
    return showAideaSheet<void>(
      context,
      title: '附件',
      builder: (_) => StatefulBuilder(
        builder: (context, update) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            if (files.isEmpty) const Text('没有附件'),
            ...files.map((file) {
              final name = attachmentName?.call(file) ?? file;
              return Row(
                key: ValueKey(file),
                spacing: 8,
                children: [
                  Icon(LucideIcons.fileText, color: context.colors.blue),
                  Expanded(child: Text(name, style: context.aidea.typography.body)),
                  if (mounted && widget.onRemove != null)
                    AideaIconButton(
                      LucideIcons.x,
                      tooltip: '移除 $name',
                      onPressed: () {
                        if (!mounted || !files.contains(file) || !widget.attachments.contains(file)) return;
                        widget.onRemove?.call(file);
                        update(() => files.remove(file));
                      },
                    ),
                ],
              );
            }),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.aidea, c = t.colors, r = BorderRadius.circular(t.radii.composer);
    final short = AideaAppShell.shortDockOf(context);
    final compactInput = AideaAppShell.compactEditorOf(context) || widget.inputAction != null;
    final inlineAttachments = AideaAppShell.inlineAttachmentsOf(context);
    final countedAttachments = inlineAttachments || _cardsHideNames(context);
    final canAttach = widget.onAttach != null || widget.onAttachMenu != null;
    final send = ValueListenableBuilder(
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
            child: busy
                ? Center(
                    child: Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: enabled ? c.bg : c.labelTertiary,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  )
                : Icon(LucideIcons.arrowUp, size: 17, color: enabled ? c.onAccent : c.labelTertiary),
          ),
        );
      },
    );
    final minInputHeight = short || compactInput
        ? 40.0
        : t.touch
        ? 46.0
        : 42.0;
    final fontSize = t.touch ? 16.0 : 14.0;
    final scaledFontSize = MediaQuery.textScalerOf(context).scale(fontSize);
    final lineHeight = compactInput && scaledFontSize * 1.5 + 4 > t.metrics.control ? 1.2 : 1.5;
    final inputStyle = t.typography.body.copyWith(fontSize: fontSize, height: lineHeight);
    // Let the short dock fit one full accessibility-sized line. Longer text
    // still scrolls inside the editor without pushing the dock behind the keyboard.
    final verticalPadding = short || compactInput ? 2.0 : (minInputHeight - fontSize * lineHeight) / 2;
    // Leave room for the caret, which can extend past the line box at
    // large Dynamic Type sizes. EditableText needs room to reveal it.
    final shortInputHeight = math.max(
      t.metrics.control,
      (scaledFontSize * lineHeight + 2 * verticalPadding + 4).ceilToDouble(),
    );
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
          padding: short
              ? const EdgeInsets.symmetric(horizontal: 6, vertical: 2)
              : const EdgeInsets.fromLTRB(12, 6, 6, 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 2,
            children: [
              if (!countedAttachments && widget.attachments.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8, bottom: 6),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [for (final file in widget.attachments) _attachmentCard(context, file)],
                  ),
                ),
              if (!short && widget.quote != null)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(color: c.glassLens, borderRadius: BorderRadius.circular(12)),
                  child: Row(
                    spacing: 8,
                    children: [
                      const Icon(LucideIcons.quote),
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
                          LucideIcons.x,
                          tooltip: '取消引用',
                          size: AideaSize.small,
                          onPressed: widget.onClearQuote,
                        ),
                    ],
                  ),
                ),
              Row(
                children: [
                  if (widget.inputAction case final action?)
                    Flexible(child: action),
                  Expanded(
                    key: const ValueKey('composer-editor'),
                    child: Focus(
                      canRequestFocus: false,
                      onKeyEvent: _onKey,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: minInputHeight,
                          maxHeight: compactInput || (short && inlineAttachments)
                              ? shortInputHeight
                              : short
                              ? t.metrics.control
                              : 168,
                        ),
                        child: NotificationListener<SizeChangedLayoutNotification>(
                          onNotification: t.touch && !widget.measurementOnly ? _onEditorResize : null,
                          child: SizeChangedLayoutNotifier(
                            child: TextField(
                              enabled: widget.enabled,
                              canRequestFocus: widget.canRequestFocus,
                              controller: controller,
                              focusNode: widget.measurementOnly ? null : widget.focusNode,
                              readOnly: widget.measurementOnly,
                              minLines: 1,
                              maxLines: short || compactInput ? 2 : 6,
                              keyboardType: TextInputType.multiline,
                              style: inputStyle,
                              decoration: InputDecoration(
                                visualDensity: VisualDensity.standard,
                                isDense: true,
                                border: InputBorder.none,
                                contentPadding: EdgeInsets.symmetric(
                                  horizontal: 4,
                                  vertical: verticalPadding,
                                ),
                                hintText: widget.placeholder,
                                hintMaxLines: 1,
                                hintStyle: inputStyle.copyWith(color: c.labelTertiary),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (short) ...[
                    if (inlineAttachments && canAttach) _attachButton(),
                    if (countedAttachments && widget.attachments.isNotEmpty) _attachmentCount(),
                    if (widget.quote != null)
                      AideaIconButton(LucideIcons.quote, tooltip: '取消引用', onPressed: widget.onClearQuote),
                    AideaIconButton(
                      LucideIcons.chevronDown,
                      tooltip: '收起键盘',
                      onPressed: () => FocusScope.of(context).unfocus(),
                    ),
                    send,
                  ],
                ],
              ),
              LayoutBuilder(
                builder: (context, box) {
                  if (short) return const SizedBox.shrink();
                  final phone = t.touch && MediaQuery.sizeOf(context).width < 640;
                  final thinkingTitle = widget.fixedThinking
                      ? '始终思考'
                      : widget.thinking && widget.thinkingLevel != null
                      ? '思考 · ${widget.thinkingLevel}'
                      : '思考';
                  final labels =
                      box.maxWidth >= (t.touch ? 350 : 316) + (widget.onVoice == null ? 0 : 42) &&
                      MediaQuery.textScalerOf(context).scale(14) <= 16;
                  final text = TextPainter(
                    text: TextSpan(
                      text: thinkingTitle,
                      style: t.typography.control.copyWith(fontSize: 14, fontWeight: FontWeight.w500),
                    ),
                    textDirection: Directionality.of(context),
                    textScaler: MediaQuery.textScalerOf(context),
                  )..layout();
                  final attach = widget.onAttach != null || widget.onAttachMenu != null;
                  final tools = widget.onTools != null || widget.onToolsMenu != null;
                  final thinking = widget.onThinking != null || widget.onThinkingMenu != null;
                  final voice = widget.onVoice != null;
                  final count = TextPainter(
                    text: TextSpan(
                      text: (widget.toolCount ?? 0) > 99 ? '99+' : '${widget.toolCount}',
                      style: t.typography.caption.copyWith(fontSize: 10.5, fontWeight: FontWeight.w700),
                    ),
                    textDirection: Directionality.of(context),
                    textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.1),
                  )..layout();
                  final toolsWidth =
                      22 +
                      t.metrics.smallIcon +
                      ((widget.toolCount ?? 0) > 0 ? 5 + math.max(16, count.width + 8) : 0);
                  // Budget the actual phone controls, including every Row gap
                  // (the flexible spacer is also a child), not nominal hit sizes.
                  final controlCount = [attach, tools, thinking, voice].where((v) => v).length;
                  final reserved =
                      (attach ? 40 : 0) +
                      (tools ? toolsWidth : 0) +
                      (voice ? 40 : 0) +
                      38 +
                      (controlCount + 1) * 2;
                  final thinkingWidth =
                      22 + t.metrics.smallIcon + 5 + text.width + (widget.fixedThinking ? 0 : 18);
                  final thinkingLabels = phone ? reserved + thinkingWidth <= box.maxWidth : labels;
                  text.dispose();
                  count.dispose();
                  return Row(
                    spacing: 2,
                    children: [
                      if (canAttach) _attachButton(),
                      if (countedAttachments && widget.attachments.isNotEmpty) _attachmentCount(),
                      if (widget.onTools != null || widget.onToolsMenu != null)
                        Builder(
                          builder: (anchor) => _ComposerTool(
                            icon: LucideIcons.wrench,
                            title: '工具',
                            count: widget.toolCount,
                            showArrow: false,
                            labels: phone || labels,
                            hideTitle: phone,
                            active: widget.tools,
                            onPressed: () {
                              if (widget.onToolsMenu case final show?) {
                                show(anchor);
                              } else {
                                widget.onTools!(!widget.tools);
                              }
                            },
                          ),
                        ),
                      if (widget.onThinking != null || widget.onThinkingMenu != null)
                        Builder(
                          builder: (anchor) => _ComposerTool(
                            icon: LucideIcons.gauge,
                            showArrow: !widget.fixedThinking,
                            title: thinkingTitle,
                            labels: thinkingLabels,
                            active: widget.thinking,
                            onPressed: () {
                              if (widget.onThinkingMenu case final show?) {
                                show(anchor);
                              } else {
                                widget.onThinking!(!widget.thinking);
                              }
                            },
                          ),
                        ),
                      if (!t.touch &&
                          labels &&
                          box.maxWidth >= (widget.sendMode == AideaSendMode.enter ? 370 : 500))
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Padding(
                                padding: const EdgeInsets.only(right: 4),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  spacing: 4,
                                  children: [
                                    if (widget.sendMode != AideaSendMode.enter)
                                      Text('⌘/Ctrl +', style: t.typography.caption),
                                    Icon(LucideIcons.cornerDownLeft, size: 11, color: c.labelTertiary),
                                    Text(
                                      '发送',
                                      style: t.typography.caption.copyWith(
                                        color: c.labelTertiary,
                                        fontSize: 11,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        )
                      else
                        const Spacer(),
                      if (widget.onVoice != null)
                        SizedBox.square(
                          dimension: t.touch ? 40 : 32,
                          child: AideaIconButton(
                            LucideIcons.mic,
                            iconSize: t.metrics.smallIcon,
                            color: c.labelSecondary,
                            tooltip: widget.listening ? '停止语音输入' : '语音输入',
                            active: widget.listening,
                            onPressed: widget.onVoice,
                          ),
                        ),
                      send,
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ComposerTool extends StatelessWidget {
  const _ComposerTool({
    required this.title,
    required this.icon,
    required this.active,
    required this.labels,
    this.showArrow = true,
    this.hideTitle = false,
    this.count,
    required this.onPressed,
  });
  final String title;
  final IconData icon;
  final bool active, labels, showArrow, hideTitle;
  final int? count;
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) {
    final t = context.aidea, c = t.colors;
    if (!labels) {
      final button = AideaIconButton(
        icon,
        tooltip: count == null ? title : "$title · $count",
        active: active,
        onPressed: onPressed,
      );
      return count == null || count! <= 0
          ? button
          : Stack(
              clipBehavior: Clip.none,
              children: [
                button,
                Positioned(
                  right: 0,
                  top: 0,
                  child: IgnorePointer(
                    child: MediaQuery.withClampedTextScaling(
                      maxScaleFactor: 1.1,
                      child: _count(context, count!),
                    ),
                  ),
                ),
              ],
            );
    }
    final color = active ? c.accent : c.labelSecondary;
    return AideaAction(
      label: count == null ? title : '$title · $count',
      selected: active,
      onPressed: onPressed,
      child: Container(
        height: t.touch ? 40 : 32,
        padding: t.touch ? const EdgeInsets.fromLTRB(10, 0, 12, 0) : const EdgeInsets.fromLTRB(8, 0, 10, 0),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 5,
          children: [
            Icon(icon, color: color, size: t.metrics.smallIcon),
            if (!hideTitle)
              Text(
                title,
                style: t.typography.control.copyWith(
                  color: color,
                  fontWeight: FontWeight.w500,
                  fontSize: t.touch ? 14 : 12.5,
                ),
              ),
            if (count case final n? when n > 0)
              MediaQuery.withClampedTextScaling(maxScaleFactor: 1.1, child: _count(context, n)),
            if (showArrow) Icon(LucideIcons.chevronDown, color: color, size: t.touch ? 13 : 12),
          ],
        ),
      ),
    );
  }

  Widget _count(BuildContext context, int n) {
    final t = context.aidea, c = t.colors;
    return Container(
      constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(color: labels ? c.accentTint : c.accentFill, borderRadius: t.radii.pill),
      child: Text(
        n > 99 ? '99+' : '$n',
        textAlign: TextAlign.center,
        style: t.typography.caption.copyWith(
          color: labels ? c.accent : c.onAccent,
          fontSize: 10.5,
          height: 1,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
