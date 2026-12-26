import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:askaide/v3/account/api.dart';
import 'package:askaide/v3/capabilities/config.dart';
import 'package:askaide/v3/capabilities/service.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:askaide/v3/settings/store.dart';
import 'package:flutter_agent_harness/harness.dart';
import 'package:flutter_agent_harness/policy_host.dart' show createPolicy;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'fixture.dart';

void main() {
  test(
    'object endpoints reject scalar, null and array, alert failures are isolated',
    () async {
      for (final body in ['1', 'null', '[]', '"value"', '{"id":"ok"}']) {
        var alerts = 0;
        final api = AideaAccountApi(
          MockClient(
            (_) async => http.Response(
              body,
              200,
              headers: {'aidea-global-alert-id': '123'},
            ),
          ),
          Uri.parse('https://example.org'),
          version: '3',
          sessionToken: () => null,
          onAlert: (_) {
            alerts++;
            throw StateError('test');
          },
        );
        if (body.startsWith('{')) {
          expect(await api.sendDestroyAccountSMSCode(), 'ok');
        } else {
          for (final action in [
            api.sendDestroyAccountSMSCode,
            () => api.userAPIKeyDetail(id: 1),
            () => api.article(id: 1),
            () => api.createAPIKey(name: 'n'),
            api.userInfo,
          ]) {
            await expectLater(action(), throwsA(isA<AideaApiException>()));
          }
        }
        expect(alerts, 1);
      }
    },
  );
  late Fixture f;
  group('services', () {
    setUp(() async {
      f = Fixture();
      await f.start(login: false);
    });
    test(
      'invalid secret-bearing configuration never replaces saved preferences',
      () async {
        await f.app.settings.save(appearance: Appearance.light);
        const saved = McpServer(
          'test',
          McpType.stdio,
          command: 'notes',
          args: ['--readonly'],
          secretEnv: ['NOTES'],
        );
        await f.app.capabilities.saveDraft(saved, {'NOTES': 'sample-old'});
        final file = File('${f.support.path}/settings.json');
        final original = await file.readAsBytes();
        final keys = Map.of(f.memory.data);

        Future<void> expectUnchanged() async {
          expect(await file.readAsBytes(), orderedEquals(original));
          expect(f.contents, isNot(contains('private')));
          expect(f.app.settings.appearance, Appearance.light);
          expect(f.app.settings.servers.single.toJson(), saved.toJson());
          expect(f.memory.data, keys);
        }

        await expectLater(
          f.app.settings.save(
            providers: [
              const ModelProviderConfig(
                'custom',
                'https://example.org/?key=private',
              ),
            ],
          ),
          throwsA(isA<JsonUnsupportedObjectError>()),
        );
        await expectUnchanged();

        // MCP validates directly before staging values or encoding settings.
        const invalid = McpServer(
          'test',
          McpType.stdio,
          command: 'notes',
          args: ['--token=private'],
          secretEnv: ['NOTES'],
        );
        expect(invalid.toJson, throwsFormatException);
        await expectLater(
          f.app.capabilities.put(invalid),
          throwsFormatException,
        );
        await expectUnchanged();
        await expectLater(
          f.app.capabilities.saveDraft(invalid, {
            'NOTES': 'sample-replacement',
          }),
          throwsFormatException,
        );
        await expectUnchanged();
        await f.app.dispose();
        await f.boot();
        await expectUnchanged();

        await f.app.settings.save(appearance: Appearance.dark);
        await f.app.capabilities.put(saved.toggle(false));
        await f.app.dispose();
        await f.boot();
        expect(f.app.settings.appearance, Appearance.dark);
        expect(
          f.app.settings.servers.single.toJson(),
          saved.toggle(false).toJson(),
        );
        expect(f.memory.data, keys);
        expect(f.contents, isNot(contains('private')));
      },
    );
    test(
      'stdio probe launches in selected workspace and lists tools',
      () async {
        File('${f.work.path}/mock.sh').writeAsStringSync(r'''
read -r init
echo '{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":"2025-03-26","capabilities":{"tools":{}}}}'
read -r ready
read -r list
echo '{"jsonrpc":"2.0","id":2,"result":{"tools":[{"name":"notes","description":"read notes","inputSchema":{"type":"object"}}]}}'
while read -r line; do :; done
''');
        final result = await f.app.capabilities.probe(
          f.work,
          const McpServer(
            'notes',
            McpType.stdio,
            command: 'sh',
            args: ['mock.sh'],
            cwd: '.',
          ),
        );
        expect(result.state, ProbeState.online);
        expect(result.tools.single.name, 'notes');
      },
    );
    test('MCP timeout is bounded', () async {
      f.server.listen((req) async {
        await req.drain<void>();
      });
      final result = await f.app.capabilities.probe(
        f.work,
        McpServer('slow', McpType.streamableHttp, url: f.url),
        timeout: const Duration(milliseconds: 200),
      );
      expect(result.state, ProbeState.failed);
    });
    test(
      'guest login, quota, notifications, restore, logout and offline models',
      () async {
        final a = f.app.account;
        expect(a.signedIn, isFalse);
        await expectLater(
          f.app.models.client(
            const ModelDescriptor('aidea', 'chat'),
            ThinkingLevel.low,
          ),
          throwsStateError,
        );
        expect(
          await a.sendCode('sam', verifyType: 'email', signup: true),
          'code-id',
        );
        await a.verify('sam', 'id', 'code');
        expect(a.user?.user.id, 7);
        expect(a.quota?.total, 42);
        expect((await a.usage()).first.used, 3);
        expect((await a.details('today', offset: 1)).single.used, 2);
        expect((await a.notifications()).data, isEmpty);
        await a.logout();
        expect(f.memory.data, isEmpty);
        expect(a.user, isNull);
        await a.login('sam', 'password');
        expect((await f.app.models.refreshCatalog()).single.id, 'chat');
        await f.app.dispose();
        await f.boot();
        final restored = f.app.account;
        expect(restored.authenticatedUserId, 7);
        final quotaReady = Completer<void>();
        void observeQuota() {
          if (restored.quota != null && !quotaReady.isCompleted) {
            quotaReady.complete();
          }
        }

        restored.addListener(observeQuota);
        try {
          observeQuota();
          await quotaReady.future.timeout(const Duration(seconds: 2));
          expect(restored.quota?.total, 42);
        } finally {
          restored.removeListener(observeQuota);
        }
        f.offline = true;
        final cached = (await f.app.models.refreshCatalog()).single;
        expect(cached.name, 'Chat');
        expect(cached.category, 'chat');
        expect(cached.supportVision, isTrue);
        expect(cached.tag, '推荐');
        await f.app.account.refresh();
        expect(f.app.account.error, isNotNull);
        expect(f.contents, isNot(contains('test-login-secret')));
      },
    );
    test(
      'four BYOK protocols, attribution, private headers, atomic preferences',
      () async {
        final cfg = [
          for (final p in Protocol.values)
            ModelProviderConfig(
              p == Protocol.chat ? 'openrouter' : p.name,
              f.url,
              protocol: p,
              endpointPath: '/custom',
              includeStreamUsage: false,
            ),
        ];
        final settings = f.app.settings;
        await Future.wait([
          settings.save(
            providers: cfg,
            customModels: [
              for (final p in cfg)
                ModelDescriptor(
                  p.id,
                  p.protocol == Protocol.gemini ? 'gemini-2.5-flash' : 'test',
                  supportReasoning: true,
                ),
            ],
            appearance: Appearance.dark,
            panels: {'files': true},
          ),
          settings.save(
            approval: ApprovalMode.deny,
            disabledTools: {'read_file'},
            skillDirectories: [f.work.path],
          ),
        ]);
        expect(settings.appearance, Appearance.dark);
        expect(settings.panels['files'], true);
        expect(settings.approval, ApprovalMode.deny);
        for (final p in cfg) {
          await f.app.models.credentials(
            p,
            key: 'private-test-key',
            headers: {'X-Private': 'private-value'},
          );
          final id = p.protocol == Protocol.gemini
              ? 'gemini-2.5-flash'
              : 'test';
          final descriptor = ModelDescriptor(p.id, id);
          final client = await f.app.models.client(
            descriptor,
            ThinkingLevel.low,
          );
          expect(client.endpointPath, '/custom');
          expect(client.key, 'private-test-key');
          expect(client.credentialValues, contains('private-value'));
          final body = client.request([
            {'role': 'user', 'text': 'test'},
          ], {});
          switch (p.protocol) {
            case Protocol.chat:
              expect(client.extraHeaders['x-title'], 'AIdea');
              expect(client.credentialValues, isNot(contains('AIdea')));
              expect(body.containsKey('stream_options'), isFalse);
              expect(body['reasoning_effort'], 'low');
            case Protocol.responses:
              expect(body['reasoning']['effort'], 'low');
            case Protocol.anthropic:
              expect(body['thinking']['budget_tokens'], 1024);
            case Protocol.gemini:
              expect(
                body['generationConfig']['thinkingConfig']['thinkingBudget'],
                1024,
              );
          }
          await f.app.models.forget(p);
          await expectLater(
            f.app.models.client(descriptor, ThinkingLevel.off),
            throwsStateError,
          );
        }
        expect(f.contents, isNot(contains('private-')));
        expect(f.memory.data, isEmpty);
        expect(ModelProviderConfig.presets.length, 12);
      },
    );
    test(
      'workspace and user skills refresh, disable, policy and custom paths',
      () async {
        final cap = f.app.capabilities;
        for (final (dir, name) in [(f.work, 'project'), (f.root, 'user')]) {
          final file = File('${dir.path}/.agents/skills/$name/SKILL.md')
            ..createSync(recursive: true);
          file.writeAsStringSync(
            '---\nname: $name\ndescription: use $name\n---\ncontent',
          );
        }
        expect((await cap.scan(f.work)).map((s) => s.name), [
          'project',
          'user',
        ]);
        await cap.enableSkill('project', false);
        expect((await cap.scan(f.work)).first.enabled, isFalse);
        await f.app.settings.save(disabledTools: {'write_file'});
        final local = await cap.open(f.work);
        addTearDown(() => cap.release(local));
        final policy = cap.policy(local, (_) async => 'deny', {});
        final gate = createPolicy(
          policy,
          Workspace(f.work),
          null,
          f.support,
          [],
          (_) {},
        );
        expect(gate.tools.containsKey('write_file'), isFalse);
        expect((await local.catalog(gate)).map((item) => item['name']), [
          'user',
          travelSkill.name,
        ]);
        expect(
          utf8.decode(
            (await local.skillSource!.load('skills:aidea-travel-plan')).bytes,
          ),
          travelSkill.markdown,
        );
        await cap.enableSkill(travelSkill.name, false);
        final next = await cap.open(f.work);
        addTearDown(() => cap.release(next));
        final policy2 = createPolicy(
          cap.policy(next, (_) async => 'deny', {}),
          Workspace(f.work),
          null,
          f.support,
          [],
          (_) {},
        );
        expect((await next.catalog(policy2)).single['name'], 'user');
        expect(
          utf8.decode((await local.skillSource!.load('skills:user')).bytes),
          contains('content'),
        );
        await cap.enableSkill('project', true);
        expect((await cap.scan(f.work)).first.enabled, isTrue);
      },
    );
    for (final legacy in [true, false]) {
      test(
        'MCP probe $legacy, secrets, toggle, CRUD and cancellation',
        () async {
          final cap = f.app.capabilities;
          const key = 'test-mcp-secret';
          final s = McpServer(
            'notes',
            legacy ? McpType.sse : McpType.streamableHttp,
            url: '${f.url}/mcp',
            secretEnv: ['TOKEN'],
            headers: {'Authorization': r'Bearer ${TOKEN}'},
          );
          await cap.put(s);
          await cap.secret(s, 'TOKEN', key);
          await cap.put(s.toggle(false));
          expect(f.app.settings.servers.single.enabled, isFalse);
          await cap.put(s);
          final local = await cap.open(f.work);
          expect(local.environment['TOKEN'], key);
          await local.close();
          HttpResponse? events;
          f.server.listen((req) async {
            final r = req.response;
            expect(req.headers.value('Authorization'), 'Bearer $key');
            if (req.method == 'GET') {
              if (!legacy) {
                r.statusCode = 405;
                await r.close();
                return;
              }
              events = r;
              r.bufferOutput = false;
              r.headers.contentType = ContentType('text', 'event-stream');
              r.write('event: endpoint\ndata: /messages\n\n');
              await r.flush();
              return;
            }
            final msg = jsonDecode(await utf8.decoder.bind(req).join());
            if (msg['id'] == null) {
              r.statusCode = 202;
              await r.close();
              return;
            }
            final data = jsonEncode({
              'jsonrpc': '2.0',
              'id': msg['id'],
              'result': msg['method'] == 'initialize'
                  ? {
                      'protocolVersion': legacy ? '2024-11-05' : '2025-06-18',
                      'capabilities': {'tools': {}},
                    }
                  : {
                      'tools': [
                        {
                          'name': 'list',
                          'description': 'list notes',
                          'inputSchema': {'type': 'object'},
                        },
                      ],
                    },
            });
            if (legacy) {
              r.statusCode = 202;
              await r.close();
              events!.write('event: message\ndata: $data\n\n');
              await events!.flush();
            } else {
              r.headers.contentType = ContentType.json;
              r.write(data);
              await r.close();
            }
          });
          final result = await cap.probe(f.work, s);
          expect(result.state, ProbeState.online);
          expect(result.tools.single.name, 'list');
          expect(result.tools.single.description, 'list notes');
          expect(result.tools.single.inputSchema['type'], 'object');
          expect(
            (await cap.probe(
              f.work,
              s,
              cancellation: Cancellation()..cancel(),
            )).state,
            ProbeState.cancelled,
          );
          expect(f.contents, isNot(contains(key)));
          await cap.remove(s.id);
          expect(f.memory.data, isEmpty);
          await cap.put(
            const McpServer(
              'local',
              McpType.stdio,
              command: 'example',
              args: ['--stdio'],
              cwd: '.',
            ),
          );
          expect(f.app.settings.servers.single.command, 'example');
        },
      );
    }
  });
}
