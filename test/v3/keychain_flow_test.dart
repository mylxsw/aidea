import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/account/controller.dart';
import 'package:askaide/v3/agent/session.dart' show QuestionAnswer;
import 'package:askaide/v3/app/bootstrap.dart' as bootstrap;
import 'package:askaide/v3/app/services.dart';
import 'package:askaide/v3/capabilities/config.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:askaide/v3/security/secret_store.dart';
import 'package:askaide/v3/settings/store.dart';
import 'package:askaide/v3/ui/desktop.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'session_test.dart' show reply;

const login = AccountController.sessionKey;

class _Keychain {
  final values = <String, String>{};
  final denied = <String>{};
  final reads = <(String, bool)>[];
  Completer<void>? pending;

  Future<String?> handle(MethodCall call) async {
    final args = call.arguments as Map;
    final key = args['key'] as String;
    switch (call.method) {
      case 'read':
        reads.add((key, args['interactive'] as bool));
        final saved = values[key];
        await pending?.future;
        if (denied.contains(key)) {
          throw PlatformException(code: 'keychain', details: -25293);
        }
        return saved;
      case 'write':
        values[key] = args['value'] as String;
      case 'delete':
        values.remove(key);
      default:
        fail('Unexpected channel call');
    }
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late _Keychain native;
  late Directory root;
  late MacSecretStore store;
  V3AppServices? running;
  late int userId;
  Completer<void>? identity, checking;
  setUp(() {
    userId = 7;
    identity = checking = null;
    native = _Keychain();
    store = MacSecretStore();
    messenger.setMockMethodCallHandler(MacSecretStore.channel, native.handle);
    root = Directory.systemTemp.createTempSync('aidea-credentials-');
  });
  tearDown(() async {
    bootstrap.services = null;
    if (running != null) {
      await running!.dispose();
      running = null;
    } else {
      store.dispose();
    }
    messenger.setMockMethodCallHandler(MacSecretStore.channel, null);
    await root.delete(recursive: true);
  });

  Future<V3AppServices> start({String? base}) async {
    return running = await V3AppServices.bootstrap(
      directory: Directory('${root.path}/support'),
      home: root,
      apiBaseUrl: base ?? 'https://example.org',
      secrets: store,
      client: MockClient((r) async {
        if (r.url.path == '/v1/users/current' && identity != null) {
          if (checking?.isCompleted == false) checking!.complete();
          await identity!.future;
        }
        return http.Response(
          jsonEncode(switch (r.url.path) {
            '/v1/users/current' => {
              'user': {'id': userId, 'name': 'Sam'},
              'control': {},
            },
            '/v1/users/quota' => {'total': 10, 'details': []},
            '/v2/models' => [
              {
                'id': 'chat',
                'name': 'Demo',
                'category': 'chat',
                'is_chat': true,
                'is_image': false,
              },
            ],
            _ => throw StateError('Unexpected request'),
          }),
          200,
        );
      }),
    );
  }

  test(
    'concurrent reads share one lookup and an invalidated read cannot restore an old key',
    () async {
      native.values['byok.example'] = 'old';
      native.pending = Completer<void>();
      final a = store.read('byok.example');
      final b = store.read('byok.example');
      expect(identical(a, b), isTrue);
      await store.write('byok.example', 'new');
      native.pending!.complete();
      await expectLater(a, throwsStateError);
      expect(await store.read('byok.example'), 'new');
      expect(await store.read('byok.example'), 'new');
      expect(native.reads, [('byok.example', false), ('byok.example', false)]);
      await store.delete('byok.example');
      expect(await store.read('byok.example'), isNull);
      native.values['byok.example'] = 'from-other-window';
      expect(await store.read('byok.example'), 'from-other-window');
    },
  );

  test(
    'denial suppresses further reads and retry only prompts for one item',
    () async {
      native.denied.addAll([login, 'mcp.test']);
      for (final key in [login, 'mcp.test', login, 'mcp.test']) {
        await expectLater(store.read(key), throwsA(isA<KeychainUnavailable>()));
      }
      expect(native.reads, [(login, false), ('mcp.test', false)]);
      await expectLater(
        store.retry(login),
        throwsA(isA<KeychainUnavailable>()),
      );
      await expectLater(store.read(login), throwsA(isA<KeychainUnavailable>()));
      expect(native.reads.length, 3);
      native.denied.remove(login);
      native.values[login] = 'restored';
      await Future.wait([store.retry(login), store.retry(login)]);
      expect(await store.read(login), 'restored');
      expect(store.blockedKeys, ['mcp.test']);
      expect(native.reads.skip(2), [(login, true), (login, true)]);
    },
  );

  test(
    'closing login before the keychain returns prevents session restore',
    () async {
      native.denied.add(login);
      native.values[login] = 'test-session';
      final app = await start();
      await app.credentialsReady;
      expect(store.isBlocked(login), isTrue);
      native.denied.remove(login);
      native.pending = Completer<void>();
      var active = true;
      final epoch = app.account.sessionEpoch;
      final attempt = app.retryKeychainAccess(
        login,
        beginRestore: () => active,
      );
      active = false;
      native.pending!.complete();
      await attempt;
      expect(app.account.sessionEpoch, epoch);
      expect(app.account.signedIn, isFalse);
    },
  );

  test('match only the active route and credential generation', () async {
    native.denied.add(login);
    final app = await start();
    await app.credentialsReady;
    const provider = ModelProviderConfig('local.dev', 'https://example.org/v1');
    const local = ModelDescriptor('local.dev', 'chat');
    const official = ModelDescriptor('aidea', 'chat');
    await app.models.saveProvider(
      provider,
      key: 'sample',
      headers: {},
      replace: true,
      persist: (update) => app.settings.save(
        providers: [provider],
        customModels: [local],
        providerCredential: update,
        model: official,
      ),
    );
    final active = app.settings.providerCredentialSlot(provider);
    final origin = V3SettingsStore.providerSlot(provider);
    expect(active, isNot(origin));
    Future<void> deny(String slot) async {
      native.denied.add(slot);
      await expectLater(store.read(slot), throwsA(isA<KeychainUnavailable>()));
    }

    await deny(origin);
    await deny('byok.local.dev.https://other.example.org');
    await deny('mcp.notes.unrelated');
    expect(app.models.blockedCredential(local), isNull);
    await deny(active);
    expect(app.models.blockedCredential(local), active);
    expect(app.models.blockedCredential(official), login);
    expect(app.models.blockedCredential(null), isNull);
    expect(
      app.models.blockedCredential(
        const ModelDescriptor('local.dev', 'removed'),
      ),
      isNull,
    );
    native.denied.remove(active);
    await app.retryKeychainAccess(active);
    expect(app.models.blockedCredential(local), isNull);
    expect(app.models.blockedCredential(official), login);
    expect(native.reads.where((r) => r.$2), [(active, true)]);
  });

  test(
    'MCP recovery advances one slot at a time without retrying peers',
    () async {
      final app = await start();
      await app.credentialsReady;
      const server = McpServer(
        'notes',
        McpType.streamableHttp,
        url: 'https://example.org/mcp',
        secretEnv: ['FIRST', 'SECOND'],
      );
      await app.capabilities.saveDraft(server, {
        'FIRST': 'one',
        'SECOND': 'two',
      });
      final version = app.settings.connectionVersion(server.id);
      final first = server.slot('FIRST', version),
          second = server.slot('SECOND', version);
      store.clear();
      native.denied.addAll([first, second]);
      await app.capabilities.refreshCredentials();
      expect(store.blockedKeys, [first]);
      await expectLater(
        app.retryKeychainAccess(first),
        throwsA(isA<KeychainUnavailable>()),
      );
      expect(store.blockedKeys, [first]);
      native.denied.remove(first);
      await app.retryKeychainAccess(first);
      expect(store.blockedKeys, [second]);
      expect(app.capabilities.blockedCredentialFor(root)?.server, server.id);
      native.denied.remove(second);
      await app.retryKeychainAccess(second);
      expect(app.capabilities.blockedCredentialFor(root), isNull);
      expect(store.blockedKeys, isEmpty);
      expect(native.reads.where((r) => r.$2), [
        (first, true),
        (first, true),
        (second, true),
      ]);
    },
  );

  for (final action in [
    'retry',
    'skip',
    'switch',
    'cancel',
    'legacy',
    'missing',
    'write failure',
  ]) {
    test('locked official pause across restart: $action', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final base = 'http://127.0.0.1:${server.port}';
        final requests = <String>[];
        server.listen((r) async {
          requests.add(await utf8.decoder.bind(r).join());
          if (requests.length == 1) {
            await reply(
              r.response,
              tool: 'ask_user',
              args: {'question': 'continue?', 'allowFreeText': true},
            );
          } else {
            await reply(r.response);
          }
        });
        native.values[login] = 'owner';
        final first = await start(base: base);
        await first.credentialsReady;
        const model = ModelDescriptor('aidea', 'chat');
        const alternate = ModelDescriptor('local', 'demo');
        final provider = ModelProviderConfig('local', base);
        final work = await Directory('${root.path}/work').create();
        await first.settings.save(
          workspace: work.path,
          model: model,
          providers: [provider],
          customModels: [alternate],
        );
        await first.models.credentials(provider, key: 'local-key');
        final id = await first.agent.create('question');
        final live = await first.agent.open(id);
        final journal = root
            .listSync(recursive: true)
            .whereType<File>()
            .singleWhere((file) => file.path.endsWith('/events.jsonl'))
            .parent;
        final marker = File('${journal.path}/retry.json');
        if (action == 'write failure') {
          Directory('${marker.path}.lock').createSync();
        }
        final turn = await first.agent.send(id, 'ask');
        expect(turn?.status, 'paused');
        if (action == 'write failure') {
          expect(live.pauseOwnerUnknown, isTrue);
          expect(live.pendingQuestion, isNotNull);
          await expectLater(first.agent.resume(id, 'unsafe'), throwsStateError);
        } else {
          final saved = jsonDecode(marker.readAsStringSync());
          expect(saved['pausedTurn'], {
            'runId': turn!.turnId,
            'owner': 'account:7',
          });
        }
        await first.dispose();
        running = null;
        if (action == 'legacy') marker.writeAsStringSync('{}');
        if (action == 'missing') marker.deleteSync();
        if (action == 'write failure') {
          Directory('${marker.path}.lock').deleteSync();
        }
        if (['legacy', 'missing', 'write failure'].contains(action)) {
          store = MacSecretStore();
          userId = 8;
          final reopened = await start(base: base);
          await reopened.credentialsReady;
          final paused = await reopened.agent.open(id);
          for (final user in [8, 7]) {
            userId = user;
            await reopened.account.restore();
            expect(reopened.account.verifiedUserId, user);
            expect(paused.errorFor(model), contains('无法确认'));
            expect(paused.acceptsText, isFalse);
            expect(paused.turnRecovery, isNull);
            await expectLater(
              reopened.agent.resume(id, 'unsafe'),
              throwsStateError,
            );
            await expectLater(
              reopened.agent.resumeWithAnswer(
                id,
                const QuestionAnswer.decline(),
              ),
              throwsStateError,
            );
            await reopened.agent.edit(id, model: alternate);
            await expectLater(reopened.agent.resume(id), throwsStateError);
            expect(paused.pendingQuestion?['question'], 'continue?');
            expect(requests, hasLength(1));
          }
          await paused.cancelAsync();
          expect(paused.pauseOwnerUnknown, isFalse);
          return;
        }
        native.denied.add(login);
        store = MacSecretStore();
        final app = await start(base: base);
        await app.credentialsReady;
        final agent = app.agent;
        final session = await agent.open(id);
        expect(await agent.resume(id, 'saved answer'), isNull);
        expect(session.failedCredential(model), login);
        await expectLater(
          app.retryKeychainAccess(login),
          throwsA(
            isA<KeychainUnavailable>().having(
              (e) => e.message,
              'message',
              contains('钥匙串'),
            ),
          ),
        );
        expect(session.failedCredential(model), login);
        native.denied.remove(login);
        identity = Completer<void>();
        checking = Completer<void>();
        final restore = app.retryKeychainAccess(login);
        await checking!.future;
        expect(app.account.signedIn, isTrue);
        expect(session.turnRecovery, isNull);
        expect(session.errorFor(model), contains('确认账号'));
        await expectLater(agent.resume(id, 'unsafe'), throwsStateError);
        if (action == 'cancel') await session.cancelAsync();
        identity!.complete();
        await restore;
        expect(requests, hasLength(1));
        if (action == 'cancel') {
          expect(session.turnRecovery, isNull);
          expect(session.errorFor(model), isNull);
          await expectLater(agent.resume(id, 'old'), throwsStateError);
          return;
        }
        final recovery = session.turnRecovery!;
        expect(session.errorFor(model), contains('重试'));
        if (action == 'switch') {
          await agent.edit(id, model: alternate);
        }
        if (action == 'retry') {
          userId = 8;
          await app.account.restore();
          expect(session.errorFor(model), contains('原账号'));
          expect(session.turnRecovery, isNull);
          await expectLater(
            agent.retry(id, recovery: recovery),
            throwsStateError,
          );
          await expectLater(
            agent.resumeWithAnswer(id, const QuestionAnswer.decline()),
            throwsStateError,
          );
          expect(requests, hasLength(1));
          userId = 7;
          await app.account.restore();
        }
        final result = action == 'skip'
            ? await agent.resumeWithAnswer(id, const QuestionAnswer.decline())
            : await agent.retry(id, recovery: recovery);
        expect(result?.turnId, turn?.turnId);
        expect(result?.answer, 'hello');
        expect(
          requests.last,
          action == 'skip'
              ? isNot(contains('saved answer'))
              : contains('saved answer'),
        );
        expect(session.turnRecovery, isNull);
        await expectLater(
          agent.retry(id, recovery: recovery),
          throwsStateError,
        );
        expect(requests, hasLength(2));
      }, _LoopbackHttp());
    });
  }

  for (final pause in [false, true]) {
    for (final changeAccount in ['guest', 'switch', 'during preparation']) {
      test(
        'retry ${pause ? "pause" : "stop"} after denial, account changed: $changeAccount',
        () async {
          await HttpOverrides.runWithHttpOverrides(() async {
            final server = await HttpServer.bind(
              InternetAddress.loopbackIPv4,
              0,
            );
            final release = Completer<void>();
            addTearDown(() async {
              if (!release.isCompleted) release.complete();
              await server.close(force: true);
            });
            final base = 'http://127.0.0.1:${server.port}';
            final requests = <String>[];
            server.listen((r) async {
              final body = await utf8.decoder.bind(r).join();
              if (r.uri.path == '/mcp') {
                r.response.statusCode = 503;
                await r.response.close();
                return;
              }
              requests.add(body);
              if (requests.length > 1) {
                await reply(r.response);
              } else if (pause) {
                await reply(
                  r.response,
                  tool: 'ask_user',
                  args: {'question': 'continue?', 'allowFreeText': true},
                );
              } else {
                final out = r.response
                  ..bufferOutput = false
                  ..headers.contentType = ContentType('text', 'event-stream')
                  ..write(
                    'data: {"choices":[{"index":0,"delta":{"content":"partial"}}]}\n\n',
                  );
                await out.flush();
                await release.future;
                await out.close();
              }
            });
            if (changeAccount != 'guest') native.values[login] = 'account-a';
            final app = await start();
            await app.credentialsReady;
            const model = ModelDescriptor('local', 'demo');
            final provider = ModelProviderConfig('local', base);
            final work = await Directory('${root.path}/work').create();
            await app.settings.save(
              workspace: work.path,
              providers: [provider],
              customModels: [model],
              model: model,
            );
            await app.models.credentials(provider, key: 'test-key');
            final mcp = McpServer(
              'notes',
              McpType.streamableHttp,
              url: '$base/mcp',
              secretEnv: ['TOKEN'],
            );
            if (pause) {
              await app.capabilities.saveDraft(mcp, {'TOKEN': 'test-token'});
            }
            final slot = pause
                ? mcp.slot('TOKEN', app.settings.connectionVersion(mcp.id))
                : app.settings.providerCredentialSlot(provider);
            final agent = app.agent;
            final id = await agent.create('test');
            final session = await agent.open(id);
            final sending = agent.send(id, 'original prompt');
            if (!pause) {
              for (
                var i = 0;
                i < 500 &&
                    !session.conversation.attempts.values.any(
                      (a) => a.text.isNotEmpty,
                    );
                i++
              ) {
                await Future<void>.delayed(const Duration(milliseconds: 10));
              }
              await session.cancelAsync();
              release.complete();
            }
            final original = await sending;
            expect(original?.status, pause ? 'paused' : 'cancelled');
            store.clear();
            native.denied.add(slot);
            if (pause) {
              expect(
                await agent.resumeWithAnswer(
                  id,
                  const QuestionAnswer.text('saved answer'),
                ),
                isNull,
              );
              expect(session.blockedMcp?.slot, slot);
            } else {
              expect(session.stoppedRetryRequestId, isNotNull);
              expect(await agent.retry(id), isNull);
              expect(session.failedCredential(model), slot);
            }
            final recovery = session.turnRecovery!;
            expect(recovery.paused, pause);
            expect(session.failedRequestId, isNull);
            await expectLater(
              app.retryKeychainAccess(slot),
              throwsA(isA<KeychainUnavailable>()),
            );
            expect(session.turnRecovery, same(recovery));
            native.denied.remove(slot);
            await app.retryKeychainAccess(slot);
            expect(session.errorFor(model), contains('重试'));
            expect(requests, hasLength(1));
            var current = recovery;
            if (changeAccount != 'guest') {
              userId = 8;
              native.values[login] = 'another-account';
              store.invalidateWhere((key) => key == login);
              if (changeAccount == 'during preparation') {
                // The session is past its queue guard, before opening the wire.
                Future<void>? change;
                void interrupt() {
                  if (session.requestId == null || change != null) return;
                  session.removeListener(interrupt);
                  change = app.account.restore();
                }

                session.addListener(interrupt);
                expect(await agent.retry(id, recovery: recovery), isNull);
                expect(change, isNotNull);
                await change;
                expect(session.error, contains('登录'));
                expect(session.error, isNot(contains('配置')));
              } else {
                await app.account.restore();
              }
              expect(app.account.signedIn, isTrue);
              expect(session.turnRecovery, isNull);
              expect(session.errorFor(model), contains('原账号'));
              await expectLater(
                agent.retry(id, recovery: recovery),
                throwsStateError,
              );
              if (pause) {
                await expectLater(agent.resume(id, 'new'), throwsStateError);
              }
              expect(requests, hasLength(1));
              userId = 7;
              native.values[login] = 'account-a-again';
              store.clear();
              await app.account.restore();
              current = session.turnRecovery!;
              if (changeAccount == 'during preparation') {
                await expectLater(
                  agent.retry(id, recovery: recovery),
                  throwsStateError,
                );
              }
            }
            final recovered = await agent.retry(id, recovery: current);
            expect(recovered?.answer, 'hello');
            if (pause) expect(recovered?.turnId, original?.turnId);
            expect(
              requests.last,
              contains(pause ? 'saved answer' : 'original prompt'),
            );
            expect(session.turnRecovery, isNull);
            await expectLater(
              agent.retry(id, recovery: recovery),
              throwsStateError,
            );
            expect(requests, hasLength(2));
          }, _LoopbackHttp());
        },
      );
    }
  }

  testWidgets(
    'desktop and draft survive a pending login, denial and explicit recovery',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1240, 820));
      addTearDown(() => t.binding.setSurfaceSize(null));
      native.denied.add(login);
      native.values[login] = 'test-session';
      late V3AppServices app;
      await t.runAsync(() async {
        native.pending = Completer<void>();
        app = await start().timeout(const Duration(seconds: 3));
      });
      bootstrap.services = Future.value(app);
      await t.pumpWidget(const bootstrap.AideaApp());
      await t.pump();
      expect(find.byType(Desktop), findsOneWidget);
      final input = find.descendant(
        of: find.byType(AideaComposer),
        matching: find.byType(EditableText),
      );
      for (final text in ['草', '草稿', '草稿内容']) {
        await t.enterText(input, text);
        await t.pump();
      }
      expect(native.reads, [(login, false)]);
      await t.runAsync(() async {
        native.pending!.complete();
        await app.credentialsReady;
      });
      await t.pumpAndSettle();
      expect(app.account.signedIn, isFalse);
      expect(find.text('草稿内容'), findsOneWidget);
      await t.tap(find.byType(AideaAccountAvatar));
      await t.pumpAndSettle();
      expect(find.text('授权访问'), findsOneWidget);
      native.denied.clear();
      await t.runAsync(() async {
        await t.tap(find.text('授权访问'));
      });
      // The catalog becomes visible before its asynchronous disk commit
      // finishes. Let real I/O progress while the account is still busy.
      final timer = Stopwatch()..start();
      do {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await t.pump();
      } while ((app.settings.catalog.isEmpty ||
              find.byType(AideaProgressRing).evaluate().isNotEmpty) &&
          timer.elapsed < const Duration(seconds: 30));
      await t.pumpAndSettle();
      expect(app.account.signedIn, isTrue);
      expect(app.settings.catalog.single.id, 'chat');
      expect(find.text('授权访问'), findsNothing);
      expect(find.text('草稿内容'), findsOneWidget);
      expect(native.reads, [(login, false), (login, true)]);
      await t.pumpWidget(const SizedBox());
    },
  );

  test(
    'closing or logging out during restore cannot revive a session',
    () async {
      native.values[login] = 'old-session';
      native.pending = Completer<void>();
      final app = await start();
      await app.account.logout();
      native.pending!.complete();
      await app.credentialsReady;
      expect(app.account.signedIn, isFalse);
      expect(app.account.error, isNull);
      expect(store.blockedKeys, isEmpty);
      native.pending = Completer<void>();
      final pending = store.read('byok.other');
      await app.dispose();
      native.pending!.complete();
      await expectLater(pending, throwsStateError);
      await expectLater(store.read(login), throwsStateError);
    },
  );

  test(
    'two chat turns reuse provider and MCP secrets until a peer edit or logout',
    () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final base = 'http://127.0.0.1:${server.port}';
        final requests = <String?>[];
        server.listen((r) async {
          await r.drain<void>();
          if (r.uri.path == '/mcp') {
            r.response.statusCode = 503;
            await r.response.close();
            return;
          }
          requests.add(r.headers.value('Authorization'));
          await reply(r.response);
        });
        final app = await start();
        await app.credentialsReady;
        const model = ModelDescriptor('local', 'demo');
        final provider = ModelProviderConfig('local', base);
        final slot = V3SettingsStore.providerSlot(provider);
        final workspace = await Directory('${root.path}/work').create();
        await app.settings.save(
          workspace: workspace.path,
          providers: [provider],
          customModels: [model],
          model: model,
        );
        await app.models.credentials(provider, key: 'one');
        final serverConfig = McpServer(
          'notes',
          McpType.streamableHttp,
          url: '$base/mcp',
          secretEnv: ['TOKEN'],
        );
        await app.capabilities.saveDraft(serverConfig, {
          'TOKEN': 'example-token',
        });
        final id = await app.agent.create('test');
        for (var i = 0; i < 2; i++) {
          expect((await app.agent.send(id, 'message $i'))?.answer, 'hello');
        }
        int providerReads() => native.reads.where((e) => e.$1 == slot).length;
        int mcpReads() =>
            native.reads.where((e) => e.$1.startsWith('mcp.')).length;
        expect(providerReads(), 1);
        expect(mcpReads(), 1);
        final peer = V3SettingsStore(
          File('${root.path}/support/settings.json'),
        );
        addTearDown(peer.close);
        native.values[slot] = jsonEncode({'key': 'two', 'headers': {}});
        await peer.save(providers: [provider]);
        expect((await app.agent.send(id, 'updated'))?.answer, 'hello');
        expect(requests, ['Bearer one', 'Bearer one', 'Bearer two']);
        expect(providerReads(), 2);
        expect(mcpReads(), 1);
        await app.account.logout();
        expect((await app.agent.send(id, 'signed out'))?.answer, 'hello');
        expect(providerReads(), 3);
        expect(mcpReads(), 2);
        expect(native.reads.every((e) => !e.$2), isTrue);

        // A locked item blocks only the affected model. Neither a second
        // attempt nor permission recovery may automatically send the draft.
        store.clear();
        native.denied.add(slot);
        await expectLater(
          store.read(slot),
          throwsA(isA<KeychainUnavailable>()),
        );
        expect(app.agent.loaded(id)!.failedCredential(model), isNull);
        expect(await app.agent.send(id, 'blocked'), isNull);
        final session = app.agent.loaded(id)!;
        expect(session.error, contains('钥匙串'));
        expect(session.failedCredential(model), slot);
        expect(session.unsentMessage, 'blocked');
        expect(
          session.failedCredential(const ModelDescriptor('aidea', 'demo')),
          isNull,
        );
        final failed = session.failedRequestId!;
        expect(await app.agent.retry(id, expectedRequestId: failed), isNull);
        expect(providerReads(), 4);
        native.denied.remove(slot);
        await app.retryKeychainAccess(slot);
        expect(native.reads.last, (slot, true));
        expect(session.errorFor(model), isNot(contains('钥匙串')));
        expect(session.failedRequestId, isNotNull);
        expect(requests.length, 4);
        final result = await app.agent.retry(
          id,
          expectedRequestId: session.failedRequestId!,
        );
        expect(result?.answer, 'hello');
        expect(requests.length, 5);
        expect(providerReads(), 5);

        // A retry on a different model must stay with this reply, even
        // when both providers expose the same model ID.
        final other = ModelProviderConfig('other', base);
        const alternate = ModelDescriptor('other', 'demo');
        await app.settings.save(
          providers: [provider, other],
          customModels: [model, alternate],
        );
        final otherSlot = app.settings.providerCredentialSlot(other);
        native.denied.add(otherSlot);
        native.values[otherSlot] = jsonEncode({
          'key': 'alternate',
          'headers': {},
        });
        final revision = session.replyHistoryRevision!;
        final run = session.conversation.messages.last.runId;
        Future<bool> regenerate() =>
            app.regenerateReply(id, revision, run, alternate);
        await expectLater(regenerate(), throwsA(isA<KeychainUnavailable>()));
        expect(session.blockedReply?.edit.target, run);
        expect(session.blockedReply?.slot, otherSlot);
        expect(session.failedCredential(model), isNull);
        native.denied.remove(otherSlot);
        await app.retryKeychainAccess(otherSlot);
        expect(app.agent.info(id).model.provider, model.provider);
        expect(requests.length, 5);
        final stale = session.blockedReply!;
        await app.settings.save(
          providers: [provider, ModelProviderConfig('other', '$base/changed')],
        );
        expect(session.blockedReply, isNull);
        await expectLater(
          app.regenerateReply(
            id,
            revision,
            run,
            alternate,
            expectedBinding: stale.binding,
          ),
          throwsStateError,
        );
        expect(requests, hasLength(5));
        await app.settings.save(providers: [provider, other]);
        native.denied.add(otherSlot);
        await expectLater(regenerate(), throwsA(isA<KeychainUnavailable>()));
        expect(session.blockedReply?.slot, otherSlot);
        native.denied.remove(otherSlot);
        // Removing or repointing the provider invalidates this recovery,
        // even if the model id is still present under a different provider.
        await app.settings.save(providers: [provider], customModels: [model]);
        expect(session.blockedReply, isNull);
        expect(session.conversation.messages.last.runId, run);
        await expectLater(regenerate(), throwsStateError);
        await app.settings.save(
          providers: [provider, other],
          customModels: [model, alternate],
        );
        store.clear();
        final token = serverConfig.slot(
          'TOKEN',
          app.settings.connectionVersion('notes'),
        );
        native.denied.add(token);
        await expectLater(regenerate(), throwsStateError);
        expect(session.blockedReply?.edit.target, run);
        expect(session.blockedReply?.edit.model?.provider, alternate.provider);
        expect(session.blockedReply?.slot, token);
        expect(session.blockedReply?.mcp, isTrue);
        await expectLater(
          app.retryKeychainAccess(token),
          throwsA(isA<KeychainUnavailable>()),
        );
        expect(session.conversation.messages.last.runId, run);
        native.denied.remove(token);
        await app.retryKeychainAccess(token);
        expect(requests, hasLength(5));
        expect(app.agent.info(id).model.provider, model.provider);
        expect(await regenerate(), isTrue);
        expect(requests.last, 'Bearer alternate');
        expect(session.blockedReply, isNull);
        expect(app.agent.info(id).model.provider, alternate.provider);
      }, _LoopbackHttp());
    },
  );
}

class _LoopbackHttp extends HttpOverrides {}
