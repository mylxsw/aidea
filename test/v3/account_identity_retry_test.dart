import 'dart:async';

import 'package:askaide/v3/account/controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fixture.dart' show Memory;

void main() {
  testWidgets('identity retry backs off and logout cancels the pending retry', (
    tester,
  ) async {
    final memory = Memory();
    await memory.write(AccountController.sessionKey, 'fixture-token');
    var identityRequests = 0;
    final client = MockClient((request) async {
      if (request.url.path == '/v1/users/current') {
        identityRequests++;
        return http.Response('temporarily unavailable', 503);
      }
      return http.Response('{"total":42,"details":[]}', 200);
    });
    final account = AccountController(
      memory,
      client,
      Uri.parse('http://127.0.0.1:9'),
      version: '3',
    );
    addTearDown(() {
      account.dispose();
      client.close();
    });

    await account.restore();
    expect(account.signedIn, isTrue);
    expect(account.authenticatedUserId, isNull);
    expect(identityRequests, 1);
    await tester.pump(const Duration(milliseconds: 999));
    expect(identityRequests, 1);
    await tester.pump(const Duration(milliseconds: 1));
    expect(identityRequests, 2);
    await tester.pump(const Duration(milliseconds: 1999));
    expect(identityRequests, 2);
    await tester.pump(const Duration(milliseconds: 1));
    expect(identityRequests, 3);
    await account.logout();
    await tester.pump(const Duration(seconds: 31));
    expect(identityRequests, 3);
    expect(account.authenticatedUserId, isNull);
  });

  testWidgets('identity restoration finishes while quota is still in flight', (
    tester,
  ) async {
    final memory = Memory();
    await memory.write(AccountController.sessionKey, 'fixture-token');
    final quota = Completer<http.Response>();
    final client = MockClient((request) async {
      if (request.url.path == '/v1/users/current') {
        return http.Response('{"user":{"id":7},"control":{}}', 200);
      }
      return quota.future;
    });
    final account = AccountController(
      memory,
      client,
      Uri.parse('http://127.0.0.1:9'),
      version: '3',
    );
    addTearDown(() {
      account.dispose();
      client.close();
    });

    var restored = false;
    final restoring = account.restore().then((_) => restored = true);
    await tester.pump();
    try {
      expect(restored, isTrue);
      expect(account.authenticatedUserId, 7);
      expect(account.quota, isNull);
    } finally {
      quota.complete(http.Response('{"total":42,"details":[]}', 200));
      await restoring;
      await tester.pump();
    }
    expect(account.quota?.total, 42);
  });
  testWidgets('a rejected credential never authenticates and is not retried', (
    tester,
  ) async {
    final memory = Memory();
    await memory.write(AccountController.sessionKey, 'rejected-fixture-token');
    var identityRequests = 0;
    final client = MockClient((request) async {
      if (request.url.path == '/v1/users/current') {
        identityRequests++;
        return http.Response('unauthorized', 401);
      }
      return http.Response('{"total":42,"details":[]}', 200);
    });
    final account = AccountController(
      memory,
      client,
      Uri.parse('http://127.0.0.1:9'),
      version: '3',
    );
    addTearDown(() {
      account.dispose();
      client.close();
    });

    await account.restore();
    await tester.pump(const Duration(minutes: 2));
    expect(account.authenticatedUserId, isNull);
    expect(account.user, isNull);
    expect(identityRequests, 1);
  });
}
