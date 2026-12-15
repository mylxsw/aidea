import 'dart:convert';
import 'package:aidea_design/aidea_design.dart';

import 'package:askaide/v3/models/config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_agent_harness/harness.dart' show ThinkingLevel;
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';
import 'review_r2_test.dart' show io;
import 'review_regression_test.dart' as ui;
import 'session_test.dart' show reply;

void main() {
  testWidgets(
    'Saving an unchanged BYOK provider preserves the declared model capability and effort',
    (t) async {
      final f = Fixture();
      const m = ModelDescriptor(
        'local',
        'team-reasoner',
        supportReasoning: true,
      );
      late String id;
      await io(t, () async {
        await f.start(login: false);
        final p = ModelProviderConfig('local', f.url);
        await f.app.settings.save(
          workspace: f.work.path,
          providers: [p],
          customModels: [m],
          model: m,
          thinking: ThinkingLevel.high,
        );
        await f.app.models.credentials(p, key: 'local-fixture-secret');
        id = await f.app.agent.create('Keep effort');
      });
      await ui.mount(t, f);
      Future<List<Object?>> snapshot() async {
        final s = f.app.settings;
        final info = f.app.agent.info(id);
        final wire = await f.app.models.client(info.model, info.thinking);
        return [
          s.customModels.single.supportReasoning,
          s.thinking,
          info.thinking,
          wire.request([], {})['reasoning_effort'],
        ];
      }

      final before = await t.runAsync(snapshot);
      expect(before, [true, ThinkingLevel.high, ThinkingLevel.high, 'high']);
      expect(find.text('思考 · 高'), findsOneWidget);
      await t.tap(find.byTooltip('设置'));
      await t.pumpAndSettle();
      await t.tap(find.text('模型与服务商').first);
      await t.pumpAndSettle();
      await t.tap(find.text('local').last);
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('保存'));
      await t.pumpAndSettle();
      await io(t, () => t.tap(find.text('保存')));
      await ui.flush(t, () => find.text('保存').evaluate().isEmpty);
      final after = await t.runAsync(snapshot);
      await t.pumpWidget(const SizedBox());
      expect(after, before);
      await io(t, () async {
        await f.app.dispose();
        await f.boot();
        expect(await snapshot(), before);
        final received = <Object?>[];
        f.server.listen((request) async {
          final body = jsonDecode(await utf8.decoder.bind(request).join());
          received.add([
            request.uri.path,
            body['model'],
            body['reasoning_effort'],
          ]);
          await reply(request.response);
        });
        final result = await f.app.agent.send(id, 'probe');
        expect(result?.status, 'completed');
        expect(received, [
          ['/chat/completions', m.id, 'high'],
        ]);
      });
    },
  );

  testWidgets('budget edits do not infer capabilities or mix providers', (
    t,
  ) async {
    final f = Fixture();
    const kept = ModelDescriptor(
      'local',
      'plain',
      name: 'Plain Chat',
      recommended: true,
    );
    const other = ModelDescriptor('other', 'plain', supportReasoning: true);
    await io(t, () async {
      await f.start(login: false);
      await f.app.settings.save(
        workspace: f.work.path,
        providers: [
          ModelProviderConfig('local', f.url),
          ModelProviderConfig('other', f.url),
        ],
        customModels: [kept, const ModelDescriptor('local', 'removed'), other],
        model: kept,
      );
    });
    await ui.mount(t, f);
    await t.tap(find.byTooltip('设置'));
    await t.pumpAndSettle();
    await t.tap(find.text('模型与服务商').first);
    await t.pumpAndSettle();
    await t.tap(find.text('local').last);
    await t.pumpAndSettle();
    Future<void> tap(Finder target) async {
      await t.ensureVisible(target);
      await t.pumpAndSettle();
      await t.tap(target);
      await t.pumpAndSettle();
    }

    await tap(
      find.descendant(
        of: find.widgetWithText(AideaButtonListItem, 'removed'),
        matching: find.byType(AideaSwitch),
      ),
    );
    await tap(find.text('没找到？手动补充模型 ID'));
    await t.enterText(find.byKey(const ValueKey('模型 ID')), 'new');
    await tap(find.text('添加模型'));
    await tap(find.text('高级选项'));
    await t.enterText(find.byKey(const ValueKey('Thinking Budget')), '4096');
    await t.ensureVisible(find.text('保存'));
    await t.pumpAndSettle();
    await io(t, () => t.tap(find.text('保存')));
    await ui.flush(t, () => find.text('保存').evaluate().isEmpty);
    final s = f.app.settings;
    expect(
      s.providers.singleWhere((p) => p.id == 'local').thinkingBudget,
      4096,
    );
    expect(
      s.customModels.map((m) => m.toJson()),
      unorderedEquals([
        kept.toJson(),
        other.toJson(),
        const ModelDescriptor('local', 'new').toJson(),
      ]),
    );
    await t.pumpWidget(const SizedBox());
  });
}
