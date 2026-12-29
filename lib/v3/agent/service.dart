import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_agent_harness/harness.dart';
import 'package:flutter_agent_harness/session.dart' show Session;
import 'package:path/path.dart' as p;

import '../capabilities/service.dart';
import '../models/config.dart';
import '../models/reasoning.dart';
import '../models/router.dart';
import '../scheduling/local_schedule_service.dart'
    show LocalSchedulePlan, ScheduleConversationBinding;
import '../settings/store.dart';
import 'projection.dart';
import 'reply_redaction.dart';
import 'retry.dart';
import 'session.dart';
import 'session_lock.dart';

// Darwin <sys/fcntl.h> and <sys/unistd.h>. Ask the kernel about the
// effective user and ACLs without creating probe files in the workspace.
@ffi.Native<
  ffi.Int Function(ffi.Int, ffi.Pointer<ffi.Uint8>, ffi.Int, ffi.Int)
>(symbol: 'faccessat', isLeaf: true)
external int _accessAt(
  int fd,
  ffi.Pointer<ffi.Uint8> path,
  int mode,
  int flags,
);

bool _canUseWorkspace(String path) {
  if (Platform.isMacOS) {
    const atFdcwd = -2, atEaccess = 0x10, readWriteSearch = 4 | 2 | 1;
    final bytes = utf8.encode('$path\x00');
    return _accessAt(atFdcwd, bytes.address, readWriteSearch, atEaccess) == 0;
  }
  if (Platform.isWindows) return true;
  final mode = Directory(path).statSync().mode;
  const read = 0x124, write = 0x92, search = 0x49;
  return (mode & read) != 0 && (mode & write) != 0 && (mode & search) != 0;
}

class TaskPlan {
  const TaskPlan(this.request, this.next, [this.remaining]);
  final String request;
  final DateTime next;
  final Duration? remaining;
  bool get paused => remaining != null;
  Json get json => {
    'request': request,
    'next': next.millisecondsSinceEpoch,
    'left': ?remaining?.inMilliseconds,
  };
  static TaskPlan? read(dynamic value) {
    if (value case {
      'request': String request,
      'next': int ms,
      'left': int left,
    }) {
      return TaskPlan(
        request,
        DateTime.fromMillisecondsSinceEpoch(ms),
        Duration(milliseconds: left),
      );
    }
    if (value case {'request': String request, 'next': int ms}) {
      return TaskPlan(request, DateTime.fromMillisecondsSinceEpoch(ms));
    }
    return null;
  }
}

// A weekly check-in points to a conversation. It has no authority to submit
// a new prompt or resume a disconnected stream.
class WeeklyReview {
  const WeeklyReview(this.next, {this.paused = false});
  final DateTime next;
  final bool paused;

  static WeeklyReview following(DateTime now) {
    final monday = DateTime(now.year, now.month, now.day + 1 - now.weekday, 9);
    return WeeklyReview(
      monday.isAfter(now)
          ? monday
          : DateTime(monday.year, monday.month, monday.day + 7, 9),
    );
  }

  Json get json => {'next': next.millisecondsSinceEpoch, 'paused': paused};
  static WeeklyReview? read(dynamic data) {
    if (data case {
      'next': int ms,
      'paused': bool paused,
    } when ms > 0 && ms < 8640000000000000) {
      return WeeklyReview(
        DateTime.fromMillisecondsSinceEpoch(ms),
        paused: paused,
      );
    }
    return null;
  }
}

class SessionInfo {
  SessionInfo(Json j, V3SettingsStore settings)
    : id = j['id'],
      plan = TaskPlan.read(j['plan']),
      measurements = j['taskMeasurements'] is Json
          ? j['taskMeasurements']
          : const <String, dynamic>{},
      weekly = WeeklyReview.read(j['weekly']),
      title = j['title'],
      work = j['work'] as bool?,
      workspace = j['workspace'],
      pinned = j['pinned'] ?? false,
      archived = j['archived'] ?? false,
      model = ModelDescriptor.fromJson(j['model']),
      createdAt = DateTime.tryParse(j['createdAt'] ?? '')?.toLocal() {
    thinking = settings.profile(model).read(j['thinking']).slot;
  }
  final TaskPlan? plan;
  final WeeklyReview? weekly;
  final Json measurements;
  final String id, title, workspace;
  final bool pinned, archived;
  final bool? work;
  final ModelDescriptor model;
  late final ThinkingLevel thinking;
  final DateTime? createdAt;
}

class AgentService extends ChangeNotifier {
  AgentService(Directory root, this.router, this.capabilities)
    : _store = SessionStore(Directory(p.join(root.path, 'sessions'))),
      _index = AtomicJson(File(p.join(root.path, 'index.json'))) {
    _bindings = _bindingSnapshot();
    _settings = _settingsSnapshot();
    _account = _accountSnapshot();
    _index.addListener(_indexChanged);
    router.settings.addListener(_settingsChanged);
    router.account.addListener(_accountChanged);
    router.credentialChanges.addListener(_invalidateReplies);
    capabilities.availability.addListener(_invalidateReplies);
  }
  final _replyContext = ValueNotifier(0);
  ValueListenable<int> get replyContext => _replyContext;
  final _searchContext = ValueNotifier(0);
  ValueListenable<int> get searchContext => _searchContext;
  final _searchReplyVersions = <String, int>{};
  late Map<String, String> _bindings;
  late String _settings;
  late (int, String?) _account;

  Map<String, String> _bindingSnapshot() => {
    for (final entry in _index.data.entries)
      if (entry.value case final Json row when row['id'] == entry.key)
        entry.key: jsonEncode([
          row['workspace'],
          row['journals'],
          row['model'],
        ]),
  };

  String _settingsSnapshot() {
    final settings = router.settings;
    return jsonEncode([
      settings.providerSnapshot,
      settings.workspace,
      for (final server in settings.servers)
        [
          server.id,
          server.enabled,
          server.sourceId,
          settings.connectionVersion(server.id),
          settings.loginRequired(server.id),
        ],
    ]);
  }

  (int, String?) _accountSnapshot() =>
      (router.account.credentialRevision, router.account.api.sessionToken());

  void _invalidateReplies() {
    if (_closed) return;
    _replyContext.value++;
    _invalidateSearch();
  }

  void _invalidateSearch() {
    if (!_closed) _searchContext.value++;
  }

  void _indexChanged() {
    final bindings = _bindingSnapshot();
    if (!mapEquals(_bindings, bindings)) {
      _searchReplyVersions.removeWhere(
        (id, _) => _bindings[id] != bindings[id],
      );
      _bindings = bindings;
      _invalidateReplies();
    }
    notifyListeners();
  }

  void _settingsChanged() {
    final snapshot = _settingsSnapshot();
    if (_settings == snapshot) return;
    _settings = snapshot;
    _invalidateReplies();
  }

  void _accountChanged() {
    final snapshot = _accountSnapshot();
    if (_account == snapshot) return;
    _account = snapshot;
    _invalidateReplies();
  }

  final SessionStore _store;
  final AtomicJson _index;
  final ModelRouter router;
  final CapabilityService capabilities;
  Tool? Function(
    ScheduleConversationBinding binding,
    bool Function() currentJournal,
  )?
  scheduleCreationTool;
  bool isChatWorkspace(String path) => capabilities.isChatWorkspace(path);
  final _sessions = <String, ({AgentSession session, Future<void> ready})>{};
  final _deleting = <String, Future<void>>{};
  bool _closed = false;
  Iterable<String> get busyWorkspaces => [
    for (final entry in _sessions.entries)
      if (entry.value.session.busy && _index.data.containsKey(entry.key))
        entry.value.session.workspace.path,
  ];
  AgentSession? loaded(String id) => _sessions[id]?.session;

  bool _observeSearchReplies(String id, String workspace, Transcript history) {
    if (_closed || _index.data[id]?['workspace'] != workspace) return false;
    // Both search and conversation restore observe the append-only journal.
    // Include deletion receipts even though they have no searchable answer.
    var version = 0;
    for (final turn in history.visibleTurns) {
      if ((turn.answer != null || turn.deleteOperationId != null) &&
          turn.version > version) {
        version = turn.version;
      }
    }
    final previous = _searchReplyVersions[id];
    if (previous != null && previous >= version) return previous == version;
    _searchReplyVersions[id] = version;
    if (previous != null) _invalidateSearch();
    return true;
  }

  // Read only visible replies. Do not open sessions or search deleted revisions.
  Future<List<String>> searchMessages(String id) async {
    while (!_closed) {
      _index.refresh();
      router.settings.refresh();
      _accountChanged();
      final startContext = searchContext.value;
      final startVersion = _searchReplyVersions[id];
      final meta = info(id);
      final rows = await FileSessionRepository(_journal(id).$2).history();
      if (_closed) break;
      if (startContext != searchContext.value ||
          startVersion != _searchReplyVersions[id]) {
        continue;
      }
      final history = Transcript.fold(rows);
      if (!_observeSearchReplies(id, meta.workspace, history)) return const [];
      final revision = searchContext.value;
      final filter = await storedReplyFilter(
        history,
        router,
        capabilities,
        Directory(meta.workspace),
        () => meta.model,
      );
      if (_closed) break;
      _index.refresh();
      router.settings.refresh();
      _accountChanged();
      if (revision != searchContext.value) continue;
      final current = info(id);
      if (current.workspace != meta.workspace ||
          current.model.provider != meta.model.provider ||
          current.model.id != meta.model.id) {
        _invalidateReplies();
        continue;
      }
      return [
        for (final turn in history.visibleTurns) ...[
          if (retryParent(history.starts[turn.runId]?['requestId']) == null)
            turn.userMessage,
          if (turn.answer case final answer?) filter.prose(answer),
        ],
      ];
    }
    return const [];
  }

  // The task list only needs journal summaries. Opening every session would
  // acquire locks, register listeners and start expiry timers for old chats.
  Future<List<Json>> taskEvents(String id) async {
    final rows = await FileSessionRepository(_journal(id).$2).history();
    // Preview the same recovery that open() will commit, without acquiring
    // a writer or executing tools for sessions the user hasn't selected.
    final history = loaded(id) == null ? Transcript.fold(rows) : null;
    final preview = history == null
        ? const <Json>[]
        : capabilities.mobile &&
              history.unresolved.isEmpty &&
              history.interrupted.isNotEmpty
        ? history.recoveryRecords()
        : interruptedApprovalRecovery(history);
    final events = rows.followedBy(preview);
    return events
        .where(
          (row) =>
              row['toolCallId'] is String ||
              (row['type'] == 'modelResponded' &&
                  row['calls'] is List &&
                  (row['calls'] as List).isNotEmpty) ||
              const {
                'runStarted',
                'runPaused',
                'runResumed',
                'runFinished',
              }.contains(row['type']),
        )
        .toList();
  }

  String? get selected => _index.data['selected'];
  List<SessionInfo> get sessions {
    final items = _index.data.values
        .whereType<Json>()
        .map(_sidebarSession)
        .nonNulls
        .toList();
    return [...items.where((s) => s.pinned), ...items.where((s) => !s.pinned)];
  }

  SessionInfo? _sidebarSession(Json row) {
    final id = row['id'] as String;
    if (!Directory(p.join(_store.directory.path, id)).existsSync() &&
        _removedFromSidebarIndex(id)) {
      return null;
    }
    try {
      return SessionInfo(_visibleRoute(row), router.settings);
    } on FileSystemException catch (error) {
      return _unreadableSidebarRoute(row, error);
    } on FormatException catch (error) {
      return _unreadableSidebarRoute(row, error);
    } on StateError catch (error) {
      if (error.message != 'Unknown session') rethrow;
      return _unreadableSidebarRoute(row, error);
    }
  }

  SessionInfo? _unreadableSidebarRoute(Json row, Object error) {
    if (_removedFromSidebarIndex(row['id'] as String)) return null;
    debugPrint('Could not resolve the route for chat ${row['id']}: $error');
    return SessionInfo(row, router.settings);
  }

  bool _removedFromSidebarIndex(String id) {
    // A peer removes the index row before deleting its journal. Check the
    // committed index without notifying listeners from a widget build.
    try {
      final committed =
          jsonDecode(
                File(
                  p.join(_store.directory.parent.path, 'index.json'),
                ).readAsStringSync(),
              )
              as Json;
      return !committed.containsKey(id);
    } on FileSystemException catch (error) {
      debugPrint('Could not read the chat index: $error');
    } on FormatException catch (error) {
      debugPrint('Could not read the chat index: $error');
    }
    return false;
  }

  Json _requireSession(Json index, String id) {
    final row = index[id];
    if (row is! Json || row['id'] != id) throw StateError('会话不存在或已删除');
    return row;
  }

  final _confirmedRoutes = <String, String>{};

  Json _visibleRoute(Json row) {
    final prepared = row['replyRoute'];
    if (prepared is! Json || prepared['binding'] is! String) return row;
    final binding = prepared['binding'] as String;
    final id = row['id'] as String;
    final session = _sessions[id]?.session;
    final workspace = row['workspace'] as String;
    final committed =
        _confirmedRoutes[id] == binding ||
        (session?.workspace.path == workspace
            ? session!.hasReplyRouteCommit(binding)
            : Session.history(
                _resolveJournal(id, _journals(row)[workspace]).$2,
              ).any(
                (event) =>
                    event['type'] == 'replyRegenerated' &&
                    event['model'] == binding,
              ));
    if (!committed) return row;
    _confirmedRoutes[id] = binding;
    return {
      ...row,
      'model': prepared['model'],
      'thinking': prepared['thinking'],
    };
  }

  Json _settleRoute(Json row) => {..._visibleRoute(row)}..remove('replyRoute');

  SessionInfo info(String id) => SessionInfo(
    _visibleRoute(_requireSession(_index.data, id)),
    router.settings,
  );

  // Called under the logical session lock. The index holds both routes until
  // the matching Harness event commits the reply and selects the new route.
  Future<void> prepareReplyRoute(
    String id,
    ReplyHistoryEdit edit,
    ThinkingLevel thinking,
  ) => _index.update((j) {
    final row = _requireSession(j, id);
    if (row['workspace'] != edit.expected.workspace) {
      throw StateError('工作区已在其他窗口更改，请重新打开对话');
    }
    final model = edit.model!;
    j[id] = {
      ..._settleRoute(row),
      'replyRoute': {
        'binding': edit.modelBinding,
        'model': model,
        'thinking': router.settings.profile(model).resolve(thinking).name,
      },
    };
  });

  // Invoked under the same chat lock after checking the durable reply log.
  Future<void> discardReplyRoute(String id, ReplyHistoryEdit edit) =>
      _index.update((index) {
        final row = index[id];
        if (row is Json &&
            row['workspace'] == edit.expected.workspace &&
            row['replyRoute']?['binding'] == edit.modelBinding) {
          index[id] = {...row}..remove('replyRoute');
        }
      });

  Future<String> create(
    String title, {
    Directory? workspace,
    ModelDescriptor? model,
    ThinkingLevel? thinking,
    bool? work,
  }) async {
    if (_closed) throw StateError('服务已关闭');
    final settings = router.settings;
    final root =
        workspace ??
        Directory(settings.workspace ?? (throw StateError('请选择工作区')));
    final chosen = model ?? settings.model ?? (throw StateError('请选择模型'));
    final canonical = validateWorkspace(root);
    Directory? uncommitted;
    late String id;
    try {
      await _index.update((j) {
        _requireAvailableChatWorkspace(j, canonical);
        final dir = uncommitted = _store.create(root);
        id = p.basename(dir.path);
        if (j.containsKey(id)) throw StateError('会话已存在');
        j[id] = {
          'id': id,
          'title': title,
          'workspace': canonical,
          'work': ?work,
          'model': chosen,
          'createdAt': DateTime.now().toUtc().toIso8601String(),
          'thinking': settings.initialReasoning(chosen, thinking).name,
        };
        j['selected'] = id;
      }, onCommitted: () => uncommitted = null);
    } finally {
      await uncommitted?.delete(recursive: true);
    }
    return id;
  }

  String validateWorkspace(Directory root) {
    if (!root.existsSync()) throw StateError('工作区不可用，请重新选择文件夹');
    final canonical = root.resolveSymbolicLinksSync();
    final chatRoot = capabilities.chatWorkspace;
    if (chatRoot != null &&
        (canonical == chatRoot ||
            (p.isWithin(chatRoot, canonical) && !isChatWorkspace(canonical)))) {
      throw StateError('不能将 Chat 私有目录用作共享工作区');
    }
    if (capabilities.mobile &&
        canonical != capabilities.home.resolveSymbolicLinksSync() &&
        !isChatWorkspace(canonical)) {
      throw StateError('移动端仅支持应用工作区');
    }
    if (!_canUseWorkspace(canonical)) {
      throw StateError('工作区需要读取和写入权限');
    }
    final privateRoot = capabilities.support.resolveSymbolicLinksSync();
    if (p.equals(canonical, privateRoot) ||
        p.isWithin(canonical, privateRoot) ||
        p.isWithin(privateRoot, canonical)) {
      throw StateError('工作区不能与应用私有目录重叠');
    }
    return canonical;
  }

  void checkDefaultWorkspaceOwnership(String canonical) {
    if (!isChatWorkspace(canonical)) return;
    _requireAvailableChatWorkspace(_index.readLatest(), canonical);
  }

  SessionStore _nested(String id) =>
      SessionStore(Directory(p.join(_store.resolveId(id).path, 'workspaces')));

  // The original journal stays at the chat root. Additional journals live
  // below it so deleting the chat removes every workspace together.
  Map<String, String?> _journals(Json row) =>
      Map<String, String?>.from(row['journals'] ?? {row['workspace']: null});

  void _requireAvailableChatWorkspace(
    Json index,
    String path, {
    String? owner,
  }) {
    if (isChatWorkspace(path) &&
        index.entries.any((entry) {
          final row = entry.value;
          return entry.key != owner &&
              row is Json &&
              _journals(row).containsKey(path);
        })) {
      throw StateError('Chat 空间已由其他会话使用');
    }
  }

  (SessionStore, Directory) _resolveJournal(String id, String? key) {
    if (key == null) return (_store, _store.resolveId(id));
    final store = _nested(id);
    return (store, store.resolveId(key));
  }

  (SessionStore, Directory) _journal(String id) {
    final row = _requireSession(_index.data, id);
    return _resolveJournal(id, row['journals']?[row['workspace']] as String?);
  }

  /// Resolve a committed workspace journal without switching the conversation
  /// or interpreting an unknown workspace as the root journal.
  Directory journalForWorkspace(
    String id,
    String workspace, {
    String? journalId,
  }) {
    if (_closed || _deleting.containsKey(id)) throw StateError('会话已关闭');
    _index.refresh();
    final row = _requireSession(_index.data, id);
    final journals = _journals(row);
    if (row['archived'] == true ||
        !journals.containsKey(workspace) ||
        validateWorkspace(Directory(workspace)) != workspace) {
      throw StateError('对话的工作区日志不可用');
    }
    final journal = _resolveJournal(id, journals[workspace]).$2;
    if (journalId != null && p.basename(journal.path) != journalId) {
      throw StateError('工作区日志已变更');
    }
    return journal;
  }

  /// Use the same lock as interactive writes and workspace switching while
  /// addressing the scheduled journal independently of the visible journal.
  Future<T> withScheduleJournal<T>(
    LocalSchedulePlan plan,
    Future<T> Function(Directory) action, {
    Cancellation? waiting,
  }) => SessionLock.run(
    _store.resolveId(plan.draft.conversationId).resolveSymbolicLinksSync(),
    () => action(
      journalForWorkspace(
        plan.draft.conversationId,
        plan.target.workspace,
        journalId: plan.journalId,
      ),
    ),
    waiting: waiting,
  );

  Tool? _scheduleCreation(String id, Directory journal, String workspace) {
    final create = scheduleCreationTool;
    if (create == null) return null;
    final journalPath = journal.resolveSymbolicLinksSync();
    final binding = (
      conversationId: id,
      workspace: workspace,
      journalId: p.basename(journalPath),
    );
    bool currentJournal() {
      if (_closed || _deleting.containsKey(id)) return false;
      try {
        final bound = journalForWorkspace(
          id,
          workspace,
          journalId: binding.journalId,
        );
        return _requireSession(_index.data, id)['workspace'] == workspace &&
            p.equals(bound.resolveSymbolicLinksSync(), journalPath);
      } on StateError {
        return false;
      } on FileSystemException {
        return false;
      }
    }

    return currentJournal() ? create(binding, currentJournal) : null;
  }

  Future<void> changeWorkspace(String id, Directory directory) async {
    final path = validateWorkspace(directory);
    final root = Directory(path);
    final session = await open(id);
    if (session.busy || session.approvals.isNotEmpty) {
      throw StateError('任务进行中，无法切换工作区');
    }
    final previous = session.workspace.path;
    await root.list(followLinks: false).take(1).drain<void>();
    if (session.workspace.path != previous ||
        root.resolveSymbolicLinksSync() != path) {
      throw StateError('工作区已更改，请重新选择');
    }
    if (previous == path) return;
    late Map<String, String?> snapshot;
    late Map<String, String?> journals;
    Directory? created;
    try {
      await session.switchJournal(
        root,
        () {
          // _exclusive refreshed the index under the logical chat lock.
          // A peer may have added journals even if it switched back to A.
          _requireAvailableChatWorkspace(_index.data, path, owner: id);
          snapshot = _journals(_requireSession(_index.data, id));
          journals = {...snapshot};
          if (journals.containsKey(path)) {
            return _resolveJournal(id, journals[path]);
          }
          final store = _nested(id);
          final dir = created = store.create(root);
          journals[path] = p.basename(dir.path);
          return (store, dir);
        },
        (apply) => _index.update(
          (j) {
            final old = _requireSession(j, id);
            if (old['workspace'] != previous ||
                !mapEquals(_journals(old), snapshot) ||
                _closed ||
                _deleting.containsKey(id)) {
              throw StateError('会话已更改，请重试');
            }
            _requireAvailableChatWorkspace(j, path, owner: id);
            j[id] = {
              ..._settleRoute(old),
              'workspace': path,
              'journals': journals,
            };
          },
          onCommitted: () {
            created = null;
            apply();
          },
        ),
      );
    } finally {
      await created?.delete(recursive: true);
    }
    await router.settings.rememberWorkspace(path, previous: previous);
  }

  Future<void> edit(
    String id, {
    String? title,
    bool? pinned,
    bool? archived,
    ModelDescriptor? model,
    ThinkingLevel? thinking,
  }) async {
    if (_closed || _deleting.containsKey(id)) throw StateError('会话已关闭');
    final changesRoute = model != null || thinking != null;
    Future<void> update() => _index.update((j) {
      final row = _requireSession(j, id);
      final old = changesRoute ? _settleRoute(row) : row;
      final previous = ModelDescriptor.fromJson(old['model']);
      final profile = router.settings.profile(model ?? previous);
      j[id] = {
        ...old,
        'title': ?title,
        'pinned': ?pinned,
        'archived': ?archived,
        'model': ?model,
        if (changesRoute)
          'thinking':
              (thinking == null
                      ? profile.switchFrom(
                          router.settings.profile(previous),
                          old['thinking'],
                        )
                      : profile.resolve(thinking))
                  .name,
      };
    });
    final loadedSession = loaded(id);
    // A pending reply route in an unopened peer also needs to be reconciled
    // from its journal before applying a manual route change.
    if (changesRoute) _index.refresh();
    if (changesRoute &&
        (loadedSession != null ||
            _requireSession(_index.data, id).containsKey('replyRoute'))) {
      final session = loadedSession ?? await open(id);
      await session.withCurrentHistory(update);
    } else {
      await update();
    }
  }

  Future<AgentSession> open(String id) async {
    if (_closed || _deleting.containsKey(id)) throw StateError('会话已关闭');
    if (!_index.data.containsKey(id)) _index.refresh();
    final meta = info(id);
    if (capabilities.mobile) validateWorkspace(Directory(meta.workspace));
    final entry = _sessions.putIfAbsent(id, () {
      final (SessionStore, Directory) journal;
      try {
        journal = _journal(id);
      } on StateError {
        // Another process may have removed an unopened session.
        _index.refresh();
        _requireSession(_index.data, id);
        rethrow;
      }
      var route = (meta.model.provider, meta.model.id);
      final session = AgentSession(
        journal.$2,
        journal.$1,
        Directory(meta.workspace),
        router,
        capabilities,
        lockDirectory: _store.resolveId(id),
        replyContext: replyContext,
        onReplyHistoryObserved: (workspace, history) {
          _observeSearchReplies(id, workspace, history);
        },
        onReplyRoutesRecorded: () {
          if (_closed || !_index.data.containsKey(id)) return;
          final model = info(id).model;
          final next = (model.provider, model.id);
          if (route != next) {
            route = next;
            _invalidateReplies();
          }
        },
        currentWorkspace: () {
          _index.refresh();
          return _requireSession(_index.data, id)['workspace'] as String;
        },
        currentRoute: () {
          router.settings.refresh();
          final meta = info(id);
          return (meta.model, meta.thinking);
        },
        scheduleCreation: (journal, workspace) =>
            _scheduleCreation(id, journal, workspace),
      );
      String? heldRequest;
      session.addListener(() {
        if (session.held) {
          heldRequest = session.requestId;
        } else if (heldRequest != null &&
            !_closed &&
            !_deleting.containsKey(id)) {
          final plan = TaskPlan.read(_index.data[id]?['plan']);
          if (plan != null && plan.request == heldRequest) {
            unawaited(
              clearPlan(id, plan).catchError((Object error) {
                debugPrint('Could not clear task plan: $error');
              }),
            );
          }
          heldRequest = null;
        }
        notifyListeners();
      });
      return (session: session, ready: session.restore(meta.model.official));
    });
    try {
      await entry.ready;
      if (_closed || _sessions[id] != entry) throw StateError('会话已关闭');
      return entry.session;
    } catch (_) {
      if (_sessions[id] == entry) _sessions.remove(id);
      await entry.session.close();
      rethrow;
    }
  }

  Future<AgentSession> select(
    String id, {
    bool Function()? canCommit,
    ValueChanged<AgentSession>? onSelected,
  }) async {
    _index.refresh();
    final session = await open(id);
    if (_closed || _deleting.containsKey(id)) throw StateError('会话已关闭');
    final path = info(id).workspace;
    Future<void> selectJournal([VoidCallback? apply]) => _index.update(
      (j) {
        final row = _requireSession(j, id);
        if (row['workspace'] != path) {
          throw StateError('工作区已在其他窗口更改，请重新打开对话');
        }
        if (!session.busy &&
            session.workspace.path == path &&
            row.containsKey('replyRoute')) {
          j[id] = _settleRoute(row);
        }
        j['selected'] = id;
      },
      canCommit: canCommit,
      onCommitted: () {
        apply?.call();
        onSelected?.call(session);
      },
    );
    if (session.workspace.path != path) {
      // Keep existing UI listeners and swap journals only when selection
      // commits. A superseded navigation must not change a live editor.
      await session.switchJournal(
        Directory(path),
        () => _journal(id),
        selectJournal,
        reload: true,
      );
    } else if (session.busy) {
      await selectJournal();
    } else {
      await session.withCurrentHistory(selectJournal);
    }
    return session;
  }

  // Harness run boundaries do not always have timestamps. Measure each
  // submission once, excluding time waiting between separate resume calls.
  // All submission paths converge here, including retry and resume. Replay
  // and duplicate receipts must not generate another completion alert.
  final _completed = StreamController<(AgentSession, String)>.broadcast();
  Stream<(AgentSession, String)> get completedTurns => _completed.stream;

  Future<TurnOutcome?> _measure(
    AgentSession session,
    SessionInfo info,
    Future<TurnOutcome?> Function() submit,
  ) async {
    final watch = Stopwatch()..start();
    void synchronizeClock() {
      if (session.held) {
        watch.stop();
      } else {
        watch.start();
      }
    }

    session.addListener(synchronizeClock);
    final TurnOutcome? result;
    try {
      result = await submit();
    } finally {
      session.removeListener(synchronizeClock);
      watch.stop();
    }
    if (result == null || result.duplicate || _closed) return result;
    final runId = result.turnId;
    if (result.status == 'completed') _completed.add((session, runId));
    try {
      await _index.update((index) {
        final row = index[info.id];
        if (row is! Json || row['workspace'] != info.workspace) return;
        final measurements = Map<String, dynamic>.of(
          row['taskMeasurements'] ?? <String, dynamic>{},
        );
        final previous = measurements[runId]?['ms'];
        measurements[runId] = {
          'ms': watch.elapsedMilliseconds + (previous is int ? previous : 0),
          'provider': info.model.provider,
          'id': info.model.id,
        };
        row['taskMeasurements'] = measurements;
      });
    } catch (_) {
      // A failed optional summary write must never cause a request retry.
      debugPrint('Task duration unavailable');
    }
    return result;
  }

  /// [onDraftRejected] leaves the fresh draft with the caller when an
  /// existing failed request must keep its retry binding.
  Future<TurnOutcome?> send(
    String id,
    String text, {
    bool resume = false,
    VoidCallback? onDraftRejected,
  }) async {
    final session = await open(id);
    final meta = info(id);
    return _measure(
      session,
      meta,
      () => session.send(
        meta.model,
        meta.thinking,
        text,
        resume: resume,
        onDraftRejected: onDraftRejected,
      ),
    );
  }

  /// Bind a retry button to the failure or stopped reply it was rendered for.
  Future<TurnOutcome?> retry(
    String id, {
    String? expectedRequestId,
    TurnRecovery? recovery,
  }) async {
    final session = await open(id);
    final meta = info(id);
    return _measure(
      session,
      meta,
      () => session.retry(
        meta.model,
        meta.thinking,
        expectedRequestId: expectedRequestId,
        recovery: recovery,
      ),
    );
  }

  Future<TurnOutcome?> resume(String id, [String answer = '']) =>
      send(id, answer, resume: true);

  Future<TurnOutcome?> resumeApproval(String id, String runId) async {
    final session = await open(id);
    final meta = info(id);
    return _measure(session, meta, () {
      if (session.pausedApprovalRun != runId) {
        throw StateError('待审批任务已变更，请重新选择');
      }
      return session.send(meta.model, meta.thinking, '', resume: true);
    });
  }

  Future<TurnOutcome?> resumeWithAnswer(
    String id,
    QuestionAnswer answer,
  ) async {
    final session = await open(id);
    final meta = info(id);
    return _measure(
      session,
      meta,
      () => session.send(
        meta.model,
        meta.thinking,
        '',
        resume: true,
        answer: answer,
      ),
    );
  }

  Future<void> setWeekly(
    String id,
    WeeklyReview? expected,
    WeeklyReview? value,
  ) => _index.update((j) {
    final row = _requireSession(j, id);
    if (!mapEquals(WeeklyReview.read(row['weekly'])?.json, expected?.json)) {
      throw StateError('周期计划已变化');
    }
    if (value == null) {
      row.remove('weekly');
    } else {
      row['weekly'] = value.json;
    }
  });

  // A plan can release only its original in-process response. Persist the
  // deadline for display after restart, never a prompt to be re-submitted.
  Future<void> schedule(String id, Duration delay) async {
    final session = loaded(id);
    final request = session?.requestId;
    if (session == null || request == null || !session.canHold) return;
    final plan = TaskPlan(request, DateTime.now().add(delay));
    session.hold();
    try {
      await _index.update((j) {
        if (session.requestId != request || !session.held) {
          throw StateError('任务已结束');
        }
        _requireSession(j, id)['plan'] = plan.json;
      });
    } catch (_) {
      if (session.requestId == request) session.continueTurn();
      rethrow;
    }
    if (session.requestId != request || !session.held) {
      await clearPlan(id, plan);
      return;
    }
    session.hold(resumeAfter: plan.next.difference(DateTime.now()));
  }

  Future<void> togglePlan(String id, TaskPlan plan) async {
    final session = loaded(id);
    if (session == null || !session.held || session.requestId != plan.request) {
      throw StateError('已断连，不重发。可以移除计划。');
    }
    final now = DateTime.now();
    final left = plan.remaining;
    final next = left == null
        ? TaskPlan(plan.request, plan.next, plan.next.difference(now))
        : TaskPlan(plan.request, now.add(left));
    if (left == null && !plan.next.isAfter(now)) return;
    await _index.update((j) {
      final row = _requireSession(j, id);
      if (!mapEquals(row['plan'] as Json?, plan.json)) {
        throw StateError('计划已变化');
      }
      row['plan'] = next.json;
    });
    if (session.requestId == plan.request && session.held) {
      session.hold(
        resumeAfter: next.paused ? null : next.next.difference(DateTime.now()),
      );
    }
  }

  Future<void> clearPlan(String id, TaskPlan plan) => _index.update((j) {
    final row = j[id];
    if (row is Json && TaskPlan.read(row['plan'])?.request == plan.request) {
      row.remove('plan');
    }
  });

  Future<void> delete(String id) {
    if (_closed) return Future.error(StateError('服务已关闭'));
    return _deleting.putIfAbsent(
      id,
      () => _delete(id).whenComplete(() {
        _deleting.remove(id);
      }),
    );
  }

  Future<void> _delete(String id) async {
    final dir = _store.resolveId(id);
    await _sessions.remove(id)?.session.close();
    // Lock order is session then index. No index transaction waits for a session.
    await SessionLock.run(dir.resolveSymbolicLinksSync(), () async {
      await _index.update((j) {
        _requireSession(j, id);
        j.remove(id);
        if (j['selected'] == id) j.remove('selected');
      });
      await dir.delete(recursive: true);
    });
  }

  Future<void>? _closing;
  Future<void> close() => _closing ??= _close();
  Future<void> _close() async {
    _closed = true;
    _index.removeListener(_indexChanged);
    router.settings.removeListener(_settingsChanged);
    router.account.removeListener(_accountChanged);
    router.credentialChanges.removeListener(_invalidateReplies);
    capabilities.availability.removeListener(_invalidateReplies);
    unawaited(_completed.close());
    try {
      await Future.wait([
        ..._deleting.values,
        for (final entry in _sessions.values) entry.session.close(),
      ]);
    } finally {
      await _index.close();
      _replyContext.dispose();
      _searchContext.dispose();
      dispose();
    }
  }
}
