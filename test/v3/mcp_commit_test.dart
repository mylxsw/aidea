import 'dart:io';

import 'package:askaide/v3/capabilities/config.dart';
import 'package:askaide/v3/capabilities/service.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:askaide/v3/settings/store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';

class _Store extends Memory {
  int failAt = 0;
  final attempts = <String>[];
  @override
  Future<void> delete(String key, {bool interactive = true}) async {
    attempts.add(key);
    if (attempts.length == failAt) throw StateError('locked');
    await super.delete(key, interactive: interactive);
  }
}

void main() {
  late Directory root;
  late File file;
  late _Store keys;
  V3SettingsStore load() {
    final settings = V3SettingsStore(file);
    addTearDown(settings.close);
    return settings;
  }

  CapabilityService service(V3SettingsStore settings) {
    final result = CapabilityService(settings, keys, root, root);
    addTearDown(result.dispose);
    return result;
  }

  McpServer row([ApprovalMode policy = ApprovalMode.auto]) => McpServer(
    'notes',
    McpType.streamableHttp,
    url: 'http://127.0.0.1:8686/mcp',
    secretEnv: ['ONE', 'TWO', 'THREE'],
    modes: {'list': policy},
  );
  late V3SettingsStore settings;
  late CapabilityService editor;
  const initial = {'ONE': 'sample-1', 'TWO': 'sample-2', 'THREE': 'sample-3'};
  setUp(() async {
    root = Directory.systemTemp.createTempSync();
    addTearDown(() async {
      await root.delete(recursive: true);
    });
    file = File('${root.path}/settings.json');
    keys = _Store();
    settings = load();
    editor = service(settings);
    await editor.saveDraft(row(), initial);
  });

  for (final peer in [
    row(ApprovalMode.ask),
    row(ApprovalMode.deny),
    row().toggle(false),
  ]) {
    test(
      'peer ${peer.enabled}/${peer.modeFor("list")} survives stale editor, switch and delete',
      () async {
        final before = settings.servers.single;
        final version = settings.connectionVersion('notes');
        await service(load()).put(peer);
        await expectLater(editor.saveDraft(before, {}), throwsStateError);
        settings.refresh();
        expect(settings.connectionVersion('notes'), version);
        await expectLater(
          editor.put(before.toggle(false), expectedSnapshot: before.snapshot),
          throwsStateError,
        );
        await expectLater(
          editor.remove('notes', expectedSnapshot: before.snapshot),
          throwsStateError,
        );
        await expectLater(
          editor.saveDraft(before, {
            'ONE': 'sample-4',
          }, expectedSnapshot: before.snapshot),
          throwsStateError,
        );
        expect(load().servers.single.snapshot, peer.snapshot);
        expect(keys.data.values, unorderedEquals(initial.values));
      },
    );
  }

  for (final remove in [true, false]) {
    for (final failAt in [1, 2]) {
      test(
        'remove=$remove cleanup fails at $failAt and survives restart',
        () async {
          final slots = keys.data.keys.toList();
          keys.failAt = failAt;
          if (remove) {
            await editor.remove('notes');
          } else {
            await editor.saveDraft(row(), {'ONE': 'sample-new'});
          }
          expect(keys.attempts, slots);
          expect(settings.cleanupPending, isTrue);
          final pending = slots[failAt - 1];
          expect(keys.data, contains(pending));
          keys.failAt = 4;
          await editor.retryCleanup();
          expect(keys.attempts.last, pending);
          final cold = load();
          expect(cold.cleanupPending, isTrue);
          expect(cold.servers.isEmpty, remove);
          await cold.retryCleanup(keys);
          await cold.retryCleanup(keys);
          expect(keys.attempts.length, 5);
          expect(load().cleanupPending, isFalse);
          expect(
            keys.data.values,
            unorderedEquals(
              remove ? [] : ['sample-new', 'sample-2', 'sample-3'],
            ),
          );
          expect(file.readAsStringSync(), isNot(contains('sample-')));
        },
      );
    }
  }
  test('returning to retired provider origin protects its new value', () async {
    const a = ModelProviderConfig('local', 'http://localhost:8100');
    const b = ModelProviderConfig('local', 'http://localhost:8101');
    final slot = V3SettingsStore.providerSlot(a);
    await settings.save(providers: [a]);
    await keys.write(slot, 'sample-old');
    final stale = settings.providerSnapshot;
    await settings.save(providers: [b]);
    keys.failAt = 1;
    await settings.retryCleanup(keys);
    expect(settings.cleanupPending, isTrue);
    await load().save(
      providers: [a],
      aroundCommit: (publish) async {
        await keys.write(slot, 'sample-active');
        await publish();
      },
    );
    await settings.retryCleanup(keys);
    expect(await keys.read(slot), 'sample-active');
    expect(load().cleanupPending, isFalse);
    await expectLater(
      settings.save(providers: [], expectedProviders: stale),
      throwsStateError,
    );
  });
}
