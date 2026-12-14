import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;

import 'package:http/http.dart' as http;

import 'keys.dart';
import 'notification.dart';
import 'page.dart';
import 'payment.dart';
import 'quota.dart';
import 'responses.dart';
import 'user.dart';

class AideaApiException implements Exception {
  const AideaApiException(this.status, this.message);
  final int status;
  final String message;
}

typedef AideaGlobalAlert = ({
  String id,
  String type,
  List<String> pages,
  String? message,
});

class _Alerts {
  _Alerts(this.onAlert);
  final void Function(AideaGlobalAlert)? onAlert;
  String? lastId;

  void accept(Map<String, String> headers) {
    final id = headers['aidea-global-alert-id'];
    if (onAlert == null || id == null || id.isEmpty || id == lastId) return;
    final encoded = headers['aidea-global-alert-msg'];
    String? message;
    if (encoded != null) {
      try {
        message = utf8.decode(base64Decode(encoded));
      } on FormatException {
        // Invalid optional metadata must not discard the account response.
        return;
      }
    }
    lastId = id;
    try {
      onAlert!((
        id: id,
        type: headers['aidea-global-alert-type'] ?? 'info',
        pages: (headers['aidea-global-alert-pages'] ?? '')
            .split(',')
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toList(),
        message: message,
      ));
    } catch (_) {
      developer.log("Global alert handler failed", name: "aidea.account");
    }
  }
}

/// The caller owns the HTTP client and supplies only the current AIdea session.
/// Responses are never cached across users or written to disk.
class AideaAccountApi {
  AideaAccountApi(
    this.client,
    this.base, {
    required this.sessionToken,
    required this.version,
    this.platform = 'macos',
    this.platformVersion = '',
    this.language = 'zh',
    this.timeout = const Duration(seconds: 10),
    void Function(AideaGlobalAlert)? onAlert,
  }) : _alerts = _Alerts(onAlert),
       _cancel = null;

  AideaAccountApi._scoped(AideaAccountApi parent, this.timeout, this._cancel)
    : client = parent.client,
      base = parent.base,
      sessionToken = parent.sessionToken,
      version = parent.version,
      platform = parent.platform,
      platformVersion = parent.platformVersion,
      language = parent.language,
      _alerts = parent._alerts;

  /// Complete [cancel] normally to cancel this operation. Other calls on the
  /// original API keep their own deadlines and the same host-owned client.
  AideaAccountApi forRequest({Duration? timeout, Future<void>? cancel}) =>
      AideaAccountApi._scoped(this, timeout ?? this.timeout, cancel);

  final Duration timeout;
  final Future<void>? _cancel;
  final _Alerts _alerts;

  String get _paymentSource => switch (platform.toLowerCase()) {
    'macos' || 'windows' || 'linux' || 'pc' => 'pc',
    'web' => 'web',
    _ => 'app',
  };

  final http.Client client;
  final Uri base;
  final String? Function() sessionToken;
  final String version, platform, platformVersion, language;

  Map<String, String> _fields(Map<String, dynamic>? data) => {
    for (final e in (data ?? {}).entries)
      if (e.value != null) e.key: e.value.toString(),
  };

  Future<T> _request<T>(
    String method,
    String path,
    T Function(Map<String, dynamic>) parse, {
    Map<String, dynamic>? queryParameters,
    Map<String, dynamic>? formData,
  }) => _decode(
    method,
    path,
    (decoded) {
      if (decoded is! Map<String, dynamic>) throw const FormatException();
      return parse(decoded);
    },
    queryParameters: queryParameters,
    formData: formData,
  );

  Future<T> _decode<T>(
    String method,
    String path,
    T Function(dynamic) parse, {
    Map<String, dynamic>? queryParameters,
    Map<String, dynamic>? formData,
  }) async {
    final uri = base.replace(
      path: base.path.replaceFirst(RegExp(r'/$'), '') + path,
      queryParameters: queryParameters == null
          ? null
          : _fields(queryParameters),
    );
    final token = sessionToken();
    final abort = Completer<void>();
    final http.BaseRequest request = formData == null
        ? http.AbortableRequest(method, uri, abortTrigger: abort.future)
        : (http.AbortableMultipartRequest(
            method,
            uri,
            abortTrigger: abort.future,
          )..fields.addAll(_fields(formData)));
    request
      ..followRedirects = false
      ..headers.addAll({
        'X-CLIENT-VERSION': version,
        'X-PLATFORM': platform,
        'X-PLATFORM-VERSION': platformVersion,
        'X-LANGUAGE': language,
        if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
      });

    // Signal the transport even during body streaming. Also bound the wait
    // for custom clients that do not implement Abortable.
    final cancel = _cancel;
    final pending = client.send(request).then(http.Response.fromStream);
    final response =
        await Future.any<http.Response>([
          pending,
          if (cancel != null)
            cancel.then<http.Response>((_) {
              if (!abort.isCompleted) abort.complete();
              throw http.RequestAbortedException(uri);
            }),
        ]).timeout(
          timeout,
          onTimeout: () {
            if (!abort.isCompleted) abort.complete();
            throw TimeoutException('AIdea request timed out', timeout);
          },
        );
    final body = utf8.decode(response.bodyBytes, allowMalformed: true);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      String message = 'HTTP ${response.statusCode}';
      try {
        final data = jsonDecode(body);
        if (data is Map && data['error'] is String) {
          message = data['error'];
          for (final secret in [token, ..._fields(formData).values]) {
            if (secret != null && secret.isNotEmpty) {
              message = message.replaceAll(secret, '[redacted]');
            }
          }
        }
      } on FormatException {
        /* Non-JSON gateway response. */
      }
      throw AideaApiException(response.statusCode, message);
    }
    _alerts.accept(response.headers);
    try {
      final decoded = body.isEmpty ? null : jsonDecode(body);
      return parse(decoded);
    } on FormatException {
      throw AideaApiException(response.statusCode, '服务端响应格式错误');
    } on TypeError {
      throw AideaApiException(response.statusCode, '服务端响应字段类型错误');
    }
  }

  static List<Map<String, dynamic>> _items(
    dynamic response, [
    String key = 'data',
  ]) {
    final items = response is Map ? response[key] : null;
    if (items is! List || items.any((e) => e is! Map<String, dynamic>)) {
      throw const AideaApiException(200, '列表数据暂不可用');
    }
    return items.cast<Map<String, dynamic>>();
  }

  /// 用户配额详情
  Future<QuotaResp?> quotaDetails() async {
    return _request(
      'GET',
      '/v1/users/quota',
      (resp) => QuotaResp.fromJson(resp),
    );
  }

  /// 用户信息
  Future<UserInfo?> userInfo() async {
    return _request(
      'GET',
      '/v1/users/current',
      (resp) => UserInfo.fromJson(resp),
    );
  }

  /// 检查手机号是否存在
  Future<UserExistenceResp> checkPhoneExists(String username) async {
    return _request(
      'POST',
      '/v1/auth/2in1/check',
      (resp) => UserExistenceResp.fromJson(resp),
      formData: {'username': username},
    );
  }

  /// 手机登录或者注册账号
  Future<SignInResp> signInOrUp({
    required String username,
    required String verifyCodeId,
    required String verifyCode,
    String? inviteCode,
    String? wechatBindToken,
  }) async {
    return _request(
      'POST',
      '/v1/auth/2in1/sign-inup',
      (resp) => SignInResp.fromJson(resp),
      formData: {
        'username': username,
        'verify_code_id': verifyCodeId,
        'verify_code': verifyCode,
        'invite_code': inviteCode,
        'wechat_bind_token': wechatBindToken,
      },
    );
  }

  /// 使用密码登录
  Future<SignInResp> signInWithPassword(
    String username,
    String password, {
    String? wechatBindToken,
  }) async {
    return _request(
      'POST',
      '/v1/auth/sign-in',
      (resp) => SignInResp.fromJson(resp),
      formData: {
        'username': username,
        'password': password,
        'wechat_bind_token': wechatBindToken,
      },
    );
  }

  /// 使用 Apple 账号登录
  Future<SignInResp> signInWithApple({
    required String userIdentifier,
    String? givenName,
    String? familyName,
    String? email,
    String? authorizationCode,
    String? identityToken,
    String? wechatBindToken,
  }) async {
    return _request(
      'POST',
      '/v1/auth/sign-in-apple/',
      (resp) => SignInResp.fromJson(resp),
      formData: {
        'user_identifier': userIdentifier,
        'given_name': givenName,
        'family_name': familyName,
        'email': email,
        'authorization_code': authorizationCode,
        'identity_token': identityToken,
        'is_ios': platform == 'ios' || platform == 'macos',
        'wechat_bind_token': wechatBindToken,
      },
    );
  }

  /// 尝试使用 微信账号登录
  Future<TrySignInResp> trySignInWithWechat({required String code}) async {
    return _request(
      'POST',
      '/v1/auth/sign-in-wechat/try',
      (resp) => TrySignInResp.fromJson(resp),
      formData: {'code': code},
    );
  }

  /// 使用 微信账号登录
  Future<SignInResp> signInWithWechat({required String token}) async {
    return _request(
      'POST',
      '/v1/auth/sign-in-wechat/',
      (resp) => SignInResp.fromJson(resp),
      formData: {'token': token},
    );
  }

  /// 绑定微信账号
  Future<void> bindWechat({required String code}) async {
    return _decode(
      'POST',
      '/v1/auth/bind-wechat/',
      (resp) {},
      formData: {'code': code},
    );
  }

  Future<List<Model>> models() async {
    return _decode('GET', '/v2/models', (resp) {
      if (resp is! List) throw const FormatException();
      var models = <Model>[];
      for (var model in resp) {
        models.add(Model.fromJson(model));
      }

      return models;
    });
  }

  Future<String> sendResetPasswordCodeForSignedUser() async {
    return _request(
      'POST',
      '/v1/users/reset-password/sms-code',
      (resp) => resp['id'],
    );
  }

  /// 用户重置密码
  Future<void> resetPasswordByCodeSignedUser({
    required String password,
    required String verifyCodeId,
    required String verifyCode,
  }) async {
    return _decode(
      'POST',
      '/v1/users/reset-password',
      (resp) {},
      formData: {
        'password': password,
        'verify_code_id': verifyCodeId,
        'verify_code': verifyCode,
      },
    );
  }

  /// 使用邮箱验证码重置密码
  Future<void> resetPasswordByCode({
    required String username,
    required String password,
    required String verifyCodeId,
    required String verifyCode,
  }) async {
    return _decode(
      'POST',
      '/v1/auth/reset-password',
      (resp) {},
      formData: {
        'username': username,
        'password': password,
        'verify_code_id': verifyCodeId,
        'verify_code': verifyCode,
      },
    );
  }

  /// 发送找回密码验证码
  Future<String> sendResetPasswordCode(
    String username, {
    required String verifyType,
  }) async {
    return _request(
      'POST',
      '/v1/auth/reset-password/$verifyType-code',
      (resp) => resp['id'],
      formData: {'username': username},
    );
  }

  /// 发送注册或者登录短信验证码
  Future<String> sendSigninOrSignupVerifyCode(
    String username, {
    required String verifyType,
    required bool isSignup,
  }) {
    if (isSignup) {
      return sendSignupVerifyCode(username, verifyType: verifyType);
    }

    return sendSigninVerifyCode(username, verifyType: verifyType);
  }

  /// 发送登录验证码
  Future<String> sendSigninVerifyCode(
    String username, {
    required String verifyType,
  }) async {
    return _request(
      'POST',
      '/v1/auth/sign-in/$verifyType-code',
      (resp) => resp['id'],
      formData: {'username': username},
    );
  }

  /// 发送注册验证码
  Future<String> sendSignupVerifyCode(
    String username, {
    required String verifyType,
  }) async {
    return _request(
      'POST',
      '/v1/auth/sign-up/$verifyType-code',
      (resp) => resp['id'],
      formData: {'username': username},
    );
  }

  /// 发送绑定手机号码验证码
  Future<String> sendBindPhoneCode(String username) async {
    return _request(
      'POST',
      '/v1/auth/bind-phone/sms-code',
      (resp) => resp['id'],
      formData: {'username': username},
    );
  }

  /// 绑定手机号
  Future<SignInResp> bindPhone({
    required String username,
    required String verifyCodeId,
    required String verifyCode,
    String? inviteCode,
  }) async {
    return _request(
      'POST',
      '/v1/auth/bind-phone',
      (resp) => SignInResp.fromJson(resp),
      formData: {
        'username': username,
        'verify_code_id': verifyCodeId,
        'verify_code': verifyCode,
        'invite_code': inviteCode,
      },
    );
  }

  /// 注册账号
  Future<SignInResp> signupWithPassword({
    required String username,
    required String password,
    required String verifyCodeId,
    required String verifyCode,
    String? inviteCode,
  }) async {
    return _request(
      'POST',
      '/v1/auth/sign-up',
      (resp) => SignInResp.fromJson(resp),
      formData: {
        'username': username,
        'password': password,
        'verify_code_id': verifyCodeId,
        'verify_code': verifyCode,
        'invite_code': inviteCode,
      },
    );
  }

  /// 发送账号销毁手机验证码
  Future<String> sendDestroyAccountSMSCode() async {
    return _request('POST', '/v1/users/destroy/sms-code', (resp) => resp['id']);
  }

  /// 账号销毁
  Future<void> destroyAccount({
    required String verifyCodeId,
    required String verifyCode,
  }) async {
    return _decode(
      'DELETE',
      '/v1/users/destroy',
      (resp) {},
      formData: {'verify_code_id': verifyCodeId, 'verify_code': verifyCode},
    );
  }

  Future<PaymentProducts> paymentProducts() async {
    return _request(
      'GET',
      '/v1/payment/products',
      (resp) => PaymentProducts.fromJson(resp),
    );
  }

  /// 发起 Apple Pay
  Future<String> createApplePay(String productId) async {
    return _request(
      'POST',
      '/v1/payment/apple',
      (resp) => resp['id'],
      formData: {'product_id': productId},
    );
  }

  /// 发起支付
  Future<OtherPayCreatedReponse> createOtherPay(
    String productId, {
    required String source,
  }) async {
    return _request(
      'POST',
      '/v1/payment/others',
      (resp) => OtherPayCreatedReponse.fromJson(resp),
      formData: {'product_id': productId, 'source': source},
    );
  }

  /// 其它支付客户端确认
  Future<String> otherPayClientConfirm(Map<String, dynamic> params) async {
    return _request(
      'POST',
      '/v1/payment/others/client-confirm',
      (resp) => resp['status'],
      formData: params,
    );
  }

  /// 查询支付状态
  Future<PaymentStatus> queryPaymentStatus(String paymentId) async {
    return _request(
      'GET',
      '/v1/payment/status/$paymentId',
      (resp) => PaymentStatus.fromJson(resp),
    );
  }

  /// 更新 Apple Pay 支付信息
  Future<String> updateApplePay(
    String paymentId, {
    required String productId,
    required String? localVerifyData,
    required String? serverVerifyData,
    required String? verifyDataSource,
  }) async {
    return _request(
      'PUT',
      '/v1/payment/apple/$paymentId',
      (resp) => resp['status'],
      formData: {
        'product_id': productId,
        'local_verify_data': localVerifyData,
        'server_verify_data': serverVerifyData,
        'verify_data_source': verifyDataSource,
      },
    );
  }

  /// 验证 Apple Pay 支付结果
  Future<String> verifyApplePay(
    String paymentId, {
    required String productId,
    required String? purchaseId,
    required String? transactionDate,
    required String? localVerifyData,
    required String? serverVerifyData,
    required String? verifyDataSource,
    required String status,
  }) async {
    return _request(
      'POST',
      '/v1/payment/apple/$paymentId/verify',
      (resp) => resp['status'],
      formData: {
        'product_id': productId,
        'purchase_id': purchaseId,
        'transaction_date': transactionDate,
        'local_verify_data': localVerifyData,
        'server_verify_data': serverVerifyData,
        'verify_data_source': verifyDataSource,
        'status': status,
      },
    );
  }

  /// 取消 Apple Pay
  Future<String> cancelApplePay(String paymentId, {String? reason}) async {
    return _request(
      'DELETE',
      '/v1/payment/apple/$paymentId',
      (resp) => resp['status'],
      formData: {'reason': reason},
    );
  }

  Future<List<QuotaUsageInDay>> quotaUsedStatistics() async {
    return _request('GET', '/v1/users/quota/usage-stat', (resp) {
      var res = <QuotaUsageInDay>[];
      for (final item in _items(resp, 'usages')) {
        res.add(QuotaUsageInDay.fromJson(item));
      }

      return res;
    });
  }

  /// 获取用户智慧果消耗历史记录详情
  Future<List<QuotaUsageDetailInDay>> quotaUsedDetails({
    required String date,
  }) async {
    return _request('GET', '/v1/users/quota/usage-stat/$date', (resp) {
      var res = <QuotaUsageDetailInDay>[];
      for (final item in _items(resp)) {
        res.add(QuotaUsageDetailInDay.fromJson(item));
      }

      return res;
    });
  }

  Future<void> diagnosisUpload({required String data}) async {
    // data 从尾部开始截取 5000 个字符
    if (data.length > 5000) {
      data = data.substring(data.length - 5000);
    }

    return _decode(
      'POST',
      '/v1/diagnosis/upload',
      formData: {'data': data},
      (resp) {},
    );
  }

  Future<void> updateUserAvatar({required String avatarURL}) async {
    return _decode(
      'POST',
      '/v1/users/current/avatar',
      (resp) {},
      formData: {'avatar_url': avatarURL},
    );
  }

  /// 更新用户昵称
  Future<void> updateUserRealname({required String realname}) async {
    return _decode(
      'POST',
      '/v1/users/current/realname',
      (resp) {},
      formData: {'realname': realname},
    );
  }

  Future<List<FreeModelCount>> userFreeStatistics() =>
      _freeCounts('/v1/users/stat/free-chat-counts');

  Future<List<FreeModelCount>> freeChatCounts() =>
      _freeCounts('/public/info/free-chat-counts');

  Future<List<FreeModelCount>> _freeCounts(String path) => _request(
    'GET',
    path,
    (resp) => _items(resp).map(FreeModelCount.fromJson).toList(),
  );

  /// 用户免费聊天次数统计(单个模型)
  Future<FreeModelCount> userFreeStatisticsForModel({
    required String model,
  }) async {
    return _request(
      'GET',
      '/v1/users/stat/free-chat-counts/${Uri.encodeComponent(model)}',
      (resp) => FreeModelCount.fromJson(resp),
    );
  }

  Future<List<UserAPIKey>> userAPIKeys() async {
    return _request('GET', '/v1/api-keys', (data) {
      return _items(data).map((e) => UserAPIKey.fromJson(e)).toList();
    });
  }

  /// 查询指定 API Key
  Future<UserAPIKey> userAPIKeyDetail({required int id}) async {
    return _request('GET', '/v1/api-keys/$id', (data) {
      return UserAPIKey.fromJson(data['data']);
    });
  }

  /// 创建 API Key
  Future<String> createAPIKey({required String name}) async {
    return _request(
      'POST',
      '/v1/api-keys',
      (data) => data['key'],
      formData: {'name': name},
    );
  }

  /// 删除 API Key
  Future<void> deleteAPIKey({required int id}) async {
    return _decode('DELETE', '/v1/api-keys/$id', (data) {});
  }

  /// 消息通知列表
  Future<OffsetPageData<NotifyMessage>> notifications({
    int startId = 0,
    int? perPage = 20,
  }) async {
    return _request('GET', '/v1/notifications', (resp) {
      var res = <NotifyMessage>[];
      for (final item in _items(resp)) {
        res.add(NotifyMessage.fromJson(item));
      }

      return OffsetPageData(
        data: res,
        lastId: resp['last_id'],
        startId: resp['start_id'],
        perPage: resp['per_page'],
      );
    }, queryParameters: {'start_id': startId, 'per_page': perPage});
  }

  Future<StripePaymentCreatedResponse> createStripePaymentSheet({
    required String productId,
    String? source,
  }) async {
    return _request('POST', '/v1/payment/stripe/payment-sheet', (resp) {
      return StripePaymentCreatedResponse.fromJson(resp);
    }, formData: {'product_id': productId, 'source': source ?? _paymentSource});
  }

  /// 发起微信支付
  Future<WechatPaymentCreatedResponse> createWechatPayment({
    required String productId,
    String? source,
  }) async {
    return _request('POST', '/v1/payment/wechatpay/', (resp) {
      return WechatPaymentCreatedResponse.fromJson(resp);
    }, formData: {'product_id': productId, 'source': source ?? _paymentSource});
  }

  Future<Article> article({required int id}) => _request(
    'GET',
    '/v1/articles/$id',
    (data) => Article.fromJson(data['data']),
  );

  Future<Map<String, List<PromotionEvent>>> notificationPromotionEvents() =>
      _request('GET', '/v1/notifications/promotions', (data) {
        final result = <String, List<PromotionEvent>>{};
        for (final item in _items(data)) {
          (result[item['id']] ??= []).add(PromotionEvent.fromJson(item));
        }
        return result;
      });
}
