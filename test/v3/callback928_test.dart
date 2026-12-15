import 'package:flutter_test/flutter_test.dart';
import 'package:askaide/v3/capabilities/browser_login.dart';
import 'package:askaide/v3/capabilities/config.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'fixture.dart';

void main() {
  for (final state in [
    'deny',
    'exchange-error',
    'missing-token',
    'launch-fail',
    'ok',
  ]) {
    test('Notion callback $state', () async {
      int exchanges = 0;
      final attempt = BrowserLogin(
        client: MockClient((r) async {
          expect(r.url.host, 'mcp.notion.com');
          if (r.url.path == '/register') {
            return http.Response('{"client_id":"example"}', 201);
          }
          expect(r.url.path, '/token');
          exchanges++;
          if (state == 'exchange-error') return http.Response('{}', 400);
          return http.Response(
            state == 'missing-token'
                ? '{}'
                : '{"access_token":"demo-returned"}',
            200,
          );
        }),
      );
      final result = attempt.login(BrowserLogin.notion, (uri) async {
        expect(uri.path, '/authorize');
        if (state == 'launch-fail') return false;
        final q = uri.queryParameters;
        final url = Uri.parse(q['redirect_uri']!);
        final reply = await http.get(
          url.replace(
            queryParameters: {
              'state': q['state']!,
              'iss': 'https://mcp.notion.com',
              if (state == 'deny')
                'error': 'access_denied'
              else
                'code': 'fixture',
            },
          ),
        );
        expect(reply.statusCode, 200);
        return true;
      });
      if (state == 'ok') {
        final v = await result;
        expect(v, 'demo-returned');
        final f = Fixture();
        await f.start(login: false);
        final next = McpServer(
          'notion',
          McpType.streamableHttp,
          url: BrowserLogin.notion,
          secretEnv: ['NOTION_TOKEN'],
          headers: {'Authorization': r'Bearer ${NOTION_TOKEN}'},
        );
        expect(f.memory.data, isEmpty);
        await f.app.capabilities.saveDraft(next, {'NOTION_TOKEN': v!});
        await f.app.dispose();
        await f.boot();
        final local = await f.app.capabilities.open(f.work);
        expect(local.environment['NOTION_TOKEN'], v);
        expect(f.contents, isNot(contains(v)));
        await f.app.capabilities.release(local);
      } else if (state == 'deny') {
        expect(await result, isNull);
      } else {
        await expectLater(result, throwsStateError);
      }
      expect(exchanges, ['deny', 'launch-fail'].contains(state) ? 0 : 1);
    });
  }
  test('Slack broker requires an HTTPS origin and client ID', () {
    expect(
      BrowserLogin.validBroker('https://broker.example', 'client'),
      isTrue,
    );
    for (final url in [
      'https://',
      'http://broker.example',
      'https://broker.example/path',
      'https://broker.example?key=x',
    ]) {
      expect(BrowserLogin.validBroker(url, 'client'), isFalse);
    }
  });
  test('Slack without broker never reaches browser', () async {
    int opened = 0;

    await expectLater(
      BrowserLogin().login(
        BrowserLogin.slack,
        (uri) async {
          opened++;
          return true;
        },
        broker: '',
        clientId: '',
      ),
      throwsStateError,
    );
    expect(opened, 0);
  });
}
