import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'package:aidea_design/reasoning.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_agent_harness/harness.dart';
import 'package:flutter_agent_harness/http_io.dart';
import 'package:flutter_agent_harness/providers/anthropic.dart';
import 'package:flutter_agent_harness/providers/gemini.dart';
import 'package:flutter_agent_harness/providers/openai_chat.dart';
import 'package:flutter_agent_harness/providers/openai_responses.dart';
import '../account/controller.dart';
import '../security/secret_store.dart';
import '../settings/store.dart';
import 'config.dart';
import 'reasoning.dart';

String modelError(Json e, {required bool official}) {
  if (e['kind'] == 'credentialRedactionUnavailable') {
    return '暂无法确认凭据脱敏，已停止工具请求。请检查凭据后重试。';
  }
  if (e['kind'] == 'quotaExhausted' || e['httpStatus'] == 402) {
    return official ? '智慧果不足，请充值后重试' : '模型额度不足，请检查供应商余额';
  }
  return switch (e['httpStatus']) {
    400 when official => '请求无效或思考引用已过期（30 分钟），请新建会话重试',
    401 || 403 => official ? '请重新登录 AIdea' : '请检查供应商密钥和权限',
    429 => '请求过于频繁，请稍后重试',
    _ => '请求失败，请检查模型配置和网络后重试',
  };
}

class ModelUnavailable extends StateError {
  ModelUnavailable() : super('模型配置已变更，请重新选择模型');
}

class ProviderCredentialsUnavailable extends StateError {
  ProviderCredentialsUnavailable() : super('无法确认已保存的服务商凭据，请在设置中重新保存凭据后重试。');
}

typedef ChatDirectory = ({
  List<String> ids,
  Set<String> excluded,
  Set<String> confirmed,
});

/// A missing capability is normal for OpenAI-compatible catalogs. Explicit
/// denials win even if the endpoint repeats an ID with inconsistent flags.
ChatDirectory chatDirectory(List rows, {required bool gemini}) {
  final ids = <String>{}, excluded = <String>{}, confirmed = <String>{};
  for (final row in rows.whereType<Map>()) {
    final raw = row[gemini ? 'name' : 'id'];
    if (raw is! String) continue;
    final id = gemini
        ? raw.trim().replaceFirst(RegExp(r'^models/'), '')
        : raw.trim();
    if (id.isEmpty) continue;
    final methods = row['supportedGenerationMethods'];
    if (knownNonChat(id) ||
        row['is_chat'] == false ||
        row['is_chat'] == 0 ||
        row['is_chat'] == 'false' ||
        row['disabled'] == true ||
        (gemini &&
            methods is List &&
            !methods.contains('generateContent') &&
            !methods.contains('streamGenerateContent'))) {
      excluded.add(id);
    } else {
      ids.add(id);
      if (row['is_chat'] == true ||
          row['is_chat'] == 1 ||
          row['is_chat'] == 'true' ||
          (gemini && methods is List)) {
        confirmed.add(id);
      }
    }
  }
  return (
    ids: ids.difference(excluded).toList(),
    excluded: excluded,
    confirmed: confirmed.difference(excluded),
  );
}

class ModelRouter {
  ModelRouter(this.account, this.settings, this._store);
  final AccountController account;
  final V3SettingsStore settings;
  final SecretStore _store;

  static const loginRequired = '请先登录 AIdea 或选择自配模型';

  static String? _nonEmpty(String? value) =>
      value == null || value.trim().isEmpty ? null : value.trim();

  Future<List<ModelDescriptor>> refreshCatalog() async {
    try {
      final list = await account.api.models();
      final catalog = <(String, String), ModelDescriptor>{};
      for (final m in list) {
        if (!m.isChat || m.disabled) continue;
        final key = ('aidea', m.id);
        final previous = catalog[key];
        // The server also lists recommended models under 最佳, in either order.
        final category = _nonEmpty(m.category);
        final prior = previous?.category;
        catalog[key] = ModelDescriptor(
          key.$1,
          key.$2,
          name: previous?.name ?? m.name,
          category: prior == '最佳' ? category ?? prior : prior ?? category,
          tag: previous?.tag ?? _nonEmpty(m.tag),
          supportVision: m.supportVision || previous?.supportVision == true,
          recommended: m.recommend || previous?.recommended == true,
          supportReasoning:
              m.supportReasoning || previous?.supportReasoning == true,
        );
      }
      await settings.save(catalog: catalog.values.toList());
    } catch (_) {
      /* Keep last known catalog for offline use. */
    }
    return settings.catalog;
  }

  // Bind credentials to the configured origin so editing a URL cannot forward an old key.
  String _slot(ModelProviderConfig p) => V3SettingsStore.providerSlot(p);
  final _credentialWrites = ValueNotifier(0);
  final _credentialEdits = <String, Future<void>>{};
  bool _closed = false;
  late final Listenable credentialChanges = Listenable.merge([
    _credentialWrites,
    if (_store case final MacSecretStore store) store,
  ]);

  void _credentialsChanged() {
    if (!_closed) _credentialWrites.value++;
  }

  Future<void> _editCredentials(
    String slot,
    Future<void> Function() edit,
  ) async {
    final previous = _credentialEdits[slot];
    final done = Completer<void>();
    _credentialEdits[slot] = done.future;
    try {
      if (previous != null) await previous;
      if (_closed) throw StateError('凭据存储已关闭');
      await edit();
    } finally {
      if (_credentialEdits[slot] == done.future) _credentialEdits.remove(slot);
      done.complete();
    }
  }

  String _boundSlot(ModelProviderConfig provider) {
    try {
      return settings.providerCredentialSlot(provider);
    } catch (_) {
      throw ProviderCredentialsUnavailable();
    }
  }

  Future<({String key, Map<String, String> headers})?> _readCredentials(
    String slot, {
    bool allowMissing = false,
  }) async {
    try {
      final stored = await _store.read(slot);
      if (stored == null && allowMissing) return null;
      final auth = jsonDecode(stored!);
      return (
        key: auth['key'] as String,
        headers: Map<String, String>.from(auth['headers'] as Map),
      );
    } on KeychainUnavailable {
      rethrow;
    } catch (_) {
      throw ProviderCredentialsUnavailable();
    }
  }

  Future<void> _replaceCredentials(
    ModelProviderConfig provider,
    String? encoded,
  ) => _editCredentials(_slot(provider), () async {
    settings.refresh();
    final slot = _boundSlot(provider);
    if (encoded == null) {
      await _store.delete(slot);
    } else {
      await _store.write(slot, encoded);
    }
    _credentialsChanged();
  });

  Future<void> credentials(
    ModelProviderConfig p, {
    required String key,
    Map<String, String> headers = const {},
  }) => _replaceCredentials(p, jsonEncode({'key': key, 'headers': headers}));

  Future<void> forget(ModelProviderConfig p) => _replaceCredentials(p, null);

  void dispose() {
    _closed = true;
    _credentialWrites.dispose();
  }

  Future<List<String>> discover(
    ModelProviderConfig p, {
    String key = '',
    Map<String, String> headers = const {},
    bool reuse = false,
  }) async =>
      (await discoverChat(p, key: key, headers: headers, reuse: reuse)).ids;

  Future<ChatDirectory> discoverChat(
    ModelProviderConfig p, {
    String key = '',
    Map<String, String> headers = const {},
    bool reuse = false,
  }) async {
    p.transport();
    if (reuse && key.isEmpty && headers.isEmpty) {
      settings.refresh();
      final slot = _boundSlot(p);
      final saved = await _readCredentials(
        slot,
        allowMissing: slot == _slot(p),
      );
      settings.refresh();
      if (_boundSlot(p) != slot) throw ModelUnavailable();
      if (saved != null) {
        key = saved.key;
        headers = saved.headers;
      }
    }
    if (key.isEmpty && !p.local) throw StateError('请填写 API Key');
    final base = Uri.parse(p.baseUrl);
    final path = base.path.replaceFirst(RegExp(r'/+$'), '');
    final suffix = p.protocol == Protocol.anthropic && !path.endsWith('/v1')
        ? '/v1/models'
        : '/models';
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    Future<ChatDirectory> fetch() async {
      final request = await client.getUrl(base.replace(path: path + suffix));
      request.followRedirects = false;
      headers.forEach((k, v) => request.headers.set(k, v));
      switch (p.protocol) {
        case Protocol.anthropic:
          request.headers.set('x-api-key', key);
          request.headers.set('anthropic-version', '2023-06-01');
        case Protocol.gemini:
          request.headers.set('x-goog-api-key', key);
        default:
          if (key.isNotEmpty) {
            request.headers.set('Authorization', 'Bearer $key');
          }
      }
      final response = await request.close();
      if (response.statusCode != 200) {
        throw StateError('连接失败 · HTTP ${response.statusCode}');
      }
      final bytes = <int>[];
      await for (final chunk in response) {
        if (bytes.length + chunk.length > 8 * 1024 * 1024) {
          throw StateError('模型列表过大');
        }
        bytes.addAll(chunk);
      }
      final body = jsonDecode(utf8.decode(bytes));
      final gemini = p.protocol == Protocol.gemini;
      final rows = body[gemini ? 'models' : 'data'] as List;
      return chatDirectory(rows, gemini: gemini);
    }

    try {
      return await fetch().timeout(const Duration(seconds: 15));
    } finally {
      client.close(force: true);
    }
  }

  Future<void> saveProvider(
    ModelProviderConfig next, {
    required String key,
    required Map<String, String> headers,
    required bool replace,
    required Future<void> Function(ProviderCredentialUpdate? update) persist,
  }) async {
    if (!replace) return persist(null);
    final originSlot = _slot(next);
    final revision = newId();
    final slot = V3SettingsStore.versionedProviderSlot(originSlot, revision);
    final encoded = jsonEncode({'key': key, 'headers': headers});
    await _editCredentials(originSlot, () async {
      var attempted = false;
      try {
        await persist((
          originSlot: originSlot,
          revision: revision,
          stage: (publish) async {
            attempted = true;
            await _store.write(slot, encoded);
            await publish();
          },
        ));
      } catch (_) {
        if (attempted) await settings.discardProviderStage(_store, slot);
        rethrow;
      } finally {
        if (attempted) _credentialsChanged();
      }
    });
  }

  // Read the current snapshot without refreshing or notifying during a build.
  ModelProviderConfig? _configuredProvider(ModelDescriptor model) {
    if (model.official) return null;
    final provider = settings.providers
        .where((p) => p.id == model.provider)
        .firstOrNull;
    if (provider == null || !provider.allowsChat(model.id)) return null;
    return settings.customModels.any(
          (m) => m.provider == provider.id && m.id == model.id,
        )
        ? provider
        : null;
  }

  // Pin a pending regeneration to the provider and credential generation
  // that prepared it, without refreshing settings during a widget build.
  String? replyBinding(ModelDescriptor model) {
    if (model.official) return 'aidea';
    final provider = _configuredProvider(model);
    if (provider == null) return null;
    return jsonEncode([provider, settings.providerCredentialSlot(provider)]);
  }

  // A background read can also block an old revision or an unrelated model.
  // Only expose the credential that client() would use for this route.
  String? blockedCredential(ModelDescriptor? model) {
    final store = _store;
    if (store is! MacSecretStore || model == null || !store.hasBlockedKeys) {
      return null;
    }
    if (model.official) {
      return !account.signedIn && store.isBlocked(AccountController.sessionKey)
          ? AccountController.sessionKey
          : null;
    }
    final provider = _configuredProvider(model);
    if (provider == null) return null;
    final slot = settings.providerCredentialSlot(provider);
    return store.isBlocked(slot) ? slot : null;
  }

  ModelProviderConfig? requireAvailable(
    ModelDescriptor model, {
    ModelProviderConfig? expected,
  }) {
    if (model.official) return null;
    try {
      settings.refresh();
      final provider = _configuredProvider(model);
      if (provider != null &&
          (expected == null || jsonEncode(provider) == jsonEncode(expected))) {
        return provider;
      }
    } on Exception {
      // Fail closed on an unreadable snapshot instead of trusting cached IDs.
      throw ModelUnavailable();
    }
    throw ModelUnavailable();
  }

  Future<WireClient> client(
    ModelDescriptor model,
    ThinkingLevel level, {
    Future<void>? Function()? waitForResume,
  }) async {
    // Hold provider events at the transport boundary. Existing tool processes
    // are never killed or replayed, and cancellation always releases the gate.
    Stream<Json> gated(
      Stream<Json> Function() start,
      Cancellation cancel,
    ) async* {
      if (waitForResume?.call() case final paused?) await paused;
      if (cancel.cancelled) return;
      await for (final event in start()) {
        if (waitForResume?.call() case final paused?) await paused;
        if (cancel.cancelled) return;
        yield event;
      }
    }

    final id = model.id;
    if (model.official) {
      final token = account.api.sessionToken();
      if (token == null || token.isEmpty) {
        throw StateError(loginRequired);
      }
      final profile = settings.profile(model);
      final reasoning = profile.resolve(level);
      final transport = ioTransport(account.api.base.toString());
      return _ChatClient(
        id,
        token,
        (path, headers, body, stream, cancel) {
          if (body.containsKey('tools')) body['tool_choice'] = 'auto';
          // Harness treats extraHeaders as secrets. This public routing tag
          // must never redact user text or the openai-chat continuation ID.
          return gated(
            () => transport(
              path,
              {...headers, 'X-AIdea-Protocol': 'openai'},
              body,
              stream,
              cancel,
            ),
            cancel,
          );
        },
        true,
        null,
        reasoning: reasoning,
        supportsTools: profile.supportsTools,
        endpointPath: '/v1/chat/completions',
      );
    }
    final p = requireAvailable(model)!;
    final send = p.transport();
    final slot = _boundSlot(p);
    final auth = (await _readCredentials(slot))!;
    void requireBinding() {
      requireAvailable(model, expected: p);
      if (_boundSlot(p) != slot) throw ModelUnavailable();
    }

    requireBinding();
    // A client may outlive the configuration across retries or tool calls.
    Stream<Json> transport(
      String path,
      Map<String, String> headers,
      Json body,
      bool stream,
      Cancellation cancel,
    ) {
      return gated(() {
        requireBinding();
        return send(path, headers, body, stream, cancel);
      }, cancel);
    }

    final key = auth.key;
    final headers = auth.headers;
    const public = {'X-Title', 'HTTP-Referer'};
    if (p.id == 'openrouter') {
      headers.removeWhere(
        (k, _) => public.any((n) => n.toLowerCase() == k.toLowerCase()),
      );
      headers.addAll({
        'X-Title': 'AIdea',
        'HTTP-Referer': 'https://aidea.aicode.cc',
      });
    }
    final attribution = p.id == 'openrouter' ? public : const <String>{};
    final profile = settings.profile(model);
    final reasoning = profile.resolve(level);
    return switch (p.protocol) {
      Protocol.chat => _ChatClient(
        id,
        key,
        transport,
        true,
        null,
        reasoning: reasoning,
        supportsTools: profile.supportsTools,
        thinkingBudget: p.thinkingBudget,
        endpointPath: p.endpointPath,
        extraHeaders: headers,
        publicAttributionHeaders: attribution,
        includeStreamUsage: p.includeStreamUsage,
      ),
      Protocol.responses => _ResponsesClient(
        id,
        key,
        transport,
        true,
        null,
        reasoning: reasoning,
        supportsTools: profile.supportsTools,
        thinkingBudget: p.thinkingBudget,
        endpointPath: p.endpointPath,
        extraHeaders: headers,
        publicAttributionHeaders: attribution,
      ),
      Protocol.anthropic => AnthropicClient(
        id,
        key,
        transport,
        true,
        null,
        thinkingLevel: reasoning.slot,
        thinkingBudget: p.thinkingBudget,
        endpointPath: p.endpointPath,
        extraHeaders: headers,
        publicAttributionHeaders: attribution,
      ),
      Protocol.gemini => GeminiClient(
        id,
        key,
        transport,
        true,
        null,
        thinkingLevel: reasoning.slot,
        thinkingBudget: p.thinkingBudget,
        endpointPath: p.endpointPath,
        extraHeaders: headers,
        publicAttributionHeaders: attribution,
      ),
    };
  }
}

// OpenAI distinguishes minimal from an omitted effort. The Harness only
// exposes off/low/medium/high, so override the wire value for both APIs.
mixin _ModelOptions on WireClient {
  AideaReasoning get reasoning;
  bool get supportsTools;

  @override
  String? get thinkingEffort => switch (reasoning) {
    AideaReasoning.minimal => 'minimal',
    AideaReasoning.auto => null,
    _ => super.thinkingEffort,
  };
}

class _ChatClient extends OpenAiChatClient with _ModelOptions {
  _ChatClient(
    super.model,
    super.key,
    super.transport,
    super.streaming,
    super.maxOutputTokens, {
    required this.reasoning,
    required this.supportsTools,
    super.thinkingBudget,
    super.endpointPath,
    super.extraHeaders,
    super.publicAttributionHeaders,
    super.includeStreamUsage,
  }) : super(thinkingLevel: reasoning.slot);
  @override
  final AideaReasoning reasoning;
  @override
  final bool supportsTools;
  @override
  Json request(List<Json> messages, Map<String, Json> tools) =>
      super.request(messages, supportsTools ? tools : const {});
}

class _ResponsesClient extends OpenAiResponsesClient with _ModelOptions {
  _ResponsesClient(
    super.model,
    super.key,
    super.transport,
    super.streaming,
    super.maxOutputTokens, {
    required this.reasoning,
    required this.supportsTools,
    super.thinkingBudget,
    super.endpointPath,
    super.extraHeaders,
    super.publicAttributionHeaders,
  }) : super(thinkingLevel: reasoning.slot);
  @override
  final AideaReasoning reasoning;
  @override
  final bool supportsTools;
  @override
  Json request(List<Json> messages, Map<String, Json> tools) =>
      super.request(messages, supportsTools ? tools : const {});
}
