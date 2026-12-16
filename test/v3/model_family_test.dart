import 'dart:convert';
import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:askaide/v3/models/router.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart';
import 'independent_905_review_test.dart' show tap, open, addProvider;
import 'review_r2_test.dart' show io, press;
import 'review_regression_test.dart' as ui;

void main() {
  const blocked = [
    'gpt-4o-mini-tts',
    'openai/gpt-4o-mini-tts-2025-12-15',
    'gpt-4o-mini-transcribe-2025-03-20',
    'gpt-4o-transcribe-diarize',
    'gpt-4o-transcribe',
    'whisper-1',
    'tts-1-hd-1106',
    'gpt-image-1-mini',
    'gpt-image-1.5-2025-12-16',
    'dall-e-3',
    'omni-moderation-2024-09-26',
    'text-moderation-stable',
    'text-embedding-3-large',
    'gemini-embedding-001',
    'cohere/embed-multilingual-v3.0',
    'Qwen/Qwen3-Reranker-0.6B',
    'cohere/rerank-v4.0-pro',
    'rerank-english-v3.0',
    'BAAI/bge-reranker-v2-m3',
    'jina-reranker-v2-base-multilingual',
    'gemini-2.5-flash-preview-tts',
  ];
  test(
    'family exclusions outrank positive claims but preserve private aliases',
    () {
      const allowed = [
        'my-embedding-chat',
        'private/gpt-4o-mini-tts-chat',
        'whispering',
        'gpt-4o-audio-preview',
        'my-rerank-v3',
        'gpt-5',
      ];
      final d = chatDirectory([
        for (final id in [...blocked, ...allowed]) {'id': id, 'is_chat': true},
      ], gemini: false);
      expect(d.ids, allowed);
      expect(d.excluded, unorderedEquals(blocked));
      expect(d.confirmed, unorderedEquals(allowed));
      final restored = ModelProviderConfig.fromJson(
        ModelProviderConfig(
          'openai',
          'https://example.com',
          inactive: [...blocked, ...allowed],
        ).toJson(),
      );
      expect(restored.inactive, allowed);
    },
  );
  testWidgets('new custom rejects manual speech even with a chat directory', (
    t,
  ) async {
    final f = Fixture();
    await io(t, () async {
      await f.start(login: false);
      f.server.listen((r) async {
        r.response.write(
          jsonEncode({
            'data': [
              {'id': 'alpha'},
              {'id': 'gpt-4o-mini-tts'},
            ],
          }),
        );
        await r.response.close();
      });
    });
    await addProvider(t, f);
    await press(t, '连接并获取模型');
    await ui.flush(t, () => find.text('alpha').evaluate().isNotEmpty);
    expect(find.text('gpt-4o-mini-tts'), findsNothing);
    await tap(t, '没找到？手动补充模型 ID');
    await t.enterText(find.byKey(const ValueKey('模型 ID')), 'gpt-4o-transcribe');
    await tap(t, '添加模型');
    expect(find.text('该模型不支持对话'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
  for (final id in ['custom', 'openai']) {
    for (final replace in [false, true]) {
      testWidgets('explicitly re-enable before sync / $id / replace=$replace', (
        t,
      ) async {
        final f = Fixture();
        await io(t, () async {
          await f.start(login: false);
          final model = ModelDescriptor(id, 'gpt-5');
          await f.app.settings.save(
            workspace: f.work.path,
            providers: [
              ModelProviderConfig(
                id,
                '${f.url}/v1',
                displayName: 'Review',
                inactive: ['gpt-5-mini', 'private-chat'],
              ),
            ],
            customModels: [model],
            model: model,
          );
          f.server.listen((r) async {
            r.response.write(
              jsonEncode({
                'data': [
                  {'id': 'gpt-5', 'is_chat': true},
                  {'id': 'gpt-5-mini', 'is_chat': true},
                  {'id': 'private-chat'},
                ],
              }),
            );
            await r.response.close();
          });
        });
        await open(t, f, '模型与服务商');
        await tap(t, 'Review');
        final sw = find.descendant(
          of: find.widgetWithText(AideaButtonListItem, 'gpt-5-mini'),
          matching: find.byType(AideaSwitch),
        );
        expect(t.widget<AideaSwitch>(sw).value, isFalse);
        await t.ensureVisible(sw);
        await t.pumpAndSettle();
        await t.tap(sw);
        await t.pumpAndSettle();
        if (replace) {
          await t.enterText(
            find.byKey(const ValueKey('Base URL')),
            '${f.url}/mixed',
          );
        }
        await press(t, '同步模型列表');
        await ui.flush(
          t,
          () => find.textContaining('连接成功').evaluate().isNotEmpty,
        );
        final during = t.widget<AideaSwitch>(sw).value;
        await press(t, '保存');
        await ui.flush(t, () => find.text('保存').evaluate().isEmpty);
        await t.pumpWidget(const SizedBox());
        await io(t, () async {
          await f.app.dispose();
          await f.boot();
        });
        final s = f.app.settings;
        expect(
          s.providers.single.baseUrl,
          endsWith(replace ? '/mixed' : '/v1'),
        );
        expect(
          [
            during,
            s.model?.id,
            s.customModels.map((m) => m.id).toList(),
            s.providers.single.inactive,
          ],
          [
            true,
            'gpt-5',
            unorderedEquals(['gpt-5', 'gpt-5-mini']),
            ['private-chat'],
          ],
        );
      });
    }
  }
}
