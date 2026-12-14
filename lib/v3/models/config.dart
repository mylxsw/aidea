import 'package:flutter_agent_harness/harness.dart';

enum Protocol { chat, responses, anthropic, gemini }

class ModelDescriptor {
  const ModelDescriptor(this.provider, this.id, {this.name});
  final String provider, id;
  final String? name;
  bool get official => provider == 'aidea';
  Json toJson() => {'provider': provider, 'id': id, 'name': name};
  factory ModelDescriptor.fromJson(Json j) =>
      ModelDescriptor(j['provider'], j['id'], name: j['name']);
}

/// Private header values and keys are never part of this serializable type.
class ModelProviderConfig {
  const ModelProviderConfig(
    this.id,
    this.baseUrl, {
    this.protocol = Protocol.chat,
    this.endpointPath,
    this.thinkingBudget,
    this.includeStreamUsage = true,
  });
  final String id, baseUrl;
  final Protocol protocol;
  final String? endpointPath;
  final int? thinkingBudget;
  final bool includeStreamUsage;
  Json toJson() {
    final base = Uri.tryParse(baseUrl);
    final endpoint = Uri.tryParse(endpointPath ?? '');
    if (id == 'aidea' ||
        id.isEmpty ||
        base == null ||
        base.host.isEmpty ||
        !const {'https', 'http'}.contains(base.scheme) ||
        base.userInfo.isNotEmpty ||
        base.hasQuery ||
        base.hasFragment ||
        endpoint == null ||
        endpoint.hasScheme ||
        endpoint.hasAuthority ||
        endpoint.hasQuery ||
        endpoint.hasFragment) {
      throw const FormatException('请填写有效的服务地址，密钥请使用独立的凭据配置');
    }
    return {
      'id': id,
      'baseUrl': baseUrl,
      'protocol': protocol.name,
      'endpointPath': endpointPath,
      'thinkingBudget': thinkingBudget,
      'includeStreamUsage': includeStreamUsage,
    };
  }

  factory ModelProviderConfig.fromJson(Json j) => ModelProviderConfig(
    j['id'],
    j['baseUrl'],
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
