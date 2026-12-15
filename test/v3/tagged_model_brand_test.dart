import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:askaide/v3/models/reasoning.dart';
import 'package:askaide/v3/ui/desktop.dart' show modelMark;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('tagged model family takes precedence over catalog metadata', () {
    const cases = {
      'openrouter:anthropic/claude-sonnet-4:online': (
        AideaProvider.claude,
        ModelReasoning.standard,
      ),
      ' proxy:gpt-5:FREE:online ': (AideaProvider.gpt, ModelReasoning.gpt5),
      'openai/qwen3:1.5B': (AideaProvider.qwen, ModelReasoning.toggle),
    };
    for (final entry in cases.entries) {
      final model = ModelDescriptor(
        'aidea',
        entry.key,
        name: 'Gemini',
        category: 'Kimi',
      );
      expect(modelMark(model), entry.value.$1, reason: entry.key);
      expect(
        ModelReasoning.identify(entry.key),
        entry.value.$2,
        reason: entry.key,
      );
    }
  });

  test('opaque IDs retain metadata fallback and BYOK keeps its provider', () {
    expect(
      modelMark(
        const ModelDescriptor('aidea', 'openai:opaque:free', category: 'Kimi'),
      ),
      AideaProvider.kimi,
    );
    expect(
      modelMark(
        const ModelDescriptor('openrouter', 'anthropic/claude-sonnet-4:online'),
      ),
      AideaProvider.openRouter,
    );
  });
}
