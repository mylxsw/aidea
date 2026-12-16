import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

/// One browser attempt, owned by the editor. The caller probes the returned
/// draft before offering to save it. No credentials are stored here.
class BrowserLogin {
  BrowserLogin({http.Client? client}) : _client = client ?? http.Client();
  final http.Client _client;
  final _code = Completer<String?>();
  HttpServer? _listener;
  static const notion = 'https://mcp.notion.com/mcp';
  static const slack = 'https://mcp.slack.com/mcp';
  // Slack accepts confidential clients only. The deployed broker keeps the
  // registered app secret and exposes /authorize and /token with PKCE.
  static const slackIssuer = String.fromEnvironment('AIDEA_SLACK_OAUTH_ISSUER');
  static const slackClient = String.fromEnvironment(
    'AIDEA_SLACK_OAUTH_CLIENT_ID',
  );
  static bool validBroker(String issuer, String client) {
    final url = Uri.tryParse(issuer);
    return url != null &&
        url.scheme == 'https' &&
        url.host.isNotEmpty &&
        url.userInfo.isEmpty &&
        !url.hasQuery &&
        !url.hasFragment &&
        (url.path.isEmpty || url.path == '/') &&
        client.trim().isNotEmpty;
  }

  static bool get slackConfigured => validBroker(slackIssuer, slackClient);

  String nonce() {
    final rng = Random.secure();
    return base64Url
        .encode(List.generate(32, (_) => rng.nextInt(256)))
        .replaceAll('=', '');
  }

  void cancel() {
    if (!_code.isCompleted) _code.complete(null);
    _listener?.close(force: true);
    _client.close();
  }

  Future<Map<String, dynamic>> post(Uri url, Object body) async {
    final response = await _client
        .post(
          url,
          headers: body is String ? {'Content-Type': 'application/json'} : null,
          body: body,
        )
        .timeout(const Duration(seconds: 15));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError('授权服务拒绝请求，请重新登录');
    }
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  Future<String?> login(
    String resource,
    Future<bool> Function(Uri) launch, {
    String broker = slackIssuer,
    String clientId = slackClient,
  }) async {
    try {
      if (resource != notion && resource != slack) throw StateError('不支持此授权地址');
      if (resource == slack && !validBroker(broker, clientId)) {
        throw StateError('尚未配置 Slack 授权服务，请使用已授权的用户令牌');
      }
      final base = Uri.parse(
        resource == notion ? 'https://mcp.notion.com' : broker,
      );
      final server = _listener = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      final redirect = 'http://127.0.0.1:${server.port}/callback';
      final state = nonce(), verifier = nonce();
      if (resource == notion) {
        final registration = await post(
          base.resolve('/register'),
          jsonEncode({
            'client_name': 'AIdea',
            'redirect_uris': [redirect],
            'token_endpoint_auth_method': 'none',
            'grant_types': ['authorization_code'],
            'response_types': ['code'],
          }),
        );
        clientId = registration['client_id'] as String;
      }
      if (_code.isCompleted) return null;
      server.listen((r) async {
        final params = r.uri.queryParameters;
        final valid =
            r.method == 'GET' &&
            r.uri.path == '/callback' &&
            params['state'] == state &&
            (params['iss'] == null || params['iss'] == base.origin);
        r.response.statusCode = valid ? 200 : 400;
        r.response.headers.contentType = ContentType.text;
        r.response.write(valid ? '请返回 AIdea 查看授权结果。' : 'Invalid callback');
        await r.response.close();
        if (valid && !_code.isCompleted) {
          _code.complete(params.containsKey('error') ? null : params['code']);
        }
      });
      final common = {
        'client_id': clientId,
        'redirect_uri': redirect,
        'resource': resource,
      };
      final url = base
          .resolve('/authorize')
          .replace(
            queryParameters: {
              ...common,
              'response_type': 'code',
              'state': state,
              'code_challenge_method': 'S256',
              'code_challenge': base64Url
                  .encode(sha256.convert(ascii.encode(verifier)).bytes)
                  .replaceAll('=', ''),
            },
          );
      if (!await launch(url)) throw StateError('无法打开默认浏览器');
      final code = await _code.future.timeout(const Duration(minutes: 3));
      if (code == null || code.isEmpty) return null;
      final result = await post(base.resolve('/token'), {
        ...common,
        'grant_type': 'authorization_code',
        'code': code,
        'code_verifier': verifier,
      });
      final token = result['access_token'];
      if (token is! String || token.isEmpty) throw StateError('授权未完成，请重试');
      return token;
    } finally {
      cancel();
    }
  }
}
