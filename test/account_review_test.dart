import 'dart:async';
import 'dart:convert';

import 'package:askaide/v3/account/api.dart';
import 'package:askaide/v3/account/keys.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

AideaAccountApi account(
  http.Client client, {
  String platform = 'macos',
  void Function(AideaGlobalAlert)? onAlert,
}) => AideaAccountApi(
  client,
  Uri.parse('https://example.org'),
  sessionToken: () => null,
  version: '3',
  platform: platform,
  onAlert: onAlert,
);

class _SlowClient extends http.BaseClient {
  final aborted = <String>[];
  bool closed = false;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final transport = request as http.Abortable;
    final body = StreamController<List<int>>();
    transport.abortTrigger!.then((_) {
      aborted.add(request.method);
      body.addError(http.RequestAbortedException(request.url));
      body.close();
    });
    return http.StreamedResponse(body.stream, 200);
  }

  @override
  void close() {
    closed = true;
  }
}

void main() {
  test('HTTP 200 null quota preserves profile and unknown balance', () async {
    final api = account(
      MockClient(
        (_) async => http.Response(
          '{"user":{"id":7,"name":"Sam"},"control":{},"quota":null}',
          200,
        ),
      ),
    );
    final info = (await api.userInfo())!;
    expect(info.user.displayName(), 'Sam');
    expect(info.quota, isNull);
    expect(info.toJson()['quota'], isNull);
  });
  test('degraded lists differ from successful empty lists', () async {
    for (final data in ['null', '{}', '[null]', '[{"model":7}]']) {
      final api = account(
        MockClient((_) async => http.Response('{"data":$data}', 200)),
      );
      for (final load in [api.userFreeStatistics, api.freeChatCounts]) {
        await expectLater(
          load(),
          throwsA(
            isA<AideaApiException>().having((e) => e.status, 'status', 200),
          ),
        );
      }
    }
    expect(
      await account(
        MockClient((_) async => http.Response('{"data":[]}', 200)),
      ).freeChatCounts(),
      isEmpty,
    );
  });
  test(
    'desktop posts pc source and reads the payment link and QR code',
    () async {
      for (final platform in ['macos', 'windows', 'linux', 'web', 'android']) {
        final source = switch (platform) {
          'android' => 'app',
          'web' => 'web',
          _ => 'pc',
        };
        var expected = source;
        final api = account(
          MockClient((req) async {
            expect(req.body, contains('name="source"\r\n\r\n$expected\r\n'));
            return http.Response(
              jsonEncode({
                'payment_id': 'order',
                'customer': 'c',
                'payment_intent': 'i',
                'ephemeral_key': 'e',
                'publishable_key': 'k',
                'proxy_url': 'https://example.org/pay',
                'code_url': 'weixin://qr',
              }),
              200,
            );
          }),
          platform: platform,
        );
        expect(
          (await api.createStripePaymentSheet(productId: 'sku')).proxyUrl,
          'https://example.org/pay',
        );
        expect(
          (await api.createWechatPayment(productId: 'sku')).codeUrl,
          'weixin://qr',
        );
        expected = 'web';
        await api.createWechatPayment(productId: 'sku', source: 'web');
      }
    },
  );
  test('Go and snake case creation timestamps decode identically', () {
    for (final key in ['CreatedAt', 'created_at']) {
      final value = UserAPIKey.fromJson({
        'name': 'dev',
        'token': 'masked',
        'id': 1,
        'status': 1,
        key: '2026-12-14T08:00:00+08:00',
      });
      expect(value.createdAt, DateTime.utc(2026, 12, 14));
    }
  });
  test(
    'decode optional alerts, deduplicate across requests and ignore malformed header',
    () async {
      final alerts = <AideaGlobalAlert>[];
      final headers = {
        'aidea-global-alert-id': 'one',
        'aidea-global-alert-type': 'warn',
        'aidea-global-alert-pages': 'chat, ,settings',
        'aidea-global-alert-msg': base64Encode(utf8.encode('通知')),
      };
      final api = account(
        MockClient((_) async => http.Response('[]', 200, headers: headers)),
        onAlert: alerts.add,
      );
      await api.models();
      await api.forRequest().models();
      expect(alerts.single, (
        id: 'one',
        type: 'warn',
        pages: alerts.single.pages,
        message: '通知',
      ));
      expect(alerts.single.pages, ['chat', 'settings']);
      headers['aidea-global-alert-id'] = 'two';
      headers['aidea-global-alert-msg'] = '???';
      await api.models();
      expect(alerts, hasLength(1));
      headers.remove('aidea-global-alert-msg');
      headers.remove('aidea-global-alert-type');
      await api.models();
      expect(alerts.last.type, 'info');
      expect(alerts.last.message, isNull);
    },
  );
  test(
    'deadline aborts GET body and cancellation only aborts the scoped multipart request',
    () async {
      final client = _SlowClient();
      final api = account(client);
      final cancel = Completer<void>();
      final upload = api
          .forRequest(cancel: cancel.future)
          .diagnosisUpload(data: 'test');
      await expectLater(
        api.forRequest(timeout: const Duration(milliseconds: 30)).models(),
        throwsA(isA<TimeoutException>()),
      );
      // abortTrigger dispatches listeners on the next microtask.
      await Future<void>.delayed(Duration.zero);
      expect(client.aborted, ['GET']);
      final expectation = expectLater(
        upload,
        throwsA(isA<http.RequestAbortedException>()),
      );
      cancel.complete();
      await expectation;
      await Future<void>.delayed(Duration.zero);
      expect(client.aborted, ['GET', 'POST']);
      expect(client.closed, isFalse);
      client.close();
    },
  );
}
