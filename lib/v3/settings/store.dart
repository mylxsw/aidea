import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:aidea_design/reasoning.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_agent_harness/harness.dart';
import 'package:path/path.dart' as p;
import '../capabilities/config.dart';
import '../models/config.dart';
import '../models/reasoning.dart';
import '../security/secret_store.dart';

enum LanguagePreference { system, chinese, english }

enum Appearance { system, light, dark }

typedef CommitAction = Future<void> Function(Future<void> Function() publish);

/// A new provider keychain slot and the operation that fills it before the
/// settings rename. Only the opaque revision is recorded in settings.
typedef ProviderCredentialUpdate = ({
  String originSlot,
  String revision,
  CommitAction stage,
});

/// Serialize read-modify-write transactions and publish only after rename.
class AtomicJson extends ChangeNotifier {
  AtomicJson(this._file) {
    _data = _read();
  }

  final File _file;
  late Json _data;
  Json get data => Map.unmodifiable(_data);
  Json _read() =>
      _file.existsSync() ? jsonDecode(_file.readAsStringSync()) as Json : {};

  /// Read the latest committed snapshot without publishing a listener event.
  Json readLatest() => _read();

  // Atomic replacement also lets readers discover a newly created row
  // without acquiring a write lock or holding it while opening a session.
  void refresh() {
    if (_closing != null) throw StateError('存储已关闭');
    final committed = _read();
    if (jsonEncode(committed) == jsonEncode(_data)) return;
    _data = committed;
    notifyListeners();
  }

  // POSIX locks alone do not exclude writers in the same process. Queue
  // local instances by canonical path before opening the stable sidecar.
  static final _writers = <String, Future<void>>{};
  Future<void> _tail = Future.value();
  Future<void>? _closing;

  Future<void> update(
    FutureOr<void> Function(Json) change, {
    bool Function()? canCommit,
    VoidCallback? onCommitted,
    CommitAction? aroundCommit,
  }) {
    if (_closing != null) return Future.error(StateError('存储已关闭'));
    final write = _tail.then(
      (_) => _transaction(change, canCommit, onCommitted, aroundCommit),
    );
    _tail = write.catchError((_) {});
    return write;
  }

  Future<void> _transaction(
    FutureOr<void> Function(Json) change,
    bool Function()? canCommit,
    VoidCallback? onCommitted,
    CommitAction? aroundCommit,
  ) async {
    await _file.parent.create(recursive: true);
    final path = p.join(
      await _file.parent.resolveSymbolicLinks(),
      p.basename(_file.path),
    );
    final previous = _writers[path];
    final done = Completer<void>();
    _writers[path] = done.future;
    try {
      await previous;
      final lock = await File('$path.lock').open(mode: FileMode.append);
      try {
        await lock.lock(FileLock.blockingExclusive);
        await _commit(path, change, canCommit, onCommitted, aroundCommit);
      } finally {
        await lock.close();
      }
    } finally {
      if (identical(_writers[path], done.future)) _writers.remove(path);
      done.complete();
    }
  }

  Future<void> _commit(
    String path,
    FutureOr<void> Function(Json) change,
    bool Function()? canCommit,
    VoidCallback? onCommitted,
    CommitAction? aroundCommit,
  ) async {
    final latest = _read();
    final next = Json.of(latest);
    var committed = false;
    try {
      final result = change(next);
      if (result is Future<void>) await result;
      final encoded = jsonEncode(next);
      final tmp = File('$path.${newId()}.tmp');
      try {
        await tmp.writeAsString(encoded, flush: true);
        // Leave the expensive write/flush asynchronous. For navigation, no
        // event can intervene between the ticket check, rename and UI commit.
        if (aroundCommit != null) {
          await aroundCommit(() async {
            await tmp.rename(path);
            committed = true;
          });
          if (!committed) throw StateError('设置未提交');
        } else if (canCommit == null) {
          await tmp.rename(path);
        } else {
          if (!canCommit()) {
            _data = latest;
            return;
          }
          tmp.renameSync(path);
        }
        committed = true;
      } finally {
        if (!committed && await tmp.exists()) await tmp.delete();
      }
      _data = jsonDecode(encoded);
      onCommitted?.call();
    } catch (_) {
      // A rejected stale edit should also drop deleted rows locally.
      _data = committed ? _read() : latest;
      rethrow;
    } finally {
      notifyListeners();
    }
  }

  Future<void> close() => _closing ??= _tail.then((_) => dispose());
}

class V3SettingsStore extends ChangeNotifier {
  V3SettingsStore(File file) : _file = AtomicJson(file) {
    _file.addListener(notifyListeners);
  }
  final AtomicJson _file;

  // A second desktop process can atomically replace settings.json at any time.
  // Publish that committed snapshot to the picker before checking a binding.
  void refresh() => _file.refresh();

  Json get _data => _file.data;
  Future<void>? _closing;
  Future<void> close() => _closing ??= _file.close().then((_) => dispose());

  Future<void> enableSkill(String name, bool enabled) => _file.update((j) {
    final disabled = Set<String>.from(j['disabledSkills'] ?? []);
    if (enabled) {
      disabled.remove(name);
    } else {
      disabled.add(name);
    }
    j['disabledSkills'] = disabled.toList();
  });
  // Older configurations have no generation and keep their original keychain
  // names until a connection is replaced. Never derive this ID from a secret.
  String connectionVersion(String id) => _version(_data, id);
  static const missingConnection = '-';
  String _version(Json data, String id) {
    final version = (data['mcpVersions'] as Map?)?[id] as String?;
    if (version != null) return version;
    final rows = (data['servers'] as List? ?? []).cast<Json>();
    return rows.any((row) => row['id'] == id) ? '' : missingConnection;
  }

  String? serverSnapshot(String id) =>
      servers.where((s) => s.id == id).firstOrNull?.snapshot;

  static String providerSlot(ModelProviderConfig provider) =>
      'byok.${provider.id}.${Uri.parse(provider.baseUrl).origin}';

  static String versionedProviderSlot(String originSlot, String revision) =>
      '$originSlot/credential/$revision';

  static Map<String, String> _providerVersions(Json j) =>
      Map<String, String>.from(j['providerCredentialVersions'] as Map? ?? {});

  static String _boundProviderSlot(
    Map<String, String> versions,
    ModelProviderConfig provider,
  ) {
    final originSlot = providerSlot(provider);
    final revision = versions[originSlot];
    return revision == null
        ? originSlot
        : versionedProviderSlot(originSlot, revision);
  }

  String providerCredentialSlot(ModelProviderConfig provider) =>
      _boundProviderSlot(_providerVersions(_data), provider);

  static Set<String> _activeProviderSlots(Json j) {
    final versions = _providerVersions(j);
    return {
      for (final row in (j['providers'] as List? ?? []).cast<Json>())
        _boundProviderSlot(versions, ModelProviderConfig.fromJson(row)),
    };
  }

  static Set<String> _retired(Json j) =>
      Set<String>.from(j['retiredCredentials'] ?? const []);
  bool get cleanupPending => _retired(_data).isNotEmpty;

  void _retire(Json j, Iterable<String> slots) {
    final pending = _retired(j)..addAll(slots);
    if (pending.isNotEmpty) j['retiredCredentials'] = pending.toList();
  }

  Future<void> rollbackStaged(SecretStore store, Iterable<String> slots) async {
    final failed = <String>[];
    for (final slot in slots) {
      try {
        await store.delete(slot);
      } catch (_) {
        failed.add(slot);
      }
    }
    if (failed.isNotEmpty) {
      await _file.update((j) => _retire(j, failed));
    }
  }

  Future<void> discardProviderStage(SecretStore store, String slot) async {
    try {
      await _file.update((j) async {
        // Publication may already have succeeded when a late error reaches
        // the caller. A committed binding must win over cleanup.
        if (_activeProviderSlots(j).contains(slot)) return;
        try {
          await store.delete(slot, interactive: false);
        } catch (_) {
          _retire(j, [slot]);
        }
      });
    } catch (_) {
      // A failed cleanup can leave an orphaned stage, never an active binding.
    }
  }

  // Persist only slot names. Re-read active bindings under the writer lock:
  // a provider may already have returned to a previously retired origin.
  Future<void> retryCleanup(
    SecretStore store, {
    bool interactive = false,
  }) async {
    if (!cleanupPending) return;
    try {
      await _file.update((j) async {
        final active = {
          ..._activeProviderSlots(j),
          for (final server in (j['servers'] as List? ?? []).cast<Json>().map(
            McpServer.fromJson,
          ))
            for (final key in server.secretEnv)
              server.slot(key, _version(j, server.id)),
        };
        final failed = <String>[];
        for (final slot in _retired(j).difference(active)) {
          if (!slot.startsWith('mcp.') && !slot.startsWith('byok.')) continue;
          try {
            await store.delete(slot, interactive: interactive);
          } catch (_) {
            failed.add(slot);
          }
        }
        if (failed.isEmpty) {
          j.remove('retiredCredentials');
        } else {
          j['retiredCredentials'] = failed;
        }
      });
    } catch (_) {
      // The original commit includes the retry list. A failed acknowledgement
      // must not report the configuration as unsaved.
    }
  }

  bool loginRequired(String id) =>
      (_data['mcpLogin'] as List? ?? []).contains(id);
  Future<void> recordLogin(
    McpServer server,
    bool required, {
    required String version,
    required bool Function() current,
  }) => _file.update((j) {
    final rows = (j['servers'] as List? ?? []).cast<Json>();
    if (_version(j, server.id) != version ||
        !current() ||
        !rows
            .map(McpServer.fromJson)
            .any(
              (saved) =>
                  saved.id == server.id &&
                  saved.enabled == server.enabled &&
                  saved.sourceId == server.sourceId,
            )) {
      return;
    }
    final ids = Set<String>.from(j['mcpLogin'] ?? []);
    if (required) {
      ids.add(server.id);
    } else {
      ids.remove(server.id);
    }
    j['mcpLogin'] = ids.toList();
  });
  Future<McpServer?> replaceServer(
    String id,
    McpServer? next, {
    bool verified = false,
    String? expectedVersion,
    String? nextVersion,
    String? expectedSnapshot,
  }) async {
    final expected = expectedVersion ?? connectionVersion(id);
    final snapshot = expectedSnapshot ?? serverSnapshot(id);
    McpServer? old;
    await _file.update((j) {
      final list = (j['servers'] as List? ?? [])
          .cast<Json>()
          .map(McpServer.fromJson)
          .toList();
      old = list.where((s) => s.id == id).firstOrNull;
      // Check against the latest snapshot under the cross-process file lock.
      if (_version(j, id) != expected) {
        throw StateError('MCP 连接已更改，请重新打开编辑器');
      }
      if (old?.snapshot != snapshot) {
        throw StateError('服务状态或审批已更改，请返回列表核对后重试');
      }
      final versions = Map<String, String>.from(j['mcpVersions'] ?? {});
      final sourceChanged =
          old == null || next == null || old!.sourceId != next.sourceId;
      if (next == null) {
        versions.remove(id);
      } else if (nextVersion != null || sourceChanged) {
        versions[id] = nextVersion ?? newId();
      }
      if (old != null &&
          versions[id] != expected &&
          (sourceChanged || nextVersion != null)) {
        _retire(j, old!.secretEnv.map((key) => old!.slot(key, expected)));
      }
      j['mcpVersions'] = versions;
      list.removeWhere((s) => s.id == id);
      if (next != null) list.add(next);
      if (list.length > 32) throw StateError('最多可配置 32 个 MCP 服务');
      j['servers'] = list;
      if (verified || sourceChanged) {
        j['mcpLogin'] = List<String>.from(j['mcpLogin'] ?? [])..remove(id);
      }
    });
    return old;
  }

  bool get modifierSend => _data['modifierSend'] ?? false;
  bool get showThinking => _data['showThinking'] ?? true;
  bool get completionAlerts => _data['completionAlerts'] ?? false;
  bool get reducedTransparency => _data['reducedTransparency'] ?? false;
  LanguagePreference get language =>
      LanguagePreference.values.asNameMap()[_data['language']] ??
      LanguagePreference.system;
  Appearance get appearance =>
      Appearance.values.byName(_data['appearance'] ?? 'system');
  List<String> get recentWorkspaces =>
      List<String>.from(_data['recentWorkspaces'] ?? const []);
  void _remember(Json data, String path) {
    final recent = List<String>.from(data['recentWorkspaces'] ?? const []);
    data['recentWorkspaces'] = {path, ...recent}.take(8).toList();
  }

  Future<void> rememberWorkspace(
    String canonical, {
    required String previous,
  }) => _file.update((data) {
    _remember(data, previous);
    _remember(data, canonical);
  });

  String? get workspace => _data['workspace'];
  ModelDescriptor? get model {
    if (_data['model'] == null) return null;
    final current = ModelDescriptor.fromJson(_data['model']);
    if (!current.official &&
        providers.any(
          (p) => p.id == current.provider && !p.allowsChat(current.id),
        )) {
      return null;
    }
    return current;
  }

  ModelReasoning profile(ModelDescriptor? m) => _profile(m, _data);

  static ModelReasoning _profile(ModelDescriptor? m, Json data) {
    if (m == null) return ModelReasoning.none;
    final source = data[m.official ? 'catalog' : 'customModels'] as List? ?? [];
    final entry = source
        .cast<Json>()
        .where((row) => row['provider'] == m.provider && row['id'] == m.id)
        .firstOrNull;
    return (entry == null ? m : ModelDescriptor.fromJson(entry)).reasoning;
  }

  AideaReasoning initialReasoning(
    ModelDescriptor target,
    ThinkingLevel? explicit,
  ) {
    final selected = model;
    final next = profile(target);
    if (explicit != null || selected == null) {
      return next.resolve(explicit ?? thinking);
    }
    return next.switchFrom(profile(selected), _data['thinking']);
  }

  ThinkingLevel get thinking => profile(model).read(_data['thinking']).slot;

  ModelDescriptor? get workModel {
    final picked = _data['workModel'];
    if (picked is! Json) return null;
    return [...catalog, ...customModels]
        .where(
          (m) =>
              m.provider == picked['provider'] &&
              m.id == picked['id'] &&
              (m.official ||
                  providers.any(
                    (p) => p.id == m.provider && p.allowsChat(m.id),
                  )),
        )
        .firstOrNull;
  }

  ThinkingLevel get workThinking => workModel == null
      ? thinking
      : profile(workModel).read(_data['workThinking']).slot;

  String get workSelectionSnapshot => _workSelectionSnapshot(_data);
  String _workSelectionSnapshot(Json data) =>
      jsonEncode([data['workModel'], data['workThinking']]);

  Future<void> saveWorkSelection(
    ModelDescriptor model,
    ThinkingLevel thinking, {
    required String expectedSelection,
    required String expectedProviders,
  }) => _file.update((data) {
    if (_workSelectionSnapshot(data) != expectedSelection ||
        _providerSnapshot(data) != expectedProviders) {
      throw StateError('工作模型已更改，请刷新后重新选择');
    }
    data['workModel'] = {'provider': model.provider, 'id': model.id};
    data['workThinking'] = _profile(model, data).resolve(thinking).name;
  });
  bool get offerSessionApproval => _data['offerSessionApproval'] ?? true;
  bool get foldApprovalContent => _data['foldApprovalContent'] ?? true;
  ApprovalMode get approval =>
      ApprovalMode.values.byName(_data['approval'] ?? 'ask');
  Map<String, bool> get panels => Map<String, bool>.from(_data['panels'] ?? {});
  Map<String, String> get toolModes =>
      Map<String, String>.from(_data['toolModes'] ?? {});
  Future<void> changeToolMode(String name, ApprovalMode mode) =>
      _file.update((j) {
        final disabled = Set<String>.from(j['disabledTools'] ?? []);
        final modes = Map<String, String>.from(j['toolModes'] ?? {});
        if (mode == ApprovalMode.deny) {
          disabled.add(name);
        } else {
          disabled.remove(name);
          modes[name] = mode.name;
        }
        j['toolModes'] = modes;
        j['disabledTools'] = disabled.toList();
      });

  Set<String> get disabledTools =>
      Set<String>.from(_data['disabledTools'] ?? []);
  Set<String> get disabledSkills =>
      Set<String>.from(_data['disabledSkills'] ?? []);
  List<String> get skillDirectories => List<String>.from(_data['skills'] ?? []);
  List<T> _list<T>(String key, T Function(Json) read) =>
      (_data[key] as List? ?? []).cast<Json>().map(read).toList();
  List<McpServer> get servers => _list('servers', McpServer.fromJson);
  List<ModelProviderConfig> get providers =>
      _list('providers', ModelProviderConfig.fromJson);
  List<ModelDescriptor> get catalog =>
      _list('catalog', ModelDescriptor.fromJson);
  List<ModelDescriptor> get customModels {
    final blocked = {
      for (final p in providers)
        if (p.nonChat.isNotEmpty) p.id: p.nonChat.toSet(),
    };
    return _list('customModels', ModelDescriptor.fromJson)..removeWhere(
      (m) => knownNonChat(m.id) || blocked[m.provider]?.contains(m.id) == true,
    );
  }

  Future<void> resetPreferences() => _file.update((j) {
    for (final key in [
      'appearance',
      'language',
      'modifierSend',
      'showThinking',
      'completionAlerts',
      'reducedTransparency',
      'panels',
    ]) {
      j.remove(key);
    }
  });

  // Provider edits and default selection have different owners. Compare
  // selection intent against the locked snapshot, including level-only edits.
  String get selectionSnapshot => _selectionSnapshot(_data);
  String _selectionSnapshot(Json j) =>
      jsonEncode([j['model']?['provider'], j['model']?['id'], j['thinking']]);

  String get providerSnapshot => _providerSnapshot(_data);
  String _providerSnapshot(Json j) => jsonEncode([
    j['providerRevision'],
    j['providers'],
    j['customModels'],
    j['providerCredentialVersions'],
  ]);

  static CommitAction? _stageProvider(
    ProviderCredentialUpdate? update,
    CommitAction? aroundCommit,
  ) => update == null
      ? aroundCommit
      : (publish) => update.stage(
          () => aroundCommit == null ? publish() : aroundCommit(publish),
        );

  Future<void> save({
    Appearance? appearance,
    LanguagePreference? language,
    bool? modifierSend,
    bool? showThinking,
    bool? completionAlerts,
    bool? reducedTransparency,
    String? workspace,
    ModelDescriptor? model,
    ThinkingLevel? thinking,
    bool? offerSessionApproval,
    bool? foldApprovalContent,
    ApprovalMode? approval,
    Map<String, bool>? panels,
    Set<String>? disabledTools,
    Set<String>? disabledSkills,
    List<String>? skillDirectories,
    List<ModelProviderConfig>? providers,
    ProviderCredentialUpdate? providerCredential,
    CommitAction? aroundCommit,
    String? expectedProviders,
    String? expectedSelection,
    ModelDescriptor? fallbackModel,
    bool requireDefault = false,
    List<ModelDescriptor>? catalog,
    List<ModelDescriptor>? customModels,
  }) => _file.update((j) {
    if (expectedProviders != null &&
        _providerSnapshot(j) != expectedProviders) {
      throw StateError('服务商已更改，请刷新后重新选择');
    }
    final changed =
        expectedSelection != null && _selectionSnapshot(j) != expectedSelection;
    if (changed && (model != null || thinking != null)) {
      throw StateError('默认模型或思考级别已更改，请刷新后重新选择');
    }
    if (!changed && requireDefault) {
      throw StateError('原默认模型不可用，请先指定新的默认模型');
    }
    // An automatic fallback only applies to the default that was lost in
    // this draft. Never apply it to another window's newer selection.
    final requested = model ?? (changed ? null : fallbackModel);
    if (providerCredential != null && providers == null) {
      throw StateError('缺少待保存的服务商配置');
    }
    if (providers != null) {
      final old = _activeProviderSlots(j);
      final origins = providers.map(providerSlot).toSet();
      final versions = _providerVersions(j)
        ..removeWhere((slot, _) => !origins.contains(slot));
      if (providerCredential case final update?) {
        if (!origins.contains(update.originSlot)) {
          throw StateError('服务商凭据与配置不匹配');
        }
        versions[update.originSlot] = update.revision;
      }
      if (versions.isEmpty) {
        j.remove('providerCredentialVersions');
      } else {
        j['providerCredentialVersions'] = versions;
      }
      // A key-only edit need not change the visible provider fields.
      j['providerRevision'] = newId();
      final next = providers
          .map((p) => _boundProviderSlot(versions, p))
          .toSet();
      _retire(j, old.difference(next));
    }
    if (workspace != null) {
      try {
        _remember(j, Directory(workspace).resolveSymbolicLinksSync());
      } on FileSystemException {
        // A missing default can still be reauthorized later.
      }
    }
    final previous = requested != null && j['model'] != null
        ? _profile(ModelDescriptor.fromJson(j['model']), j)
        : null;
    if (customModels != null && j['model'] != null) {
      final current = ModelDescriptor.fromJson(j['model']);
      if (!current.official &&
          !customModels.any(
            (m) => m.provider == current.provider && m.id == current.id,
          )) {
        if (changed) {
          throw StateError('当前默认模型已更改，本次操作会将它移除。请刷新后重新选择');
        }
        j.remove('model');
      }
    }
    j.addAll({
      'modifierSend': ?modifierSend,
      'showThinking': ?showThinking,
      'completionAlerts': ?completionAlerts,
      'reducedTransparency': ?reducedTransparency,
      'language': ?language?.name,
      if (appearance != null) 'appearance': appearance.name,
      'workspace': ?workspace,
      if (requested != null) 'model': requested.toJson(),
      'offerSessionApproval': ?offerSessionApproval,
      'foldApprovalContent': ?foldApprovalContent,
      if (approval != null) 'approval': approval.name,
      'panels': ?panels,
      if (disabledTools != null) 'disabledTools': disabledTools.toList(),
      if (disabledSkills != null) 'disabledSkills': disabledSkills.toList(),
      'skills': ?skillDirectories,
      'providers': ?providers,
      'catalog': ?catalog?.map((m) => m.toJson()).toList(),
      'customModels': ?customModels?.map((m) => m.toJson()).toList(),
    });
    if (requested != null ||
        thinking != null ||
        catalog != null ||
        customModels != null) {
      if (j['model'] == null) {
        j.remove('thinking');
        return;
      }
      final selected = ModelDescriptor.fromJson(j['model']);
      final profile = _profile(selected, j);
      j['thinking'] =
          (thinking == null
                  ? profile.switchFrom(previous, j['thinking'])
                  : profile.resolve(thinking))
              .name;
    }
  }, aroundCommit: _stageProvider(providerCredential, aroundCommit));
}
