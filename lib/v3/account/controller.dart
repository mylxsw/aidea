import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../security/secret_store.dart';
import 'api.dart';
import 'notification.dart';
import 'page.dart';
import 'payment.dart';
import 'quota.dart';
import 'responses.dart';
import 'user.dart';

enum AccountIdentityStatus {
  signedOut,
  checking,
  unconfirmed,
  expired,
  confirmed,
}

/// Tracks user info independently of quota, including automatic profile retries.
class _IdentityAccountApi extends AideaAccountApi {
  _IdentityAccountApi(
    super.client,
    super.base, {
    required super.sessionToken,
    required super.version,
    super.onAlert,
    required this.epoch,
    required this.onCredentialRejected,
  });

  final int Function() epoch;
  final VoidCallback onCredentialRejected;
  final status = ValueNotifier(AccountIdentityStatus.checking);
  int? _requestEpoch;
  Future<UserInfo>? _request;

  AccountIdentityStatus get identityStatus =>
      _requestEpoch == epoch() ? status.value : AccountIdentityStatus.checking;

  @override
  Future<UserInfo> userInfo() {
    final generation = epoch();
    final pending = _request;
    if (_requestEpoch == generation && pending != null) return pending;
    _requestEpoch = generation;
    final request = _fetchIdentity(generation);
    _request = request;
    status.value = AccountIdentityStatus.checking;
    return request;
  }

  Future<UserInfo> _fetchIdentity(int generation) async {
    try {
      final info = await super.userInfo();
      if (info == null || info.user.id <= 0) {
        throw const AideaApiException(200, '账户身份无效');
      }
      if (generation == epoch()) {
        status.value = AccountIdentityStatus.confirmed;
      }
      return info;
    } catch (error) {
      if (generation == epoch()) {
        if (error case AideaApiException(status: 401 || 403)) {
          onCredentialRejected();
          status.value = AccountIdentityStatus.expired;
        } else {
          status.value = AccountIdentityStatus.unconfirmed;
        }
      }
      rethrow;
    } finally {
      if (generation == epoch()) _request = null;
    }
  }
}

class AccountController extends ChangeNotifier {
  AccountController(
    this._store,
    http.Client client,
    Uri base, {
    required String version,
    void Function(AideaGlobalAlert)? onAlert,
  }) {
    _accountApi = _IdentityAccountApi(
      client,
      base,
      sessionToken: () => _token,
      version: version,
      onAlert: onAlert,
      epoch: () => _epoch,
      onCredentialRejected: () => user = null,
    );
  }

  AccountIdentityStatus get identityStatus =>
      signedIn ? _accountApi.identityStatus : AccountIdentityStatus.signedOut;

  Listenable get identityChanges => _accountApi.status;

  Future<void> retryIdentity() async {
    if (identityStatus == AccountIdentityStatus.unconfirmed) await refresh();
  }

  static const sessionKey = 'account.session';
  final SecretStore _store;
  late final _IdentityAccountApi _accountApi;
  AideaAccountApi get api => _accountApi;
  String? _token;
  int _epoch = 0;
  int get sessionEpoch => _epoch;
  int _credentialRevision = 0;
  // Only committed identity changes invalidate display credentials. A
  // cancelled or failed sign-in can advance the operation epoch on its own.
  int get credentialRevision => _credentialRevision;
  final _errors = <String>[];
  List<String> get errors => List.unmodifiable(_errors);
  void _record(String message) {
    error = message;
    _errors.insert(
      0,
      '${DateTime.now().toIso8601String().substring(0, 19)} · $message',
    );
    if (_errors.length > 20) _errors.removeLast();
  }

  int _refreshSequence = 0;
  int? _profileEpoch;
  UserInfo? user;
  int? get verifiedUserId =>
      signedIn && _profileEpoch == _epoch ? user?.user.id : null;
  QuotaResp? quota;
  String? error;
  bool get signedIn => _token?.isNotEmpty == true;
  Future<void> restore() async {
    final epoch = ++_epoch;
    try {
      final token = await _store.read(sessionKey);
      if (epoch != _epoch) return;
      _token = token;
      _credentialRevision++;
      error = null;
      notifyListeners();
      if (signedIn) await refresh();
    } catch (_) {
      if (epoch == _epoch) {
        _record('无法恢复登录，请检查钥匙串');
        notifyListeners();
      }
    }
  }

  Future<void> refresh() async {
    if (!signedIn) return;
    final epoch = _epoch;
    final sequence = ++_refreshSequence;
    bool stale() => epoch != _epoch || sequence != _refreshSequence;
    try {
      final (info, balance) = await (api.userInfo(), api.quotaDetails()).wait;
      if (stale()) return;
      user = info;
      _profileEpoch = epoch;
      quota = balance;
      error = null;
    } catch (_) {
      if (stale()) return;
      _record('账户信息刷新失败，请检查网络或重新登录');
    }
    notifyListeners();
  }

  Future<void> login(
    String username,
    String password, {
    bool Function()? beginCommit,
  }) => authenticate(
    api.signInWithPassword(username, password),
    beginCommit: beginCommit,
  );
  Future<String> sendCode(
    String username, {
    required String verifyType,
    required bool signup,
  }) => api.sendSigninOrSignupVerifyCode(
    username,
    verifyType: verifyType,
    isSignup: signup,
  );
  Future<void> verify(
    String username,
    String id,
    String code, {
    String? inviteCode,
    bool Function()? beginCommit,
  }) => authenticate(
    api.signInOrUp(
      username: username,
      verifyCodeId: id,
      verifyCode: code,
      inviteCode: inviteCode,
    ),
    beginCommit: beginCommit,
  );
  Future<void> authenticate(
    Future<SignInResp> request, {
    bool Function()? beginCommit,
  }) async {
    final epoch = ++_epoch;
    final result = await request;
    if (epoch != _epoch) return;
    if (result.token.isEmpty) throw const AideaApiException(401, '登录失败');
    // A dismissed login must never replace the previous keychain entry.
    if (beginCommit != null && !beginCommit()) return;
    await _store.write(sessionKey, result.token);
    if (epoch != _epoch) return;
    _token = result.token;
    _credentialRevision++;
    user = null;
    quota = null;
    error = null;
    notifyListeners();
    await refresh();
  }

  Future<void> logout() async {
    _epoch++;
    _token = null;
    _credentialRevision++;
    user = null;
    quota = null;
    error = null;
    if (_store case final MacSecretStore store) store.clear();
    final deletion = _store.delete(sessionKey);
    notifyListeners();
    await deletion;
  }

  Future<List<QuotaUsageInDay>> usage() => api.quotaUsedStatistics();
  // V2 returns a whole day. Page the snapshot locally.
  Future<List<QuotaUsageDetailInDay>> details(
    String date, {
    int offset = 0,
    int limit = 20,
  }) async {
    if (offset < 0 || limit < 1) throw RangeError('分页参数错误');
    final items = await api.quotaUsedDetails(date: date);
    return items.sublist(
      min(items.length, offset),
      min(items.length, offset + limit),
    );
  }

  Future<PaymentProducts> products() => api.paymentProducts();
  Future<OtherPayCreatedReponse> order(String id) =>
      api.createOtherPay(id, source: 'pc');
  Future<PaymentStatus> payment(String id) => api.queryPaymentStatus(id);
  Future<OffsetPageData<NotifyMessage>> notifications({
    int startId = 0,
    int perPage = 20,
  }) => api.notifications(startId: startId, perPage: perPage);
  @override
  void dispose() {
    _epoch++;
    _token = null;
    super.dispose();
    _accountApi.status.dispose();
  }
}
