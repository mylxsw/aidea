import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:askaide/v3/ui/desktop.dart' show modelMark;
import 'package:flutter/material.dart';
import 'package:flutter_agent_harness/harness.dart' show ThinkingLevel;
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';
import 'review_r2_test.dart' show io;
import 'review_regression_test.dart' as ui;

void main() {
  test('catalog brands work across aliases, category and routing prefixes', () {
    const brands = {
      '通义千问 3 Max': AideaProvider.qwen,
      'deepseek:abc': AideaProvider.deepSeek,
      'openrouter:anthropic/claude-sonnet-4': AideaProvider.claude,
      'openai:abc': AideaProvider.gpt,
      'proxy:o3-mini': AideaProvider.gpt,
      'google': AideaProvider.gemini,
      'xAI': AideaProvider.grok,
      '月之暗面': AideaProvider.kimi,
      '智谱': AideaProvider.glm,
      '豆包': AideaProvider.doubao,
      'MiniMax AI': AideaProvider.miniMax,
      'deepseek-ai/DeepSeek-R1-Distill-Qwen-32B': AideaProvider.deepSeek,
      'DeepSeek-R1-Distill-Qwen-32B': AideaProvider.deepSeek,
      'o4_mini': AideaProvider.gpt,
      'ChatGLM4': AideaProvider.glm,
      'x AI': AideaProvider.grok,
      'fooxai': AideaProvider.custom,
      'xair': AideaProvider.custom,
      'MiniMax': AideaProvider.miniMax,
      'OpenRouter': AideaProvider.openRouter,
      'unknown': AideaProvider.custom,
    };
    for (final entry in brands.entries) {
      expect(modelMark(ModelDescriptor('aidea', entry.key)), entry.value);
    }
    expect(
      modelMark(const ModelDescriptor('aidea', 'a', category: 'moonshot')),
      AideaProvider.kimi,
    );
    expect(
      modelMark(const ModelDescriptor('aidea', 'b', name: '通义千问 3 Max')),
      AideaProvider.qwen,
    );
    expect(
      modelMark(const ModelDescriptor('openrouter', 'gpt-5')),
      AideaProvider.openRouter,
    );
    final legacy = ModelDescriptor.fromJson({'provider': 'aidea', 'id': 'old'});
    expect(legacy.category, isNull);
    expect(legacy.tag, isNull);
    expect(legacy.supportVision, isFalse);
  });

  test('prototype defaults and nearest levels stay in the supported set', () {
    const cases = {
      'proxy:claude-sonnet-4-20250514': ['关闭', '低', '中', '高'],
      'claude-opus-4.1': ['关闭', '低', '中', '高'],
      'openai:gpt-4.1-mini': <String>[],
      'qwen/qwen3-32b:free': ['关闭', '开启'],
      'qwen3:8b': ['关闭', '开启'],
      'anthropic/claude-sonnet-4:online': ['关闭', '低', '中', '高'],
      'proxy:gpt-5:free': ['最少', '低', '中', '高'],
      'qwen3-32b': ['关闭', '开启'],
      '通义千问 3 Max': ['关闭', '开启'],
      'qwen3-thinking-2507': ['始终开启'],
      'qwen3-instruct-2507': <String>[],
      'openai:gpt-5-20250807': ['最少', '低', '中', '高'],
      'claude-haiku': ['关闭', '低'],
      'gpt-5-mini': ['最少', '低', '中', '高'],
      'gemini-pro': ['低', '中', '高'],
      'deepseek-v3.2': ['关闭', '开启'],
      'qwen-max': ['关闭', '开启'],
      'kimi-k2-thinking': ['始终开启'],
      'doubao-seed': ['关闭', '自动', '开启'],
      'glm': ['关闭', '开启'],
      'grok-4': ['始终开启'],
    };
    for (final entry in cases.entries) {
      final profile = ModelDescriptor('local', entry.key).reasoning;
      expect(profile.levels.map((v) => v.label), entry.value);
      if (entry.value.isEmpty) continue;
      expect(profile.defaultLevel.label, entry.value.first);
      for (final v in profile.levels) {
        expect(profile.read(v.name), v);
      }
      expect(profile.normalize(AideaReasoning.high), profile.levels.last);
    }
  });

  for (final recommendedFirst in [true, false]) {
    testWidgets(
      'catalog preserves vendor across restart, recommended first = $recommendedFirst',
      (t) async {
        const base = {
          'id': 'opaque',
          'name': 'Model A',
          'is_chat': true,
          'is_image': false,
        };
        const best = {
          ...base,
          'category': ' 最佳 ',
          'recommend': true,
          'support_vision': true,
        };
        const vendor = {
          ...base,
          'category': ' Qwen ',
          'support_reasoning': true,
          'tag': '旗舰',
        };
        final f = Fixture()
          ..modelResponse = [
            recommendedFirst ? best : vendor,
            {...base, 'id': 'second', 'name': 'Model B', 'category': '   '},
            recommendedFirst ? vendor : best,
          ];
        void verify(List<ModelDescriptor> catalog) {
          expect(catalog.map((m) => m.id), ['opaque', 'second']);
          final model = catalog.first;
          expect(model.category, 'Qwen');
          expect(modelMark(model), AideaProvider.qwen);
          expect(
            model.recommended && model.supportVision && model.supportReasoning,
            isTrue,
          );
          expect(model.tag, '旗舰');
          expect(catalog.last.category, isNull);
        }

        await io(t, () async {
          await f.start(login: false);
          await f.app.settings.save(workspace: f.work.path);
          verify(await f.app.models.refreshCatalog());
          await f.app.dispose();
          f.offline = true;
          await f.boot();
          verify(await f.app.models.refreshCatalog());
        });
        await ui.mount(t, f);
        final picker = t.widget<AideaModelPicker>(
          find.byType(AideaModelPicker),
        );
        final option = picker.models.singleWhere((o) => o.name == 'Model A');
        expect(option.group, 'Qwen');
        expect(option.provider, AideaProvider.qwen);
      },
    );
  }

  // Use the prototype's demo models, not a live provider endpoint.
  testWidgets(
    'model picker respects the reasoning levels in the HTML fixture',
    (t) async {
      final f = Fixture(disposeTimeout: const Duration(seconds: 5));
      const r1 = ModelDescriptor(
        'aidea',
        'ds-r1',
        name: 'DeepSeek R1',
        supportReasoning: true,
      );
      const gpt = ModelDescriptor(
        'openai',
        'gpt-5',
        name: 'GPT-5',
        supportReasoning: true,
      );
      const kimi = ModelDescriptor('aidea', 'kimi-k2', name: 'Kimi K2');
      await io(t, () async {
        await f.start(login: false);
        await f.app.settings.save(
          workspace: f.work.path,
          catalog: [r1, kimi],
          model: r1,
          providers: [ModelProviderConfig('openai', f.url)],
          customModels: [gpt],
        );
        await f.app.models.credentials(
          f.app.settings.providers.single,
          key: 'local-fixture-secret',
        );
      });
      await ui.mount(t, f);
      try {
        final picker = t.widget<AideaModelPicker>(
          find.byType(AideaModelPicker),
        );
        final levels = {
          for (final item in picker.models)
            item.name: item.levels.map((e) => e.label).toList(),
        };

        final trigger = find.descendant(
          of: find.byType(AideaComposer),
          matching: find.byIcon(LucideIcons.gauge),
        );
        expect(trigger, findsOneWidget);
        expect(find.text('始终思考'), findsOneWidget);
        expect(
          t.widget<AideaComposer>(find.byType(AideaComposer)).toolCount,
          0,
        );
        await t.tap(trigger);
        await t.pumpAndSettle();
        final buttons = t.widgetList<AideaButtonListItem>(
          find.descendant(
            of: find.byType(AideaMenu<ThinkingLevel>),
            matching: find.byType(AideaButtonListItem),
          ),
        );
        expect(buttons.single.title, '始终开启');
        expect(buttons.single.disabled, isTrue);
        expect(buttons.single.checked, isTrue);
        await t.tapAt(const Offset(4, 4));
        await t.pumpAndSettle();
        await io(t, () => f.app.settings.save(model: kimi));
        await t.pumpAndSettle();
        expect(trigger, findsNothing);
        await t.tap(find.byType(AideaModelPickerPill));
        await t.pumpAndSettle();
        await io(t, () => t.tap(find.text('GPT-5')));
        // The settings change precedes the async save and the subsequent HUD.
        final hint = find.text('已切换到 GPT-5');
        await ui.flush(
          t,
          () =>
              f.app.settings.model?.id == 'gpt-5' && hint.evaluate().isNotEmpty,
        );
        expect(hint, findsOneWidget);
        expect(find.text('思考 · 中'), findsOneWidget);
        expect(find.text('思考 中'), findsNothing);
        await t.tap(trigger);
        await t.pumpAndSettle();
        expect(find.text('关闭'), findsNothing);
        await io(t, () => t.tap(find.text('高')));
        await ui.flush(t, () => f.app.settings.thinking == ThinkingLevel.high);
        await t.pumpAndSettle();
        await t.tap(find.byTooltip('设置'));
        await t.pumpAndSettle();
        final minimal = find.text('最少');
        await t.ensureVisible(minimal);
        await t.pumpAndSettle();
        expect(minimal.hitTestable(), findsOneWidget);
        await io(t, () => t.tap(minimal));
        await ui.flush(t, () => find.text('思考 · 最少').evaluate().isNotEmpty);
        await io(t, () async {
          expect(f.app.settings.thinking, ThinkingLevel.off);
          final client = await f.app.models.client(
            gpt,
            f.app.settings.thinking,
          );
          expect(client.request([], {})['reasoning_effort'], 'minimal');
        });
        expect(levels, {
          'DeepSeek R1': ['始终开启'],
          'GPT-5': ['最少', '低', '中', '高'],
          'Kimi K2': <String>[],
        });
      } finally {
        await t.pumpWidget(const SizedBox());
      }
    },
  );

  test(
    'model capabilities normalize settings, restored sessions and wire effort',
    () async {
      final f = Fixture();
      await f.start();
      const r1 = ModelDescriptor('aidea', 'ds-r1');
      const kimi = ModelDescriptor('aidea', 'kimi-k2', supportReasoning: true);
      const gpt = ModelDescriptor('openai', 'gpt-5');
      final p = ModelProviderConfig('openai', f.url);
      final responses = ModelProviderConfig(
        'responses',
        f.url,
        protocol: Protocol.responses,
      );
      const mini = ModelDescriptor('responses', 'gpt-5-mini');
      await f.app.settings.save(
        workspace: f.work.path,
        catalog: [r1, kimi],
        providers: [p, responses],
        customModels: [gpt, mini],
        model: gpt,
        thinking: ThinkingLevel.off,
      );
      await f.app.models.credentials(p, key: 'test');
      await f.app.models.credentials(responses, key: 'test');
      final id = await f.app.agent.create('test');
      await f.app.dispose();
      await f.boot();
      final restored = f.app.agent.info(id);
      final client = await f.app.models.client(
        restored.model,
        restored.thinking,
      );
      expect(client.request([], {})['reasoning_effort'], 'minimal');
      final responseClient = await f.app.models.client(mini, ThinkingLevel.off);
      expect(responseClient.request([], {})['reasoning']['effort'], 'minimal');
      await f.app.agent.edit(id, model: r1, thinking: ThinkingLevel.off);
      expect(f.app.agent.info(id).thinking, isNot(ThinkingLevel.off));
      final fixed = await f.app.models.client(r1, ThinkingLevel.off);
      final body = fixed.request([], {
        'read_file': {'type': 'object'},
      });
      expect(body['reasoning_effort'], 'medium');
      expect(body.containsKey('tools'), isFalse);
      await f.app.settings.save(model: kimi, thinking: ThinkingLevel.high);
      expect(f.app.settings.thinking, ThinkingLevel.off);
      final fromKimi = await f.app.agent.create('new', model: gpt);
      expect(f.app.agent.info(fromKimi).thinking, ThinkingLevel.medium);
      await f.app.settings.save(model: gpt);
      expect(f.app.settings.thinking, ThinkingLevel.medium);
      await f.app.agent.edit(id, model: kimi);
      await f.app.agent.edit(id, model: gpt);
      expect(f.app.agent.info(id).thinking, ThinkingLevel.medium);
      const optional = ModelDescriptor(
        'openai',
        'custom',
        supportReasoning: true,
      );
      await f.app.settings.save(model: optional, thinking: ThinkingLevel.off);
      await f.app.settings.save(model: gpt);
      final minimal = await f.app.models.client(gpt, f.app.settings.thinking);
      expect(minimal.request([], {})['reasoning_effort'], 'minimal');
      final unsupported = await f.app.models.client(kimi, ThinkingLevel.high);
      expect(
        unsupported.request([], {}).containsKey('reasoning_effort'),
        isFalse,
      );
      expect(
        const ModelDescriptor('local', 'unknown').reasoning.levels,
        isEmpty,
      );
    },
  );
}
