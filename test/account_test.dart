import 'dart:convert';
import 'package:askaide/v3/account/api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  late AideaAccountApi api;
  late http.Request last;
  String? token;
  Object? result;
  int status = 200;
  setUp(() {
    token = null;
    status = 200;
    result = null;
    final client = MockClient((req) async {
      last = req;
      return http.Response.bytes(
        utf8.encode(result == null ? '' : jsonEncode(result)),
        status,
      );
    });
    addTearDown(client.close);
    api = AideaAccountApi(
      client,
      Uri.parse('https://example.org/api/'),
      sessionToken: () => token,
      version: '3',
    );
  });
  test('email, phone and SSO retain multipart fields and paths', () async {
    result = {'id': 1, 'name': '林夏', 'token': 'session'};
    final session = await api.signInWithPassword('user@example.org', 'sample');
    expect(session.name, '林夏');
    expect(last.url.path, '/api/v1/auth/sign-in');
    expect(last.headers['Authorization'], isNull);
    expect(last.body, contains('name="username"'));
    expect(last.body, isNot(contains('wechat_bind_token')));
    await api.signInWithApple(userIdentifier: 'apple');
    expect(last.body, contains('true'));
    await api.signInWithWechat(token: 'wechat');
    expect(last.url.path, endsWith('sign-in-wechat/'));
    await api.signInOrUp(
      username: '13800138000',
      verifyCodeId: 'ref',
      verifyCode: '123456',
    );
    expect(last.body, contains('123456'));
    await api.signupWithPassword(
      username: 'a@b.cc',
      password: 'test',
      verifyCodeId: 'ref',
      verifyCode: '123456',
    );
    await api.bindPhone(
      username: '13800138000',
      verifyCodeId: 'ref',
      verifyCode: '123456',
    );
    token = session.token;
    result = {'id': 'ref'};
    expect(
      await api.sendSigninOrSignupVerifyCode(
        'a@b.cc',
        verifyType: 'email',
        isSignup: true,
      ),
      'ref',
    );
    expect(last.url.path, endsWith('/sign-up/email-code'));
    await api.sendSigninOrSignupVerifyCode(
      '13800138000',
      verifyType: 'sms',
      isSignup: false,
    );
    await api.sendResetPasswordCodeForSignedUser();
    await api.resetPasswordByCodeSignedUser(
      password: 'pass',
      verifyCodeId: 'ref',
      verifyCode: '123456',
    );
    await api.resetPasswordByCode(
      username: 'test',
      password: 'pass',
      verifyCodeId: 'ref',
      verifyCode: '123456',
    );
    await api.sendResetPasswordCode('a@b.cc', verifyType: 'email');
    await api.sendBindPhoneCode('13800138000');
    await api.sendDestroyAccountSMSCode();
    result = null;
    await api.destroyAccount(verifyCodeId: 'ref', verifyCode: '123456');
    expect(last.method, 'DELETE');
    expect(last.headers['Authorization'], 'Bearer session');
    expect(last.body, contains('verify_code_id'));
  });
  test('official models, balance, quota and payment status', () async {
    result = [
      {
        'id': 'a:b',
        'name': 'B',
        'category': 'gpt',
        'is_chat': true,
        'is_image': false,
        'support_reasoning': true,
      },
    ];
    expect((await api.models()).single.supportReasoning, isTrue);
    expect(last.url.path, '/api/v2/models');
    result = {
      'user': {'id': 1, 'name': '林夏'},
      'quota': {'quota': 10, 'rest': 8, 'used': 2},
      'control': {},
    };
    expect((await api.userInfo())!.quota!.quotaRemain(), 8);
    result = {'total': 8, 'details': []};
    expect((await api.quotaDetails())!.total, 8);
    result = {
      'usages': [
        {'date': '2026-01-01', 'used': 2},
      ],
    };
    expect((await api.quotaUsedStatistics()).single.used, 2);
    result = {
      'data': [
        {'type': 'chat', 'created_at': '2026-01-01', 'used': 2},
      ],
    };
    expect(
      (await api.quotaUsedDetails(date: '2026-01-01')).single.type,
      'chat',
    );
    result = {'consume': []};
    expect((await api.paymentProducts()).consume, isEmpty);
    result = {'id': 'payment'};
    expect(await api.createApplePay('sku'), 'payment');
    result = {'success': true};
    expect((await api.queryPaymentStatus('payment')).success, isTrue);
    result = {'status': 'ok'};
    await api.updateApplePay(
      'payment',
      productId: 'sku',
      localVerifyData: null,
      serverVerifyData: null,
      verifyDataSource: null,
    );
    expect(last.method, 'PUT');
    expect(await api.cancelApplePay('payment'), 'ok');
  });
  test('keys, notifications and bounded diagnostics', () async {
    token = 'session';
    result = {'key': 'new'};
    expect(await api.createAPIKey(name: 'Local'), 'new');
    final key = {'id': 1, 'token': 'masked', 'name': 'Local', 'status': 1};
    result = {
      'data': [key],
    };
    expect((await api.userAPIKeys()).single.name, 'Local');
    result = {'data': key};
    expect((await api.userAPIKeyDetail(id: 1)).id, 1);
    result = null;
    await api.deleteAPIKey(id: 1);
    expect(last.method, 'DELETE');
    result = {
      'data': [
        {'id': 3, 'title': '通知', 'content': '正文'},
      ],
      'start_id': 1,
      'last_id': 3,
      'per_page': 10,
    };
    expect(
      (await api.notifications(startId: 1, perPage: 10)).data.single.title,
      '通知',
    );
    expect(last.url.queryParameters, {'start_id': '1', 'per_page': '10'});
    result = {
      'data': {'id': 3, 'title': '公告', 'content': '正文'},
    };
    expect((await api.article(id: 3)).title, '公告');
    result = {
      'data': [
        {'id': 'home', 'content': '活动'},
      ],
    };
    expect(
      (await api.notificationPromotionEvents())['home']!.single.content,
      '活动',
    );
    result = null;
    await api.diagnosisUpload(data: 'prefix${'x' * 5000}');
    expect(last.body, isNot(contains('prefix')));
    expect(last.body, contains('x' * 5000));
  });
  test('session lookup and structured error', () async {
    token = 'one';
    await api.updateUserRealname(realname: '林');
    expect(last.headers['Authorization'], 'Bearer one');
    token = null;
    await api.updateUserAvatar(avatarURL: 'url');
    expect(last.headers['Authorization'], isNull);
    status = 401;
    result = {'error': 'expired'};
    await expectLater(
      api.userInfo(),
      throwsA(
        isA<AideaApiException>()
            .having((e) => e.status, 'status', 401)
            .having((e) => e.message, 'message', 'expired'),
      ),
    );
  });

  test('account discovery, WeChat binding and free allowance', () async {
    result = {'exist': true, 'sign_in_method': 'password'};
    expect((await api.checkPhoneExists('demo@example.org')).exist, isTrue);
    result = {'exist': false, 'token': 'bind'};
    expect((await api.trySignInWithWechat(code: 'demo')).token, 'bind');
    result = null;
    await api.bindWechat(code: 'demo');
    expect(last.url.path, endsWith('/bind-wechat/'));
    final allowance = {'model': 'm', 'left_count': 4, 'max_count': 5};
    result = {
      'data': [allowance],
    };
    expect((await api.userFreeStatistics()).single.leftCount, 4);
    expect((await api.freeChatCounts()).single.maxCount, 5);
    result = allowance;
    expect((await api.userFreeStatisticsForModel(model: 'm')).model, 'm');
  });
  test('payment channels and verification preserve provider fields', () async {
    result = {'params': 'test', 'payment_id': 'p'};
    expect((await api.createOtherPay('sku', source: 'desktop')).paymentId, 'p');
    expect((await api.createWechatPayment(productId: 'sku')).paymentId, 'p');
    result = {
      'payment_id': 'p',
      'customer': 'c',
      'payment_intent': 'i',
      'ephemeral_key': 'e',
      'publishable_key': 'k',
    };
    expect(
      (await api.createStripePaymentSheet(productId: 'sku')).paymentId,
      'p',
    );
    result = {'status': 'ok'};
    expect(await api.otherPayClientConfirm({'product_id': 'sku'}), 'ok');
    expect(
      await api.verifyApplePay(
        'p',
        productId: 'sku',
        purchaseId: null,
        transactionDate: null,
        localVerifyData: null,
        serverVerifyData: null,
        verifyDataSource: null,
        status: 'ok',
      ),
      'ok',
    );
    expect(last.url.path, endsWith('/apple/p/verify'));
  });
}
