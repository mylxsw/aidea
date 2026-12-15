import 'package:flutter_agent_harness/harness.dart';
import 'package:flutter_agent_harness/http_io.dart';
import 'package:flutter_agent_harness/http_transport.dart'
    show endpointReference;

import 'reasoning.dart';

// Match canonical product IDs only. Private aliases may include these words.
bool knownNonChat(String id) => const {
  'text-embedding-ada-002',
  'text-embedding-3-small',
  'text-embedding-3-large',
  'text-embedding-004',
  'gemini-embedding-001',
  'embedding-001',
  'whisper-1',
  'tts-1',
  'tts-1-hd',
  'dall-e-2',
  'dall-e-3',
  'gpt-image-1',
  'omni-moderation-latest',
  'text-moderation-latest',
}.contains(id.trim().toLowerCase().split('/').last);

enum Protocol { chat, responses, anthropic, gemini }

class ModelDescriptor {
  const ModelDescriptor(
    this.provider,
    this.id, {
    this.name,
    this.category,
    this.tag,
    this.supportVision = false,
    this.recommended = false,
    this.supportReasoning = false,
  });
  final String provider, id;
  final String? name, category, tag;
  final bool supportVision;
  final bool recommended, supportReasoning;
  ModelReasoning get reasoning =>
      ModelReasoning.identify(id) ??
      ModelReasoning.identify(name ?? '') ??
      (supportReasoning ? ModelReasoning.standard : ModelReasoning.none);
  bool get official => provider == 'aidea';
  Json toJson() => {
    'provider': provider,
    'id': id,
    'name': name,
    'category': category,
    'tag': tag,
    'supportVision': supportVision,
    'recommended': recommended,
    'supportReasoning': supportReasoning,
  };
  factory ModelDescriptor.fromJson(Json j) => ModelDescriptor(
    j['provider'],
    j['id'],
    name: j['name'],
    category: j['category'],
    tag: j['tag'],
    supportVision: j['supportVision'] ?? false,
    recommended: j['recommended'] ?? false,
    supportReasoning: j['supportReasoning'] ?? false,
  );
}

/// Private header values and keys are never part of this serializable type.
class ModelProviderConfig {
  const ModelProviderConfig(
    this.id,
    this.baseUrl, {
    this.displayName,
    this.inactive = const [],
    this.nonChat = const [],
    this.manual = const [],
    this.legacy = const [],
    this.protocol = Protocol.chat,
    this.endpointPath,
    this.thinkingBudget,
    this.includeStreamUsage = true,
  });
  final String id, baseUrl;
  final String? displayName;
  final List<String> inactive, manual, nonChat;
  bool allowsChat(String model) =>
      !knownNonChat(model) && !nonChat.contains(model);

  // Null means the configuration predates model provenance. Keep it null
  // until the editor can reconcile the separately stored active model IDs.
  final List<String>? legacy;

  // Credentials are scoped by origin, but model discovery is scoped by path
  // and protocol too. Keep the two identities separate.
  bool sameEndpoint(ModelProviderConfig other) =>
      baseUrl.replaceFirst(RegExp(r'/+$'), '') ==
          other.baseUrl.replaceFirst(RegExp(r'/+$'), '') &&
      protocol == other.protocol &&
      endpointPath == other.endpointPath;

  bool get local =>
      const {'localhost', '127.0.0.1', '::1'}.contains(Uri.parse(baseUrl).host);
  static const highlights = {
    'openai': ['gpt-5', 'gpt-5-mini', 'gpt-4.1'],
    'openai-responses': ['gpt-5', 'gpt-5-mini'],
    'anthropic': ['claude-sonnet-4-20250514', 'claude-opus-4-20250514'],
    'gemini': ['gemini-2.5-pro', 'gemini-2.5-flash'],
    'openrouter': ['openai/gpt-5', 'anthropic/claude-sonnet-4'],
    'deepseek': ['deepseek-chat', 'deepseek-reasoner'],
    'qwen': ['qwen-max', 'qwen-plus'],
    'kimi': ['kimi-k2-0711-preview'],
    'glm': ['glm-4.6'],
    'doubao': ['doubao-seed-1-6-250615'],
    'minimax': ['MiniMax-M2'],
  };
  final Protocol protocol;
  final String? endpointPath;
  final int? thinkingBudget;
  final bool includeStreamUsage;
  // Use the same checks at save time and when opening legacy settings.
  Transport transport() {
    final path = endpointPath;
    if (id == 'aidea' ||
        id.trim().isEmpty ||
        (path != null && endpointReference(path).hasQuery)) {
      throw const FormatException('请填写有效的服务地址，密钥请使用独立的凭据配置');
    }
    return ioTransport(baseUrl);
  }

  Json toJson() {
    transport();
    return {
      'id': id,
      'baseUrl': baseUrl,
      'displayName': ?displayName,
      if (legacy != null) 'modelSourceVersion': 1,
      if (legacy?.isNotEmpty == true) 'legacy': legacy,
      if (manual.isNotEmpty) 'manual': manual,
      if (nonChat.isNotEmpty) 'nonChat': nonChat,
      if (inactive.isNotEmpty) 'inactive': inactive,
      'protocol': protocol.name,
      'endpointPath': endpointPath,
      'thinkingBudget': thinkingBudget,
      'includeStreamUsage': includeStreamUsage,
    };
  }

  factory ModelProviderConfig.fromJson(Json j) => ModelProviderConfig(
    j['id'],
    j['baseUrl'],
    displayName: j['displayName'],
    manual: List<String>.from(j['manual'] ?? []),
    legacy: j['modelSourceVersion'] == 1
        ? List<String>.from(j['legacy'] ?? [])
        : null,
    nonChat: List<String>.from(j['nonChat'] ?? []),
    inactive: List<String>.from(j['inactive'] ?? []),
    protocol: Protocol.values.byName(j['protocol']),
    endpointPath: j['endpointPath'],
    thinkingBudget: j['thinkingBudget'],
    includeStreamUsage: j['includeStreamUsage'],
  );
  static const presets = [
    ModelProviderConfig('openai', 'https://api.openai.com/v1'),
    ModelProviderConfig(
      'openai-responses',
      'https://api.openai.com/v1',
      protocol: Protocol.responses,
    ),
    ModelProviderConfig(
      'anthropic',
      'https://api.anthropic.com',
      protocol: Protocol.anthropic,
    ),
    ModelProviderConfig(
      'gemini',
      'https://generativelanguage.googleapis.com/v1beta',
      protocol: Protocol.gemini,
    ),
    ModelProviderConfig('openrouter', 'https://openrouter.ai/api/v1'),
    ModelProviderConfig('deepseek', 'https://api.deepseek.com'),
    ModelProviderConfig(
      'qwen',
      'https://dashscope.aliyuncs.com/compatible-mode/v1',
    ),
    ModelProviderConfig('kimi', 'https://api.moonshot.cn/v1'),
    ModelProviderConfig('glm', 'https://open.bigmodel.cn/api/paas/v4'),
    ModelProviderConfig('doubao', 'https://ark.cn-beijing.volces.com/api/v3'),
    ModelProviderConfig('minimax', 'https://api.minimaxi.com/v1'),
    ModelProviderConfig('custom', ''),
  ];
}
