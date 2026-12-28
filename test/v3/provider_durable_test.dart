import 'dart:convert';
import 'dart:io';

import 'package:askaide/v3/app/services.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:askaide/v3/security/secret_store.dart';
import 'package:askaide/v3/settings/store.dart';
import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:http/http.dart' as http;

import 'fixture.dart';
import 'session_test.dart' show reply;
import 'review_regression_test.dart' as host;

const old = 'fixtureOld8830',
    staged = 'fixtureStaged9960',
    header = 'X-Gateway';

class Lab extends Fixture {
  Lab(this.mac);
  final bool mac;
  @override
  Future<void> boot() async {
    app = await V3AppServices.bootstrap(
      directory: support,
      home: root,
      secrets: mac ? MacSecretStore() : NativeSecretStore(),
      apiBaseUrl: url,
      client: MockClient((_) async => http.Response('[]', 200)),
    );
    await app.credentialsReady;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final bus = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  for (final mac in [true, false]) {
    for (final scenario in [
      'rollback',
      'orphan',
      'retry',
      'missing',
      'unreadable',
    ]) {
      test(
        'macStore=$mac scenario=$scenario',
        () => HttpOverrides.runWithHttpOverrides(() async {
          final store = <String, String>{};
          bool denyCleanup = false;
          String? rejectRead, committedSlot, originatedSlot;
          var denied = 0;
          var activeWrites = 0;
          bus.setMockMethodCallHandler(MacSecretStore.channel, (call) async {
            final args = call.arguments as Map;
            final key = args['key'] as String;
            switch (call.method) {
              case 'read':
                if (key == rejectRead) throw PlatformException(code: 'fixture');
                return store[key];
              case 'write':
                if (key == committedSlot) activeWrites++;
                store[key] = args['value'] as String;
              case 'delete':
                if (denyCleanup &&
                    key.startsWith('$originatedSlot/credential/') &&
                    key != committedSlot) {
                  denied++;
                  throw PlatformException(code: 'fixture');
                }
                store.remove(key);
              default:
                throw StateError('unexpected method');
            }
            return null;
          });
          addTearDown(
            () => bus.setMockMethodCallHandler(MacSecretStore.channel, null),
          );
          final f = Lab(mac);
          await host.start(f, signedIn: false);
          final p = ModelProviderConfig('local', f.url);
          final slot = V3SettingsStore.providerSlot(p);
          originatedSlot = slot;
          final app = f.app;
          final id = await app.agent.create('locator', model: host.custom);
          await app.models.credentials(p, key: '');
          var calls = 0;
          bool stagedUsed = false, oldUsed = false, bodyHit = false;
          f.server.listen((req) async {
            final body = await utf8.decoder.bind(req).join();
            calls++;
            if (calls == 1) {
              final r = req.response;
              r.headers.contentType = ContentType('text', 'event-stream');
              void delta(Map<String, String> d, [String? reason]) => r.write(
                'data: ${jsonEncode({
                  'choices': [
                    {'index': 0, 'delta': d, 'finish_reason': reason},
                  ],
                })}\n\n',
              );
              delta({'role': 'assistant', 'content': 'locator $old end.'});
              delta({}, 'stop');
              r.write('data: [DONE]\n\n');
              await r.close();
            } else {
              stagedUsed = req.headers.value(header) == staged;
              oldUsed = req.headers.value(header) == old;
              bodyHit = body.contains(old);
              await reply(req.response);
            }
          });
          final original = await app.agent.send(id, 'seed');
          expect(original?.status, 'completed');
          final run = original!.turnId;
          expect((await app.agent.searchMessages(id)).last.contains(old), true);
          final journal = File('${f.support.path}/sessions/$id/events.jsonl');
          final originalBytes = journal.readAsStringSync();

          Future<void> save(
            V3AppServices service,
            String value, {
            bool failPublish = false,
          }) => service.models.saveProvider(
            p,
            key: '',
            headers: {header: value},
            replace: true,
            persist: (update) => service.settings.save(
              providers: service.settings.providers,
              customModels: service.settings.customModels,
              providerCredential: update,
              aroundCommit: failPublish
                  ? (publish) async {
                      final tmp = f.support
                          .listSync()
                          .whereType<File>()
                          .singleWhere(
                            (file) =>
                                file.path.contains('settings.json.') &&
                                file.path.endsWith('.tmp'),
                          );
                      tmp.renameSync('${tmp.path}.held');
                      await publish();
                    }
                  : null,
            ),
          );

          await save(app, old);
          committedSlot = app.settings.providerCredentialSlot(p);
          final previousRecord = store[committedSlot];
          expect(committedSlot != slot && previousRecord != null, isTrue);
          expect(
            (await app.agent.searchMessages(id)).last.contains(old),
            isFalse,
          );
          var version = app.settings.providerSnapshot;
          denyCleanup = scenario != 'rollback';
          await expectLater(
            save(app, staged, failPublish: true),
            throwsA(isA<FileSystemException>()),
          );
          expect(denied > 0, denyCleanup);
          expect(activeWrites, 0);
          expect(store[committedSlot] == previousRecord, isTrue);
          expect(app.settings.providerSnapshot == version, isTrue);
          expect(
            (await app.agent.searchMessages(id)).last.contains(old),
            isFalse,
          );
          expect(journal.readAsStringSync() == originalBytes, isTrue);
          expect(calls, 1);
          if (scenario == 'retry') {
            denyCleanup = false;
            await save(app, old);
            expect(
              app.settings.providerCredentialSlot(p) != committedSlot,
              isTrue,
            );
            version = app.settings.providerSnapshot;
          } else if (scenario == 'missing') {
            store.remove(committedSlot);
          } else if (scenario == 'unreadable') {
            rejectRead = committedSlot;
          }

          await app.dispose();
          await f.boot();
          expect(f.app.settings.providerSnapshot == version, isTrue);
          final recovery = scenario == 'missing' || scenario == 'unreadable';
          final found = (await f.app.agent.searchMessages(id)).last;
          final s = await f.app.agent.open(id);
          final visible = s.visibleReply(run)?.body ?? '';
          expect(calls, 1);
          expect(found.contains('locator'), !recovery);
          expect(visible.contains('locator'), !recovery);
          expect(found.contains(old) || visible.contains(old), isFalse);
          if (recovery) {
            expect(found.contains('回复已隐藏'), isTrue);
            expect(visible.contains('回复已隐藏'), isTrue);
            expect(await f.app.agent.send(id, 'blocked'), isNull);
            expect(s.error?.contains('重试'), isTrue);
            expect(calls, 1);
            denyCleanup = false;
            await save(f.app, old);
            expect(
              (await f.app.agent.searchMessages(id)).last.contains('locator'),
              isTrue,
            );
            for (var i = 0; i < 100; i++) {
              if (s.visibleReply(run)?.body.contains('locator [redacted]') ==
                  true) {
                break;
              }
              await Future<void>.delayed(const Duration(milliseconds: 10));
            }
            final recovered = s.visibleReply(run)?.body ?? '';
            expect(recovered.contains('locator [redacted]'), isTrue);
            expect(recovered.contains(old), isFalse);
            expect(identical(f.app.agent.loaded(id), s), isTrue);
            expect(calls, 1);
          }
          expect(journal.readAsStringSync() == originalBytes, isTrue);
          final settingsJson = File(
            '${f.support.path}/settings.json',
          ).readAsStringSync();
          expect(
            settingsJson.contains(old) || settingsJson.contains(staged),
            isFalse,
          );
          final result = await f.app.agent.send(id, 'follow up');
          expect(result?.status, 'completed');
          expect(calls, 2);
          debugPrintSynchronously(
            'macStore=$mac scenario=$scenario originalSame=true blockedBeforeRecovery=$recovery reopenedSearchHit=${found.contains(old)} visibleHit=${visible.contains(old)} stagedHeader=$stagedUsed previousHeader=$oldUsed requestBodyHit=$bodyHit calls=$calls',
          );
          expect(
            [
              found.contains(old),
              visible.contains(old),
              stagedUsed,
              oldUsed,
              bodyHit,
            ],
            [false, false, false, true, false],
          );
        }, host.LocalHttp()),
      );
    }
  }
}
