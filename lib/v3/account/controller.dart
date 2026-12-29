import 'dart:async';
import 'dart:io' show SocketException;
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
  int? _credentialEpoch;
  int get sessionEpoch => _epoch;
  int _credentialRevision = 0;
  // Only committed identity changes invalidate display credentials. A
  // cancelled or failed sign-in can advance the operation epoch on its own.
  int get credentialRevision => _credentialRevision;
  final _errors = <String>[];
  List<String> get errors => List.unmodifiable(_errors);
  void _record(String message) {
    _errors.insert(
      0,
      '${DateTime.now().toIso8601String().substring(0, 19)} · $message',
    );
    if (_errors.length > 20) _errors.removeLast();
  }

  int _refreshSequence = 0;
  int _identityFailures = 0;
  Timer? _identityRetry;
  UserInfo? user;
  int? _profileEpoch;

  /// The verified profile for the current credential generation.
  int? get verifiedUserId =>
      signedIn && _profileEpoch == _epoch ? user?.user.id : null;
  QuotaResp? quota;
  String? _identityError, _quotaError;
  String? get error => _identityError ?? _quotaError;
  bool get sessionBlocked =>
      !signedIn && _store is MacSecretStore && _store.isBlocked(sessionKey);
  bool get signedIn => _token?.isNotEmpty == true;

  int _advanceEpoch() {
    _identityRetry?.cancel();
    _identityRetry = null;
    _identityFailures = 0;
    return ++_epoch;
  }

  void _installCredential(String? token, int epoch) {
    _token = token;
    _credentialRevision++;
    _credentialEpoch = epoch;
    _profileEpoch = null;
    user = null;
    quota = null;
    _identityError = null;
    _quotaError = null;
  }

  Future<void> restore() async {
    final epoch = _advanceEpoch();
    notifyListeners();
    try {
      final token = await _store.read(sessionKey);
      if (epoch != _epoch) return;
      _installCredential(token, epoch);
      notifyListeners();
      await _refresh(waitForQuota: false);
    } catch (_) {
      if (epoch == _epoch) {
        _identityError = '无法恢复登录，请检查钥匙串';
        _record(_identityError!);
        notifyListeners();
      }
    }
  }

  Future<void> refresh() => _refresh();

  Future<void> _refresh({bool waitForQuota = true}) async {
    final epoch = _epoch;
    if (!signedIn || _credentialEpoch != epoch) return;
    _identityRetry?.cancel();
    _identityRetry = null;
    final sequence = ++_refreshSequence;
    final identity = _refreshIdentity(epoch, sequence);
    final balance = _refreshQuota(epoch, sequence);
    // Startup can authorize the scheduler as soon as identity settles.
    if (waitForQuota) {
      await Future.wait([identity, balance]);
    } else {
      unawaited(balance);
      await identity;
    }
  }

  bool _currentRefresh(int epoch, int sequence) =>
      signedIn &&
      epoch == _epoch &&
      _credentialEpoch == epoch &&
      sequence == _refreshSequence;

  Future<void> _refreshIdentity(int epoch, int sequence) async {
    if (!_currentRefresh(epoch, sequence)) return;
    try {
      final info = await api.userInfo();
      if (!_currentRefresh(epoch, sequence)) return;
      user = info;
      _profileEpoch = epoch;
      _identityFailures = 0;
      _identityError = null;
    } catch (failure) {
      if (!_currentRefresh(epoch, sequence)) return;
      if (failure case AideaApiException(status: 401 || 403)) {
        user = null;
        _profileEpoch = null;
      }
      _identityError = '账户身份刷新失败，请检查网络或重新登录';
      _record(_identityError!);
      if (_isTemporaryIdentityFailure(failure)) {
        final delay = Duration(seconds: min(1 << _identityFailures, 30));
        _identityFailures = min(_identityFailures + 1, 5);
        _identityRetry = Timer(delay, () {
          _identityRetry = null;
          unawaited(_refreshIdentity(epoch, sequence));
        });
      }
    }
    notifyListeners();
  }

  bool _isTemporaryIdentityFailure(Object failure) => switch (failure) {
    SocketException() || TimeoutException() || http.ClientException() => true,
    AideaApiException(:final status) =>
      status == 408 || status == 429 || (status >= 500 && status < 600),
    _ => false,
  };

  Future<void> _refreshQuota(int epoch, int sequence) async {
    if (!_currentRefresh(epoch, sequence)) return;
    try {
      final balance = await api.quotaDetails();
      if (!_currentRefresh(epoch, sequence)) return;
      quota = balance;
      _quotaError = null;
    } catch (_) {
      if (!_currentRefresh(epoch, sequence)) return;
      _quotaError = '额度刷新失败，请检查网络后重试';
      _record(_quotaError!);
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
    final epoch = _advanceEpoch();
    notifyListeners();
    try {
      final result = await request;
      if (epoch != _epoch) return;
      if (result.token.isEmpty) throw const AideaApiException(401, '登录失败');
      // A dismissed login must never replace the previous keychain entry.
      if (beginCommit != null && !beginCommit()) return;
      await _store.write(sessionKey, result.token);
      if (epoch != _epoch) return;
      _installCredential(result.token, epoch);
      notifyListeners();
      await refresh();
    } finally {
      // A failed or dismissed switch leaves the existing token in place.
      // Verify it afresh after the attempt, under the still-current epoch.
      if (epoch == _epoch && _credentialEpoch != epoch && signedIn) {
        _credentialEpoch = epoch;
        unawaited(_refresh(waitForQuota: false));
      }
    }
  }

  Future<void> logout() async {
    _installCredential(null, _advanceEpoch());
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
    _installCredential(null, _advanceEpoch());
    super.dispose();
    _accountApi.status.dispose();
  }
}
