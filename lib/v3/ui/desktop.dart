import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:intl/intl.dart';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:aidea_design/aidea_design.dart';
import 'package:flutter_agent_harness/harness.dart' show ThinkingLevel;
import 'package:path/path.dart' as p;
import '../agent/service.dart';
import '../agent/session.dart';
import '../agent/projection.dart';
import '../app/services.dart';
import '../capabilities/config.dart';
import '../capabilities/service.dart';
import '../models/config.dart';
import '../models/router.dart';
import '../security/secret_store.dart';
import '../settings/store.dart';
part 'thread.dart';
part 'preferences.dart';
part 'account.dart';
part 'editors.dart';

const gap = AideaSpacing.s3;
const inset = EdgeInsets.all(AideaSpacing.s4);

Future<void> guard(BuildContext context, Future<void> Function() action) async {
  try {
    await action();
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e is StateError ? e.message : '操作失败，请检查配置与权限')),
      );
    }
  }
}

Future<T?> modal<T>(
  BuildContext context,
  Widget content, {
  double width = 440,
  EdgeInsets padding = inset,
}) => showDialog<T>(
  context: context,
  barrierColor: context.colors.scrim,
  builder: (c) => Dialog(
    backgroundColor: Colors.transparent,
    elevation: 0,
    child: SizedBox(
      width: width,
      child: AideaGlassSurface(
        tier: AideaGlassTier.thick,
        padding: padding,
        child: content,
      ),
    ),
  ),
);

String displayPath(String path) {
  final home = Platform.environment['HOME'];
  if (home != null && p.isWithin(home, path)) {
    return p.join('~', p.relative(path, from: home));
  }
  return path;
}

Future<String?> choose([String kind = 'directory']) async {
  try {
    return await MacSecretStore.channel.invokeMethod<String>(kind);
  } on PlatformException catch (e) {
    if (e.code == 'bookmark') throw StateError('目录授权失败，请重新授权');
    rethrow;
  }
}

class Desktop extends StatefulWidget {
  const Desktop(this.app, {super.key});
  final V3AppServices app;
  @override
  State<Desktop> createState() => _DesktopState();
}

typedef _Draft = ({String text, List<String> files, String root});
typedef _DraftScope = (String?, String);

class _DesktopState extends State<Desktop> {
  V3AppServices get app => widget.app;
  AgentService get agent => app.agent;
  V3SettingsStore get settings => app.settings;
  final input = TextEditingController(), search = TextEditingController();
  final focus = FocusNode();
  final opened = <String, AgentSession>{};
  final attachments = <String>[];
  // Pin ownership on the first edit, not when navigating away. The live
  // picker path may disappear or point elsewhere while a draft is open.
  String? _editorRoot;
  void _trackEditor() {
    if (!_hasDraft) {
      _editorRoot = null;
    } else {
      _editorRoot ??= _scope?.$2;
    }
  }

  // In memory only. Never combine the editor's attachments with a pending send.
  final _drafts = <_DraftScope, List<_Draft>>{};
  // Keep the picker spelling for display and bookmarks. Only compare resolved
  // roots, including before a welcome draft has been assigned a session ID.
  String? get _resolvedRoot {
    final path = workspace;
    if (path == null) return null;
    try {
      final dir = Directory(path);
      return dir.existsSync() ? dir.resolveSymbolicLinksSync() : null;
    } on FileSystemException {
      return null;
    }
  }

  _DraftScope? get _scope {
    final root = current == null ? _resolvedRoot : info?.workspace;
    return root == null ? null : (current, root);
  }

  _Draft _snapshot(String text, String root) =>
      (text: text, files: List<String>.unmodifiable(attachments), root: root);

  int _editorRevision = 0;
  void _load(_Draft? draft) {
    _editorRevision++;
    _editorRoot = draft?.root;
    attachments
      ..clear()
      ..addAll(draft?.files ?? const []);
    input.value = TextEditingValue(
      text: draft?.text ?? '',
      selection: TextSelection.collapsed(offset: draft?.text.length ?? 0),
    );
  }

  bool get _hasDraft => input.text.isNotEmpty || attachments.isNotEmpty;

  bool _canLeaveEditor() {
    if (!_hasDraft) return true;
    _trackEditor();
    if (_editorRoot == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('无法暂存草稿，请先选择可用的工作区')));
      return false;
    }
    return true;
  }

  bool _saveEditor({bool first = true}) {
    if (!_canLeaveEditor()) return false;
    if (!_hasDraft) return true;
    final root = _editorRoot!;
    final queue = _drafts[(current, root)] ??= [];
    queue.insert(first ? 0 : queue.length, _snapshot(input.text, root));
    return true;
  }

  void _restore(_DraftScope scope, _Draft draft) {
    if (!mounted) return;
    setState(() {
      if (scope != _scope || !_saveEditor()) {
        (_drafts[scope] ??= []).insert(0, draft);
        return;
      }
      // Keep the next message accessible while the blocked original is retried.
      _load(draft);
    });
  }

  void _switchDraft() => setState(() {
    final queue = _drafts[_scope];
    if (queue == null || queue.isEmpty) return;
    if (_saveEditor(first: false)) _load(queue.removeAt(0));
  });

  void syncWorkspace() {
    if (current != null) return;
    final root = _resolvedRoot;
    if (root == null) return;
    if (_editorRoot != null && root != _editorRoot) {
      if (_saveEditor()) setState(() => _load(null));
    } else {
      _trackEditor();
    }
  }

  String? current;
  AgentSession? get session => opened[current];
  SessionInfo? get info =>
      agent.sessions.where((s) => s.id == current).firstOrNull;
  String? get workspace => info?.workspace ?? settings.workspace;
  bool archived = false, creating = false;
  int selection = 0, accessRevision = 0;
  @override
  void initState() {
    super.initState();
    input.addListener(_trackEditor);
    settings.addListener(syncWorkspace);
    final id = agent.selected;
    if (id != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && selection == 0) select(id);
      });
    }
    if (app.account.signedIn) app.models.refreshCatalog();
  }

  @override
  void dispose() {
    settings.removeListener(syncWorkspace);
    input.dispose();
    search.dispose();
    focus.dispose();
    super.dispose();
  }

  void start() {
    selection++;
    setState(() {
      if (!_saveEditor()) return;
      current = null;
      _load(null);
      archived = false;
      search.clear();
    });
  }

  Future<void> select(String id) => guard(context, () async {
    // Opening can wait for the session lock. Save the latest edits only once
    // that wait succeeds, before committing the navigation and restart target.
    if (!_canLeaveEditor()) return;
    final ticket = ++selection;
    final next = await agent.open(id);
    if (!mounted || selection != ticket || !_saveEditor()) return;
    setState(() {
      opened[id] = next;
      current = id;
      final queue = _drafts[_scope];
      _load(queue == null || queue.isEmpty ? null : queue.removeAt(0));
    });
    await agent.select(id);
  });
  void preferences([int tab = 0]) => modal<void>(
    context,
    _Preferences(app, tab, info?.workspace),
    width: 800,
    padding: EdgeInsets.zero,
  );
  void account() => showAccount(context, app, () => preferences(1));
  Future<void> directory() => guard(context, () async {
    final dir = await choose();
    if (dir != null && mounted) {
      await settings.save(workspace: dir);
    }
  });
  Future<void> reauthorize(String path) => guard(context, () async {
    final picked = await choose();
    if (picked == null || !mounted) return;
    await app.syncDirectories();
    if (!mounted) return;
    setState(() => accessRevision++);
    if (app.failedDirectories.value.contains(path)) {
      throw StateError(
        picked == path
            ? '授权失败，请重新授权：${displayPath(path)}'
            : '请重新授权原目录：${displayPath(path)}',
      );
    }
  });
  Future<void> attach() => guard(context, () async {
    if (workspace == null) return directory();
    final root = _resolvedRoot;
    if (root == null) throw StateError('无法访问工作区，请重新选择目录');
    final ticket = selection;
    // A picker opened for the next draft may return after a blocked send.
    final revision = _editorRevision;
    final file = await choose('file');
    if (file == null ||
        !mounted ||
        ticket != selection ||
        revision != _editorRevision ||
        root != _resolvedRoot) {
      return;
    }
    final path = File(file).resolveSymbolicLinksSync();
    if (!p.isWithin(root, path)) throw StateError('请选择工作区内的文件');
    final relative = p.relative(path, from: root);
    syncWorkspace();
    if (!attachments.contains(relative)) {
      _editorRoot = root;
      setState(() => attachments.add(relative));
    }
  });
  Future<void> send(String text) => guard(context, () async {
    if (creating || session?.busy == true) return;
    if (session?.acceptsText == false) {
      input.text = text;
      return;
    }
    final root = _resolvedRoot;
    if (attachments.isNotEmpty) {
      try {
        if (root == null || root != _editorRoot) {
          throw StateError('工作区已更改');
        }
        for (final name in attachments) {
          final file = File(p.join(root, name));
          if (!file.existsSync() ||
              !p.isWithin(root, file.resolveSymbolicLinksSync())) {
            throw StateError('附件已更改');
          }
        }
      } catch (_) {
        input.text = text;
        setState(() {
          attachments.clear();
          _trackEditor();
        });
        throw StateError('工作区或附件已更改，请重新选择文件');
      }
    }
    if (current != null && info == null) {
      start();
      input.text = text;
      throw StateError('会话不存在或已删除');
    }
    if (workspace == null || (info?.model ?? settings.model) == null) {
      input.text = text;
      if (workspace == null) {
        await directory();
      } else {
        preferences(1);
      }
      return;
    }
    final model = (info?.model ?? settings.model)!;
    if (root == null) throw StateError('无法访问工作区，请重新选择目录');
    if (_editorRoot != null && root != _editorRoot) {
      throw StateError('工作区已更改，请切回原工作区发送草稿');
    }
    final draft = _snapshot(
      input.text.trim() == text ? input.text : text,
      root,
    );
    final files = draft.files;
    try {
      app.models.requireAvailable(model);
      if (root != _resolvedRoot || (files.isNotEmpty && attachments.isEmpty)) {
        throw StateError('工作区已更改，请确认后重新发送');
      }
    } on StateError {
      if (input.text.isEmpty && root == _resolvedRoot) input.text = text;
      rethrow;
    }
    final message = [
      text,
      if (files.isNotEmpty) '工作区附件：${jsonEncode(files)}',
    ].join('\n').trim();
    setState(() => _load(null));
    var id = current;
    _DraftScope recovery = (id, root);
    if (id == null) {
      final ticket = ++selection;
      setState(() => creating = true);
      try {
        id = await agent.create(
          message.characters.take(24).toString(),
          workspace: Directory(root),
          model: model,
        );
        // The picker may use an alias. Capture the stored workspace before
        // opening the session, even if opening fails or selection changes.
        recovery = (id, agent.info(id).workspace);
        final next = await agent.open(id);
        if (!mounted || ticket != selection) {
          _restore(recovery, draft);
          return;
        }
        // Type-ahead belongs to the welcome page until this session opens.
        // Only a draft from the same workspace may follow it into the session.
        final park = _hasDraft && _editorRoot != recovery.$2;
        if (park && !_saveEditor()) {
          _restore(recovery, draft);
          return;
        }
        setState(() {
          if (park) _load(null);
          current = id;
          opened[id!] = next;
          archived = false;
        });
      } catch (_) {
        _restore(recovery, draft);
        rethrow;
      } finally {
        if (mounted) setState(() => creating = false);
      }
    }
    try {
      if (session!.conversation.status == 'paused') {
        await agent.resumeWithAnswer(id, QuestionAnswer.text(message));
      } else {
        await agent.send(id, message);
      }
    } on ModelUnavailable {
      _restore(recovery, draft);
      rethrow;
    }
  });
  Future<void> menu(SessionInfo s) => guard(context, () async {
    final action = await modal<String>(
      context,
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            s.title,
            style: context.type.heading,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          Text(s.workspace, style: context.type.caption),
          for (final item in [
            '重命名',
            s.pinned ? '取消置顶' : '置顶',
            s.archived ? '取消归档' : '归档',
            '删除',
          ])
            AideaButtonListItem(
              item,
              danger: item == '删除',
              onPressed: () => Navigator.pop(context, item),
            ),
        ],
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case '重命名':
        var title = s.title;
        final result = await modal<String>(
          context,
          Column(
            mainAxisSize: MainAxisSize.min,
            spacing: gap,
            children: [
              AideaTextField(
                placeholder: s.title,
                onChanged: (v) => title = v.trim(),
                onSubmitted: (v) => Navigator.pop(context, v.trim()),
              ),
              AideaButton('保存', onPressed: () => Navigator.pop(context, title)),
            ],
          ),
        );
        if (result != null && result.isNotEmpty) {
          await agent.edit(s.id, title: result);
        }
      case '删除':
        if (await showAideaDialog(
              context,
              title: '删除对话？',
              message: s.title,
              danger: true,
              confirm: '删除',
            ) ==
            true) {
          if (!mounted) return;
          // Detach listeners before the service disposes the session.
          setState(() => opened.remove(s.id));
          if (current == s.id) start();
          _drafts.removeWhere((key, _) => key.$1 == s.id);
          await agent.delete(s.id);
        }
      case '置顶' || '取消置顶':
        await agent.edit(s.id, pinned: !s.pinned);
      default:
        await agent.edit(s.id, archived: !s.archived);
    }
  });
  AideaSidebar sidebar() {
    final user = app.account.user?.user;
    final rows = agent.sessions.reversed.where(
      (s) =>
          s.archived == archived &&
          s.title.toLowerCase().contains(search.text.toLowerCase()),
    );
    return AideaSidebar(
      header: Column(
        spacing: gap,
        children: [
          SizedBox(
            height: AideaSpacing.sidebarToolbar,
            child: Row(
              children: [
                const Spacer(),
                Builder(
                  builder: (c) => AideaIconButton(
                    Icons.view_sidebar_outlined,
                    tooltip: '收起侧栏',
                    onPressed: AideaAppShell.of(c).toggleSidebar,
                  ),
                ),
                AideaIconButton(
                  Icons.edit_square,
                  tooltip: '新建任务',
                  onPressed: start,
                ),
              ],
            ),
          ),
          Row(
            children: [
              Image.asset(
                'assets/aidea.webp',
                package: 'aidea_design',
                width: AideaSpacing.sidebarIcon,
                height: AideaSpacing.sidebarIcon,
              ),
              const SizedBox(width: gap),
              Flexible(
                child: Text(
                  'AIdea',
                  style: context.type.sidebarBrand,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: gap),
              const AideaBadge('V3'),
            ],
          ),
          AideaTextField(
            controller: search,
            focusNode: focus,
            leading: const Icon(Icons.search),
            placeholder: '搜索对话',
            onChanged: (_) => setState(() {}),
          ),
          AideaNavItem(
            '新对话',
            icon: Icons.edit_outlined,
            onPressed: start,
            trailing: const AideaKeycap('⌘N'),
          ),
          AideaNavItem(
            '已归档',
            icon: Icons.archive_outlined,
            selected: archived,
            onPressed: () => setState(() => archived = !archived),
          ),
        ],
      ),
      footer: Row(
        children: [
          Expanded(
            child: AideaButtonListItem(
              user?.displayName() ?? '游客模式',
              subtitle: app.account.signedIn
                  ? '${app.account.quota?.total ?? "—"} 智慧果'
                  : '登录 AIdea',
              leading: CircleAvatar(
                radius: context.aidea.metrics.smallIcon,
                backgroundColor: context.colors.accentFill,
                foregroundImage: user?.avatar?.startsWith('https://') == true
                    ? NetworkImage(user!.avatar!)
                    : null,
                child: Icon(Icons.person, color: context.colors.onAccent),
              ),
              onPressed: account,
            ),
          ),
          AideaIconButton(
            Icons.settings_outlined,
            tooltip: '设置',
            onPressed: preferences,
          ),
        ],
      ),
      child: Column(
        children: [
          for (final pinned in [true, false])
            if (rows.any((s) => s.pinned == pinned))
              AideaSection(
                title: pinned ? '置顶' : '最近',
                child: Column(
                  children: [
                    for (final s in rows.where((s) => s.pinned == pinned))
                      AideaButtonListItem(
                        s.title,
                        selected: s.id == current,
                        subtitle: p.basename(s.workspace),
                        onPressed: () => select(s.id),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (opened[s.id]?.approvals.isNotEmpty == true)
                              const AideaBadge('审批')
                            else if (opened[s.id]?.busy == true)
                              const AideaProgressRing(),
                            AideaIconButton(
                              Icons.more_horiz,
                              tooltip: '对话操作',
                              onPressed: () => menu(s),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      agent,
      app.account,
      app.failedDirectories,
      settings,
      ...opened.values,
    ]),
    builder: (context, _) {
      final s = session, meta = info;
      final busy = creating || s?.busy == true;
      final saved = _drafts.isEmpty ? null : _drafts[_scope]?.firstOrNull;
      return CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyN, meta: true): start,
          const SingleActivator(LogicalKeyboardKey.keyK, meta: true):
              focus.requestFocus,
          const SingleActivator(LogicalKeyboardKey.comma, meta: true):
              preferences,
        },
        child: Scaffold(
          body: AideaAppShell(
            sidebar: sidebar(),
            sidebarHasToggle: true,
            inspectorFraction: s == null ? .26 : .46,
            wrapToolbar: false,
            toolbar: Align(
              alignment: Alignment.centerLeft,
              child: _Models(app, meta, () => preferences(1)),
            ),
            inspector: _Inspector(
              app,
              s,
              workspace,
              key: ValueKey(accessRevision),
            ),
            dock: Column(
              mainAxisSize: MainAxisSize.min,
              spacing: AideaSpacing.s1,
              children: [
                if (app.failedDirectories.value.isNotEmpty)
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.sizeOf(context).height * .24,
                    ),
                    child: SingleChildScrollView(
                      primary: false,
                      child: Column(
                        children: [
                          for (final path in app.failedDirectories.value)
                            AideaButtonListItem(
                              '目录授权失效，请重新授权',
                              key: ValueKey(path),
                              subtitle: displayPath(path),
                              leading: const Icon(Icons.folder_off_outlined),
                              chevron: true,
                              onPressed: () => reauthorize(path),
                            ),
                        ],
                      ),
                    ),
                  ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: AideaChip(
                    workspace == null ? '选择工作区' : p.basename(workspace!),
                    leading: const Icon(Icons.folder_outlined),
                    onPressed: meta == null
                        ? directory
                        : () => guard(
                            context,
                            () => MacSecretStore.channel.invokeMethod<void>(
                              'reveal',
                              workspace,
                            ),
                          ),
                  ),
                ),
                if (saved != null)
                  AideaButtonListItem(
                    '切换草稿',
                    subtitle: saved.text.isEmpty
                        ? saved.files.join('、')
                        : saved.text,
                    leading: const Icon(Icons.swap_vert_rounded),
                    value: saved.files.isEmpty
                        ? null
                        : '${saved.files.length} 个附件',
                    disabled: busy,
                    onPressed: _switchDraft,
                  ),
                AideaComposer(
                  controller: input,
                  clearOnSend: false,
                  onSend: send,
                  enabled: s?.acceptsText ?? true,
                  busy: busy,
                  placeholder: busy ? '任务进行中，可以先写下一条' : '给 AIdea 发送消息',
                  onStop: s == null
                      ? null
                      : () => guard(context, s.cancelAsync),
                  attachments: attachments.toList(),
                  onAttach: s?.acceptsText == false ? null : attach,
                  onRemove: (f) => setState(() {
                    attachments.remove(f);
                    _trackEditor();
                  }),
                  tools: settings.approval != ApprovalMode.deny,
                  onTools: (_) => preferences(2),
                  thinking:
                      settings.canThink(meta?.model ?? settings.model) &&
                      (meta?.thinking ?? settings.thinking) !=
                          ThinkingLevel.off,
                  onThinking: settings.canThink(meta?.model ?? settings.model)
                      ? (_) => level(meta)
                      : null,
                ),
                Text('AIdea 也会出错，重要信息请核对', style: context.type.caption),
              ],
            ),
            child: s == null || meta == null
                ? welcome()
                : _Thread(
                    key: ValueKey(meta.id),
                    session: s,
                    agent: agent,
                    id: meta.id,
                    account: account,
                    reauthenticate: () => showAccount(
                      context,
                      app,
                      () => preferences(1),
                      reauth: true,
                    ),
                    models: _Models(
                      app,
                      meta,
                      () => preferences(1),
                      switching: true,
                    ),
                    start: start,
                  ),
          ),
        ),
      );
    },
  );
  void level(SessionInfo? meta) {
    modal<void>(
      context,
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final v in ThinkingLevel.values)
            AideaButtonListItem(
              AideaReasoning.values.byName(v.name).label,
              checked: v == (meta?.thinking ?? settings.thinking),
              onPressed: () {
                Navigator.pop(context);
                guard(
                  context,
                  () => meta == null
                      ? settings.save(thinking: v)
                      : agent.edit(meta.id, thinking: v),
                );
              },
            ),
        ],
      ),
    );
  }

  Widget welcome() {
    final hour = DateTime.now().hour;
    final greeting = hour < 12
        ? '早上好'
        : hour < 18
        ? '下午好'
        : '晚上好';
    return Center(
      child: SingleChildScrollView(
        padding: inset,
        child: AideaEmptyState(
          title: [greeting, ?app.account.user?.user.displayName()].join('，'),
          subtitle: '今天想让我帮你做点什么？',
          starters: [
            AideaStarter(
              '整理本周周报',
              subtitle: '根据日历和提交记录生成',
              icon: Icons.trending_up,
              color: context.colors.blue,
              prompt: '根据这周的日历和提交记录，帮我写周报',
            ),
            AideaStarter(
              '规划一次短途旅行',
              subtitle: '周末带爸妈去杭州',
              icon: Icons.place_outlined,
              color: context.colors.positive,
              prompt: '周末带爸妈去杭州，两天一夜，少走路，帮我排个行程',
            ),
            AideaStarter(
              '读文件并总结',
              subtitle: '找出合同里的付款与违约条款',
              icon: Icons.description_outlined,
              color: context.colors.caution,
              prompt: '总结这份合同里的付款和违约条款',
            ),
            AideaStarter(
              '比较后给建议',
              subtitle: '换一台适合出差的笔记本',
              icon: Icons.auto_awesome_outlined,
              color: context.colors.purple,
              prompt: '经常出差，预算 8000，笔记本怎么选？',
            ),
          ],
          onPrompt: (v) => input.text = v,
        ),
      ),
    );
  }
}
