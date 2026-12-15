import 'dart:convert';
import 'package:askaide/v3/capabilities/browser_login.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  for (final resource in [BrowserLogin.notion, BrowserLogin.slack]) {
    test('browser callback validates state and PKCE for $resource', () async {
      late String challenge;
      final login = BrowserLogin(
        client: MockClient((r) async {
          if (r.url.path == '/register') {
            expect(resource, BrowserLogin.notion);
            return http.Response('{"client_id":"local"}', 201);
          }
          expect(r.url.path, '/token');
          expect(r.bodyFields['code'], 'ok');
          expect(
            base64Url
                .encode(
                  sha256
                      .convert(ascii.encode(r.bodyFields['code_verifier']!))
                      .bytes,
                )
                .replaceAll('=', ''),
            challenge,
          );
          return http.Response('{"access_token":"verified"}', 200);
        }),
      );
      final value = await login.login(
        resource,
        (uri) async {
          final query = uri.queryParameters;
          challenge = query['code_challenge']!;
          final callback = Uri.parse(query['redirect_uri']!);
          expect(
            (await http.get(
              callback.replace(queryParameters: {'state': 'invalid'}),
            )).statusCode,
            400,
          );
          expect(
            (await http.get(
              callback.replace(
                queryParameters: {'state': query['state'], 'code': 'ok'},
              ),
            )).statusCode,
            200,
          );
          return true;
        },
        broker: 'https://broker.example',
        clientId: 'local',
      );
      expect(value, 'verified');
    });
  }
  test('cancel without exchanging a grant', () async {
    final login = BrowserLogin(
      client: MockClient((r) async {
        expect(r.url.path, '/register');
        return http.Response('{"client_id":"local"}', 200);
      }),
    );
    expect(
      await login.login(BrowserLogin.notion, (url) async {
        login.cancel();
        return true;
      }),
      isNull,
    );
  });
}
