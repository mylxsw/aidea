part of 'desktop.dart';

typedef _HistoryHit = ({SessionInfo info, String snippet});

class _HistorySearch extends StatefulWidget {
  const _HistorySearch(
    this.agent, {
    required this.sheet,
    required this.autofocus,
  });

  final AgentService agent;
  final bool sheet, autofocus;

  @override
  State<_HistorySearch> createState() => _HistorySearchState();
}

class _HistorySearchState extends State<_HistorySearch> {
  final controller = TextEditingController();
  final focus = FocusNode();
  final scroll = ScrollController();
  final selectedRow = GlobalKey();
  String filter = '全部', query = '';
  bool loading = true;
  int selected = 0;
  List<_HistoryHit> results = [];
  final summaries =
      <String, ({List<String> messages, bool task, bool artifact})>{};

  @override
  void initState() {
    super.initState();
    updateResults();
    unawaited(load());
    if (widget.autofocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) focus.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    controller.dispose();
    focus.dispose();
    scroll.dispose();
    super.dispose();
  }

  Future<void> load() async {
    // Read journals without opening old sessions (locks, timers and tools).
    for (final s in widget.agent.sessions.toList()) {
      if (!mounted) return;
      try {
        final messages = await widget.agent.searchMessages(s.id);
        final events = await widget.agent.taskEvents(s.id);
        summaries[s.id] = (
          messages: [
            for (final raw in messages)
              (_attachmentMessage(raw)?.text ?? raw).replaceAll(
                RegExp(r'\s+'),
                ' ',
              ),
          ],
          task: s.plan != null || events.isNotEmpty,
          artifact: events.any(
            (e) =>
                e['type'] == 'toolFinished' &&
                const {
                  'read_file',
                  'write_file',
                  'edit_file',
                }.contains(e['name']) &&
                e['arguments']?['path'] is String &&
                e['result'] is Map &&
                (e['result']['status'] == null ||
                    e['result']['status'] == 'ok'),
          ),
        );
      } catch (e) {
        debugPrint('Could not search conversation ${s.id}: $e');
      }
    }
    if (mounted) {
      setState(() {
        loading = false;
        updateResults();
      });
    }
  }

  InlineSpan highlight(BuildContext context, String text, String query) {
    if (query.isEmpty) return TextSpan(text: text);
    final lower = text.toLowerCase();
    final spans = <InlineSpan>[];
    var start = 0;
    while (start < text.length) {
      final hit = lower.indexOf(query, start);
      if (hit < 0) {
        spans.add(TextSpan(text: text.substring(start)));
        break;
      }
      if (hit > start) spans.add(TextSpan(text: text.substring(start, hit)));
      spans.add(
        TextSpan(
          text: text.substring(hit, hit + query.length),
          style: TextStyle(
            color: context.colors.accentInk,
            backgroundColor: context.colors.accentTint,
            fontWeight: FontWeight.w600,
          ),
        ),
      );
      start = hit + query.length;
    }
    return TextSpan(children: spans);
  }

  void updateResults() {
    final previousId = results.elementAtOrNull(selected)?.info.id;
    results = [for (final info in widget.agent.sessions.reversed) ?match(info)];
    final index = results.indexWhere((result) => result.info.id == previousId);
    selected = math.max(0, index);
  }

  _HistoryHit? match(SessionInfo info) {
    final summary = summaries[info.id];
    if (filter == '置顶' && !info.pinned ||
        filter == '任务' && summary?.task != true ||
        filter == '成果物' && summary?.artifact != true) {
      return null;
    }
    final message = query.isEmpty
        ? null
        : summary?.messages
              .where((m) => m.toLowerCase().contains(query))
              .firstOrNull;
    if (query.isNotEmpty &&
        !info.title.toLowerCase().contains(query) &&
        message == null) {
      return null;
    }
    final raw = message ?? summary?.messages.lastOrNull ?? '';
    final hit = raw.toLowerCase().indexOf(query);
    final start = math.max(0, hit - 16);
    final end = math.min(raw.length, math.max(start + 60, hit + query.length));
    return (
      info: info,
      snippet:
          '${start > 0 ? '…' : ''}${raw.substring(start, end)}${end < raw.length ? '…' : ''}',
    );
  }

  void resetResults() {
    results = [];
    updateResults();
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  void open(_HistoryHit hit) {
    if (ModalRoute.isCurrentOf(context) == true) {
      Navigator.pop(context, hit.info.id);
    }
  }

  KeyEventResult onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent ||
        !focus.hasFocus ||
        controller.value.isComposingRangeValid &&
            !controller.value.composing.isCollapsed) {
      return KeyEventResult.ignored;
    }
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isShiftPressed ||
        keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        keyboard.isAltPressed) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      if (event is KeyDownEvent && results.isNotEmpty) open(results[selected]);
      return KeyEventResult.handled;
    }
    if (results.isEmpty ||
        key != LogicalKeyboardKey.arrowDown &&
            key != LogicalKeyboardKey.arrowUp) {
      return KeyEventResult.ignored;
    }
    final previous = selected;
    final offset = key == LogicalKeyboardKey.arrowDown ? 1 : -1;
    setState(() => selected = (selected + offset) % results.length);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (selectedRow.currentContext case final row?) {
        Scrollable.ensureVisible(
          row,
          alignmentPolicy: selected >= previous
              ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
              : ScrollPositionAlignmentPolicy.keepVisibleAtStart,
        );
      }
    });
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final field = AideaTextField(
      controller: controller,
      focusNode: focus,
      translucent: true,
      clearable: true,
      leading: const Icon(LucideIcons.search),
      trailing: context.aidea.touch ? null : const AideaKeycap('esc'),
      placeholder: '搜索对话、任务和成果物',
      onChanged: (value) => setState(() {
        query = value.trim().toLowerCase();
        resetResults();
      }),
    );
    final content = resultList(context);
    if (widget.sheet) {
      return AideaSheet(
        title: '搜索',
        fullScreen: true,
        header: field,
        child: content,
      );
    }
    return Focus(
      canRequestFocus: false,
      onKeyEvent: onKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 10, 4),
            child: field,
          ),
          Flexible(child: content),
        ],
      ),
    );
  }

  Widget resultList(BuildContext context) {
    final value = controller.text;
    final resultItems = [
      if (loading || results.isNotEmpty || widget.sheet)
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 4),
          child: Text(
            loading
                ? '正在搜索…'
                : query.isEmpty
                ? '最近'
                : '${results.length} 个对话',
            style: context.type.caption.copyWith(
              fontSize: 11,
              color: context.colors.labelTertiary,
            ),
          ),
        ),
      if (!loading && results.isEmpty)
        Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            spacing: 12,
            children: [
              Icon(LucideIcons.search, color: context.colors.labelTertiary),
              Text('没有找到“${value.trim()}”', style: context.type.caption),
            ],
          ),
        ),
      for (final (index, r) in results.indexed)
        AideaButtonListItem(
          r.info.title,
          key: !widget.sheet && index == selected ? selectedRow : null,
          selected: !widget.sheet && index == selected,
          subtitle: r.snippet.isEmpty ? null : r.snippet,
          titleSpan: highlight(context, r.info.title, query),
          subtitleSpan: highlight(context, r.snippet, query),
          trailing: r.info.createdAt == null
              ? null
              : Text(
                  DateFormat(
                    r.info.createdAt!.year == DateTime.now().year &&
                            r.info.createdAt!.month == DateTime.now().month &&
                            r.info.createdAt!.day == DateTime.now().day
                        ? 'HH:mm'
                        : 'M/d',
                  ).format(r.info.createdAt!),
                  style: context.type.caption.copyWith(
                    fontSize: 11,
                    color: context.colors.labelTertiary,
                  ),
                ),
          leading: Icon(
            summaries[r.info.id]?.artifact == true
                ? LucideIcons.fileText
                : summaries[r.info.id]?.task == true
                ? LucideIcons.listChecks
                : LucideIcons.sparkles,
            color: context.colors.labelSecondary,
          ),
          onPressed: () => open(r),
        ),
    ];
    final padding = widget.sheet
        ? const EdgeInsets.fromLTRB(8, 0, 8, 24)
        : const EdgeInsets.fromLTRB(6, 0, 6, 8);
    return Column(
      mainAxisSize: widget.sheet ? MainAxisSize.max : MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: widget.sheet
              ? const EdgeInsets.fromLTRB(16, 4, 16, 6)
              : const EdgeInsets.fromLTRB(12, 2, 12, 6),
          child: Row(
            spacing: 6,
            children: [
              for (final f in ['全部', '任务', '成果物', '置顶'])
                AideaChip(
                  f,
                  size: AideaSize.small,
                  selected: filter == f,
                  inkSelected: true,
                  onPressed: () => setState(() {
                    filter = f;
                    resetResults();
                  }),
                ),
            ],
          ),
        ),
        if (widget.sheet)
          Expanded(
            child: ListView(
              controller: scroll,
              padding: padding,
              children: resultItems,
            ),
          )
        else
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 380),
              child: SingleChildScrollView(
                controller: scroll,
                padding: padding,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: resultItems,
                ),
              ),
            ),
          ),
      ],
    );
  }
}
