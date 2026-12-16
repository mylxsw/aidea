import 'package:flutter_agent_harness/harness.dart';
import 'package:flutter_agent_harness/http_io.dart';
import 'package:flutter_agent_harness/http_transport.dart'
    show endpointReference;

import 'reasoning.dart';

// Match entire canonical names, including namespaced IDs and snapshots.
// A private alias containing e.g. "embedding" is not capability evidence.
final _nonChatFamily = RegExp(
  r'^(?:'
  r'text-embedding-(?:ada-002|3-(?:small|large)|[0-9]{3}|v[0-9]+)|embedding-001|gemini-embedding-(?:[0-9]{3}|[0-9]+(?:\.[0-9]+)?(?:-preview)?|exp-03-07)'
  r'|jina-embeddings-v[0-9]+|bge-(?:m3|(?:small|base|large)-(?:en|zh)(?:-v1\.5)?)'
  r'|voyage-(?:code-|finance-|law-|multilingual-)?[0-9]+(?:\.[0-9]+)?(?:-lite|-large|-instruct)?'
  r'|tts-1(?:-hd)?|whisper-1|whisper-large-v3(?:-turbo)?'
  r'|gpt-4o-(?:mini-)?(?:tts|transcribe(?:-diarize)?)'
  r'|gemini-[0-9.]+-(?:flash|pro)(?:-preview)?-tts'
  r'|gemini-[0-9.]+-(?:flash|pro)-image(?:-preview)?'
  r'|dall-e-[23]|gpt-image-[0-9]+(?:\.[0-9]+)?(?:-mini)?|chatgpt-image-latest'
  r'|imagen-[0-9.]+-(?:(?:fast|ultra)-)?generate-(?:[0-9]{3}|preview)'
  r'|(?:omni|text)-moderation(?:-(?:latest|stable|[0-9]{3}))?'
  r'|embed-(?:(?:english|multilingual)(?:-light)?-)?v[0-9]+(?:\.[0-9]+)?'
  r'|(?:cohere-)?rerank-(?:(?:english|multilingual)-)?v?[0-9]+(?:\.[0-9]+)?(?:-fast|-pro)?'
  r'|(?:jina-)?reranker-v[0-9]+(?:-[a-z]+-multilingual)?|bge-reranker-(?:large|base|v2-m3)'
  r'|gte-rerank(?:-v[0-9]+)?|qwen3(?:\.[0-9]+)?-(?:(?:vl|text)-)?(?:embedding|rerank(?:er)?)(?:-(?:0\.6|2|4|8)b)?'
  r'|qwen(?:3|-audio-[0-9.]+)?-(?:tts|asr)(?:-(?:flash|plus|turbo|next|vc|vd|instruct|realtime|filetrans|streaming|message|latest))*'
  r'|qwen3-(?:tts-12hz-(?:0\.6|1\.7)b-(?:base|customvoice|voicedesign)|(?:asr|forcedaligner)-(?:0\.6|1\.7)b)'
  r'|qwen-image(?:-(?:[0-9.]+|edit|layered|plus|pro|max|fast))*'
  r'|(?:paraformer|fun-asr|cosyvoice)(?:-(?:v[0-9.]+|realtime|flash|plus|turbo|en|zh|8k|mtl|lite))*'
  r'|doubao-(?:embedding|seedream|seedance|seededit)(?:-(?:vision|text|pro|lite|flash|fast|i2v|t2v|[0-9.]+))*'
  r'|glm-(?:asr|tts|image)(?:-[0-9.]+)?(?:-flash)?|cogview-[0-9]+(?:-flash)?|embedding-[23]'
  r'|speech-(?:0[12]|[0-9]+\.[0-9]+)-(?:hd|turbo)(?:-[0-9]{6})?'
  r'|(?:sora-2(?:-pro)?|gpt-realtime(?:-mini)?|veo-[0-9.]+-(?:fast-)?generate-(?:preview|[0-9]{3}))'
  r')(?:-[0-9]{4}-[0-9]{2}-[0-9]{2}|-[0-9]{4})?$',
);

bool knownNonChat(String id) =>
    _nonChatFamily.hasMatch(id.trim().toLowerCase().split('/').last);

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
    List<String>? disabledByUser,
    this.nonChat = const [],
    this.manual = const [],
    this.legacy = const [],
    this.protocol = Protocol.chat,
    this.endpointPath,
    this.thinkingBudget,
    this.includeStreamUsage = true,
  }) : disabledByUser = disabledByUser ?? inactive;
  final String id, baseUrl;
  final String? displayName;
  final List<String> inactive, manual, nonChat;
  // Older snapshots only recorded inactive rows. New ones distinguish an
  // explicit opt-out (even when absent) from a newly discovered, off row.
  final List<String> disabledByUser;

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
      if (disabledByUser.isNotEmpty || inactive.isNotEmpty)
        'disabledByUser': disabledByUser,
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
    disabledByUser: j['disabledByUser'] == null
        ? null
        : (List<String>.from(j['disabledByUser'])..removeWhere(knownNonChat)),
    inactive: List<String>.from(j['inactive'] ?? [])..removeWhere(knownNonChat),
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
