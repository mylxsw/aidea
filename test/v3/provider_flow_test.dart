import 'dart:convert';
import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart';
import 'review_r2_test.dart' show io, press;
import 'review_regression_test.dart' as ui;

void main() {
  testWidgets(
    'settings add, fail, cancel, discover, save and resync over loopback',
    (t) async {
      final f = Fixture();
      var requests = 0;
      await io(t, () async {
        await f.start(login: false);
        await f.app.settings.save(workspace: f.work.path);
        f.server.listen((req) async {
          expect(req.uri.path, '/v1/models');
          expect(req.headers.value('Authorization'), 'Bearer test-key');
          requests++;
          if (requests == 1) {
            req.response.statusCode = 401;
          } else {
            req.response.write(
              jsonEncode({
                'data': [
                  {'id': 'alpha'},
                  {'id': 'alpha'},
                  {'id': 'qwen3-tts-flash'},
                  if (requests > 3) {'id': 'beta'},
                ],
              }),
            );
          }
          await req.response.close();
        });
      });
      await ui.mount(t, f);
      Future<void> tap(String label) async {
        final target = find.text(label).first;
        await t.ensureVisible(target);
        await t.pumpAndSettle();
        await t.tap(target);
        await t.pumpAndSettle();
      }

      await t.tap(find.byTooltip('设置'));
      await t.pumpAndSettle();
      await tap('模型与服务商');
      Future<void> open() async {
        await tap('添加服务商');
        await tap('自定义兼容服务');
        for (final e in {
          '显示名称': 'Loop',
          'Base URL': '${f.url}/v1',
          'API Key': 'test-key',
        }.entries) {
          await t.enterText(find.byKey(ValueKey(e.key)), e.value);
        }
      }

      await open();
      await press(t, '连接并获取模型');
      await ui.flush(
        t,
        () => find.textContaining('HTTP 401').evaluate().isNotEmpty,
      );
      expect(f.memory.data, isEmpty);
      await press(t, '连接并获取模型');
      await ui.flush(
        t,
        () => find.textContaining('发现 1 个模型').evaluate().isNotEmpty,
      );
      expect(find.textContaining('打开开关即可使用'), findsOneWidget);
      expect(find.textContaining('已隐藏 1'), findsOneWidget);
      await t.enterText(find.byKey(const ValueKey('API Key')), 'changed');
      await t.pumpAndSettle();
      expect(find.text('alpha'), findsNothing);
      expect(
        t
            .widget<AideaButton>(
              find.ancestor(
                of: find.text('保存'),
                matching: find.byType(AideaButton),
              ),
            )
            .onPressed,
        isNull,
      );
      await tap('取消');
      expect(f.app.settings.providers, isEmpty);
      expect(f.memory.data, isEmpty);
      await open();
      await press(t, '连接并获取模型');
      await ui.flush(t, () => find.text('alpha').evaluate().isNotEmpty);
      await tap('设为默认');
      await press(t, '保存');
      await ui.flush(t, () => find.text('保存').evaluate().isEmpty);
      expect(f.app.settings.model?.id, 'alpha');
      await tap('Loop');
      await press(t, '同步模型列表');
      await ui.flush(t, () => find.text('beta').evaluate().isNotEmpty);
      expect(find.text('新'), findsOneWidget);
      await press(t, '保存');
      await ui.flush(t, () => find.text('保存').evaluate().isEmpty);
      await t.pumpWidget(const SizedBox());
      await io(t, () async {
        await f.app.dispose();
        await f.boot();
        expect(f.app.settings.model?.id, 'alpha');
        expect(f.app.settings.providers.single.inactive, ['beta']);
        expect(f.app.settings.customModels.single.id, 'alpha');
        expect(f.app.settings.providers.single.displayName, 'Loop');
      });
    },
  );
  test('legacy provider JSON stays compatible', () {
    final legacy = {
      'id': 'local',
      'baseUrl': 'http://localhost:11434/v1',
      'protocol': 'chat',
      'endpointPath': null,
      'thinkingBudget': null,
      'includeStreamUsage': true,
    };
    expect(ModelProviderConfig.fromJson(legacy).toJson(), legacy);
  });
  testWidgets(
    'discovery uses protocol headers and failed persistence restores credentials',
    (t) async {
      await io(t, () async {
        final f = Fixture();
        await f.start(login: false);
        f.server.listen((r) async {
          final gemini = r.uri.path == '/v1beta/models';
          if (gemini) {
            expect(r.headers.value('x-goog-api-key'), 'demo');
            r.response.write('{"models":[{"name":"models/gemini"}]}');
          } else {
            expect(r.uri.path, '/v1/models');
            expect(r.headers.value('x-api-key'), 'demo');
            r.response.write('{"data":[{"id":"claude"}]}');
          }
          await r.response.close();
        });
        final p = ModelProviderConfig(
          'anthropic',
          f.url,
          protocol: Protocol.anthropic,
        );
        final g = ModelProviderConfig(
          'gemini',
          '${f.url}/v1beta',
          protocol: Protocol.gemini,
        );
        expect(await f.app.models.discover(p, key: 'demo'), ['claude']);
        expect(await f.app.models.discover(g, key: 'demo'), ['gemini']);
        expect(f.memory.data, isEmpty);
        await f.app.models.credentials(p, key: 'prior');
        final snapshot = Map.of(f.memory.data);
        for (final config in [g, p]) {
          await expectLater(
            f.app.models.saveProvider(
              config,
              key: 'demo',
              headers: {},
              replace: true,
              persist: (update) => f.app.settings.save(
                providers: [config],
                providerCredential: update,
                aroundCommit: (_) async => throw StateError('failed'),
              ),
            ),
            throwsStateError,
          );
          expect(f.memory.data, snapshot);
        }
      });
    },
  );
}
