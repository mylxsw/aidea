import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart';
import 'independent_905_review_test.dart' show open, tap;
import 'review_r2_test.dart' show io, press;
import 'review_regression_test.dart' as ui;

void main() {
  final pill = find.byType(AideaModelPickerPill).hitTestable();
  testWidgets('provider picker cancels, filters and shares the saved default', (
    t,
  ) async {
    final f = Fixture();
    await io(t, () async {
      await ui.start(f, signedIn: false);
      await f.app.settings.save(
        providers: [
          ModelProviderConfig('local', f.url, inactive: ['off']),
        ],
        customModels: [
          ui.custom,
          const ModelDescriptor('local', 'qwen3-tts-flash'),
        ],
      );
    });
    await open(t, f, '模型与服务商');
    await t.tap(pill);
    await t.pumpAndSettle();
    expect(find.text('管理模型与服务商'), findsOneWidget);
    expect(find.text('off'), findsNothing);
    expect(find.text('qwen3-tts-flash'), findsNothing);
    await t.tapAt(const Offset(10, 10));
    await t.pumpAndSettle();
    expect(f.app.settings.model?.id, 'chat');
    await t.tap(pill);
    await t.pumpAndSettle();
    await io(t, () => t.tap(find.text('alt').hitTestable().last));
    await ui.flush(t, () => f.app.settings.model?.id == 'alt');
    expect(t.widget<AideaModelPickerPill>(pill).model, 'alt');
    await tap(t, '通用');
    await t.ensureVisible(find.byType(AideaModelPickerPill).last);
    await t.pumpAndSettle();
    expect(t.widget<AideaModelPickerPill>(pill).model, 'alt');
    await t.pumpWidget(const SizedBox());
    await io(t, () async {
      await f.app.dispose();
      await f.boot();
    });
    await ui.mount(t, f);
    expect(t.widget<AideaModelPickerPill>(pill).model, 'alt');
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('empty provider picker leads to setup without saving', (t) async {
    final f = Fixture();
    await io(t, () async {
      await f.start(login: false);
      await f.app.settings.save(workspace: f.work.path);
    });
    await open(t, f, '模型与服务商');
    await t.tap(pill);
    await t.pumpAndSettle();
    expect(find.text('自定义兼容服务'), findsOneWidget);
    await tap(t, '取消');
    expect(f.app.settings.model, isNull);
    expect(f.app.settings.providers, isEmpty);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets(
    'sync summary counts only enabled recommendations and rejects stale results',
    (t) async {
      final f = Fixture();
      var requests = 0;
      await io(t, () async {
        await f.start(login: false);
        const model = ModelDescriptor('openai', 'gpt-5');
        await f.app.settings.save(
          workspace: f.work.path,
          providers: [
            ModelProviderConfig('openai', f.url, displayName: 'Review'),
          ],
          customModels: [model],
          model: model,
        );
        f.server.listen((r) async {
          requests++;
          if (requests == 2) {
            r.response.statusCode = 401;
          } else {
            r.response.write(
              requests == 1
                  ? '{"data":[{"id":"gpt-5"},{"id":"gpt-5-mini"},{"id":"gpt-5-mini"},{"id":"tts-1"}]}'
                  : '{"data":[{"id":"gpt-5","is_chat":false},{"id":"tts-1"}]}',
            );
          }
          await r.response.close();
        });
      });
      await open(t, f, '模型与服务商');
      await tap(t, 'Review');
      await press(t, '同步模型列表');
      await ui.flush(
        t,
        () => find.textContaining('发现 2 个模型').evaluate().isNotEmpty,
      );
      expect(find.text('已打开 1 个推荐模型 · 已隐藏 1 个非对话模型'), findsOneWidget);
      await tap(t, '全选推荐');
      expect(find.textContaining('已打开 2 个推荐模型'), findsOneWidget);
      await press(t, '同步模型列表');
      await ui.flush(
        t,
        () => find.textContaining('HTTP 401').evaluate().isNotEmpty,
      );
      expect(find.textContaining('已打开'), findsNothing);
      await press(t, '同步模型列表');
      await ui.flush(
        t,
        () => find.textContaining('发现 0 个模型').evaluate().isNotEmpty,
      );
      expect(find.text('未发现可用的对话模型 · 已隐藏 2 个非对话模型'), findsOneWidget);
      await tap(t, '取消');
      expect(f.app.settings.model?.id, 'gpt-5');
      expect(f.app.settings.customModels.single.id, 'gpt-5');
      await t.pumpWidget(const SizedBox());
    },
  );
}
