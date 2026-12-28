import 'dart:async';
import 'dart:io';

import 'package:askaide/v3/capabilities/config.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:askaide/v3/models/router.dart';
import 'package:askaide/v3/settings/store.dart';
import 'package:flutter_agent_harness/harness.dart'
    show FileSessionRepository, ThinkingLevel;
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';
import 'review_regression_test.dart' as host;

class _RollbackMemory extends Memory {
  bool rejectDelete = false;
  String? holdSlot;
  String? countSlot;
  int countedReads = 0;
  final held = Completer<void>();
  final resume = Completer<void>();

  @override
  Future<String?> read(String key) async {
    if (countSlot case final prefix? when key.startsWith(prefix)) {
      countedReads++;
    }
    final value = await super.read(key);
    if (key == holdSlot) {
      holdSlot = null;
      held.complete();
      await resume.future;
    }
    return value;
  }

  @override
  Future<void> delete(String key, {bool interactive = true}) async {
    if (rejectDelete) throw StateError('fixture credential cleanup failed');
    await super.delete(key, interactive: interactive);
  }
}

class _Fixture extends Fixture {
  final _store = _RollbackMemory();
  @override
  _RollbackMemory get memory => _store;
}

void main() {
  for (final publish in [true, false]) {
    test(
      'provider readers see only committed credentials (publish: $publish)',
      () async {
        final f = _Fixture();
        await host.start(f);
        final router = f.app.models;
        final history = await f.app.agent.create('locator', model: host.custom);
        final provider = ModelProviderConfig('local', f.url);
        final slot = V3SettingsStore.providerSlot(provider);
        const before = 'committed-header';
        const after = 'replacement-header';
        await router.credentials(
          provider,
          key: '',
          headers: {'X-Gateway': before},
        );
        final repository = FileSessionRepository(
          Directory('${f.support.path}/sessions/$history'),
        );
        final writer = await repository.open();
        try {
          writer.record({
            'type': 'runStarted',
            'runId': 'historical',
            'message': 'seed',
          });
          writer.record({
            'type': 'runFinished',
            'runId': 'historical',
            'status': 'completed',
            'answer': 'locator $before $after',
          });
        } finally {
          writer.close();
        }
        final server = McpServer(
          'read-gate',
          McpType.streamableHttp,
          url: '${f.url}/not-opened',
          secretEnv: ['TOKEN'],
        );
        await f.app.capabilities.saveDraft(server, {'TOKEN': 'gate-fixture'});
        final enabledSlot = server.slot(
          'TOKEN',
          f.app.settings.connectionVersion(server.id),
        );
        final oldRecord = f.memory.data[slot];
        final oldConfig = f.app.settings.providerSnapshot;
        final peerSettings = V3SettingsStore(
          File('${f.support.path}/settings.json'),
        );
        final peer = ModelRouter(f.app.account, peerSettings, f.memory);
        addTearDown(() async {
          peer.dispose();
          await peerSettings.close();
        });
        final oldRevision = f.app.agent.replyContext.value;
        final entered = Completer<void>(), release = Completer<void>();
        addTearDown(() {
          if (!release.isCompleted) release.complete();
          if (!f.memory.resume.isCompleted) f.memory.resume.complete();
        });
        final saving = router.saveProvider(
          provider,
          key: '',
          headers: {'X-Gateway': after},
          replace: true,
          persist: (update) => f.app.settings.save(
            providers: f.app.settings.providers,
            customModels: f.app.settings.customModels,
            providerCredential: update,
            aroundCommit: (persist) async {
              entered.complete();
              await release.future;
              if (publish) {
                await persist();
              } else {
                throw StateError('fixture settings commit rejected');
              }
            },
          ),
        );
        final result = publish ? saving : expectLater(saving, throwsStateError);

        await entered.future.timeout(const Duration(seconds: 5));
        expect(f.memory.data[slot] == oldRecord, isTrue);
        expect(
          f.memory.data.keys.where(
            (key) => key.startsWith('$slot/credential/'),
          ),
          hasLength(1),
        );
        expect(f.app.settings.providerSnapshot == oldConfig, isTrue);
        final pending = await router.client(host.custom, ThinkingLevel.off);
        expect(pending.credentialValues.contains(before), isTrue);
        expect(pending.credentialValues.contains(after), isFalse);
        final peerPending = await peer.client(host.custom, ThinkingLevel.off);
        expect(peerPending.credentialValues.contains(before), isTrue);
        expect(peerPending.credentialValues.contains(after), isFalse);
        expect(f.app.agent.replyContext.value, oldRevision);

        f.memory.countSlot = slot;
        f.memory.holdSlot = enabledSlot;
        final searching = f.app.agent.searchMessages(history);
        await f.memory.held.future.timeout(const Duration(seconds: 5));
        expect(f.memory.countedReads, 1);

        release.complete();
        await result;
        f.memory.resume.complete();
        final found = await searching;
        final protected = publish ? after : before;
        expect(found.last.contains(protected), isFalse);
        expect(found.last.contains('locator'), isTrue);
        expect(f.memory.countedReads, 2);
        expect(f.app.agent.loaded(history), isNull);
        final settled = await router.client(host.custom, ThinkingLevel.off);
        expect(
          settled.credentialValues.contains(publish ? after : before),
          isTrue,
        );
        expect(
          settled.credentialValues.contains(publish ? before : after),
          isFalse,
        );
        final peerSettled = await peer.client(host.custom, ThinkingLevel.off);
        expect(
          peerSettled.credentialValues.contains(publish ? after : before),
          isTrue,
        );
        expect(
          peerSettled.credentialValues.contains(publish ? before : after),
          isFalse,
        );
        expect(f.app.agent.replyContext.value, greaterThan(oldRevision));
        expect(f.app.settings.providerSnapshot == oldConfig, !publish);
        final active = f.app.settings.providerCredentialSlot(provider);
        expect(active == slot, !publish);
        expect(f.memory.data[active] == oldRecord, !publish);
        await f.app.capabilities.retryCleanup();
        expect(f.memory.data.containsKey(slot), !publish);
      },
    );
  }

  test('a queued credential write survives an earlier rollback', () async {
    final f = Fixture();
    await host.start(f);
    final router = f.app.models;
    final provider = ModelProviderConfig('local', f.url);
    const pendingKey = 'fixture-uncommitted';
    const laterKey = 'fixture-later';
    await router.credentials(provider, key: 'fixture-committed');
    final entered = Completer<void>(), release = Completer<void>();
    addTearDown(() {
      if (!release.isCompleted) release.complete();
    });
    final saving = router.saveProvider(
      provider,
      key: pendingKey,
      headers: {},
      replace: true,
      persist: (update) => f.app.settings.save(
        providers: f.app.settings.providers,
        providerCredential: update,
        aroundCommit: (_) async {
          entered.complete();
          await release.future;
          throw StateError('fixture settings commit rejected');
        },
      ),
    );
    final failed = expectLater(saving, throwsStateError);
    await entered.future.timeout(const Duration(seconds: 5));
    final queued = router.credentials(provider, key: laterKey);
    final pending = await router.client(host.custom, ThinkingLevel.off);
    expect(pending.key == 'fixture-committed', isTrue);
    release.complete();
    await failed;
    await queued;
    final after = await router.client(host.custom, ThinkingLevel.off);
    expect(after.key == laterKey, isTrue);
  });

  test(
    'a failed stage cleanup keeps the active key and is retried after reopening',
    () async {
      final f = _Fixture();
      await host.start(f);
      final router = f.app.models;
      final provider = ModelProviderConfig('local', f.url);
      final slot = V3SettingsStore.providerSlot(provider);
      await router.credentials(provider, key: 'fixture-committed');
      final oldRecord = f.memory.data[slot];
      f.memory.rejectDelete = true;
      await expectLater(
        router.saveProvider(
          provider,
          key: 'fixture-uncommitted',
          headers: {},
          replace: true,
          persist: (update) => f.app.settings.save(
            providers: f.app.settings.providers,
            providerCredential: update,
            aroundCommit: (_) async =>
                throw StateError('fixture settings commit rejected'),
          ),
        ),
        throwsStateError,
      );
      expect(f.memory.data[slot] == oldRecord, isTrue);
      expect(
        f.memory.data.keys.where((key) => key.startsWith('$slot/credential/')),
        hasLength(1),
      );
      expect(f.app.settings.cleanupPending, isTrue);
      final before = await router.client(host.custom, ThinkingLevel.off);
      expect(before.key == 'fixture-committed', isTrue);

      f.memory.rejectDelete = false;
      await f.app.dispose();
      await f.boot();
      await f.app.credentialsReady;
      expect(f.app.settings.cleanupPending, isFalse);
      final after = await f.app.models.client(host.custom, ThinkingLevel.off);
      expect(after.key == 'fixture-committed', isTrue);
    },
  );

  test('late failure cannot delete a published provider binding', () async {
    final f = Fixture();
    await host.start(f);
    final settings = f.app.settings;
    final router = f.app.models;
    final provider = ModelProviderConfig('local', f.url);
    final origin = V3SettingsStore.providerSlot(provider);
    await router.credentials(provider, key: 'fixture-prior');

    await expectLater(
      router.saveProvider(
        provider,
        key: 'fixture-published',
        headers: {},
        replace: true,
        persist: (update) => settings.save(
          providers: settings.providers,
          providerCredential: update,
          aroundCommit: (publish) async {
            await publish();
            throw StateError('fixture acknowledgement failed');
          },
        ),
      ),
      throwsStateError,
    );
    final active = settings.providerCredentialSlot(provider);
    expect(active != origin && f.memory.data.containsKey(active), isTrue);
    expect(
      (await router.client(host.custom, ThinkingLevel.off)).key ==
          'fixture-published',
      isTrue,
    );
    await f.app.capabilities.retryCleanup();
    expect(f.memory.data.containsKey(origin), isFalse);
    expect(f.memory.data.containsKey(active), isTrue);

    await settings.save(providers: []);
    await f.app.capabilities.retryCleanup();
    expect(f.memory.data.containsKey(active), isFalse);
  });
}
