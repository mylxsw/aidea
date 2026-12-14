import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_agent_harness/harness.dart';
import 'package:path/path.dart' as p;
import '../capabilities/service.dart';
import '../models/config.dart';
import '../models/router.dart';
import '../settings/store.dart';
import 'session.dart';

class SessionInfo {
  SessionInfo(Json j)
    : id = j['id'],
      title = j['title'],
      workspace = j['workspace'],
      pinned = j['pinned'] ?? false,
      archived = j['archived'] ?? false,
      model = ModelDescriptor.fromJson(j['model']),
      thinking = ThinkingLevel.values.byName(j['thinking']);
  final String id, title, workspace;
  final bool pinned, archived;
  final ModelDescriptor model;
  final ThinkingLevel thinking;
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
  final _sessions = <String, Future<AgentSession>>{};
  final _deleting = <String, Future<void>>{};
  bool _closed = false;
  String? get selected => _index.data['selected'];
  List<SessionInfo> get sessions {
    final items = _index.data.values
        .whereType<Json>()
        .map(SessionInfo.new)
        .toList();
    return [...items.where((s) => s.pinned), ...items.where((s) => !s.pinned)];
  }

  SessionInfo info(String id) => SessionInfo(_index.data[id] as Json);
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
      j[id] = {
        'id': id,
        'title': title,
        'workspace': canonical,
        'model': chosen,
        'thinking': (thinking ?? settings.thinking).name,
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
      j[id] = {
        ...j[id] as Json,
        'title': ?title,
        'pinned': ?pinned,
        'archived': ?archived,
        'model': ?model,
        'thinking': ?thinking?.name,
      };
    });
  }

  Future<AgentSession> open(String id) async {
    if (_closed || _deleting.containsKey(id)) throw StateError('会话已关闭');
    final meta = info(id);
    return _sessions.putIfAbsent(id, () async {
      final session = AgentSession(
        _store.resolveId(id),
        _store,
        Directory(meta.workspace),
        router,
        capabilities,
      );
      try {
        await session.restore(meta.model.official);
        return session;
      } catch (_) {
        _sessions.remove(id);
        await session.close();
        rethrow;
      }
    });
  }

  Future<AgentSession> select(String id) async {
    final session = await open(id);
    if (_closed || _deleting.containsKey(id)) throw StateError('会话已关闭');
    await _index.update((j) {
      if (j.containsKey(id)) j['selected'] = id;
    });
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
    await (await _sessions.remove(id))?.close();
    await _index.update((j) {
      j.remove(id);
      if (j['selected'] == id) j.remove('selected');
    });
    await dir.delete(recursive: true);
  }

  Future<void>? _closing;
  Future<void> close() => _closing ??= _close();
  Future<void> _close() async {
    _closed = true;
    try {
      await Future.wait([
        ..._deleting.values,
        for (final session in _sessions.values) session.then((s) => s.close()),
      ]);
    } finally {
      await _index.close();
      dispose();
    }
  }
}
