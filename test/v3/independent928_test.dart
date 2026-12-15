import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:askaide/v3/capabilities/config.dart';
import 'package:askaide/v3/models/config.dart';
import 'fixture.dart';
import 'package:askaide/v3/models/router.dart';
import 'independent_905_review_test.dart' show open, tap;
import 'review_r2_test.dart' show io, press;
import 'review_regression_test.dart' show flush;

void main() {
  testWidgets('main legacy manual model survives first address replacement', (
    t,
  ) async {
    final f = Fixture();
    await io(t, () async {
      await f.start(login: false);
      f.server.listen((r) async {
        r.response.write(
          jsonEncode({
            'data': [
              {'id': 'beta'},
            ],
          }),
        );
        await r.response.close();
      });
      final legacy = ModelProviderConfig.fromJson({
        'id': 'legacy',
        'baseUrl': '${f.url}/v1',
        'protocol': 'chat',
        'endpointPath': null,
        'thinkingBudget': null,
        'includeStreamUsage': true,
      });
      const hand = ModelDescriptor('legacy', 'manual-before-6c');
      await f.app.settings.save(
        workspace: f.work.path,
        providers: [legacy],
        customModels: [hand],
        model: hand,
      );
      await f.app.dispose();
      await f.boot();
    });
    expect(f.app.settings.model!.id, 'manual-before-6c');
    await open(t, f, '模型与服务商');
    await tap(t, 'legacy');
    await t.enterText(find.byKey(const ValueKey('Base URL')), '${f.url}/other');
    await press(t, '同步模型列表');
    await flush(t, () => find.text('beta').evaluate().isNotEmpty);
    await press(t, '保存');
    await flush(t, () => find.text('保存').evaluate().isEmpty);
    await t.pumpWidget(const SizedBox());
    await io(t, () async {
      await f.app.dispose();
      await f.boot();
    });
    final p = f.app.settings.providers.single;
    expect(p.baseUrl, endsWith('/other'));
    final ids = [
      ...f.app.settings.customModels.map((m) => m.id),
      ...p.inactive,
    ];
    expect(ids, contains('manual-before-6c'));
    expect(p.inactive, contains('manual-before-6c'));
    expect(p.legacy, contains('manual-before-6c'));
    expect(f.app.settings.model?.id, 'beta');
    expect(
      () => f.app.models.requireAvailable(
        const ModelDescriptor('legacy', 'manual-before-6c'),
      ),
      throwsA(isA<ModelUnavailable>()),
    );
  });
  test(
    'two ordinary LANG imports should not prevent local tools opening',
    () async {
      final f = Fixture();
      await f.start(login: false);
      for (final lang in ['en', 'zh']) {
        final values = <String, String>{};
        final s = McpServer.importJson({
          'mcpServers': {
            lang: {
              'command': 'sample',
              'env': {'LANG': lang == 'en' ? 'en_US.UTF-8' : 'zh_CN.UTF-8'},
            },
          },
        }, values: values);
        await f.app.capabilities.saveDraft(s, values);
      }
      expect(f.app.settings.servers.length, 2);
      final local = await f.app.capabilities.open(f.work);
      await f.app.capabilities.release(local);
    },
  );
}
