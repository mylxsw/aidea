import 'dart:convert';
import 'package:askaide/v3/models/config.dart';
import 'package:askaide/v3/models/router.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart';
import 'independent_905_review_test.dart' show addProvider, tap;
import 'review_r2_test.dart' show io, press;
import 'review_regression_test.dart' as ui;

void main() {
  test('chat eligibility survives reload and guards direct routes', () async {
    const blocked = {'id': 'embed', 'is_chat': false};
    const chat = {'id': 'talk', 'is_chat': true};
    for (final rows in [
      [blocked, chat],
      [chat, blocked],
      [
        chat,
        blocked,
        {'id': 'embed'},
      ],
    ]) {
      expect(chatDirectory(rows, gemini: false).ids, ['talk']);
    }
    expect(chatDirectory([blocked], gemini: false).ids, isEmpty);
    expect(
      chatDirectory([
        {'id': 'alpha'},
      ], gemini: false).ids,
      ['alpha'],
    );
    expect(
      chatDirectory([
        {
          'name': 'models/embed',
          'supportedGenerationMethods': ['embedContent'],
        },
      ], gemini: true).ids,
      isEmpty,
    );
    final f = Fixture();
    await f.start(login: false);
    const bad = ModelDescriptor('custom', 'embed');
    await f.app.settings.save(
      providers: [
        ModelProviderConfig('custom', f.url, nonChat: ['embed']),
      ],
      customModels: [bad],
      model: bad,
    );
    await f.app.dispose();
    await f.boot();
    expect(f.app.settings.model, isNull);
    expect(f.app.settings.customModels, isEmpty);
    expect(
      () => f.app.models.requireAvailable(bad),
      throwsA(isA<ModelUnavailable>()),
    );
  });

  for (final rejected in [true, false]) {
    testWidgets(
      'manual entry cannot bypass a blocked or inactive ID, rejected=$rejected',
      (t) async {
        final f = Fixture();
        await io(t, () async {
          await f.start(login: false);
          f.server.listen((request) async {
            request.response.write(
              jsonEncode({
                'data': [
                  {'id': 'alpha', 'is_chat': !rejected},
                ],
              }),
            );
            await request.response.close();
          });
        });
        await addProvider(t, f);
        await press(t, '连接并获取模型');
        await ui.flush(
          t,
          () => find.textContaining('连接成功').evaluate().isNotEmpty,
        );
        await tap(t, '没找到？手动补充模型 ID');
        await t.enterText(find.byKey(const ValueKey('模型 ID')), 'alpha');
        await tap(t, '添加模型');
        expect(find.text(rejected ? '该模型不支持对话' : '模型已存在'), findsOneWidget);
        await press(t, '保存');
        await ui.flush(t, () => find.text('请至少选择一个模型').evaluate().isNotEmpty);
        expect(f.app.settings.customModels, isEmpty);
        expect(f.app.settings.providers, isEmpty);
        expect(f.memory.data, isEmpty);
        await t.pumpWidget(const SizedBox());
      },
    );
  }
  for (final scenario in [
    'mixed',
    'reverse',
    'duplicate',
    'chat-only',
    'manual',
  ]) {
    testWidgets('provider replacement / $scenario', (t) async {
      final f = Fixture();
      await io(t, () async {
        await f.start(login: false);
        f.server.listen((request) async {
          request.response.write(
            jsonEncode({
              'data': [
                if (request.uri.path == '/v1/models')
                  {'id': 'alpha'}
                else ...[
                  if (scenario == 'mixed')
                    {'id': 'text-embedding-3-small', 'is_chat': false},
                  {'id': 'gpt-5-mini', 'is_chat': true},
                  if (scenario == 'reverse')
                    {'id': 'text-embedding-3-small', 'is_chat': false},
                ],
              ],
            }),
          );
          await request.response.close();
        });
      });
      Future<void> save() async {
        await press(t, '保存');
        await ui.flush(t, () => find.text('保存').evaluate().isEmpty);
      }

      await addProvider(t, f);
      await press(t, '连接并获取模型');
      await ui.flush(t, () => find.text('alpha').evaluate().isNotEmpty);
      await tap(t, '设为默认');
      if (scenario == 'duplicate' || scenario == 'manual') {
        await tap(t, '没找到？手动补充模型 ID');
        await t.enterText(
          find.byKey(const ValueKey('模型 ID')),
          scenario == 'duplicate' ? 'alpha' : 'user-model',
        );
        await tap(t, '添加模型');
      }
      await save();
      expect(f.app.settings.model?.id, 'alpha');
      await tap(t, 'Local');
      await t.enterText(
        find.byKey(const ValueKey('Base URL')),
        '${f.url}/mixed',
      );
      await press(t, '同步模型列表');
      await ui.flush(t, () => find.text('gpt-5-mini').evaluate().isNotEmpty);
      if (scenario == 'mixed' || scenario == 'reverse') {
        expect(find.text('text-embedding-3-small'), findsNothing);
        expect(find.textContaining('已隐藏 1'), findsOneWidget);
      }
      await save();
      await t.pumpWidget(const SizedBox());
      await io(t, () async {
        await f.app.dispose();
        await f.boot();
      });
      final s = f.app.settings;
      expect(
        [
          s.model?.id,
          s.providers.single.manual,
          s.customModels.map((m) => m.id).toList(),
        ],
        [
          'gpt-5-mini',
          scenario == 'manual' ? ['user-model'] : [],
          unorderedEquals([
            'gpt-5-mini',
            if (scenario == 'manual') 'user-model',
          ]),
        ],
      );
    });
  }
}
