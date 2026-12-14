import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_agent_harness/harness.dart';
import '../capabilities/config.dart';
import '../models/config.dart';

enum Appearance { system, light, dark }

/// Serialize read-modify-write transactions and publish only after rename.
class AtomicJson extends ChangeNotifier {
  AtomicJson(this._file) {
    if (_file.existsSync()) _data = jsonDecode(_file.readAsStringSync());
  }
  final File _file;
  Json _data = {};
  Json get data => Map.unmodifiable(_data);
  Future<void> _tail = Future.value();
  Future<void>? _closing;
  Future<void> update(void Function(Json) change) {
    if (_closing != null) return Future.error(StateError('存储已关闭'));
    final write = _tail.then((_) async {
      final next = Json.of(_data);
      change(next);
      final encoded = jsonEncode(next);
      await _file.parent.create(recursive: true);
      final tmp = File('${_file.path}.${newId()}.tmp');
      try {
        await tmp.writeAsString(encoded, flush: true);
        await tmp.rename(_file.path);
      } finally {
        if (await tmp.exists()) await tmp.delete();
      }
      _data = jsonDecode(encoded);
      notifyListeners();
    });
    _tail = write.catchError((_) {});
    return write;
  }

  Future<void> close() => _closing ??= _tail.then((_) => dispose());
}

class V3SettingsStore extends ChangeNotifier {
  V3SettingsStore(File file) : _file = AtomicJson(file) {
    _file.addListener(notifyListeners);
  }
  final AtomicJson _file;
  Json get _data => _file.data;
  Future<void>? _closing;
  Future<void> close() => _closing ??= _file.close().then((_) => dispose());

  Future<void> enableSkill(String name, bool enabled) => _file.update((j) {
    final disabled = disabledSkills;
    if (enabled) {
      disabled.remove(name);
    } else {
      disabled.add(name);
    }
    j['disabledSkills'] = disabled.toList();
  });
  Future<McpServer?> replaceServer(String id, McpServer? next) async {
    McpServer? old;
    await _file.update((j) {
      final list = servers;
      old = list.where((s) => s.id == id).firstOrNull;
      list.removeWhere((s) => s.id == id);
      if (next != null) list.add(next);
      if (list.length > 32) throw StateError('最多可配置 32 个 MCP 服务');
      j['servers'] = list;
    });
    return old;
  }

  Appearance get appearance =>
      Appearance.values.byName(_data['appearance'] ?? 'system');
  String? get workspace => _data['workspace'];
  ModelDescriptor? get model =>
      _data['model'] == null ? null : ModelDescriptor.fromJson(_data['model']);
  ThinkingLevel get thinking =>
      ThinkingLevel.values.byName(_data['thinking'] ?? 'off');
  ApprovalMode get approval =>
      ApprovalMode.values.byName(_data['approval'] ?? 'ask');
  Map<String, bool> get panels => Map<String, bool>.from(_data['panels'] ?? {});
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
  List<ModelDescriptor> get customModels =>
      _list('customModels', ModelDescriptor.fromJson);

  Future<void> save({
    Appearance? appearance,
    String? workspace,
    ModelDescriptor? model,
    ThinkingLevel? thinking,
    ApprovalMode? approval,
    Map<String, bool>? panels,
    Set<String>? disabledTools,
    Set<String>? disabledSkills,
    List<String>? skillDirectories,
    List<ModelProviderConfig>? providers,
    List<ModelDescriptor>? catalog,
    List<ModelDescriptor>? customModels,
  }) => _file.update((j) {
    j.addAll({
      if (appearance != null) 'appearance': appearance.name,
      'workspace': ?workspace,
      if (model != null) 'model': model.toJson(),
      if (thinking != null) 'thinking': thinking.name,
      if (approval != null) 'approval': approval.name,
      'panels': ?panels,
      if (disabledTools != null) 'disabledTools': disabledTools.toList(),
      if (disabledSkills != null) 'disabledSkills': disabledSkills.toList(),
      'skills': ?skillDirectories,
      'providers': ?providers,
      'catalog': ?catalog,
      'customModels': ?customModels,
    });
  });
}
