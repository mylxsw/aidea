part of 'desktop.dart';

typedef _HistoryHit = ({SessionInfo info, String snippet});

class _HistorySearch extends StatefulWidget {
  const _HistorySearch(
    this.agent, {
    required this.sheet,
    required this.autofocus,
    required this.initialQuery,
    required this.initialFilter,
    required this.onQueryChanged,
    required this.onFilterChanged,
  });

  final AgentService agent;
  final bool sheet, autofocus;
  final String initialQuery, initialFilter;
  final ValueChanged<String> onQueryChanged, onFilterChanged;

  @override
  State<_HistorySearch> createState() => _HistorySearchState();
}

class _HistorySearchState extends State<_HistorySearch> {
  late final TextEditingController controller;
  final focus = FocusNode();
  final scroll = ScrollController();
  final selectedRow = GlobalKey();
  late String filter;
  RegExp? query;
  String? keyboardSelection;
  bool loading = true, openFirstWhenLoaded = false;
  int selected = 0;
  late int searchRevision;
  bool get isCurrent => searchRevision == widget.agent.searchContext.value;
  List<_HistoryHit> results = [];
  final summaries =
      <String, ({List<String> messages, List<String> tasks, bool artifact})>{};

  @override
  void initState() {
    super.initState();
    controller = TextEditingController.fromValue(
      TextEditingValue(
        text: widget.initialQuery,
        selection: TextSelection.collapsed(offset: widget.initialQuery.length),
      ),
    );
    filter = widget.initialFilter;
    setQuery(widget.initialQuery);
    updateResults();
    final revision = searchRevision = widget.agent.searchContext.value;
    widget.agent.searchContext.addListener(reload);
    // Journal reads can refresh the index and notify the underlying sidebar.
    scheduleMicrotask(() => unawaited(load(revision)));
    if (widget.autofocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ModalRoute.isCurrentOf(context) == true) {
          focus.requestFocus();
        }
      });
    }
  }

  @override
  void dispose() {
    widget.agent.searchContext.removeListener(reload);
    controller.dispose();
    focus.dispose();
    scroll.dispose();
    super.dispose();
  }

  void reload() {
    final revision = widget.agent.searchContext.value;
    scheduleMicrotask(() {
      if (!mounted ||
          revision != widget.agent.searchContext.value ||
          revision == searchRevision) {
        return;
      }
      setState(() {
        searchRevision = revision;
        summaries.clear();
        loading = true;
        openFirstWhenLoaded = false;
        updateResults();
      });
      unawaited(load(revision));
    });
  }

  Future<void> load(int revision) async {
    bool stale() => !mounted || revision != widget.agent.searchContext.value;
    if (stale()) return;
    // Read journals without opening old sessions (locks, timers and tools).
    for (final s in widget.agent.sessions.toList()) {
      if (stale()) return;
      try {
        final messages = await widget.agent.searchMessages(s.id);
        if (stale()) return;
        final events = await widget.agent.taskEvents(s.id);
        if (stale()) return;
        summaries[s.id] = (
          messages: [
            for (final raw in messages)
              (_attachmentMessage(raw)?.text ?? raw).replaceAll(
                RegExp(r'\s+'),
                ' ',
              ),
          ],
          tasks: [
            if (s.plan case final plan?) taskIntentSummary(plan.request),
            for (final run in projectTaskRuns(events.map(TimelineEntry.new)))
              if (run.prompt.trim().isNotEmpty) taskIntentSummary(run.prompt),
          ],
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
    if (stale()) return;
    final previous = selected;
    setState(() {
      loading = false;
      updateResults();
    });
    if (openFirstWhenLoaded && results.isNotEmpty) {
      open(results.first);
    } else if (keyboardSelection != null && selected != previous) {
      revealSelected(towardsEnd: selected > previous);
    }
  }

  void setQuery(String value) {
    final text = value.trim();
    query = text.isEmpty
        ? null
        : RegExp(RegExp.escape(text), caseSensitive: false, unicode: true);
  }

  void updateResults() {
    results = [for (final info in widget.agent.sessions.reversed) ?match(info)];
    final index = results.indexWhere(
      (result) => result.info.id == keyboardSelection,
    );
    selected = math.max(0, index);
  }

  _HistoryHit? match(SessionInfo info) {
    final summary = summaries[info.id];
    final tasks = summary?.tasks ?? [];
    if (filter == '置顶' && !info.pinned ||
        filter == '任务' && tasks.isEmpty ||
        filter == '成果物' && summary?.artifact != true) {
      return null;
    }
    String? snippet;
    if (query case final pattern?) {
      for (final message in summary?.messages ?? <String>[]) {
        if (pattern.firstMatch(message) case final hit?) {
          snippet = _historySnippet(message, hit);
          break;
        }
      }
      if (snippet == null) {
        final task = tasks.where(pattern.hasMatch).firstOrNull;
        if (task != null) snippet = '任务 · $task';
      }
      if (snippet == null && !pattern.hasMatch(info.title)) return null;
    }
    return (
      info: info,
      snippet:
          snippet ??
          (tasks.isNotEmpty
              ? '任务 · ${tasks.first}'
              : _historySnippet(summary?.messages.firstOrNull ?? '')),
    );
  }

  void resetResults() {
    keyboardSelection = null;
    openFirstWhenLoaded = false;
    updateResults();
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  void open(_HistoryHit hit) {
    if (isCurrent && ModalRoute.isCurrentOf(context) == true) {
      Navigator.pop(context, hit.info.id);
    }
  }

  KeyEventResult onKey(FocusNode node, KeyEvent event) {
    if (!isCurrent ||
        event is! KeyDownEvent && event is! KeyRepeatEvent ||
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
      if (event is KeyDownEvent) {
        if (loading && keyboardSelection == null) {
          // Body matches can precede the provisional title-only first row.
          openFirstWhenLoaded = true;
        } else if (results.isNotEmpty) {
          open(results[selected]);
        }
      }
      return KeyEventResult.handled;
    }
    if (results.isEmpty ||
        key != LogicalKeyboardKey.arrowDown &&
            key != LogicalKeyboardKey.arrowUp) {
      return KeyEventResult.ignored;
    }
    final previous = selected;
    final offset = key == LogicalKeyboardKey.arrowDown ? 1 : -1;
    final next = (selected + offset) % results.length;
    if (next != previous) {
      setState(() {
        selected = next;
        keyboardSelection = results[next].info.id;
        openFirstWhenLoaded = false;
      });
      revealSelected(towardsEnd: next > previous);
    }
    return KeyEventResult.handled;
  }

  void revealSelected({required bool towardsEnd}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (selectedRow.currentContext case final row?) {
        Scrollable.ensureVisible(
          row,
          alignmentPolicy: towardsEnd
              ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
              : ScrollPositionAlignmentPolicy.keepVisibleAtStart,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final field = AideaTextField(
      controller: controller,
      focusNode: focus,
      translucent: true,
      clearable: context.aidea.touch,
      leading: const Icon(LucideIcons.search),
      trailing: context.aidea.touch ? null : const AideaKeycap('esc'),
      placeholder: '搜索对话、任务和成果物',
      onChanged: (value) => setState(() {
        widget.onQueryChanged(value);
        setQuery(value);
        resetResults();
      }),
    );
    final content = ValueListenableBuilder<int>(
      valueListenable: widget.agent.searchContext,
      builder: (context, _, _) => resultList(context),
    );
    if (widget.sheet) {
      return AideaSheet(
        title: '搜索',
        fullScreen: true,
        header: field,
        child: LayoutBuilder(
          builder: (_, constraints) => constraints.hasBoundedHeight
              ? content
              : ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 380),
                  child: content,
                ),
        ),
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
    final now = DateTime.now();
    final visible = isCurrent ? results : const <_HistoryHit>[];
    final pending = loading || !isCurrent;
    final resultItems = [
      if (pending || visible.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 4),
          child: Text(
            pending
                ? '正在搜索…'
                : query == null
                ? '最近'
                : '${visible.length} 个对话',
            style: context.type.caption.copyWith(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: context.colors.labelTertiary,
            ),
          ),
        ),
      if (!pending && visible.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 44, horizontal: 20),
          child: Column(
            spacing: 8,
            children: [
              Icon(
                LucideIcons.search,
                size: 36,
                color: context.colors.labelTertiary,
              ),
              Text(
                '没有找到“${value.trim()}”',
                style: context.type.caption.copyWith(
                  color: context.colors.labelTertiary,
                ),
              ),
            ],
          ),
        ),
      for (final (index, r) in visible.indexed)
        AideaSearchResult(
          title: r.info.title,
          key: !widget.sheet && index == selected ? selectedRow : null,
          selected: index == selected,
          subtitle: r.snippet.isEmpty ? null : r.snippet,
          match: query,
          when: _historyTime(r.info.createdAt, now),
          icon: summaries[r.info.id]?.tasks.isNotEmpty == true
              ? LucideIcons.listChecks
              : summaries[r.info.id]?.artifact == true
              ? LucideIcons.fileText
              : LucideIcons.sparkles,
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
                    widget.onFilterChanged(f);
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

String _historySnippet(String text, [Match? hit]) {
  final graphemes = text.characters;
  if (hit == null) {
    return '${graphemes.take(40)}${graphemes.length > 40 ? '…' : ''}';
  }

  // Translate match offsets to whole graphemes before taking context. A match
  // can itself lie inside a joined emoji or a base letter with combining marks.
  final edges = [0];
  for (final character in graphemes) {
    edges.add(edges.last + character.length);
  }
  final first = edges.indexWhere((edge) => edge > hit.start) - 1;
  final after = edges.indexWhere((edge) => edge >= hit.end);
  final start = math.max(0, first - 16);
  final end = math.min(edges.length - 1, after + 22);
  return '${start > 0 ? '…' : ''}${text.substring(edges[start], edges[end])}${end < edges.length - 1 ? '…' : ''}';
}

String _conversationDay(DateTime? date, DateTime now) {
  if (date == null) return '更早';
  final days = DateTime.utc(
    now.year,
    now.month,
    now.day,
  ).difference(DateTime.utc(date.year, date.month, date.day)).inDays;
  return switch (days) {
    <= 0 => '今天',
    1 => '昨天',
    <= 7 => '前 7 天',
    _ => '更早',
  };
}

String _historyTime(DateTime? date, DateTime now) {
  final day = _conversationDay(date, now);
  return day == '今天' && date != null ? DateFormat('HH:mm').format(date) : day;
}
