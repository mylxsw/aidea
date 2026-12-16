import 'dart:io';

import 'package:askaide/v3/capabilities/config.dart';
import 'package:askaide/v3/capabilities/service.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:askaide/v3/settings/store.dart';
import 'package:flutter_agent_harness/harness.dart' show ThinkingLevel;
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';

void main() {
  const local = ModelProviderConfig('local', 'http://localhost:8210');
  const second = ModelProviderConfig('second', 'http://localhost:8210/second');
  const alt = ModelDescriptor('local', 'alt', supportReasoning: true);
  const beta = ModelDescriptor('local', 'beta', supportReasoning: true);
  const other = ModelDescriptor('second', 'other', supportReasoning: true);
  const all = [alt, beta, other];
  late Directory root;
  late File file;
  late V3SettingsStore editor, peer;
  late String selection, providers;
  V3SettingsStore load() {
    final s = V3SettingsStore(file);
    addTearDown(s.close);
    return s;
  }

  setUp(() async {
    root = Directory.systemTemp.createTempSync();
    addTearDown(() async {
      await root.delete(recursive: true);
    });
    file = File('${root.path}/settings.json');
    editor = load();
    await editor.save(
      providers: [local, second],
      customModels: all,
      model: alt,
      thinking: ThinkingLevel.low,
    );
    selection = editor.selectionSnapshot;
    providers = editor.providerSnapshot;
    peer = load();
  });

  void verify(ModelDescriptor target) {
    final cold = load();
    expect(cold.model?.provider, target.provider);
    expect(cold.model?.id, target.id);
    expect(cold.thinking, ThinkingLevel.high);
  }

  for (final target in [alt, beta, other]) {
    test('passive edit preserves peer ${target.id} and its level', () async {
      await peer.save(model: target, thinking: ThinkingLevel.high);
      await editor.save(
        providers: [second, local],
        customModels: all,
        expectedProviders: providers,
        expectedSelection: selection,
      );
      verify(target);
      expect(editor.thinking, ThinkingLevel.high);
    });
    test(
      'stale explicit model and reasoning choices conflict after ${target.id}',
      () async {
        await peer.save(model: target, thinking: ThinkingLevel.high);
        await expectLater(
          editor.save(model: alt, expectedSelection: selection),
          throwsStateError,
        );
        await expectLater(
          editor.save(
            thinking: ThinkingLevel.off,
            expectedSelection: selection,
          ),
          throwsStateError,
        );
        await expectLater(
          editor.save(
            model: alt,
            providers: [local, second],
            customModels: all,
            expectedSelection: selection,
            expectedProviders: providers,
          ),
          throwsStateError,
        );
        verify(target);
        expect(editor.selectionSnapshot, peer.selectionSnapshot);
      },
    );
  }
  for (final target in [beta, other]) {
    for (final remove in [true, false]) {
      test(
        'reject invalidation of ${target.provider} via remove=$remove before staging',
        () async {
          await peer.save(model: target, thinking: ThinkingLevel.high);
          final before = file.readAsStringSync();
          var staged = false;
          await expectLater(
            editor.save(
              expectedProviders: providers,
              expectedSelection: selection,
              providers: [
                for (final p in [local, second])
                  if (!remove || p.id != target.provider) p,
              ],
              customModels: [
                for (final m in all)
                  if (m.provider != target.provider) m,
              ],
              aroundCommit: (publish) async {
                staged = true;
                await publish();
              },
            ),
            throwsA(
              isA<StateError>().having(
                (e) => e.message,
                'feedback',
                contains('重新选择'),
              ),
            ),
          );
          expect(staged, false);
          expect(file.readAsStringSync(), before);
          verify(target);
        },
      );
    }
  }
  test(
    'automatic directory fallback never displaces valid peer default',
    () async {
      await peer.save(model: other, thinking: ThinkingLevel.high);
      await editor.save(
        expectedProviders: providers,
        expectedSelection: selection,
        providers: [local, second],
        customModels: [beta, other],
        fallbackModel: beta,
      );
      verify(other);
    },
  );
  test('uncontested fallback keeps existing directory behavior', () async {
    await editor.save(
      expectedProviders: providers,
      expectedSelection: selection,
      providers: [local, second],
      customModels: [beta, other],
      fallbackModel: beta,
    );
    expect(load().model?.id, 'beta');
    expect(load().thinking, ThinkingLevel.low);
  });
  test(
    'newer catalog invalidates an open picker even with the same default',
    () async {
      await peer.save(providers: [local], customModels: [alt, beta]);
      await expectLater(
        editor.save(
          expectedProviders: providers,
          expectedSelection: selection,
          model: other,
        ),
        throwsStateError,
      );
      expect(load().model?.id, alt.id);
    },
  );
  test('remove original provider after peer selected another one', () async {
    await peer.save(model: other, thinking: ThinkingLevel.high);
    await editor.save(
      expectedProviders: providers,
      expectedSelection: selection,
      providers: [second],
      customModels: [other],
    );
    verify(other);
    expect(load().providers.single.id, 'second');
  });
  test(
    'incompatible LANG is reported before replacing a working MCP connection',
    () async {
      final memory = Memory();
      final service = CapabilityService(editor, memory, root, root);
      addTearDown(service.dispose);
      final server = McpServer(
        'notes',
        McpType.streamableHttp,
        url: 'http://localhost:8210/mcp',
        secretEnv: ['LANG'],
      );
      await service.saveDraft(server, {'LANG': 'zh'});
      final before = file.readAsStringSync();
      await expectLater(
        service.saveDraft(server, {'LANG': 'en'}),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'diagnostic',
            contains('LANG'),
          ),
        ),
      );
      expect(file.readAsStringSync(), before);
      expect(memory.data.values.single, 'zh');
      await service.saveDraft(server, {'LANG': 'en_US.UTF-8'});
      expect(memory.data.values.single, 'en_US.UTF-8');
    },
  );
}
