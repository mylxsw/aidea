import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_agent_harness/harness.dart';
import 'package:path/path.dart' as p;
import '../capabilities/service.dart';
import '../models/config.dart';
import '../models/reasoning.dart';
import '../models/router.dart';
import '../settings/store.dart';
import 'session.dart';
import 'session_lock.dart';

class SessionInfo {
  SessionInfo(Json j, V3SettingsStore settings)
    : id = j['id'],
      title = j['title'],
      workspace = j['workspace'],
      pinned = j['pinned'] ?? false,
      archived = j['archived'] ?? false,
      model = ModelDescriptor.fromJson(j['model']),
      createdAt = DateTime.tryParse(j['createdAt'] ?? '')?.toLocal() {
    thinking = settings.profile(model).read(j['thinking']).slot;
  }
  final String id, title, workspace;
  final bool pinned, archived;
  final ModelDescriptor model;
  late final ThinkingLevel thinking;
  final DateTime? createdAt;
}

class AgentService extends ChangeNotifier {
  AgentService(Directory root, this.router, this.capabilities)
    : _store = SessionStore(Directory(p.join(root.path, 'sessions'))),
      _index = AtomicJson(File(p.join(root.path, 'index.json'))) {
    _index.addListener(notifyListeners);
  }
  final SessionStore _store;
  final AtomicJson _index;
  final ModelRouter router;
  final CapabilityService capabilities;
  final _sessions = <String, ({AgentSession session, Future<void> ready})>{};
  final _deleting = <String, Future<void>>{};
  bool _closed = false;
  Iterable<String> get busyWorkspaces => [
    for (final entry in _sessions.entries)
      if (entry.value.session.busy && _index.data.containsKey(entry.key))
        info(entry.key).workspace,
  ];
  AgentSession? loaded(String id) => _sessions[id]?.session;

  // The task list only needs journal summaries. Opening every session would
  // acquire locks, register listeners and start expiry timers for old chats.
  Future<List<Json>> taskEvents(String id) async {
    _requireSession(_index.data, id);
    final rows = await FileSessionRepository(_store.resolveId(id)).history();
    return rows
        .where(
          (row) => const {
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
        .map((j) => SessionInfo(j, router.settings))
        .toList();
    return [...items.where((s) => s.pinned), ...items.where((s) => !s.pinned)];
  }

  Json _requireSession(Json index, String id) {
    final row = index[id];
    if (row is! Json || row['id'] != id) throw StateError('会话不存在或已删除');
    return row;
  }

  SessionInfo info(String id) =>
      SessionInfo(_requireSession(_index.data, id), router.settings);

  Future<String> create(
    String title, {
    Directory? workspace,
    ModelDescriptor? model,
    ThinkingLevel? thinking,
  }) async {
    if (_closed) throw StateError('服务已关闭');
    final settings = router.settings;
    final root =
        workspace ??
        Directory(settings.workspace ?? (throw StateError('请选择工作区')));
    final chosen = model ?? settings.model ?? (throw StateError('请选择模型'));
    final canonical = root.resolveSymbolicLinksSync();
    final privateRoot = capabilities.support.resolveSymbolicLinksSync();
    if (p.equals(canonical, privateRoot) ||
        p.isWithin(canonical, privateRoot) ||
        p.isWithin(privateRoot, canonical)) {
      throw StateError('工作区不能与应用私有目录重叠');
    }
    final dir = _store.create(root);
    final id = p.basename(dir.path);
    await _index.update((j) {
      if (j.containsKey(id)) throw StateError('会话已存在');
      j[id] = {
        'id': id,
        'title': title,
        'workspace': canonical,
        'model': chosen,
        'createdAt': DateTime.now().toUtc().toIso8601String(),
        'thinking': settings.initialReasoning(chosen, thinking).name,
      };
      j['selected'] = id;
    });
    return id;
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
    await _index.update((j) {
      final old = _requireSession(j, id);
      final previous = ModelDescriptor.fromJson(old['model']);
      final profile = router.settings.profile(model ?? previous);
      j[id] = {
        ...old,
        'title': ?title,
        'pinned': ?pinned,
        'archived': ?archived,
        'model': ?model,
        if (thinking != null || model != null)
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
  }

  Future<AgentSession> open(String id) async {
    if (_closed || _deleting.containsKey(id)) throw StateError('会话已关闭');
    if (!_index.data.containsKey(id)) _index.refresh();
    final meta = info(id);
    final entry = _sessions.putIfAbsent(id, () {
      final Directory directory;
      try {
        directory = _store.resolveId(id);
      } on StateError {
        // Another process may have removed an unopened session.
        _index.refresh();
        _requireSession(_index.data, id);
        rethrow;
      }
      final session = AgentSession(
        directory,
        _store,
        Directory(meta.workspace),
        router,
        capabilities,
      );
      session.addListener(notifyListeners);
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
    final session = await open(id);
    if (_closed || _deleting.containsKey(id)) throw StateError('会话已关闭');
    await _index.update(
      (j) {
        _requireSession(j, id);
        j['selected'] = id;
      },
      canCommit: canCommit,
      onCommitted: () => onSelected?.call(session),
    );
    return session;
  }

  Future<TurnOutcome?> send(
    String id,
    String text, {
    bool resume = false,
  }) async {
    final session = await open(id);
    final meta = info(id);
    return session.send(meta.model, meta.thinking, text, resume: resume);
  }

  /// Bind a retry button to the failedRequestId it was rendered for.
  Future<TurnOutcome?> retry(String id, {String? expectedRequestId}) async {
    final session = await open(id);
    final meta = info(id);
    return session.retry(
      meta.model,
      meta.thinking,
      expectedRequestId: expectedRequestId,
    );
  }

  Future<TurnOutcome?> resume(String id, [String answer = '']) =>
      send(id, answer, resume: true);

  Future<TurnOutcome?> resumeWithAnswer(
    String id,
    QuestionAnswer answer,
  ) async {
    final session = await open(id);
    final meta = info(id);
    return session.send(
      meta.model,
      meta.thinking,
      '',
      resume: true,
      answer: answer,
    );
  }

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
    try {
      await Future.wait([
        ..._deleting.values,
        for (final entry in _sessions.values) entry.session.close(),
      ]);
    } finally {
      await _index.close();
      dispose();
    }
  }
}
