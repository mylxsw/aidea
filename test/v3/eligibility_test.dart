import 'dart:convert';

import 'package:aidea_design/aidea_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';
import 'independent_905_review_test.dart' show addProvider, tap;
import 'review_r2_test.dart' show io, press;
import 'review_regression_test.dart' as ui;

void main() {
  const embedding = {'id': 'text-embedding-3-small'};
  const supported = {'id': 'gpt-5-mini', 'is_chat': true};
  const legacy = {'id': 'gpt-5-mini'};
  const rejected = {'id': 'text-embedding-3-small', 'is_chat': false};
  const oldManual = {'id': 'old-manual', 'is_chat': false};
  for (final item in {
    'OpenAI schema - known embedding first': [embedding, legacy],
    'OpenAI schema - known chat first': [legacy, embedding],
    'OpenAI schema - unknown single id': [legacy],
    'unknown single chat': [legacy],
    'flagged denial first': [rejected, supported],
    'flagged denial last': [supported, rejected],
    'unknown embedding first': [embedding, legacy],
    'unknown embedding last': [legacy, embedding],
    'unflagged embedding before explicit chat': [embedding, supported],
    'old manual default explicitly denied': [oldManual, supported],
    'old manual default denied in reverse': [supported, oldManual],
    'explicit chat after unknown private alias': [
      {'id': 'private'},
      supported,
    ],
    'explicit chat before unknown private alias': [
      supported,
      {'id': 'private'},
    ],
    'explicit denial over repeated declaration': [
      {'id': 'alpha', 'is_chat': true},
      {'id': 'alpha', 'is_chat': false},
      supported,
    ],
    'private alias only': [
      {'id': 'my-embedding-chat'},
    ],
    'ambiguous': [
      legacy,
      {'id': 'second-private'},
    ],
    'old manual default still allowed': [
      supported,
      {'id': 'old-manual', 'is_chat': true},
    ],
  }.entries) {
    testWidgets(item.key, (t) async {
      final f = Fixture();
      await io(t, () async {
        await f.start(login: false);
        f.server.listen((r) async {
          r.response.write(
            jsonEncode({
              if (item.key.startsWith('OpenAI schema')) 'object': 'list',
              'data': r.uri.path == '/v1/models'
                  ? [
                      {'id': 'alpha'},
                    ]
                  : item.key.startsWith('OpenAI schema')
                  ? [
                      for (final m in item.value)
                        {
                          ...m,
                          'object': 'model',
                          'owned_by': 'example',
                          'created': 1700000000,
                        },
                    ]
                  : item.value,
            }),
          );
          await r.response.close();
        });
      });
      Future<void> save() async {
        await press(t, '保存');
        await ui.flush(t, () => find.text('保存').evaluate().isEmpty);
      }

      await addProvider(t, f);
      await press(t, '连接并获取模型');
      await ui.flush(t, () => find.text('alpha').evaluate().isNotEmpty);
      final manual = item.key.startsWith('old manual');
      if (manual) {
        await tap(t, '没找到？手动补充模型 ID');
        await t.enterText(find.byKey(const ValueKey('模型 ID')), 'old-manual');
        await tap(t, '添加模型');
      }
      final initial = manual ? 'old-manual' : 'alpha';
      final row = find.widgetWithText(AideaButtonListItem, initial);
      final mark = find.descendant(of: row, matching: find.text('设为默认'));
      await t.ensureVisible(mark);
      await t.pumpAndSettle();
      await t.tap(mark);
      await t.pumpAndSettle();
      await save();
      expect(f.app.settings.model?.id, initial);
      await tap(t, 'Local');
      await t.enterText(
        find.byKey(const ValueKey('Base URL')),
        '${f.url}/mixed',
      );
      await press(t, '同步模型列表');
      await ui.flush(
        t,
        () => find
            .text(
              item.key == 'private alias only'
                  ? 'my-embedding-chat'
                  : 'gpt-5-mini',
            )
            .evaluate()
            .isNotEmpty,
      );
      if (item.key == 'ambiguous') {
        await press(t, '保存');
        await ui.flush(
          t,
          () => find.textContaining('请先指定').evaluate().isNotEmpty,
        );
        expect(f.app.settings.model?.id, 'alpha');
        final choice = find.descendant(
          of: find.widgetWithText(AideaButtonListItem, 'gpt-5-mini'),
          matching: find.text('设为默认'),
        );
        await t.ensureVisible(choice);
        await t.pumpAndSettle();
        await t.tap(choice);
        await t.pumpAndSettle();
      }
      await save();
      await t.pumpWidget(const SizedBox());
      await io(t, () async {
        await f.app.dispose();
        await f.boot();
      });
      final s = f.app.settings;
      final p = s.providers.single;
      final active = s.customModels.map((m) => m.id).toList();
      expect(p.baseUrl, endsWith('/mixed'));
      final expected = item.key == 'private alias only'
          ? 'my-embedding-chat'
          : item.key.endsWith('still allowed')
          ? 'old-manual'
          : 'gpt-5-mini';
      expect(
        [s.model?.id, active],
        [
          expected,
          [expected],
        ],
        reason: '${item.key} | inactive=${p.inactive} excluded=${p.nonChat}',
      );
    });
  }
}
