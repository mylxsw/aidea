import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:intl/intl.dart';

import 'dart:io';

import 'package:flutter/foundation.dart' show ValueListenable;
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
import 'local_schedule_page_service.dart';
import 'schedule_labels.dart';
import 'schedule_service.dart';
part 'thread.dart';
part 'tasks.dart';
part 'schedules.dart';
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
      notify(context, e is StateError ? e.message : '操作失败，请检查配置与权限');
    }
  }
}

/// The prototype reports every notice in the glass HUD. Surfaces outside a
/// HUD overlay, such as sheets above the shell, fall back to a SnackBar.
void notify(BuildContext context, String message, {bool warning = true}) {
  final hud = AideaHudOverlay.maybeOf(context);
  if (hud != null) return hud.show(message, warning: warning);
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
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
        radius: c.aidea.radii.sheetBorder(MediaQuery.sizeOf(c).width),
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
  const Desktop(this.app, {super.key, this.schedules});
  final V3AppServices app;
  final SchedulePageService? schedules;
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
  late _Schedules schedules;
  late final AppLifecycleListener scheduleLifecycle;
  final input = TextEditingController(), search = TextEditingController();
  final hud = AideaHudController();
  AideaHud? _scheduleTitleNotice;
  late final StreamSubscription<(AgentSession, String)> completions;
  final focus = FocusNode(), editorFocus = FocusNode();
  final shell = GlobalKey<AideaAppShellState>();
  final composerKey = GlobalKey();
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

  Future<void> voice() => guard(hudContext, () async {
    editorFocus.requestFocus();
    if (app.capabilities.mobile) {
      // iOS dictation is user-controlled through the system keyboard. Never
      // pretend a microphone session is running without native authorization.
      hud.show('请点系统键盘上的麦克风进行语音输入');
      return;
    }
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
  void mobileNotice(String message) => hud.show(message, warning: true);

  /// Failures surface in the shell's HUD, which sits below this state.
  BuildContext get hudContext => shell.currentContext ?? context;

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
        await guard(hudContext, () async {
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
      hudContext,
      () => MacSecretStore.channel.invokeMethod<void>('reveal', path),
    );
  }

  Future<void> attachmentMenu(BuildContext anchor) async {
    final ticket = selection;
    if (app.capabilities.mobile) {
      final wasEditing = editorFocus.hasFocus;
      // The prototype's phone attach menu. Picks are copied into the
      // workspace's Attachments folder, so the agent can read them later.
      const options = [
        AideaMenuEntry('照片', icon: LucideIcons.image, value: 'importPhoto'),
        AideaMenuEntry('文件', icon: LucideIcons.file, value: 'importFile'),
        AideaMenuEntry('拍照', icon: LucideIcons.camera, value: 'capturePhoto'),
      ];
      // Giving the picker focus hides the keyboard and removes the inline
      // button. A sheet remains usable as the dock changes underneath it.
      final method = AideaAppShell.inlineAttachmentsOf(anchor)
          ? await showAideaSheet<String>(
              anchor,
              title: '添加附件',
              builder: (context) => AideaMenu(
                items: options,
                onSelected: (value) {
                  if (ModalRoute.isCurrentOf(context) == true) {
                    Navigator.of(context).pop(value);
                  }
                },
              ),
            )
          : await showAideaMenu<String>(
              anchor,
              width: 210,
              fitContent: false,
              alignRight: false,
              items: options,
            );
      if (method != null && mounted && ticket == selection) {
        await importAttachment(method, restoreEditor: wasEditing);
      }
      return;
    }
    final result = await showAideaMenu<String>(
      anchor,
      width: 260,
      fitContent: false,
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
  // A text edit promotes the prefill even if the user later restores its text.
  bool _untouchedSchedulePrefill = false;
  void _trackEditor() {
    if (_untouchedSchedulePrefill && input.text != _schedulePrefill) {
      _untouchedSchedulePrefill = false;
    }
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
    _untouchedSchedulePrefill = false;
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
      quote != null ||
      attachments.isNotEmpty ||
      (input.text.isNotEmpty && !_untouchedSchedulePrefill);

  bool _canLeaveEditor() {
    if (!_hasDraft) return true;
    _trackEditor();
    if (_editorRoot == null) {
      hud.show('无法暂存草稿，请先选择可用的工作区', warning: true);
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

  void _restore(_DraftScope scope, _Draft draft, {bool keepEditor = false}) {
    if (!mounted) return;
    setState(() {
      if (scope != _scope || (keepEditor && _hasDraft) || !_saveEditor()) {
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
  String? scheduledResult;
  AgentSession? get session => opened[current];
  SessionInfo? get info =>
      agent.sessions.where((s) => s.id == current).firstOrNull;
  String? get workspace =>
      session?.workspace.path ?? info?.workspace ?? settings.workspace;
  bool archived = false, creating = false, allTasks = false;
  bool showSchedulePage = false;
  bool get showingList => allTasks || showSchedulePage;
  int selection = 0, accessRevision = 0;
  @override
  void initState() {
    super.initState();
    schedules = _Schedules(
      _scheduleSource(),
      app.account,
      _dismissScheduleTitleNotice,
    );
    scheduleLifecycle = AppLifecycleListener(
      onResume: () => schedules.refresh(),
    );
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
    agent.searchContext.addListener(_searchContextChanged);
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

  SchedulePageService? _scheduleSource() {
    if (widget.schedules case final source?) return source;
    final runtime = app.localSchedules;
    return runtime == null
        ? null
        : LocalSchedulePageService(
            runtime,
            () => [...settings.catalog, ...settings.customModels],
          );
  }

  @override
  void didUpdateWidget(covariant Desktop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.schedules != widget.schedules) {
      schedules.dispose();
      schedules = _Schedules(
        _scheduleSource(),
        app.account,
        _dismissScheduleTitleNotice,
      );
    }
  }

  @override
  void dispose() {
    scheduleLifecycle.dispose();
    schedules.dispose();
    settings.removeListener(syncWorkspace);
    agent.searchContext.removeListener(_searchContextChanged);
    app.showSession(null);
    input.dispose();
    search.dispose();
    unawaited(completions.cancel());
    hud.dispose();
    focus.dispose();
    editorFocus.dispose();
    super.dispose();
  }

  void start({bool scheduled = false}) {
    if (!_saveEditor()) return;
    _dismissScheduleTitleNotice();
    selection++;
    setState(() {
      resetPanel();
      allTasks = false;
      showSchedulePage = false;
      current = null;
      scheduledResult = null;
      app.showSession(null);
      _load(null);
      archived = false;
      search.clear();
      if (scheduled) {
        _untouchedSchedulePrefill = true;
        input.value = const TextEditingValue(
          text: _schedulePrefill,
          selection: TextSelection.collapsed(offset: _schedulePrefill.length),
        );
      }
    });
    if (scheduled) editorFocus.requestFocus();
  }

  Future<void> select(
    String id, {
    bool reveal = false,
    String? approvalRun,
    String? resultRun,
  }) => guard(hudContext, () async {
    if (!_canLeaveEditor()) return;
    final ticket = ++selection;
    final previousRoot = workspace;
    var selected = false;
    final epoch = app.account.sessionEpoch;
    try {
      await agent.select(
        id,
        canCommit: () {
          if (!mounted || selection != ticket || !_canLeaveEditor()) {
            return false;
          }
          if (resultRun != null) {
            if (app.account.sessionEpoch != epoch || !schedules.canRead) {
              return false;
            }
            final target = agent.loaded(id);
            if (target == null ||
                target.workspace.path != agent.info(id).workspace ||
                target.visibleReply(resultRun) == null) {
              throw const _ScheduleResultUnavailable();
            }
          }
          return true;
        },
        onSelected: (next) => setState(() {
          selected = true;
          // No await since canCommit. Include edits made during the flush.
          _saveEditor();
          opened[id] = next;
          if (app.capabilities.mobile ||
              current != id ||
              previousRoot != next.workspace.path) {
            resetPanel();
          }
          allTasks = false;
          showSchedulePage = false;
          _dismissScheduleTitleNotice();
          current = id;
          scheduledResult = resultRun;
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
      if (approvalRun != null &&
          selected &&
          mounted &&
          selection == ticket &&
          current == id) {
        await agent.resumeApproval(id, approvalRun);
      }
    } on _ScheduleResultUnavailable {
      if (mounted &&
          selection == ticket &&
          app.account.sessionEpoch == epoch &&
          schedules.canRead) {
        _showScheduleTitleNotice('这次运行的结果已不可用', warning: true);
      }
    } catch (_) {
      if (mounted &&
          selection == ticket &&
          (resultRun == null || app.account.sessionEpoch == epoch)) {
        rethrow;
      }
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

  void reauthenticate() =>
      showAccount(context, app, () => preferences(1), reauth: true);

  Future<void> directory([String? recent]) => guard(hudContext, () async {
    if (app.capabilities.mobile) return mobileNotice('当前仅可访问应用内的 Workspace');
    if (showingList || switching) return;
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
  Future<void> reauthorize(String path) => guard(hudContext, () async {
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
  Future<void> attach() => guard(hudContext, () async {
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

  bool _pickingAttachment = false;

  /// Copy a system-picker selection into the app workspace and attach it.
  Future<void> importAttachment(
    String method, {
    bool? restoreEditor,
  }) => guard(hudContext, () async {
    if (_pickingAttachment) return;
    final wasEditing = restoreEditor ?? editorFocus.hasFocus;
    final root = _resolvedRoot;
    if (root == null) throw StateError('无法访问工作区');
    final ticket = selection;
    final revision = _editorRevision;
    bool sameEditor() =>
        mounted &&
        ticket == selection &&
        revision == _editorRevision &&
        root == _resolvedRoot;

    // Close Flutter's input connection before UIKit takes the first responder.
    // Keep the menu's automatic focus restoration from reopening it mid-pick.
    setState(() => _pickingAttachment = true);
    editorFocus.unfocus();
    try {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted ||
          !sameEditor() ||
          ModalRoute.isCurrentOf(context) == false) {
        return;
      }
      final picked = await MacSecretStore.channel.invokeMethod<String>(method, {
        'root': root,
      });
      if (picked == null || !sameEditor()) return;
      // Native paths may drop the /private prefix that Dart's root keeps.
      final path = File(picked).resolveSymbolicLinksSync();
      if (!p.isWithin(root, path)) throw StateError('无法导入所选文件');
      final relative = p.relative(path, from: root);
      syncWorkspace();
      if (!attachments.contains(relative)) {
        _editorRoot = root;
        setState(() => attachments.add(relative));
      }
    } on PlatformException catch (e) {
      throw StateError(switch (e.code) {
        'camera_unavailable' => '此设备没有可用的相机',
        'picker_busy' => '请先完成当前的选择',
        _ => '无法导入所选文件',
      });
    } finally {
      if (mounted) {
        setState(() => _pickingAttachment = false);
        if (wasEditing) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (sameEditor() &&
                !_pickingAttachment &&
                ModalRoute.isCurrentOf(context) != false) {
              editorFocus.requestFocus();
            }
          });
        }
      }
    }
  });

  void _followLatestReply() {
    if (scheduledResult != null) setState(() => scheduledResult = null);
  }

  Future<void> send(String text) => guard(hudContext, () async {
    if (creating || switching || session?.busy == true) return;
    if (session?.acceptsText == false) return;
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
    if (app.capabilities.mobile) FocusScope.of(context).unfocus();
    _followLatestReply();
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
        var draftRejected = false;
        await agent.send(
          id,
          message,
          onDraftRejected: () => draftRejected = true,
        );
        if (draftRejected) _restore(recovery, draft, keepEditor: true);
      }
    } on StateError {
      // Admission can fail after another window switches the journal.
      // Keep the original root even if the index was refreshed meanwhile.
      _restore(recovery, draft, keepEditor: true);
      rethrow;
    }
  });
  Future<void> menu(SessionInfo s, [BuildContext? row]) =>
      guard(hudContext, () async {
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
            AideaMenuEntry(
              row == null ? '导出对话为 Markdown' : '导出为 Markdown',
              value: 'export',
              icon: LucideIcons.download,
            ),
            if (s.id == current && !showingList)
              const AideaMenuEntry(
                '任务详情',
                value: '任务详情',
                icon: LucideIcons.listChecks,
              ),
            if (!desktopPlatform && (row == null || s.id == current))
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
    _dismissScheduleTitleNotice();
    selection++;
    setState(() {
      resetPanel();
      allTasks = true;
      showSchedulePage = false;
      // Keep the editor bound to its draft, but the chat is no longer visible.
      app.showSession(null);
    });
  }

  void openSchedules() {
    _dismissScheduleTitleNotice();
    selection++;
    setState(() {
      resetPanel();
      allTasks = false;
      showSchedulePage = true;
      app.showSession(null);
    });
    unawaited(schedules.refresh());
  }

  void _showScheduleTitleNotice(
    String message, {
    required bool warning,
    bool wrapMessage = false,
  }) {
    hud.show(message, warning: warning, wrapMessage: wrapMessage);
    _scheduleTitleNotice = hud.value;
  }

  void _dismissScheduleTitleNotice() {
    final notice = _scheduleTitleNotice;
    _scheduleTitleNotice = null;
    if (notice != null && identical(notice, hud.value)) hud.dismiss();
  }

  Future<void> openScheduledConversation(SchedulePlan plan) async {
    final state = schedules;
    final source = state.service;
    if (source == null || !state.canRead) return;
    _dismissScheduleTitleNotice();
    final ticket = ++selection;
    final epoch = app.account.sessionEpoch;
    bool stillOnPage() =>
        showSchedulePage &&
        schedules == state &&
        state.canRead &&
        selection == ticket &&
        app.account.sessionEpoch == epoch;
    final List<ScheduleRun> runs;
    try {
      runs = await source.runs(plan.id);
    } catch (_) {
      if (mounted && stillOnPage()) {
        _showScheduleTitleNotice('无法读取运行结果，请重试', warning: true);
      }
      return;
    }
    if (!mounted || !stillOnPage() || state.listFailed) return;
    final latestPlan = state.plans
        ?.where((item) => item.id == plan.id)
        .firstOrNull;
    if (latestPlan == null) return;
    final result = runs.fold<ScheduleRun?>(null, (latest, run) {
      if (run.status != ScheduleRunStatus.completed ||
          run.turnId?.trim().isNotEmpty != true) {
        return latest;
      }
      return latest == null || run.dueAt.isAfter(latest.dueAt) ? run : latest;
    });
    if (result == null) {
      final latest = runs.fold<ScheduleRun?>(null, _newerScheduleRun);
      final message = switch (latest?.status) {
        null => '还没有运行过',
        ScheduleRunStatus.failed => '上次运行失败',
        ScheduleRunStatus.interrupted => '上次运行已中断',
        ScheduleRunStatus.reconciling => '正在确认运行结果',
        _ => '还没有可查看的运行结果',
      };
      _showScheduleTitleNotice(
        '$message · ${scheduleNextLabel(latestPlan)}',
        warning:
            latest != null && latest.status != ScheduleRunStatus.reconciling,
        wrapMessage: true,
      );
    } else {
      final id = latestPlan.conversationId;
      if (id == null || !agent.sessions.any((item) => item.id == id)) {
        _showScheduleTitleNotice('关联对话已不可用', warning: true);
        return;
      }
      await select(id, reveal: true, resultRun: result.turnId);
    }
  }

  Future<void> toggleSchedule(SchedulePlan plan, bool enabled) async {
    final state = schedules;
    final epoch = app.account.sessionEpoch;
    String? message;
    var warning = false;
    try {
      message = await state.toggle(plan, enabled);
    } on StateError catch (error) {
      message = error.message;
      warning = true;
    }
    if (!mounted ||
        !showSchedulePage ||
        schedules != state ||
        app.account.sessionEpoch != epoch ||
        message == null) {
      return;
    }
    hud.show(message, warning: warning, wrapMessage: true);
  }

  Future<void> tasks() async {
    final result = await showAideaPopover<({String? id, String? approvalRun})>(
      tasksKey.currentContext!,
      alignRight: true,
      width: 380,
      builder: (c) => _Tasks(
        agent,
        (id, {approvalRun}) =>
            Navigator.pop(c, (id: id, approvalRun: approvalRun)),
        onViewAll: () => Navigator.pop(c, (id: null, approvalRun: null)),
      ),
    );
    if (!mounted || result == null) return;
    final id = result.id;
    if (id == null) return showTasks();
    await select(id, reveal: true, approvalRun: result.approvalRun);
  }

  final _matches = <String, String>{};
  int _searchVersion = 0;
  int? _matchesContext;
  bool get _hasCurrentMatches => _matchesContext == agent.searchContext.value;

  void _searchContextChanged() {
    final revision = agent.searchContext.value;
    scheduleMicrotask(() {
      if (mounted &&
          revision == agent.searchContext.value &&
          search.text.trim().isNotEmpty) {
        unawaited(_search(search.text));
      }
    });
  }

  bool _searching = false;
  bool _matchesSearch(SessionInfo s) =>
      s.title.toLowerCase().contains(search.text.trim().toLowerCase()) ||
      _hasCurrentMatches && _matches.containsKey(s.id);

  Future<void> _search(String value) async {
    final version = ++_searchVersion;
    final contextVersion = agent.searchContext.value;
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
        contextVersion != agent.searchContext.value ||
        search.text.trim().toLowerCase() != query;
    if (stale()) return;
    final hits = <String, String>{};
    for (final info in agent.sessions.toList()) {
      if (stale()) return;
      try {
        final messages = await agent.searchMessages(info.id);
        if (stale()) return;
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
        _matchesContext = contextVersion;
        _matches.addAll(hits);
        _searching = false;
      });
    }
  }

  Future<void> searchSheet() async {
    shell.currentState?.showSidebar(false);
    FocusScope.of(context).unfocus();
    final id = await showAideaSheetBuilder<String>(
      hudContext,
      (_) => _PhoneSearch(agent),
    );
    if (mounted && id != null) await select(id);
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
                const AideaAppIcon(size: AideaSpacing.sidebarIcon),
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
            child: phone
                ? Semantics(
                    button: true,
                    label: '搜索对话',
                    child: GestureDetector(
                      onTap: searchSheet,
                      child: const AbsorbPointer(
                        child: AideaTextField(
                          leading: Icon(LucideIcons.search),
                          translucent: true,
                          placeholder: '搜索对话',
                        ),
                      ),
                    ),
                  )
                : AideaTextField(
                    controller: search,
                    focusNode: focus,
                    leading: const Icon(LucideIcons.search),
                    translucent: true,
                    trailing: context.aidea.touch
                        ? null
                        : const AideaKeycap('⌘K'),
                    clearable: true,
                    placeholder: '搜索对话',
                    onChanged: _search,
                  ),
          ),
          AideaNavItem(
            '新对话',
            selected: !showingList && current == null && !archived,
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
          AideaNavItem(
            '定时任务',
            icon: LucideIcons.clock,
            selected: showSchedulePage,
            onPressed: openSchedules,
            trailing: switch (schedules.enabledCount) {
              final count when count > 0 => Text(
                '$count',
                style: context.type.caption,
                key: const ValueKey('enabled-schedule-count'),
              ),
              _ => null,
            },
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
                        snippet: search.text.isEmpty || !_hasCurrentMatches
                            ? null
                            : _matches[s.id],
                        session: opened[s.id],
                        selected: !showingList && s.id == current,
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
    canPop: !app.capabilities.mobile || !showingList,
    onPopInvokedWithResult: (didPop, _) {
      if (didPop || !showingList || !app.capabilities.mobile) return;
      if (shell.currentState?.drawerOpen == true) return;
      setState(() {
        allTasks = false;
        showSchedulePage = false;
        app.showSession(session);
      });
    },
    child: Scaffold(body: _desktop()),
  );

  Widget _desktop() => ListenableBuilder(
    listenable: Listenable.merge([
      agent,
      agent.searchContext,
      app.account,
      if (showSchedulePage) app.account.identityChanges,
      app.failedDirectories,
      ?app.keychain,
      settings,
      schedules,
      ...opened.values,
      if (session != null) session!.conversation,
    ]),
    builder: (context, _) {
      final s = session, meta = info;
      final canInspect =
          !showingList &&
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
      final phone =
          context.aidea.touch && MediaQuery.sizeOf(context).width < 640;
      final viewSize = MediaQuery.sizeOf(context);
      final landscape = viewSize.width > viewSize.height;
      // Landscape screens and phones have too little height for a growing list
      // of file cards, so the shell may fold them into a counted entry.
      final compactAttachments =
          !showingList &&
          app.capabilities.mobile &&
          (landscape || AideaAppShell.edgeToEdge(context));
      // Large text also needs protecting without files, except on the phone
      // welcome screen, which has no reply to cover.
      final largeTextLandscape =
          landscape &&
          (s != null && meta != null || viewSize.shortestSide >= 600) &&
          MediaQuery.textScalerOf(context).scale(14) > 14;
      final minimumBodyHeight =
          compactAttachments && (attachments.isNotEmpty || largeTextLandscape)
          ? AideaMarkdownBody.lineHeightOf(context)
          : 0.0;
      Widget dock({bool measuring = false}) => Column(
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
                value: saved.files.isEmpty ? null : '${saved.files.length} 个附件',
                disabled: busy,
                onPressed: _switchDraft,
              ),
            ),
          AideaComposer(
            key: measuring ? null : composerKey,
            measurementOnly: measuring,
            sendMode: settings.modifierSend
                ? AideaSendMode.modifierEnter
                : AideaSendMode.enter,
            controller: input,
            quote: quote,
            onClearQuote: () => setQuote(null),
            focusNode: editorFocus,
            canRequestFocus: !_pickingAttachment,
            onAttachMenu: s?.acceptsText == false ? null : attachmentMenu,
            onVoice: s?.acceptsText == false ? null : voice,
            clearOnSend: false,
            onSend: send,
            enabled:
                s?.pausedApprovalRun != null ||
                s?.effectNeedsReview == true ||
                (s?.acceptsText ?? true),
            sendEnabled: s?.acceptsText ?? true,
            busy: busy,
            placeholder: s?.effectNeedsReview == true
                ? '请先核对操作结果，草稿可保留'
                : s?.pausedApprovalRun != null
                ? '请先处理待审批任务，草稿可保留'
                : busy
                ? '任务进行中，可以先写下一条'
                : '给 AIdea 发消息',
            onStop: s == null ? null : () => guard(hudContext, s.cancelAsync),
            attachments: attachments.toList(),
            attachmentName: app.capabilities.mobile ? p.basename : null,
            onAttach: s?.acceptsText == false
                ? null
                : app.capabilities.mobile
                ? () => importAttachment('importFile')
                : attach,
            onRemove: (f) => setState(() {
              attachments.remove(f);
              _trackEditor();
            }),
            tools: count > 0,
            toolCount: count,
            onToolsMenu: (anchor) =>
                toolsMenu(anchor, meta?.model ?? settings.model),
            thinking: thinking != AideaReasoning.off,
            thinkingLevel: thinking.label,
            fixedThinking: profile.fixedOn,
            onThinkingMenu: profile.levels.isNotEmpty
                ? (anchor) => level(anchor, meta)
                : null,
          ),
          // The prototype drops the disclaimer on phones.
          if (!phone)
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
      );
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
          if (!showingList && desktopPlatform)
            const SingleActivator(LogicalKeyboardKey.keyO, meta: true):
                directory,
          if (!showingList &&
              Theme.of(context).platform == TargetPlatform.windows)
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
            onMore: showingList
                ? null
                : meta != null
                ? () => menu(meta)
                : null,
            sidebar: sidebar(),
            sidebarHasToggle: true,
            onNewConversation: start,
            inspectorFraction: s == null ? .26 : .46,
            inspectorOwnsHeader:
                context.aidea.touch &&
                MediaQuery.sizeOf(context).shortestSide < 600 &&
                preview != null,
            wrapToolbar: false,
            onWindowDrag: Theme.of(context).platform == TargetPlatform.macOS
                ? (point) => MacSecretStore.channel.invokeMethod<void>(
                    'dragWindow',
                    [point.dx, point.dy],
                  )
                : null,
            extendBody:
                showSchedulePage ||
                AideaAppShell.edgeToEdge(context) ||
                (!showingList && (s == null || meta == null)),
            dockFade: s != null && meta != null,
            toolbar: showingList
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
            minimumReadableBodyHeight: minimumBodyHeight,
            useInlineAttachments: compactAttachments,
            hasDockAttachments: attachments.isNotEmpty,
            normalDock: minimumBodyHeight > 0 ? dock(measuring: true) : null,
            dock: showingList ? null : dock(),
            child: showSchedulePage
                ? _SchedulePage(
                    state: schedules,
                    systemTop: AideaAppShell.edgeToEdge(context)
                        ? 0
                        : MediaQuery.paddingOf(context).top,
                    onNew: () => start(scheduled: true),
                    onLogin: reauthenticate,
                    onOpen: openScheduledConversation,
                    onToggle: toggleSchedule,
                  )
                : allTasks
                ? _Tasks(
                    agent,
                    (id, {approvalRun}) =>
                        select(id, reveal: true, approvalRun: approvalRun),
                  )
                : s == null || meta == null
                ? Builder(builder: welcome)
                : _Thread(
                    key: ValueKey(meta.id),
                    session: s,
                    scheduledResult: scheduledResult,
                    onContinueReply: _followLatestReply,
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
                    reauthenticate: reauthenticate,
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
  // The prototype's `openPop('tools')` becomes a sheet on phones.
  Future<void> toolsMenu(BuildContext anchor, ModelDescriptor? model) async {
    var manage = false;
    Widget panel(BuildContext c) => toolsPanel(
      c,
      app,
      model,
      onSettings: () {
        manage = true;
        Navigator.of(c).pop();
      },
    );
    if (context.aidea.touch && MediaQuery.sizeOf(context).width < 640) {
      await showAideaSheet<void>(
        context,
        title: '工具',
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 20),
        builder: panel,
      );
    } else {
      await showAideaPopover<void>(
        anchor,
        width: 340,
        avoid: composerKey.currentContext,
        padding: const EdgeInsets.all(6),
        builder: panel,
      );
    }
    if (mounted && manage) preferences(2);
  }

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
      hudContext,
      () => meta == null
          ? settings.save(thinking: value, expectedSelection: selection)
          : agent.edit(meta.id, thinking: value),
    );
  }

  Widget welcome(BuildContext context) {
    final chrome = MediaQuery.paddingOf(context);
    final phone = context.aidea.touch && MediaQuery.sizeOf(context).width < 640;
    // The phone shell is edge to edge; these offsets are measured from the
    // screen rather than from a SafeArea-shrunken body.
    final hour = DateTime.now().hour;
    final greeting = hour < 12
        ? '早上好'
        : hour < 18
        ? '下午好'
        : '晚上好';
    // The prototype centers the greeting above a 120 pt bottom reserve.
    // Respect taller docks as well, e.g. when a draft has attachments.
    // Phones pad 112 / 20 / 128 from the screen edges instead, which clears
    // the toolbar by 8 and the 100 pt composer by 4 points.
    return Padding(
      padding: phone
          ? EdgeInsets.fromLTRB(
              AideaSpacing.s5,
              math.max(chrome.top, 112),
              AideaSpacing.s5,
              math.max(chrome.bottom - 4, 128),
            )
          : EdgeInsets.only(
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

class _PhoneSearch extends StatefulWidget {
  const _PhoneSearch(this.agent);
  final AgentService agent;
  @override
  State<_PhoneSearch> createState() => _PhoneSearchState();
}

class _PhoneSearchState extends State<_PhoneSearch> {
  final query = ValueNotifier('');
  final controller = TextEditingController();
  @override
  void dispose() {
    query.dispose();
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AideaSheet(
    title: '搜索',
    fullScreen: true,
    header: AideaTextField(
      controller: controller,
      translucent: true,
      clearable: true,
      leading: const Icon(LucideIcons.search),
      placeholder: '搜索对话、任务和成果物',
      onChanged: (v) => query.value = v,
    ),
    child: _SearchResults(agent: widget.agent, query: query),
  );
}

class _SearchResults extends StatefulWidget {
  const _SearchResults({required this.agent, required this.query});
  final AgentService agent;
  final ValueListenable<String> query;
  @override
  State<_SearchResults> createState() => _SearchResultsState();
}

class _SearchResultsState extends State<_SearchResults> {
  String filter = '全部';
  bool loading = true;
  int? _summaryContext;
  bool get _hasCurrentSummaries =>
      _summaryContext == widget.agent.searchContext.value;
  final summaries =
      <String, ({List<String> messages, bool task, bool artifact})>{};

  @override
  void initState() {
    super.initState();
    widget.agent.searchContext.addListener(_reload);
    // Reading search results can refresh the shared index and notify views.
    _reload();
  }

  @override
  void dispose() {
    widget.agent.searchContext.removeListener(_reload);
    super.dispose();
  }

  void _reload() {
    final revision = widget.agent.searchContext.value;
    scheduleMicrotask(() {
      if (!mounted || revision != widget.agent.searchContext.value) return;
      setState(() {
        loading = true;
        summaries.clear();
      });
      unawaited(load());
    });
  }

  Future<void> load() async {
    final revision = widget.agent.searchContext.value;
    bool stale() => !mounted || revision != widget.agent.searchContext.value;
    final next =
        <String, ({List<String> messages, bool task, bool artifact})>{};
    // Read journals without opening old sessions (locks, timers and tools).
    for (final s in widget.agent.sessions.toList()) {
      if (stale()) return;
      try {
        final messages = await widget.agent.searchMessages(s.id);
        if (stale()) return;
        final events = await widget.agent.taskEvents(s.id);
        if (stale()) return;
        next[s.id] = (
          messages: messages,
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
      } catch (_) {
        continue;
      }
    }
    if (stale()) return;
    setState(() {
      _summaryContext = revision;
      summaries
        ..clear()
        ..addAll(next);
      loading = false;
    });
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

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.query, widget.agent.searchContext]),
    builder: (context, _) {
      final query = widget.query.value.trim().toLowerCase();
      final results = <({SessionInfo info, String snippet})>[];
      for (final s in widget.agent.sessions.toList().reversed) {
        final summary = _hasCurrentSummaries ? summaries[s.id] : null;
        if (filter == '置顶' && !s.pinned ||
            filter == '任务' && summary?.task != true ||
            filter == '成果物' && summary?.artifact != true) {
          continue;
        }
        final message = query.isEmpty
            ? null
            : summary?.messages
                  .where((m) => m.toLowerCase().contains(query))
                  .firstOrNull;
        if (query.isNotEmpty &&
            !s.title.toLowerCase().contains(query) &&
            message == null) {
          continue;
        }
        final raw = (message ?? summary?.messages.lastOrNull ?? '').replaceAll(
          RegExp(r'\s+'),
          ' ',
        );
        final start = math.max(0, raw.toLowerCase().indexOf(query) - 16);
        final end = math.min(raw.length, start + 60);
        results.add((
          info: s,
          snippet:
              '${start > 0 ? '…' : ''}${raw.substring(start, end)}${end < raw.length ? '…' : ''}',
        ));
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
            child: Row(
              spacing: 6,
              children: [
                for (final f in ['全部', '任务', '成果物', '置顶'])
                  AideaChip(
                    f,
                    size: AideaSize.small,
                    selected: filter == f,
                    inkSelected: true,
                    onPressed: () => setState(() => filter = f),
                  ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 24),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 6, 10, 4),
                  child: Text(
                    loading || !_hasCurrentSummaries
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
                        Icon(
                          LucideIcons.search,
                          color: context.colors.labelTertiary,
                        ),
                        Text(
                          '没有找到“${widget.query.value.trim()}”',
                          style: context.type.caption,
                        ),
                      ],
                    ),
                  ),
                for (final r in results)
                  AideaButtonListItem(
                    r.info.title,
                    subtitle: r.snippet.isEmpty ? null : r.snippet,
                    titleSpan: highlight(context, r.info.title, query),
                    subtitleSpan: highlight(context, r.snippet, query),
                    trailing: r.info.createdAt == null
                        ? null
                        : Text(
                            DateFormat(
                              r.info.createdAt!.year == DateTime.now().year &&
                                      r.info.createdAt!.month ==
                                          DateTime.now().month &&
                                      r.info.createdAt!.day ==
                                          DateTime.now().day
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
                    onPressed: () => Navigator.pop(context, r.info.id),
                  ),
              ],
            ),
          ),
        ],
      );
    },
  );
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
            await widget.onMenu(
              AideaAppShell.edgeToEdge(context)
                  ? context
                  : moreKey.currentContext!,
            );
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
