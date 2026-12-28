import 'dart:convert';
import 'dart:io';

import 'package:askaide/v3/account/controller.dart';
import 'package:askaide/v3/agent/service.dart';
import 'package:askaide/v3/app/services.dart';
import 'package:askaide/v3/scheduling/local_schedule_service.dart';
import 'package:askaide/v3/security/secret_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class Memory implements SecretStore {
  final data = <String, String>{};
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async {
    data[key] = value;
  }

  @override
  Future<void> delete(String key, {bool interactive = true}) async {
    data.remove(key);
  }
}

class Fixture {
  Fixture({
    this.disposeTimeout,
    this.mobile = false,
    this.managedChat = false,
    this.localScheduleHost,
    this.localScheduleClock,
    this.localScheduleTimeZone,
  });
  final bool mobile, managedChat;
  final Duration? disposeTimeout;
  final LocalScheduleHost Function(AgentService, AccountController)?
  localScheduleHost;
  final DateTime Function()? localScheduleClock;
  final String? localScheduleTimeZone;

  final memory = Memory();
  final root = Directory.systemTemp.createTempSync('aidea-test-');
  late final work = Directory('${root.path}/workspace')..createSync();
  late final chat = Directory(
    '${root.path}/${mobile ? 'Chat Workspace' : 'chat'}',
  )..createSync(recursive: true);
  late final support = Directory(
    '${root.path}/${mobile ? 'AIdea/V3' : 'support'}',
  );
  late HttpServer server;
  late V3AppServices app;
  String get url => 'http://127.0.0.1:${server.port}';
  int deletedKeys = 0;
  int destroyAttempts = 0;
  bool offline = false;
  String testLoginToken = 'test-login-secret';
  int testUserId = 7;
  List<Map<String, Object>>? modelResponse;
  Future<void> start({bool login = true}) async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    if (login) await memory.write('account.session', testLoginToken);
    await boot();
    addTearDown(() async {
      try {
        // On a failed widget action the fake clock can stop with pending
        // writes. Bound disposal only in tests that opt in, in real time.
        final closing = app.dispose();
        final limit = disposeTimeout;
        await (limit == null ? closing : closing.timeout(limit));
      } finally {
        await server.close(force: true);
        await root.delete(recursive: true);
      }
    });
  }

  Future<void> boot() async {
    app = await V3AppServices.bootstrap(
      mobileBase: mobile ? root : null,
      chatWorkspace: managedChat ? chat : null,
      version: mobile ? "2.0.0" : null,
      directory: support,
      home: root,
      secrets: memory,
      localScheduleHost: localScheduleHost,
      localScheduleClock: localScheduleClock,
      localScheduleTimeZone: localScheduleTimeZone,
      apiBaseUrl: url,
      client: MockClient((r) async {
        if (r.method == 'DELETE' && r.url.path == '/v1/users/destroy') {
          expect(r.body, contains('code-id'));
          expect(r.body, contains('123456'));
          destroyAttempts++;
        }
        if (r.method == 'DELETE' && r.url.path == '/v1/api-keys/1') {
          deletedKeys++;
        }
        if (r.url.host == 'api.github.com') {
          expect(r.headers.containsKey('Authorization'), isFalse);
          return http.Response('{"tag_name":"v3.1.0"}', 200);
        }
        if (offline) return http.Response('', 503);
        final path = r.url.path;
        if (path.startsWith('/v1/users/')) {
          expect(r.headers['Authorization'], 'Bearer $testLoginToken');
        }
        return http.Response(
          jsonEncode(switch (path) {
            '/v1/users/current' => {
              'user': {'id': testUserId, 'name': 'Sam'},
              'control': {},
            },
            '/v1/users/stat/free-chat-counts' => {
              'data': [
                {
                  'model': 'demo',
                  'name': 'Demo',
                  'left_count': 2,
                  'max_count': 5,
                },
              ],
            },
            '/v1/users/quota' => {'total': 42, 'details': []},
            '/v1/users/quota/usage-stat' => {
              'usages': [
                {'date': 'today', 'used': 3},
              ],
            },
            '/v1/users/quota/usage-stat/today' => {
              'data': [
                for (final n in [1, 2])
                  {'used': n, 'type': 'chat', 'created_at': 'now'},
              ],
            },
            '/v1/api-keys' => {
              'data': [
                {
                  'id': 1,
                  'name': 'Workspace',
                  'token': 'sample-0000',
                  'status': 1,
                  'created_at': '2026-12-14',
                },
              ],
            },
            '/v1/notifications' => {
              'data': [],
              'last_id': 1,
              'start_id': 0,
              'per_page': 20,
            },
            '/v1/auth/sign-in' || '/v1/auth/2in1/sign-inup' => {
              'id': testUserId,
              'name': 'Sam',
              'token': testLoginToken,
            },
            '/v2/models' when modelResponse != null => modelResponse,
            '/v2/models' => [
              {
                'id': 'chat',
                'name': 'Chat',
                'category': 'chat',
                'support_vision': true,
                'tag': ' 推荐 ',
                'is_chat': true,
                'is_image': false,
              },
            ],
            _ => {'id': 'code-id'},
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
    await app.credentialsReady;
  }

  String get contents => support
      .listSync(recursive: true)
      .whereType<File>()
      .map((f) => utf8.decode(f.readAsBytesSync(), allowMalformed: true))
      .join();
}
