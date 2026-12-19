import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:crypto/crypto.dart';
import 'package:intl/intl.dart';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/services.dart';
import 'package:aidea_design/aidea_design.dart';
import 'package:flutter_agent_harness/harness.dart' show ThinkingLevel;
import 'package:path/path.dart' as p;
import '../account/controller.dart';
import '../agent/service.dart';
import '../agent/session.dart';
import '../agent/projection.dart';
import '../app/services.dart';
import '../capabilities/browser_login.dart';
import '../capabilities/config.dart';
import '../capabilities/service.dart';
import '../models/config.dart';
import '../models/reasoning.dart';
import '../security/secret_store.dart';
import '../settings/store.dart';
part 'thread.dart';
part 'tasks.dart';
part 'artifacts.dart';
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
}) => showAideaGlassDialog<T>(
  context: context,
  builder: (c) => Dialog(
    backgroundColor: Colors.transparent,
    elevation: 0,
    child: SizedBox(
      width: width,
      child: AideaOverlaySurface(
        tier: AideaGlassTier.thick,
        radius: BorderRadius.circular(c.aidea.radii.sheet),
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

class _KeychainNotice extends StatelessWidget {
  const _KeychainNotice(this.app);
  final V3AppServices app;

  @override
  Widget build(BuildContext context) {
    final store = app.keychain!;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .18,
      ),
      child: SingleChildScrollView(
        child: Column(
          children: [
            for (final key in store.blockedKeys)
              AideaButtonListItem(
                key == AccountController.sessionKey
                    ? '恢复 AIdea 登录需要访问钥匙串'
                    : key.startsWith('byok.')
                    ? '需要从钥匙串读取 ${key.split('.')[1]} 的模型密钥'
                    : '需要从钥匙串读取 MCP 服务 ${key.split('.')[1]} 的凭据',
                leading: const Icon(LucideIcons.lockKeyhole),
                value: '授权访问',
                disabled: store.retrying,
                onPressed: () =>
                    guard(context, () => app.retryKeychainAccess(key)),
              ),
          ],
        ),
      ),
    );
  }
}

class Desktop extends StatefulWidget {
  const Desktop(this.app, {super.key});
  final V3AppServices app;
  @override
  State<Desktop> createState() => _DesktopState();
}

typedef _Draft = ({
  String text,
  String? quote,
  List<String> files,
  String root,
});
typedef _DraftScope = (String?, String);

class _DesktopState extends State<Desktop> {
  V3AppServices get app => widget.app;
  AgentService get agent => app.agent;
  V3SettingsStore get settings => app.settings;
  final input = TextEditingController(), search = TextEditingController();
  final hud = AideaHudController();
  late final StreamSubscription<(AgentSession, String)> completions;
  final focus = FocusNode(), editorFocus = FocusNode();
  final shell = GlobalKey<AideaAppShellState>();
  final tasksKey = GlobalKey(),
      moreKey = GlobalKey(),
      workspaceKey = GlobalKey();
  _Preview? preview;

  bool hasPreviewFiles(Conversation c) =>
      c.artifacts.values.any((a) => a.operation != 'delete_file') ||
      _attachmentPaths(c).isNotEmpty;

  Future<void> showTaskDetails() async {
    final id = current;
    if (id == null) return;
    final target = await modal<_Preview>(
      context,
      Builder(
        builder: (c) => _Inspector(
          app,
          session,
          workspace,
          null,
          (value) => Navigator.pop(c, value),
          setQuote,
          () => Navigator.pop(c),
        ),
      ),
      width: 560,
      padding: EdgeInsets.zero,
    );
    if (mounted && target != null && current == id) showPreview(target);
  }

  void showPreview(_Preview? next) {
    final c = session?.conversation;
    if (c == null) return;
    if (next == null && !hasPreviewFiles(c)) {
      setState(resetPanel);
      showTaskDetails();
      return;
    }
    setState(() => preview = next);
    shell.currentState!.showInspector(true);
  }

  void resetPanel() {
    preview = null;
    shell.currentState?.showInspector(false);
    shell.currentState?.closeDrawer();
  }

  String? quote;
  void setQuote(String? source) {
    final text = source?.trim().replaceAll(RegExp(r'\s+'), ' ');
    setState(() {
      quote = text == null || text.isEmpty
          ? null
          : text.characters.length > 80
          ? '${text.characters.take(78)}…'
          : text;
      _trackEditor();
    });
    editorFocus.requestFocus();
  }

  void suggest(String text) {
    final prefix = input.text.isEmpty ? '' : '${input.text}\n';
    input.value = TextEditingValue(
      text: '$prefix$text',
      selection: TextSelection.collapsed(offset: prefix.length + text.length),
    );
    editorFocus.requestFocus();
  }

  Future<void> voice() => guard(context, () async {
    editorFocus.requestFocus();
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || !editorFocus.hasFocus) return;
    if (await MacSecretStore.channel.invokeMethod<bool>('dictate') != true &&
        mounted) {
      hud.show('请使用 macOS 听写快捷键，或在系统设置的键盘中启用听写');
    }
  });

  bool get desktopPlatform =>
      (!context.aidea.touch && (Platform.isMacOS || Platform.isWindows)) ||
      const {
        TargetPlatform.macOS,
        TargetPlatform.windows,
      }.contains(Theme.of(context).platform);
  bool switching = false;
  void mobileNotice(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> workspaceMenu(BuildContext anchor, {bool right = false}) async {
    if (app.capabilities.mobile) {
      mobileNotice('当前仅可访问应用内的 Workspace');
      return;
    }
    final ticket = selection;
    final path = workspace;
    final recent = settings.recentWorkspaces
        .where((item) => item != path)
        .take(4);
    final windows = Theme.of(context).platform == TargetPlatform.windows;
    final result = await showAideaMenu<String>(
      anchor,
      width: 310,
      alignRight: right,
      items: [
        if (path != null) ...[
          AideaMenuEntry.header(
            p.basename(path),
            subtitle: path,
            icon: LucideIcons.folder,
          ),
          const AideaMenuEntry.divider(),
        ],
        if (recent.isNotEmpty) ...[
          const AideaMenuEntry.header('最近使用'),
          for (final item in recent)
            AideaMenuEntry(
              p.basename(item),
              subtitle: displayPath(item),
              icon: LucideIcons.folder,
              value: item,
            ),
          const AideaMenuEntry.divider(),
        ],
        AideaMenuEntry(
          '选择其他文件夹…',
          value: 'choose',
          icon: LucideIcons.plus,
          shortcut: windows ? 'Ctrl O' : '⌘O',
        ),
        if (path != null) ...[
          AideaMenuEntry(
            windows ? '在资源管理器中打开' : '在访达中打开',
            value: 'open',
            icon: LucideIcons.externalLink,
          ),
          const AideaMenuEntry('复制完整路径', value: 'copy', icon: LucideIcons.copy),
        ],
      ],
    );
    if (!mounted ||
        ticket != selection ||
        result == null ||
        workspace != path) {
      return;
    }
    switch (result) {
      case 'choose':
        await directory();
      case 'copy':
        await Clipboard.setData(ClipboardData(text: path!));
        if (mounted) hud.show('已复制完整路径');
      case 'open':
        await guard(context, () async {
          if (await MacSecretStore.channel.invokeMethod<bool>(
                'openDirectory',
                path,
              ) !=
              true) {
            throw StateError('无法打开文件夹');
          }
        });
      default:
        await directory(result);
    }
  }

  Future<void> workspaceAction() async {
    final path = workspace;
    if (current == null || path == null) return directory();
    await guard(
      context,
      () => MacSecretStore.channel.invokeMethod<void>('reveal', path),
    );
  }

  Future<void> attachmentMenu(BuildContext anchor) async {
    final ticket = selection;
    final result = await showAideaMenu<String>(
      anchor,
      width: 260,
      alignRight: false,
      items: [
        const AideaMenuEntry(
          '添加工作区文件',
          icon: LucideIcons.paperclip,
          value: 'file',
        ),
        AideaMenuEntry(
          current == null ? '选择工作区' : '在访达中显示工作区',
          icon: LucideIcons.folderOpen,
          value: 'folder',
        ),
        if (workspace != null) AideaMenuEntry.header(displayPath(workspace!)),
      ],
    );
    if (!mounted || ticket != selection) return;
    if (result == 'folder') await workspaceAction();
    if (result == 'file') await attach();
  }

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
    final root = current == null ? _resolvedRoot : session?.workspace.path;
    return root == null ? null : (current, root);
  }

  _Draft _snapshot(String text, String root) => (
    text: text,
    quote: quote,
    files: List<String>.unmodifiable(attachments),
    root: root,
  );

  int _editorRevision = 0;
  void _load(_Draft? draft) {
    _editorRevision++;
    _editorRoot = draft?.root;
    quote = draft?.quote;
    attachments
      ..clear()
      ..addAll(draft?.files ?? const []);
    input.value = TextEditingValue(
      text: draft?.text ?? '',
      selection: TextSelection.collapsed(offset: draft?.text.length ?? 0),
    );
  }

  bool get _hasDraft =>
      quote != null || input.text.isNotEmpty || attachments.isNotEmpty;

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
  String? get workspace =>
      session?.workspace.path ?? info?.workspace ?? settings.workspace;
  bool archived = false, creating = false, allTasks = false;
  int selection = 0, accessRevision = 0;
  @override
  void initState() {
    super.initState();
    completions = agent.completedTurns.listen((receipt) {
      final (source, runId) = receipt;
      if (mounted &&
          settings.completionAlerts &&
          taskSucceeded(source.conversation, runId)) {
        hud.show('任务已完成');
      }
    });
    input.addListener(_trackEditor);
    settings.addListener(syncWorkspace);
    final id = agent.selected;
    if (id != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && selection == 0) select(id);
      });
    }
    app.credentialsReady.then((_) {
      if (mounted && app.account.signedIn) app.models.refreshCatalog();
    }).ignore();
  }

  @override
  void dispose() {
    settings.removeListener(syncWorkspace);
    app.showSession(null);
    input.dispose();
    search.dispose();
    unawaited(completions.cancel());
    hud.dispose();
    focus.dispose();
    editorFocus.dispose();
    super.dispose();
  }

  void start() {
    selection++;
    setState(() {
      if (!_saveEditor()) return;
      resetPanel();
      allTasks = false;
      current = null;
      app.showSession(null);
      _load(null);
      archived = false;
      search.clear();
    });
  }

  Future<void> select(String id, {bool reveal = false}) =>
      guard(context, () async {
        if (!_canLeaveEditor()) return;
        final ticket = ++selection;
        final previousRoot = workspace;
        try {
          await agent.select(
            id,
            canCommit: () =>
                mounted && selection == ticket && _canLeaveEditor(),
            onSelected: (next) => setState(() {
              // No await since canCommit. Include edits made during the flush.
              _saveEditor();
              opened[id] = next;
              if (app.capabilities.mobile ||
                  current != id ||
                  previousRoot != next.workspace.path) {
                resetPanel();
              }
              allTasks = false;
              current = id;
              app.showSession(next);
              if (reveal) {
                final target = agent.info(id);
                archived = target.archived;
                if (!_matchesSearch(target)) search.clear();
              }
              final queue = _drafts[_scope];
              _load(queue == null || queue.isEmpty ? null : queue.removeAt(0));
            }),
          );
        } catch (_) {
          if (mounted && selection == ticket) rethrow;
        }
      });
  void preferences([int tab = 0]) {
    if (app.capabilities.mobile) {
      shell.currentState?.closeDrawer();
      showTouchPreferences(context, app, tab, info?.workspace);
      return;
    }
    app.settings.refresh();
    modal<void>(
      context,
      _Preferences(app, tab, info?.workspace),
      width: 800,
      padding: EdgeInsets.zero,
    );
  }

  void account() {
    if (app.capabilities.mobile) shell.currentState?.closeDrawer();
    if (app.account.signedIn) {
      preferences(5);
    } else {
      showAccount(context, app, () => preferences(1));
    }
  }

  Future<void> directory([String? recent]) => guard(context, () async {
    if (app.capabilities.mobile) return mobileNotice('当前仅可访问应用内的 Workspace');
    if (allTasks || switching) return;
    final ticket = selection;
    final id = current, old = workspace;
    final dir = recent ?? await choose();
    if (dir == null || !mounted || ticket != selection || old != workspace) {
      return;
    }
    if (id != null && !_canLeaveEditor()) return;
    setState(() => switching = true);
    try {
      await app.useWorkspace(id, dir);
    } finally {
      if (mounted) {
        setState(() {
          switching = false;
          if (current == id && old != workspace) {
            if (id != null) {
              _saveEditor();
              resetPanel();
              final queue = _drafts[_scope];
              _load(queue == null || queue.isEmpty ? null : queue.removeAt(0));
            }
          }
        });
      }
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
    if (creating || switching || session?.busy == true) return;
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
      if (draft.quote case final excerpt?) '> $excerpt\n',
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
          resetPanel();
          current = id;
          opened[id!] = next;
          app.showSession(next);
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
    } on StateError {
      // Admission can fail after another window switches the journal.
      // Keep the original root even if the index was refreshed meanwhile.
      _restore(recovery, draft);
      rethrow;
    }
  });
  Future<void> menu(SessionInfo s, [BuildContext? row]) =>
      guard(context, () async {
        final anchor = row ?? moreKey.currentContext!;
        final action = await showAideaMenu<String>(
          anchor,
          width: 236,
          alignRight: row == null,
          items: [
            const AideaMenuEntry('重命名', value: '重命名', icon: LucideIcons.pencil),
            AideaMenuEntry(
              s.pinned ? '取消置顶' : '置顶',
              value: '置顶',
              icon: s.pinned ? LucideIcons.pinOff : LucideIcons.pin,
            ),
            if (!app.capabilities.mobile)
              AideaMenuEntry(
                row == null ? '导出对话为 Markdown' : '导出为 Markdown',
                value: 'export',
                icon: LucideIcons.download,
              ),
            if (s.id == current && !allTasks)
              const AideaMenuEntry(
                '任务详情',
                value: '任务详情',
                icon: LucideIcons.listChecks,
              ),
            if (!desktopPlatform && !app.capabilities.mobile && row == null)
              AideaMenuEntry(
                '工作区 · ${p.basename(s.workspace)}',
                subtitle: displayPath(s.workspace),
                value: 'workspace',
                icon: LucideIcons.folder,
              ),
            AideaMenuEntry(
              s.archived ? '取消归档' : '归档',
              value: 'archive',
              icon: LucideIcons.archive,
            ),
            const AideaMenuEntry.divider(),
            AideaMenuEntry(
              row == null ? '删除对话' : '删除',
              value: '删除',
              danger: true,
              icon: LucideIcons.trash2,
            ),
          ],
        );
        if (!mounted || action == null) return;
        switch (action) {
          case 'workspace':
            if (anchor.mounted) await workspaceMenu(anchor, right: true);
          case 'export':
            final chat = await agent.open(s.id);
            if (mounted) {
              await exportMarkdown(
                context,
                s.title,
                [
                  '# ${s.title}',
                  for (final m in chat.conversation.messages)
                    '## ${m.role == 'user' ? '我' : 'AIdea'}\n\n${m.text}',
                ].join('\n\n'),
              );
            }
          case '任务详情':
            if (current == s.id) await showTaskDetails();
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
                  AideaButton(
                    '保存',
                    onPressed: () => Navigator.pop(context, title),
                  ),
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
          case '置顶':
            await agent.edit(s.id, pinned: !s.pinned);
          default:
            await agent.edit(s.id, archived: !s.archived);
        }
      });
  void showTasks() {
    selection++;
    setState(() {
      resetPanel();
      allTasks = true;
      // Keep the editor bound to its draft, but the chat is no longer visible.
      app.showSession(null);
    });
  }

  Future<void> tasks() async {
    final result = await showAideaPopover<({String? id})>(
      tasksKey.currentContext!,
      alignRight: true,
      width: 380,
      builder: (c) => _Tasks(
        agent,
        (id) => Navigator.pop(c, (id: id)),
        onViewAll: () => Navigator.pop(c, (id: null)),
      ),
    );
    if (!mounted || result == null) return;
    final id = result.id;
    if (id == null) return showTasks();
    await select(id, reveal: true);
  }

  final _matches = <String, String>{};
  int _searchVersion = 0;
  bool _searching = false;
  bool _matchesSearch(SessionInfo s) =>
      s.title.toLowerCase().contains(search.text.trim().toLowerCase()) ||
      _matches.containsKey(s.id);

  Future<void> _search(String value) async {
    final version = ++_searchVersion;
    final query = value.toLowerCase().trim();
    setState(() {
      _matches.clear();
      _searching = query.isNotEmpty;
    });
    if (query.isEmpty) return;
    await Future<void>.delayed(const Duration(milliseconds: 160));
    bool stale() =>
        !mounted ||
        version != _searchVersion ||
        search.text.trim().toLowerCase() != query;
    if (stale()) return;
    final hits = <String, String>{};
    for (final info in agent.sessions) {
      if (stale()) return;
      try {
        final live = agent.loaded(info.id);
        final messages = live == null
            ? await agent.searchMessages(info.id)
            : live.conversation.messages.map((m) => m.text);
        for (final raw in messages) {
          final text = (_attachmentMessage(raw)?.text ?? raw).replaceAll(
            RegExp(r'\s+'),
            ' ',
          );
          final start = text.toLowerCase().indexOf(query);
          if (start < 0 &&
              !taskIntentSummary(text).toLowerCase().contains(query)) {
            continue;
          }
          final left = math.max(0, start - 10);
          final right = math.min(
            text.length,
            math.max(start, 0) + query.length + 32,
          );
          hits[info.id] =
              '${left > 0 ? "…" : ""}${text.substring(left, right)}${right < text.length ? "…" : ""}';
          break;
        }
      } catch (_) {
        continue;
      }
    }
    if (!stale()) {
      setState(() {
        _matches.addAll(hits);
        _searching = false;
      });
    }
  }

  AideaSidebar sidebar() {
    final user = app.account.user?.user;
    final rows = agent.sessions.reversed.where(
      (s) => s.archived == archived && _matchesSearch(s),
    );
    final pending = opened.values.fold<int>(
      0,
      (n, s) => n + s.approvals.length,
    );
    final running = opened.values
        .where((s) => taskStatus(s) == AideaTaskStatus.running)
        .length;
    final paused = opened.values
        .where((s) => taskStatus(s) == AideaTaskStatus.paused)
        .length;
    final taskCount = pending;
    final now = DateTime.now();
    final today = DateTime.utc(now.year, now.month, now.day);
    String group(SessionInfo s) {
      if (s.pinned) return '置顶';
      final date = s.createdAt;
      if (date == null) return '更早';
      final days = today
          .difference(DateTime.utc(date.year, date.month, date.day))
          .inDays;
      return switch (days) {
        <= 0 => '今天',
        1 => '昨天',
        <= 7 => '前 7 天',
        _ => '更早',
      };
    }

    final groups = <String, List<SessionInfo>>{};
    for (final s in rows) {
      (groups[group(s)] ??= []).add(s);
    }
    // A phone drawer closes from its scrim, and "新对话" is listed below.
    final phone =
        app.capabilities.mobile &&
        MediaQuery.sizeOf(context).shortestSide < 600;
    return AideaSidebar(
      header: Column(
        children: [
          if (!phone)
            SizedBox(
              height: AideaSpacing.sidebarToolbar,
              child: Row(
                children: [
                  const Spacer(),
                  Builder(
                    builder: (c) => AideaIconButton(
                      LucideIcons.panelLeft,
                      tooltip: '收起侧栏',
                      onPressed: AideaAppShell.of(c).toggleSidebar,
                    ),
                  ),
                  const SizedBox(width: 2),
                  AideaIconButton(
                    LucideIcons.squarePen,
                    tooltip: '新建任务',
                    onPressed: start,
                  ),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 12),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(7),
                  child: Image.asset(
                    'assets/aidea.webp',
                    package: 'aidea_design',
                    width: AideaSpacing.sidebarIcon,
                    height: AideaSpacing.sidebarIcon,
                  ),
                ),
                const SizedBox(width: 9),
                Flexible(
                  child: Text(
                    'AIdea',
                    style: context.type.sidebarBrand,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 7),
                const AideaBadge('V3', subtle: true),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
            child: AideaTextField(
              controller: search,
              focusNode: focus,
              leading: const Icon(LucideIcons.search),
              trailing: context.aidea.touch ? null : const AideaKeycap('⌘K'),
              clearable: true,
              placeholder: '搜索对话',
              onChanged: _search,
            ),
          ),
          AideaNavItem(
            '新对话',
            selected: !allTasks && current == null && !archived,
            icon: LucideIcons.squarePen,
            onPressed: start,
            trailing: context.aidea.touch ? null : const AideaKeycap('⌘N'),
          ),
          AideaNavItem(
            '任务',
            icon: LucideIcons.listChecks,
            trailing: taskCount == 0
                ? running > 0
                      ? Text("$running 进行中", style: context.type.caption)
                      : paused > 0
                      ? Text("$paused 已暂停", style: context.type.caption)
                      : null
                : Container(
                    constraints: const BoxConstraints(
                      minWidth: 18,
                      minHeight: 18,
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    decoration: BoxDecoration(
                      color: context.colors.critical,
                      borderRadius: context.aidea.radii.pill,
                    ),
                    child: Text(
                      taskCount > 99 ? '99+' : '$taskCount',
                      textAlign: TextAlign.center,
                      style: context.type.control.copyWith(
                        fontSize: 11,
                        height: 1.6,
                        color: context.colors.onAccent,
                      ),
                    ),
                  ),
            selected: allTasks,
            onPressed: showTasks,
          ),
        ],
      ),
      footer: Row(
        children: [
          Expanded(
            child: AideaButtonListItem(
              user?.displayName() ??
                  (app.account.signedIn ? 'AIdea 账号' : '游客模式'),
              subtitle: app.account.signedIn
                  ? '${app.account.quota?.total ?? "—"} 智慧果'
                  : '登录 AIdea',
              leading: AideaAccountAvatar(
                name: user?.displayName(),
                image: user?.avatar?.startsWith('https://') == true
                    ? NetworkImage(user!.avatar!)
                    : null,
              ),
              onPressed: account,
            ),
          ),
          AideaIconButton(
            LucideIcons.settings,
            tooltip: '设置',
            onPressed: preferences,
          ),
        ],
      ),
      child: Column(
        children: [
          if (groups.isEmpty && search.text.trim().isNotEmpty)
            Padding(
              padding: inset,
              child: Text(
                _searching ? '正在搜索…' : '没有匹配的对话',
                style: context.type.caption,
              ),
            ),
          for (final title in ['置顶', '今天', '昨天', '前 7 天', '更早'])
            if (groups[title] case final items?)
              AideaSection(
                title: title,
                child: Column(
                  children: [
                    for (final s in items)
                      _SessionRow(
                        key: ValueKey(s.id),
                        info: s,
                        snippet: search.text.isEmpty ? null : _matches[s.id],
                        session: opened[s.id],
                        selected: !allTasks && s.id == current,
                        onSelect: () => select(s.id),
                        onMenu: (anchor) => menu(s, anchor),
                      ),
                  ],
                ),
              ),
          AideaNavItem(
            '已归档',
            icon: LucideIcons.archive,
            selected: archived,
            onPressed: () => setState(() => archived = !archived),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !app.capabilities.mobile || !allTasks,
    onPopInvokedWithResult: (didPop, _) {
      if (didPop || !allTasks || !app.capabilities.mobile) return;
      if (shell.currentState?.drawerOpen == true) return;
      setState(() {
        allTasks = false;
        app.showSession(session);
      });
    },
    child: Scaffold(body: _desktop()),
  );

  Widget _desktop() => ListenableBuilder(
    listenable: Listenable.merge([
      agent,
      app.account,
      app.failedDirectories,
      ?app.keychain,
      settings,
      ...opened.values,
      if (session != null) session!.conversation,
    ]),
    builder: (context, _) {
      final s = session, meta = info;
      final canInspect =
          !allTasks &&
          s != null &&
          meta != null &&
          (preview != null || hasPreviewFiles(s.conversation));
      final running = opened.values.where(
        (v) => taskStatus(v) == AideaTaskStatus.running,
      );
      final approvals = opened.values.fold<int>(
        0,
        (n, v) => n + v.approvals.length,
      );
      final busy = creating || switching || s?.busy == true;
      final profile = settings.profile(meta?.model ?? settings.model);
      final thinking = profile.resolve(meta?.thinking ?? settings.thinking);
      final tools = settings.approval == ApprovalMode.deny
          ? readTools
          : builtInTools;
      final count = !profile.supportsTools
          ? 0
          : tools.difference(app.capabilities.disabledTools).length;
      final saved = _drafts.isEmpty ? null : _drafts[_scope]?.firstOrNull;
      return CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyN, meta: true): start,
          const SingleActivator(LogicalKeyboardKey.keyK, meta: true): () {
            shell.currentState?.showSidebar(true);
            void focusSearch(Duration _) {
              if (!mounted || shell.currentState?.sidebarOpen != true) return;
              // The first animation frame can still have zero sidebar width.
              if (focus.context == null || !focus.canRequestFocus) {
                WidgetsBinding.instance.addPostFrameCallback(focusSearch);
                return;
              }
              focus.requestFocus();
              search.selection = TextSelection(
                baseOffset: 0,
                extentOffset: search.text.length,
              );
            }

            WidgetsBinding.instance.addPostFrameCallback(focusSearch);
          },
          if (!allTasks && desktopPlatform)
            const SingleActivator(LogicalKeyboardKey.keyO, meta: true):
                directory,
          if (!allTasks && Theme.of(context).platform == TargetPlatform.windows)
            const SingleActivator(LogicalKeyboardKey.keyO, control: true):
                directory,
          const SingleActivator(LogicalKeyboardKey.comma, meta: true):
              preferences,
        },
        child: AideaHudOverlay(
          controller: hud,
          child: AideaAppShell(
            key: shell,
            tasksKey: tasksKey,
            moreKey: moreKey,
            onTasks: tasks,
            taskCount: approvals,
            taskProgress: running.isEmpty
                ? null
                : running.map(taskProgress).reduce((a, b) => a + b) /
                      running.length,
            onMore: allTasks
                ? null
                : meta != null
                ? () => menu(meta)
                : null,
            sidebar: sidebar(),
            sidebarHasToggle: true,
            onNewConversation: start,
            inspectorFraction: s == null ? .26 : .46,
            wrapToolbar: false,
            onWindowDrag: Theme.of(context).platform == TargetPlatform.macOS
                ? (point) => MacSecretStore.channel.invokeMethod<void>(
                    'dragWindow',
                    [point.dx, point.dy],
                  )
                : null,
            extendBody: !allTasks && (s == null || meta == null),
            toolbar: allTasks
                ? null
                : LayoutBuilder(
                    builder: (context, box) {
                      final narrow = box.maxWidth < 640;
                      return Row(
                        mainAxisAlignment:
                            app.capabilities.mobile &&
                                MediaQuery.sizeOf(context).shortestSide < 600
                            ? MainAxisAlignment.center
                            : MainAxisAlignment.start,
                        spacing: gap,
                        children: [
                          Flexible(
                            child: _Models(app, meta, () => preferences(1)),
                          ),
                          if (desktopPlatform)
                            Flexible(
                              child: ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxWidth: narrow ? 42 : 204,
                                ),
                                child: IconTheme.merge(
                                  data: IconThemeData(
                                    color: context.colors.blue,
                                  ),
                                  child: AideaWorkspacePill(
                                    workspace == null
                                        ? '选择工作区'
                                        : p.basename(workspace!),
                                    key: workspaceKey,
                                    tooltip: workspace ?? '选择工作区',
                                    onPressed: () => workspaceMenu(
                                      workspaceKey.currentContext!,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
            inspector: !canInspect
                ? null
                : _Inspector(
                    app,
                    s,
                    workspace,
                    preview,
                    showPreview,
                    setQuote,
                    () => setState(resetPanel),
                    key: ValueKey(accessRevision),
                  ),
            dock: allTasks
                ? null
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    spacing: AideaSpacing.s1,
                    children: [
                      if (app.keychain?.blockedKeys.isNotEmpty == true)
                        _KeychainNotice(app),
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
                                    leading: const Icon(LucideIcons.folderX),
                                    chevron: true,
                                    onPressed: () => reauthorize(path),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      if (saved != null)
                        _DockExtra(
                          child: AideaButtonListItem(
                            '切换草稿',
                            subtitle: saved.text.isEmpty
                                ? saved.quote ?? saved.files.join('、')
                                : saved.text,
                            leading: const Icon(LucideIcons.arrowUpDown),
                            value: saved.files.isEmpty
                                ? null
                                : '${saved.files.length} 个附件',
                            disabled: busy,
                            onPressed: _switchDraft,
                          ),
                        ),
                      AideaComposer(
                        sendMode: settings.modifierSend
                            ? AideaSendMode.modifierEnter
                            : AideaSendMode.enter,
                        controller: input,
                        quote: quote,
                        onClearQuote: () => setQuote(null),
                        focusNode: editorFocus,
                        onAttachMenu:
                            app.capabilities.mobile || s?.acceptsText == false
                            ? null
                            : attachmentMenu,
                        onVoice:
                            app.capabilities.mobile || s?.acceptsText == false
                            ? null
                            : voice,
                        clearOnSend: false,
                        onSend: send,
                        enabled: s?.acceptsText ?? true,
                        busy: busy,
                        placeholder: busy ? '任务进行中，可以先写下一条' : '给 AIdea 发消息',
                        onStop: s == null
                            ? null
                            : () => guard(context, s.cancelAsync),
                        attachments: attachments.toList(),
                        onAttach:
                            app.capabilities.mobile || s?.acceptsText == false
                            ? null
                            : attach,
                        onRemove: (f) => setState(() {
                          attachments.remove(f);
                          _trackEditor();
                        }),
                        tools: count > 0,
                        toolCount: count,
                        onToolsMenu: (anchor) async {
                          final manage = await showAideaPopover<bool>(
                            anchor,
                            builder: (c) => ListenableBuilder(
                              listenable: settings,
                              builder: (c, _) => Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  AideaButtonListItem(
                                    '本地工具',
                                    value: '管理',
                                    chevron: true,
                                    onPressed: () => Navigator.of(c).pop(true),
                                  ),
                                  if (!profile.supportsTools)
                                    const Text('当前模型不支持工具')
                                  else
                                    toolRows(
                                      c,
                                      settings,
                                      settings.approval == ApprovalMode.deny
                                          ? readTools
                                          : builtInTools.difference(
                                              app.capabilities.unsupportedTools,
                                            ),
                                    ),
                                ],
                              ),
                            ),
                          );
                          if (mounted && manage == true) preferences(2);
                        },
                        thinking: thinking != AideaReasoning.off,
                        thinkingLevel: thinking.label,
                        fixedThinking: profile.fixedOn,
                        onThinkingMenu: profile.levels.isNotEmpty
                            ? (anchor) => level(anchor, meta)
                            : null,
                      ),
                      _DockExtra(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            'AIdea 也会出错，重要信息请核对',
                            style: context.type.caption.copyWith(
                              fontSize: 11,
                              color: context.colors.labelTertiary,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
            child: allTasks
                ? _Tasks(agent, (id) => select(id, reveal: true))
                : s == null || meta == null
                ? Builder(builder: welcome)
                : _Thread(
                    key: ValueKey(meta.id),
                    session: s,
                    model: meta.model,
                    onPreview: showPreview,
                    preview: preview,
                    suggest: suggest,
                    onQuote: setQuote,
                    agent: agent,
                    id: meta.id,
                    recharge: app.capabilities.mobile
                        ? () =>
                              app.account.signedIn ? preferences(6) : account()
                        : account,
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
  Future<void> level(BuildContext anchor, SessionInfo? meta) async {
    final model = meta?.model ?? settings.model;
    final selection = settings.selectionSnapshot;
    final profile = settings.profile(model);
    final value = await showAideaMenu<ThinkingLevel>(
      anchor,
      width: 200,
      items: [
        AideaMenuEntry.header('思考级别 · ${model?.name ?? model?.id ?? '默认'}'),
        for (final v in profile.levels)
          AideaMenuEntry(
            v.label,
            value: v.slot,
            disabled: profile.fixedOn,
            icon: LucideIcons.gauge,
            checked: v == profile.resolve(meta?.thinking ?? settings.thinking),
          ),
      ],
    );
    if (!mounted || value == null) return;
    await guard(
      context,
      () => meta == null
          ? settings.save(thinking: value, expectedSelection: selection)
          : agent.edit(meta.id, thinking: value),
    );
  }

  Widget welcome(BuildContext context) {
    final chrome = MediaQuery.paddingOf(context);
    final hour = DateTime.now().hour;
    final greeting = hour < 12
        ? '早上好'
        : hour < 18
        ? '下午好'
        : '晚上好';
    // The prototype centers the greeting above a 120 pt bottom reserve.
    // Respect taller docks as well, e.g. when a draft has attachments.
    return Padding(
      padding: EdgeInsets.only(
        top: chrome.top,
        left: context.aidea.touch ? AideaSpacing.s4 : 0,
        right: context.aidea.touch ? AideaSpacing.s4 : AideaSpacing.s6,
        bottom: chrome.bottom.clamp(chrome.top + 120, double.infinity),
      ),
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: AideaSpacing.s4),
          child: AideaEmptyState(
            title: [greeting, ?app.account.user?.user.displayName()].join('，'),
            subtitle: '今天想让我帮你做点什么？',
            starters: const [
              AideaStarter(
                '整理本周周报',
                subtitle: '根据日历和提交记录生成',
                icon: LucideIcons.trendingUp,
                color: AideaColors.starterReport,
                prompt: '根据这周的日历和提交记录，帮我写周报',
              ),
              AideaStarter(
                '规划一次短途旅行',
                subtitle: '周末带爸妈去杭州',
                icon: LucideIcons.mapPin,
                color: AideaColors.starterTravel,
                prompt: '周末带爸妈去杭州，两天一夜，少走路，帮我排个行程',
              ),
              AideaStarter(
                '读文件并总结',
                subtitle: '找出合同里的付款与违约条款',
                icon: LucideIcons.fileText,
                color: AideaColors.starterFile,
                prompt: '总结这份合同里的付款和违约条款',
              ),
              AideaStarter(
                '比较后给建议',
                subtitle: '换一台适合出差的笔记本',
                icon: LucideIcons.sparkles,
                color: AideaColors.starterCompare,
                prompt: '经常出差，预算 8000，笔记本怎么选？',
              ),
            ],
            onPrompt: (v) => input.text = v,
          ),
        ),
      ),
    );
  }
}

class _SessionRow extends StatefulWidget {
  const _SessionRow({
    super.key,
    required this.info,
    required this.snippet,
    required this.session,
    required this.selected,
    required this.onSelect,
    required this.onMenu,
  });
  final SessionInfo info;
  final String? snippet;
  final AgentSession? session;
  final bool selected;
  final VoidCallback onSelect;
  final Future<void> Function(BuildContext) onMenu;
  @override
  State<_SessionRow> createState() => _SessionRowState();
}

class _SessionRowState extends State<_SessionRow> {
  bool menuOpen = false;
  final moreKey = GlobalKey();
  @override
  Widget build(BuildContext context) {
    final s = widget.info;
    return Tooltip(
      message: '${s.title}\n${displayPath(s.workspace)}',
      child: AideaConversationRow(
        s.title,
        subtitle: widget.snippet,
        status: taskStatus(widget.session),
        progress: widget.session?.busy == true
            ? taskProgress(widget.session!)
            : null,
        selected: widget.selected,
        onPressed: widget.onSelect,
        moreTooltip: '对话操作',
        menuOpen: menuOpen,
        moreKey: moreKey,
        onMore: () async {
          setState(() => menuOpen = true);
          try {
            await widget.onMenu(moreKey.currentContext!);
          } finally {
            if (mounted) setState(() => menuOpen = false);
          }
        },
      ),
    );
  }
}

class _DockExtra extends StatelessWidget {
  const _DockExtra({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) =>
      AideaAppShell.shortDockOf(context) ? const SizedBox.shrink() : child;
}
