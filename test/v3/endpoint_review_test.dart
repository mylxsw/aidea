import 'dart:convert';
import 'package:askaide/v3/models/config.dart';
import 'package:askaide/v3/models/router.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart';
import 'independent_905_review_test.dart' show addProvider, tap;
import 'review_regression_test.dart' show flush;
import 'review_r2_test.dart' show io, press;

void main() {
  testWidgets(
    'saved path replacement, manual IDs and independent custom credentials survive restart',
    (t) async {
      final f = Fixture();
      final seen = <String>[];
      await io(t, () async {
        await f.start(login: false);
        f.server.listen((r) async {
          seen.add('${r.uri.path} ${r.headers.value("authorization")}');
          r.response.write(
            jsonEncode({
              'data': [
                {'id': r.uri.path == '/v1/models' ? 'alpha' : 'beta'},
              ],
            }),
          );
          await r.response.close();
        });
      });
      Future<void> save() async {
        await press(t, '保存');
        await flush(t, () => find.text('保存').evaluate().isEmpty);
      }

      Future<void> discover(String label, String model) async {
        await press(t, label);
        await flush(t, () => find.textContaining('连接成功').evaluate().isNotEmpty);
        expect(
          find.descendant(of: find.byType(Dialog), matching: find.text(model)),
          findsOneWidget,
        );
      }

      await addProvider(t, f);
      await discover('连接并获取模型', 'alpha');
      await tap(t, '设为默认');
      await save();
      await tap(t, 'Local');
      await t.enterText(
        find.byKey(const ValueKey('Base URL')),
        '${f.url}/other',
      );
      await discover('同步模型列表', 'beta');
      expect(
        find.descendant(of: find.byType(Dialog), matching: find.text('alpha')),
        findsNothing,
      );
      await save();
      expect(f.app.settings.model?.id, 'beta');
      await tap(t, 'Local');
      await tap(t, '没找到？手动补充模型 ID');
      await t.enterText(find.byKey(const ValueKey('模型 ID')), 'hand');
      await tap(t, '添加模型');
      await save();
      await tap(t, 'Local');
      await t.enterText(
        find.byKey(const ValueKey('Base URL')),
        '${f.url}/third',
      );
      await discover('同步模型列表', 'beta');
      await flush(t, () => find.textContaining('连接成功').evaluate().isNotEmpty);
      await save();
      await tap(t, '添加服务商');
      await tap(t, '自定义兼容服务');
      for (final e in {
        '显示名称': 'Other',
        'Base URL': '${f.url}/v1',
        'API Key': 'second',
      }.entries) {
        await t.enterText(find.byKey(ValueKey(e.key)), e.value);
      }
      await discover('连接并获取模型', 'alpha');
      await tap(t, '全选推荐');
      await tap(t, '设为默认');
      await save();
      await t.pumpWidget(const SizedBox());
      await io(t, () async {
        await f.app.dispose();
        await f.boot();
        final s = f.app.settings;
        expect(s.providers.map((p) => p.id), ['custom', 'custom-2']);
        expect(s.providers.first.manual, ['hand']);
        expect(
          s.customModels.where((m) => m.provider == 'custom').map((m) => m.id),
          unorderedEquals(['hand', 'beta']),
        );
        expect(s.model?.provider, 'custom-2');
        expect(
          () => f.app.models.requireAvailable(
            const ModelDescriptor('custom', 'alpha'),
          ),
          throwsA(isA<ModelUnavailable>()),
        );
        for (final p in s.providers) {
          await f.app.models.discover(p, reuse: true);
        }
        expect(seen.take(2), [
          '/v1/models Bearer example',
          '/other/models Bearer example',
        ]);
        expect(seen.reversed.take(2), [
          '/v1/models Bearer second',
          '/third/models Bearer example',
        ]);
        expect(f.memory.data.length, 2);
      });
    },
  );
}
