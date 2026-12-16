import 'package:aidea_design/reasoning.dart';
import 'package:flutter_agent_harness/harness.dart' show ThinkingLevel;

/// The picker and persisted settings use the full vocabulary. The Harness has
/// only four slots. A slot is unique within a profile, not across models.
extension ReasoningSlot on AideaReasoning {
  ThinkingLevel get slot => switch (this) {
    AideaReasoning.minimal || AideaReasoning.off => ThinkingLevel.off,
    AideaReasoning.low || AideaReasoning.auto => ThinkingLevel.low,
    AideaReasoning.high => ThinkingLevel.high,
    _ => ThinkingLevel.medium,
  };
}

enum ModelReasoning {
  none([]),
  standard([
    AideaReasoning.off,
    AideaReasoning.low,
    AideaReasoning.medium,
    AideaReasoning.high,
  ]),
  light([AideaReasoning.off, AideaReasoning.low]),
  gpt5([
    AideaReasoning.minimal,
    AideaReasoning.low,
    AideaReasoning.medium,
    AideaReasoning.high,
  ]),
  requiredLevels([
    AideaReasoning.low,
    AideaReasoning.medium,
    AideaReasoning.high,
  ]),
  toggle([AideaReasoning.off, AideaReasoning.enabled]),
  adaptive([AideaReasoning.off, AideaReasoning.auto, AideaReasoning.enabled]),
  fixed([AideaReasoning.always]),
  deepSeekR1([AideaReasoning.always], supportsTools: false);

  const ModelReasoning(this.levels, {this.supportsTools = true});
  final List<AideaReasoning> levels;
  final bool supportsTools;
  bool get fixedOn => levels.length == 1;
  AideaReasoning get defaultLevel => levels.firstOrNull ?? AideaReasoning.off;

  AideaReasoning normalize(AideaReasoning? requested) =>
      levels.nearest(requested ?? defaultLevel) ?? AideaReasoning.off;

  AideaReasoning read(String? saved) =>
      normalize(AideaReasoning.values.asNameMap()[saved]);

  // A non-reasoning model stores "off" for the harness but has no prior
  // choice. Only a real off selection carries the lowest weight.
  AideaReasoning switchFrom(ModelReasoning? previous, String? saved) {
    if (previous == null) return read(saved);
    final prior = previous.levels.isEmpty ? null : previous.read(saved);
    return levels.nearest(prior) ?? AideaReasoning.off;
  }

  AideaReasoning? choice(ThinkingLevel level) =>
      levels.isEmpty ? null : resolve(level);

  AideaReasoning resolve(ThinkingLevel level) =>
      levels.where((r) => r.slot == level).firstOrNull ?? read(level.name);

  // Strip model tags before resolving colon-delimited gateway prefixes.
  static final _tags = RegExp(r'(?::(?:free|online|[0-9]+(?:\.[0-9]+)?b))+$');

  static List<String> routeParts(String value) =>
      value.trim().toLowerCase().replaceFirst(_tags, '').split(RegExp('[:/]'));

  static String keyOf(String value) => routeParts(value).last
      .replaceAll(RegExp('通义千问|通义|千问'), 'qwen')
      .replaceAll(RegExp('[^a-z0-9]'), '');

  static ModelReasoning? identify(String value) {
    final key = keyOf(value);
    // Catalog IDs may include a provider prefix and a dated snapshot.
    if (key.startsWith('claudesonnet4') || key.startsWith('claudeopus4')) {
      return standard;
    }
    if (key.startsWith('gpt41') ||
        key.startsWith('qwen3') && key.contains('instruct')) {
      return none;
    }
    if (key.startsWith('qwen3')) {
      return key.contains('thinking') ? fixed : toggle;
    }
    if (RegExp(r'^gpt5(mini|nano)?20[0-9]{6}$').hasMatch(key)) return gpt5;
    return switch (key) {
      'dsr1' || 'deepseekr1' || 'deepseekreasoner' => deepSeekR1,
      'kimik2t' ||
      'kimik2thinking' ||
      'mmm2' ||
      'minimaxm2' ||
      'grok4' => fixed,
      'kimik2' ||
      'orllama' ||
      'llama4maverick' ||
      'gpt4o' ||
      'gpt4omini' => none,
      'gpt5' || 'gpt5mini' || 'gpt5nano' => gpt5,
      'o1' ||
      'o3' ||
      'o3mini' ||
      'o4mini' ||
      'geminipro' ||
      'gemini25pro' => requiredLevels,
      'claudehaiku' || 'claudehaiku55' => light,
      'dsv3' ||
      'deepseekv32' ||
      'qwenmax' ||
      'qwen3max' ||
      'glm' ||
      'glm46' => toggle,
      'doubaoseed' || 'doubaoseed16' => adaptive,
      'claudeopus' ||
      'claudeopus55' ||
      'claudesonnet' ||
      'claudesonnet55' ||
      'geminiflash' ||
      'gemini25flash' => standard,
      _ => null,
    };
  }
}
