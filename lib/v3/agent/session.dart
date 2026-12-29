import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_agent_harness/harness.dart';
import 'package:flutter_agent_harness/transcript.dart' show isReplyEdit;
import 'package:flutter_agent_harness/questions.dart' show questions, wallClock;
import 'package:flutter_agent_harness/session.dart' show Session;
import '../capabilities/config.dart' show ApprovalMode;
import '../capabilities/service.dart';
import '../models/config.dart';
import '../models/router.dart';
import '../security/secret_store.dart';
import '../settings/store.dart';
import 'projection.dart';
import 'script_execution.dart';
import 'reply_redaction.dart';
import 'reply_text_filter.dart';
import 'retry.dart';
import 'session_lock.dart';
import 'stopped_reply.dart';

enum Decision { once, session, deny }

enum FailureStage { beforeSubmit, failedTurn }

typedef FailedRequest = ({String requestId, String text, FailureStage stage});

typedef BlockedReply = ({
  ReplyHistoryEdit edit,
  String slot,
  bool adoptModel,
  StateError cause,
  String binding,
  bool mcp,
});

enum ReplyHistoryAction { regenerate, delete, undo }

typedef ReplyHistoryRevision = ({String workspace, int sequence});

class ReplyHistoryEdit {
  const ReplyHistoryEdit.regenerate({
    required this.operationId,
    required this.expected,
    required String runId,
    required ModelDescriptor this.model,
    this.expectedBinding,
  }) : action = ReplyHistoryAction.regenerate,
       target = runId;

  const ReplyHistoryEdit.delete({
    required this.operationId,
    required this.expected,
    required String runId,
  }) : action = ReplyHistoryAction.delete,
       target = runId,
       expectedBinding = null,
       model = null;

  const ReplyHistoryEdit.undo({
    required this.operationId,
    required this.expected,
    required String deletedOperationId,
  }) : action = ReplyHistoryAction.undo,
       target = deletedOperationId,
       expectedBinding = null,
       model = null;

  final ReplyHistoryAction action;
  final String operationId, target;
  final String? expectedBinding;
  final ReplyHistoryRevision expected;
  final ModelDescriptor? model;

  // The app uses the Harness model tag to correlate the reply commit with
  // the route prepared in its own index.
  String get modelBinding =>
      jsonEncode([model!.provider, model!.id, operationId]);
}

typedef VisibleReply = ({String body, int? version});

typedef SessionRoute = (ModelDescriptor, ThinkingLevel);

typedef _Checkpoint = ({String runId, int sequence, String? questionId});

/// One in-memory retry for an existing receipt or checkpoint. Never turn
/// a paused answer or an account-owned stop into a new user prompt.
class TurnRecovery {
  TurnRecovery._(
    this._owner,
    this._pause,
    this._stop,
    this._text,
    this._answer,
  );
  final String _owner;
  final _Checkpoint? _pause;
  final String? _stop;
  final String _text;
  final QuestionAnswer? _answer;
  bool get paused => _pause != null;
}

typedef _StopAccount = ({int epoch, String owner});

typedef ReplyHistoryCommit = ({Transcript history, String? deleteOperationId});

/// Implemented by the durable history API. Return its committed, replayable
/// transcript, or null if no operation committed. The writer owns the sequence
/// comparison, idempotency, cancellation and tools-disabled regeneration.
abstract interface class ReplyHistoryWriter {
  Future<Transcript> read(DurableSession session);

  Future<ReplyHistoryCommit?> apply(
    DurableSession session,
    ReplyHistoryEdit edit, {
    required Cancellation cancel,
    ModelClient? client,
  });
}

class QuestionAnswer {
  const QuestionAnswer.text(String value)
    : text = value,
      choices = null,
      decline = false;
  QuestionAnswer.choices(List<String> ids)
    : choices = List.unmodifiable(ids),
      text = null,
      decline = false;
  const QuestionAnswer.decline() : decline = true, text = null, choices = null;
  final String? text;
  final List<String>? choices;
  final bool decline;
}

class Approval {
  Approval(Json proposal) : proposal = freezeEvent(proposal);
  final Json proposal;
  bool get supportsSession =>
      (proposal['offers'] as List?)?.contains('session') ?? false;
  final _answer = Completer<bool>();
  bool _session = false;
}

class AgentSession extends ChangeNotifier {
  AgentSession(
    Directory dir,
    SessionStore store,
    Directory workspace,
    this.router,
    this.capabilities, {
    Directory? lockDirectory,
    this.currentWorkspace,
    this.currentRoute,
    this.replyContext,
    this.onReplyRoutesRecorded,
    this.onReplyHistoryObserved,
    this.scheduleCreation,
  }) : _workspace = workspace,
       _directory = (lockDirectory ?? dir).resolveSymbolicLinksSync() {
    _session = _openJournal(dir, store, workspace);
    replyContext?.addListener(_invalidateDisplay);
  }

  // The CLI session opens an input socket and invokes /bin/chmod. Mobile
  // receives all input in process. Keep the file journal, workspace binding,
  // effect checks and redaction, without the desktop control endpoint.
  DurableSession _openJournal(
    Directory dir,
    SessionStore store,
    Directory root,
  ) {
    if (!capabilities.mobile) {
      return DurableSession(dir, store: store, redactJournal: _redact);
    }
    return DurableSession.stored(
      FileSessionRepository(dir),
      suppliedWorkspace: root,
      redactJournal: _redact,
    );
  }

  Directory get _journalDirectory {
    return (_session.repository as FileSessionRepository).directory;
  }

  late DurableSession _session;
  final String Function()? currentWorkspace;
  final SessionRoute Function()? currentRoute;
  final ValueListenable<int>? replyContext;
  final VoidCallback? onReplyRoutesRecorded;
  final void Function(String workspace, Transcript history)?
  onReplyHistoryObserved;
  final Tool? Function(Directory journal, String workspace)? scheduleCreation;
  bool _switching = false;
  final String _directory;

  final _operations = <Cancellation, Completer<void>>{};
  Future<T> _exclusive<T>(
    Future<T> Function(AtomicJson) action, {
    Cancellation? waiting,
    String? expectedWorkspace,
  }) async {
    if (_closed) throw StateError('会话已关闭');
    final token = waiting ?? Cancellation();
    final done = _operations[token] = Completer<void>();
    try {
      return await SessionLock.run(_directory, () async {
        if (currentWorkspace != null &&
            currentWorkspace!() != (expectedWorkspace ?? workspace.path)) {
          throw StateError('工作区已在其他窗口更改，请重新打开对话');
        }
        final marker = AtomicJson(File('${_journalDirectory.path}/retry.json'));
        try {
          return await action(marker);
        } finally {
          await marker.close();
        }
      }, waiting: token);
    } finally {
      _operations.remove(token);
      done.complete();
      if (identical(_queued, token)) {
        _queued = null;
        if (!_closed) notifyListeners();
      }
    }
  }

  // Snapshot the visible checkpoint before enqueueing. A run may pause
  // repeatedly, even for successive questions with identical text.
  _Checkpoint? _pause;
  Timer? _expiry;
  Json? _question;
  final _choices = <String>{};
  Set<String> get choices => Set.unmodifiable(_choices);
  void toggleChoice(String questionId, String id) {
    final q = pendingQuestion;
    if (q == null || q['questionId'] != questionId || busy) return;
    if (!_choices.remove(id)) {
      if (q['multiSelect'] != true) _choices.clear();
      _choices.add(id);
    }
    notifyListeners();
  }

  Json? get pendingQuestion {
    final q = _question;
    final until = DateTime.tryParse(q?['expiresAt'] ?? '');
    return until != null && !until.isAfter(wallClock()) ? null : q;
  }

  String? _approvalRun;
  String? get pausedApprovalRun => _approvalRun;

  Future<void> cancelApproval(String runId) async {
    if (busy || _approvalRun != runId) throw StateError('待审批任务已变更');
    await cancelAsync();
  }

  bool _effectNeedsReview = false;
  bool get effectNeedsReview => _effectNeedsReview;

  bool get acceptsText {
    if (_effectNeedsReview) return false;
    if (_pause == null) return true;
    final q = pendingQuestion;
    return q != null &&
        (q['allowFreeText'] ?? (q['options'] as List? ?? []).isEmpty);
  }

  ReplyHistoryRevision? _replyHistoryRevision;
  ReplyHistoryRevision? get replyHistoryRevision => _replyHistoryRevision;

  Set<String> _replyRouteCommits = const {};
  Map<String, int> _replyVersions = const {};
  bool hasReplyRouteCommit(String binding) =>
      _replyRouteCommits.contains(binding);

  void _recordReplyRouteCommits(Transcript history) {
    final commits = {
      for (final event in history.events)
        if (event['type'] == 'replyRegenerated')
          if (event['model'] case final String binding) binding,
    };
    if (setEquals(commits, _replyRouteCommits)) return;
    _replyRouteCommits = commits;
    onReplyRoutesRecorded?.call();
  }

  void _updateReplyVersions(Transcript history, {Set<String>? settled}) {
    _replyVersions = {
      if (settled != null)
        for (final entry in _replyVersions.entries)
          if (!settled.contains(entry.key)) entry.key: entry.value,
      for (final turn in history.visibleTurns)
        if (turn.answer != null &&
            (settled == null || settled.contains(turn.runId)))
          turn.runId: turn.version,
    };
  }

  void _project(Transcript history, bool official) {
    _latestRun = history.starts.keys.lastOrNull;
    _recordReplyRouteCommits(history);
    _updateReplyVersions(history);
    _replyHistoryRevision = (
      workspace: workspace.path,
      sequence: history.sequence,
    );
    final pause = history.pause;
    _effectNeedsReview = _session.unresolvedEffects(history).isNotEmpty;
    _approvalRun = pause?['reason'] == 'awaitingApproval'
        ? pause!['runId'] as String
        : null;
    _pause = pause == null
        ? null
        : (
            runId: pause['runId'] as String,
            sequence: pause['sequence'] as int,
            // Expiry changes what can be submitted, not the checkpoint identity.
            questionId: pause['checkpoint']?['next']?['questionId'] as String?,
          );
    if (_recovery?.paused == true && _recovery?._pause != _pause) {
      _recovery = null;
      _failedSlot = null;
      error = null;
    }
    _expiry?.cancel();
    final question = _pendingQuestion(history);
    if (question?['questionId'] != _question?['questionId']) _choices.clear();
    _question = question == null ? null : freezeEvent(question);
    final until = DateTime.tryParse(_question?['expiresAt'] ?? '');
    if (!_closed && until != null) {
      _expiry = Timer(until.difference(wallClock()), () {
        _question = null;
        if (!_closed) notifyListeners();
      });
    }
    _projectedReplyTextWithheld =
        _hasCurrentReplyFilter && _storedReplyFilter!.$4.isWithheld;
    conversation.restore(
      history,
      official: official,
      filterReply: _filterStored,
    );
    if (!_closed) onReplyHistoryObserved?.call(workspace.path, history);
    if (!_hasCurrentReplyFilter) _invalidateDisplay();
  }

  Directory _workspace;
  Directory get workspace => _workspace;

  // Harness binds the file root permanently in sessionCreated. Keep one
  // journal per root, sharing the logical chat lock, never rewrite history.
  Future<void> switchJournal(
    Directory root,
    (SessionStore, Directory) Function() resolve,
    Future<void> Function(VoidCallback) commit, {
    bool reload = false,
  }) async {
    if (_switching || busy || approvals.isNotEmpty) {
      throw StateError('任务进行中，无法切换工作区');
    }
    _switching = true;
    try {
      await _exclusive((marker) async {
        if (!reload) {
          final previous = await _session.read();
          if (previous.pause != null) {
            throw StateError('请先完成或取消暂停的任务');
          }
          _recordReplyRouteCommits(previous);
        }
        final (store, directory) = resolve();
        final next = _openJournal(directory, store, root);
        final previous = _session;
        try {
          var history = await next.read();
          if (history.workspace != root.path ||
              (!reload && history.pause != null)) {
            throw StateError('目标工作区状态异常');
          }
          if (reload) history = await _recoverHistory(next, history);
          final retry = AtomicJson(File('${directory.path}/retry.json'));
          final retryData = retry.data;
          final FailedRequest? committed;
          try {
            committed = _committedFailure(history, retry);
          } finally {
            await retry.close();
          }
          final readFilter = await _readReplyFilter(
            history,
            root,
            hasStoppedReplies: _hasStoppedReplies(retryData, directory),
          );
          if (_closed) throw StateError('会话已关闭');
          await commit(() {
            // Only pre-submit failures lack a durable copy. Never journal
            // their original text or replay it against a different root.
            if (_failure?.stage == FailureStage.beforeSubmit) {
              _unsent[workspace.path] = (
                _failure!,
                _draftHead,
                error,
                _failedSlot,
              );
            }
            _workspace = root;
            _session = next;
            _recovery = null;
            _blockedReply = null;
            _installReplyFilter(readFilter);
            _restoreRetryState(history, retryData);
            final parked = _unsent.remove(root.path);
            final valid =
                parked != null && parked.$2 == history.starts.keys.lastOrNull;
            _failure = valid ? parked.$1 : committed;
            _draftHead = valid ? parked.$2 : null;
            error = valid ? parked.$3 : null;
            _failedSlot = valid ? parked.$4 : null;
            _project(history, _official);
          });
        } finally {
          await (identical(_session, next) ? previous : next).close();
        }
      }, expectedWorkspace: reload ? root.path : null);
    } finally {
      _switching = false;
    }
  }

  final ModelRouter router;
  final CapabilityService capabilities;
  late final conversation = Conversation(filterVisibleReply: _filterVisible);
  final _pending = <Approval>[];
  List<Approval> get approvals => List.unmodifiable(_pending);
  Cancellation? _queued;
  Cancellation? _cancel;
  Completer<void>? _held;
  Timer? _timer;
  DateTime? _scheduled;
  String? _activeTaskRunId;
  bool _taskSettled = false;
  final _taskClock = Stopwatch();
  DateTime? get scheduled => _scheduled;
  Duration get taskElapsed => _taskClock.elapsed;
  bool get held => _held != null;
  String? get taskRunId =>
      _activeTaskRunId ??
      (!_taskSettled && (_queued != null || !busy) ? _pause?.runId : null);
  bool get preparingTask => busy && !_taskSettled && taskRunId == null;
  bool get canHold =>
      !_taskSettled && _cancel?.cancelled == false && approvals.isEmpty;

  bool matchesTask(String? runId, String? requestId) =>
      !_closed &&
      !_taskSettled &&
      (runId != null || requestId != null) &&
      taskRunId == runId &&
      _request == requestId;

  void hold({Duration? resumeAfter}) {
    if (!canHold || _closed) return;
    final gate = _held ??= Completer<void>();
    _taskClock.stop();
    conversation.pauseThinking(true);
    _timer?.cancel();
    _scheduled = null;
    if (resumeAfter != null) {
      _scheduled = DateTime.now().add(resumeAfter);
      _timer = Timer(resumeAfter, () {
        if (identical(_held, gate)) continueTurn();
      });
    }
    notifyListeners();
  }

  void continueTurn() {
    if (!held) return;
    _timer?.cancel();
    _timer = null;
    _scheduled = null;
    _held!.complete();
    _held = null;
    if (!_taskSettled && _cancel?.cancelled == false) _taskClock.start();
    conversation.pauseThinking(false);
    if (!_closed) notifyListeners();
  }

  Completer<void>? _done;
  bool _closed = false;
  String? _request;
  String? get requestId => _request;
  bool get busy => _queued != null || _done != null;
  String? error;
  static const _lockedModel = '模型密钥暂时无法读取。请先授权访问钥匙串，再重试消息。';

  // A key blocked by background work is not evidence that this turn failed.
  // Pin recovery to the exact slot seen during preparation, including its version.
  String? _failedSlot;
  TurnRecovery? _recovery;
  // A credential read creates a new generation even when it restores the
  // original user. Compare owners across attempts, generations within one.
  ({String run, String owner})? _pauseBinding;
  String? get _pauseOwner =>
      _pauseBinding?.run == _pause?.runId ? _pauseBinding?.owner : null;
  static const _changedAccount = '登录账号已变化，请重新登录原账号后重试。';
  static const _checkAccount = '尚未确认账号身份，请等待验证完成或重新登录。';
  static const _interrupted = '登录状态已变化，请确认当前账号后重试。';

  String? _accountProblem(String owner) {
    final current = _stopAccount;
    if (current == null) return _checkAccount;
    if (owner == current.owner) return null;
    if (owner == 'guest') return '该回合属于游客，请退出账号并选择自配模型后重试。';
    return _changedAccount;
  }

  bool get hasTurnRecovery => _recovery != null;
  String? get _recoveryAccountError =>
      _recovery == null ? null : _accountProblem(_recovery!._owner);

  TurnRecovery? get turnRecovery {
    final r = _recovery;
    if (r == null || _recoveryAccountError != null) return null;
    if (r.paused
        ? r._pause != _pause
        : r._stop == null || r._stop != stoppedRetryRequestId) {
      return null;
    }
    return r;
  }

  String? failedCredential(ModelDescriptor model) {
    if (error != _lockedModel && error != ModelRouter.loginRequired) {
      return null;
    }
    if (!model.official && _recoveryAccountError != null) return null;
    final slot = _failedSlot;
    return slot != null && slot == router.blockedCredential(model)
        ? slot
        : null;
  }

  // An alternate retry has its own target. Until it commits, the session
  // model still belongs to the previous reply.
  BlockedReply? _blockedReply;
  BlockedReply? get blockedReply {
    final failure = _blockedReply;
    if (failure == null ||
        failure.edit.expected != replyHistoryRevision ||
        router.replyBinding(failure.edit.model!) != failure.binding) {
      return null;
    }
    return failure;
  }

  ({String server, String slot})? get blockedMcp =>
      error == replyHistoryUnavailable && _recoveryAccountError == null
      ? capabilities.blockedCredentialFor(workspace)
      : null;

  String? get unsentMessage =>
      _failure?.stage == FailureStage.beforeSubmit &&
          (_failedSlot != null || error == replyHistoryUnavailable)
      ? _failure?.text
      : null;

  String? errorFor(ModelDescriptor model) {
    if (_recoveryAccountError case final problem?) {
      if (failedCredential(model) == null) return problem;
    } else if (_recovery != null && turnRecovery == null) {
      return null;
    }
    final resolved = switch (error) {
      _interrupted => turnRecovery != null,
      _lockedModel => failedCredential(model) == null,
      ModelRouter.loginRequired => !model.official || router.account.signedIn,
      replyHistoryUnavailable => _failedSlot != null && blockedMcp == null,
      _ => false,
    };
    if (!resolved) return error;
    if (turnRecovery case final recovery?) {
      return recovery.paused ? '任务仍在暂停，请重试以继续。' : '回复已停止，请重试。';
    }
    if (_pause != null) return '任务仍在暂停，请确认原问题后继续。';
    return '消息未发送，请重试。';
  }

  String? get capabilityWarning {
    final unavailable = capabilities.unavailableFor(workspace);
    return unavailable.isEmpty
        ? null
        : '部分 MCP 服务不可用（${unavailable.join('、')}），请检查服务器配置和凭据。其余功能可用。';
  }

  FailedRequest? _failure;
  String? _draftHead;
  final _unsent = <String, (FailedRequest, String?, String?, String?)>{};
  String? get failedRequestId => _failure?.requestId;
  FailureStage? get failureStage => _failure?.stage;

  String? _latestRun;
  Object? _supersededStop;
  Map<String, StoppedReply> _stoppedReplies = const {};
  final _unsavedStops = <(String, String), (StoppedReply, _StopAccount)>{};

  bool _hasStoppedReplies(Json retryData, Directory directory) =>
      retryData['stoppedReplies'] is Map ||
      _unsavedStops.keys.any((key) => key.$1 == directory.path);

  _StopAccount? get _stopAccount {
    final account = router.account;
    final id = account.verifiedUserId;
    if (account.signedIn && (id == null || id <= 0)) return null;
    return (
      epoch: account.sessionEpoch,
      owner: account.signedIn ? 'account:$id' : 'guest',
    );
  }

  bool stoppedReplyUnsaved(String run) {
    final pending = _unsavedStops[(_journalDirectory.path, run)];
    return pending != null && pending.$2 == _stopAccount;
  }

  bool _ownsStoppedReply(StoppedReply reply, String? owner) =>
      reply.owner == owner &&
      (!_unsavedStops.containsKey((_journalDirectory.path, reply.runId)) ||
          stoppedReplyUnsaved(reply.runId));

  Map<String, StoppedReply> get stoppedReplies {
    final owner = _stopAccount?.owner;
    return {
      for (final reply in _stoppedReplies.values)
        if (reply.owner == null || _ownsStoppedReply(reply, owner))
          reply.runId: (
            runId: reply.runId,
            requestId: reply.requestId,
            text: _filterVisible(reply.text),
            owner: reply.owner,
          ),
    };
  }

  String? get stoppedRetryRequestId {
    final reply = _stoppedReplies[_latestRun];
    if (_failure != null ||
        reply == null ||
        reply.owner == null ||
        !_ownsStoppedReply(reply, _stopAccount?.owner)) {
      return null;
    }
    return reply.requestId == _supersededStop ? null : reply.requestId;
  }

  void _restoreRetryState(Transcript history, Json retryData) {
    _supersededStop = retryData['supersededRequestId'];
    final path = _journalDirectory.path;
    final account = _stopAccount;
    final run = history.pause?['runId'] as String?;
    if (run == null) {
      _pauseBinding = null;
    } else if (retryData['pausedTurn'] case {
      'runId': final id,
      'owner': String owner,
    } when id == run) {
      _pauseBinding = (run: run, owner: owner);
    } else if (_pauseBinding?.run != run) {
      // Legacy journals have no binding. Never infer guest ownership from
      // a locked session, or bind while a profile is still being fetched.
      _pauseBinding = account != null && !router.account.sessionBlocked
          ? (run: run, owner: account.owner)
          : null;
    }
    _unsavedStops.removeWhere(
      (_, value) => value.$2.epoch != router.account.sessionEpoch,
    );
    _stoppedReplies = readStoppedReplies(history, {
      if (retryData['stoppedReplies'] case final Json prior) ...prior,
      for (final MapEntry(key: (directory, run), value: (reply, stamp))
          in _unsavedStops.entries)
        if (directory == path && stamp == account)
          run: stoppedReplyRecord(reply),
    });
  }

  // Only the latest failed run can be replayed. Never search backwards
  // through successful messages for a candidate.
  FailedRequest? _committedFailure(Transcript history, AtomicJson marker) {
    final start = history.starts.values.lastOrNull;
    if (start == null ||
        history.finishes[start['runId']]?['status'] != 'failed' ||
        start['requestId'] is! String ||
        start['requestId'] == marker.data['supersededRequestId'] ||
        start['message'] is! String) {
      return null;
    }
    return (
      requestId: start['requestId'] as String,
      text: start['message'] as String,
      stage: FailureStage.failedTurn,
    );
  }

  Future<Transcript> _recoverHistory(
    DurableSession journal,
    Transcript history, {
    bool recoverOtherInterruptions = false,
  }) async {
    // The logical conversation lock is already held. Harness also claims its
    // own writer before checkpointing. Recovery doesn't submit or run tools.
    if (history.interrupted.isNotEmpty &&
        (recoverOtherInterruptions ||
            interruptedApprovalRecovery(history).isNotEmpty) &&
        await journal.recover()) {
      return journal.read();
    }
    return history;
  }

  Future<Transcript> _refresh(
    AtomicJson marker,
    bool official, {
    ReplyHistoryWriter? replyWriter,
    void Function(Transcript)? beforeProject,
    bool recoverOtherInterruptions = false,
  }) async {
    final history = replyWriter == null
        ? await _recoverHistory(
            _session,
            await _session.read(),
            recoverOtherInterruptions: recoverOtherInterruptions,
          )
        : await replyWriter.read(_session);
    _recordReplyRouteCommits(history);
    _installReplyFilter(
      await _readReplyFilter(
        history,
        workspace,
        hasStoppedReplies: _hasStoppedReplies(marker.data, _journalDirectory),
      ),
    );
    if (_closed) throw StateError('会话已关闭');
    _restoreRetryState(history, marker.data);
    final head = history.starts.keys.lastOrNull;
    if (_failure?.stage != FailureStage.beforeSubmit || _draftHead != head) {
      _failure = _committedFailure(history, marker);
    }
    beforeProject?.call(history);
    _project(history, official);
    return history;
  }

  Future<TurnOutcome?> retry(
    ModelDescriptor model,
    ThinkingLevel thinking, {
    String? expectedRequestId,
    TurnRecovery? recovery,
  }) async {
    if (recovery != null) {
      if (recovery != turnRecovery) {
        throw StateError(_accountProblem(recovery._owner) ?? '恢复目标已变更，请重新确认');
      }
      if (recovery.paused) {
        return _dispatch(
          model,
          thinking,
          recovery._text,
          resume: true,
          answer: recovery._answer,
        );
      }
      expectedRequestId = recovery._stop;
    }
    // Pin even an implicit retry to the selection visible before queuing.
    final target =
        expectedRequestId ?? failedRequestId ?? stoppedRetryRequestId;
    if (target == null) {
      throw StateError(_pause == null ? '没有可重试的请求' : '回合已暂停，请使用 resume 恢复');
    }
    return _dispatch(
      model,
      thinking,
      '',
      retryTarget: target,
      stoppedAccount: target == stoppedRetryRequestId ? _stopAccount : null,
    );
  }

  Future<ReplyHistoryCommit?> editReply(
    ReplyHistoryWriter writer,
    ReplyHistoryEdit edit,
    ThinkingLevel Function() resolveThinking, {
    Future<void> Function(ThinkingLevel)? prepareRoute,
    Future<void> Function()? discardRoute,
  }) async {
    if (_closed || busy || _switching) throw StateError('会话正忙或已关闭');
    if (edit.target.isEmpty || edit.operationId.isEmpty) {
      throw ArgumentError('缺少回复历史操作标识');
    }
    final token = _queued = Cancellation();
    notifyListeners();
    return _exclusive(
      (marker) async {
        try {
          if (token.cancelled) return null;
          final history = await _refresh(
            marker,
            _official,
            replyWriter: writer,
          );
          if (token.cancelled) return null;
          if (edit.expected != replyHistoryRevision) {
            throw StateError('回复历史已变更，请重新选择');
          }
          if (history.pause != null) throw StateError('请先完成或取消暂停的任务');
          if (edit.action != ReplyHistoryAction.undo &&
              !conversation.hasCompletedReply(history, edit.target)) {
            throw StateError('找不到已完成的回复');
          }
          ModelClient? client;
          final thinking = resolveThinking();
          final model = edit.model;
          (String, Duration)? thought;
          final level = model == null
              ? null
              : router.settings.profile(model).resolve(thinking);
          if (model != null) {
            if (conversation.replyUsedTools(history, edit.target)) {
              throw StateError('包含工具调用的回复不能重新生成');
            }
            _blockedReply = null;
            final provider = router.requireAvailable(model);
            final binding = router.replyBinding(model)!;
            if (edit.expectedBinding != null &&
                edit.expectedBinding != binding) {
              throw ModelUnavailable();
            }
            final login = router.account.api.sessionToken();
            void blocked(StateError cause, String slot, {bool mcp = false}) {
              _blockedReply = (
                edit: edit,
                cause: cause,
                slot: slot,
                binding: binding,
                mcp: mcp,
                adoptModel: prepareRoute != null,
              );
            }

            final WireClient wire;
            try {
              wire = await router.client(model, thinking);
            } on StateError catch (e) {
              final slot = router.blockedCredential(model);
              if (slot != null &&
                  (e is KeychainUnavailable ||
                      e.message == ModelRouter.loginRequired)) {
                blocked(e, slot);
              }
              rethrow;
            }
            final mcp = await capabilities.replyCredentials(workspace);
            if (token.cancelled) return null;
            router.requireAvailable(model, expected: provider);
            if (router.replyBinding(model) != binding) throw ModelUnavailable();
            final redaction = ReplyRedaction(
              wire,
              login,
              mcp.values,
              complete:
                  mcp.complete && login == router.account.api.sessionToken(),
            );
            if (!redaction.complete &&
                historyNeedsCredentialSnapshot(
                  history,
                  beforeRun: edit.target,
                )) {
              final cause = StateError(replyHistoryUnavailable);
              if (capabilities.blockedCredentialFor(workspace) case final item?
                  when !mcp.complete) {
                blocked(cause, item.slot, mcp: true);
              }
              throw cause;
            }
            _turnReplyFilter = redaction.textFilter;
            client = retryClient(
              wire,
              history,
              redaction,
              regenerating: true,
              onThinking: (text, elapsed) => thought = (text, elapsed),
            );
          }
          void retainThought(Transcript history) {
            final captured = thought;
            if (level == null || captured == null) return;
            final binding = edit.modelBinding;
            final receipt = history.effectiveEvents
                .where(
                  (event) =>
                      event['type'] == 'replyRegenerated' &&
                      event['runId'] == edit.target &&
                      event['model'] == binding,
                )
                .lastOrNull;
            if (receipt?['attemptId'] case final String attemptId) {
              conversation.rememberRegeneratedThought(attemptId, (
                runId: edit.target,
                text: captured.$1,
                elapsed: captured.$2,
                level: level,
              ));
            }
          }

          var prepared = false;
          Transcript? latest;
          try {
            // Prepare the route before the Harness can replace the answer.
            // Only the corresponding committed reply activates the route.
            if (prepareRoute != null) {
              await prepareRoute(thinking);
              prepared = true;
            }
            if (token.cancelled) return null;
            final committed = await writer.apply(
              _session,
              edit,
              cancel: token,
              client: client,
            );
            latest = committed?.history;
            if (!_closed) {
              if (committed == null) {
                latest = await _refresh(
                  marker,
                  _official,
                  replyWriter: writer,
                  beforeProject: retainThought,
                );
              } else {
                _recordReplyRouteCommits(committed.history);
                if (!_hasCurrentReplyFilter) {
                  _installReplyFilter(
                    await _readReplyFilter(committed.history, workspace),
                  );
                }
                if (!_closed) {
                  retainThought(committed.history);
                  _project(committed.history, _official);
                }
              }
            }
            return committed;
          } catch (_) {
            // Failed edits can still append accounting evidence, and a fault
            // after the journal commit must preserve the prepared route.
            if (!_closed) {
              latest = await _refresh(
                marker,
                _official,
                replyWriter: writer,
                beforeProject: retainThought,
              );
            }
            rethrow;
          } finally {
            if (prepared && discardRoute != null) {
              await _discardUncommittedRoute(
                writer,
                edit,
                latest,
                discardRoute,
              );
            }
          }
        } finally {
          _turnReplyFilter = null;
        }
      },
      waiting: token,
      expectedWorkspace: edit.expected.workspace,
    );
  }

  Future<void> _discardUncommittedRoute(
    ReplyHistoryWriter writer,
    ReplyHistoryEdit edit,
    Transcript? latest,
    Future<void> Function() discard,
  ) async {
    try {
      final history = latest ?? await writer.read(_session);
      final committed = history.events.any(
        (event) =>
            event['type'] == 'replyRegenerated' &&
            event['model'] == edit.modelBinding,
      );
      if (!committed) await discard();
    } on FileSystemException catch (error) {
      // If the journal or index is unavailable, leave the prepared record for
      // recovery rather than replacing the original failure or cancellation.
      debugPrint('Could not discard the uncommitted reply route: $error');
    } on FormatException catch (error) {
      debugPrint('Could not discard the uncommitted reply route: $error');
    }
  }

  bool _official = false;
  ReplyTextFilter? _turnReplyFilter;
  (int, int, String?, ReplyTextFilter)? _storedReplyFilter;
  bool _projectedReplyTextWithheld = false;
  bool _displayRefreshQueued = false;
  (int, int, String?)? _displayRead;

  (int, int, String?) get _replyStamp => (
    replyContext?.value ?? 0,
    router.account.credentialRevision,
    router.account.api.sessionToken(),
  );

  bool get _hasCurrentReplyFilter {
    final stamp = _replyStamp;
    if (_storedReplyFilter case (final revision, final epoch, final login, _)) {
      return (revision, epoch, login) == stamp;
    }
    return false;
  }

  void _installReplyFilter((int, int, String?, ReplyTextFilter) read) {
    if (!_closed && (read.$1, read.$2, read.$3) == _replyStamp) {
      _storedReplyFilter = read;
    }
  }

  Future<(int, int, String?, ReplyTextFilter)> _readReplyFilter(
    Transcript history,
    Directory root, {
    bool hasStoppedReplies = false,
  }) async {
    final model = currentRoute?.call().$1;
    final (revision, epoch, login) = _replyStamp;
    final filter = await storedReplyFilter(
      history,
      router,
      capabilities,
      root,
      () => model,
      hasStoppedReplies: hasStoppedReplies,
    );
    return (revision, epoch, login, filter);
  }

  String _filterStored(String text) => _hasCurrentReplyFilter
      ? _storedReplyFilter!.$4.prose(text)
      : filterReplyText(text, [?router.account.api.sessionToken()]);

  String _filterVisible(String text) {
    if (text.isEmpty) return text;
    if (replyContext != null && !_hasCurrentReplyFilter) return '[redacted]';
    return _filterStored(text);
  }

  // Refresh only display evidence. This path must never recover a turn,
  // restore approval state or mutate the journal.
  void _invalidateDisplay() {
    if (_closed || _displayRefreshQueued) return;
    _displayRefreshQueued = true;
    scheduleMicrotask(() {
      _displayRefreshQueued = false;
      final stamp = _replyStamp;
      if (_closed || _hasCurrentReplyFilter || _displayRead == stamp) return;
      conversation.replyContextChanged();
      if (busy ||
          conversation.hasReplyEvidence ||
          _stoppedReplies.isNotEmpty ||
          _projectedReplyTextWithheld) {
        _displayRead = stamp;
        unawaited(_refreshDisplay(stamp));
      }
    });
  }

  // The Harness journals a reservation and settlement before committing a
  // regenerated reply. Only admit a complete group for the same settled run
  // and attempt. Unrelated work or an uncommitted attempt must keep the old
  // edit revision so the writer can reject the stale choice.
  bool _isSettledReplyEditTail(Iterable<Json> tail, Set<String> settled) {
    final rows = tail.iterator;
    while (rows.moveNext()) {
      final event = rows.current;
      final run = event['runId'];
      if (!settled.contains(run)) return false;
      if (isReplyEdit(event)) continue;
      if (event['type'] != 'budgetReserved' ||
          event['purpose'] != 'regeneration') {
        return false;
      }
      final attempt = event['attemptId'];
      if (attempt is! String ||
          event['reservationId'] != attempt ||
          !rows.moveNext()) {
        return false;
      }
      final charge = rows.current;
      if (charge['type'] != 'budgetSettled' ||
          charge['runId'] != run ||
          charge['reservationId'] != attempt ||
          !rows.moveNext()) {
        return false;
      }
      final reply = rows.current;
      if (reply['type'] != 'replyRegenerated' ||
          reply['runId'] != run ||
          reply['attemptId'] != attempt) {
        return false;
      }
    }
    return true;
  }

  Future<void> _refreshDisplay((int, int, String?) stamp) async {
    var projectionChanged = false;
    Transcript? restoredHistory;
    try {
      final root = workspace;
      final source = _session;
      if ((currentWorkspace?.call() ?? root.path) != root.path) return;
      final model = currentRoute?.call().$1;
      if (_replyStamp != stamp) return;
      bool isCurrent() {
        if (_closed ||
            !identical(_session, source) ||
            (currentWorkspace?.call() ?? root.path) != root.path) {
          return false;
        }
        router.settings.refresh();
        return _replyStamp == stamp && !_hasCurrentReplyFilter;
      }

      final filter = await replyContextFilter(
        router,
        capabilities,
        root,
        model,
      );
      if (!isCurrent()) return;

      if (_projectedReplyTextWithheld && !filter.isWithheld) {
        final revision = _replyHistoryRevision;
        if (revision == null || revision.workspace != root.path) return;
        final events = await source.repository.history();
        if (!isCurrent()) return;
        if (_replyHistoryRevision != revision) {
          projectionChanged = true;
          return;
        }
        final history = Transcript.fold(events);
        if (history.workspace != revision.workspace ||
            !events.any((event) => event['sequence'] == revision.sequence)) {
          return;
        }
        // A peer can adopt a new model with its journal edit. Resolve that
        // receipt before publishing text with a filter for the old route.
        _recordReplyRouteCommits(history);
        if (!isCurrent()) return;

        // Use the latest edit for each already settled turn. Leave the live
        // tail and recovery state in the original projection.
        final settled = {
          for (final entry in history.finishes.entries)
            if ((entry.value['sequence'] as int) <= revision.sequence)
              entry.key,
        };
        conversation.restoreReplyText(
          history,
          filter.prose,
          settledRuns: settled,
        );
        _updateReplyVersions(history, settled: settled);
        final tail = events.where(
          (event) => (event['sequence'] as int) > revision.sequence,
        );
        if (_isSettledReplyEditTail(tail, settled)) {
          _replyHistoryRevision = (
            workspace: root.path,
            sequence: history.sequence,
          );
        }
        _projectedReplyTextWithheld = false;
        restoredHistory = history;
      } else if (filter.isWithheld) {
        // The display can also hide after a reply was first projected with
        // usable credentials. Its next recovery must check the journal too.
        _projectedReplyTextWithheld = true;
      }

      _installReplyFilter((stamp.$1, stamp.$2, stamp.$3, filter));
      if (restoredHistory != null) {
        onReplyHistoryObserved?.call(root.path, restoredHistory);
      }
      conversation.replyContextChanged();
    } catch (_) {
      // A removed journal or unavailable route leaves its display hidden.
    } finally {
      if (_displayRead == stamp) {
        _displayRead = null;
        if (projectionChanged) _invalidateDisplay();
      }
    }
  }

  String _redact(String text) => _turnReplyFilter?.known(text) ?? text;

  Future<void> withCurrentHistory(Future<void> Function() action) =>
      _exclusive((marker) async {
        await _refresh(marker, _official);
        await action();
      });

  VisibleReply? visibleReply(String runId) {
    final body = conversation.replyBody(runId);
    return body == null ? null : (body: body, version: _replyVersions[runId]);
  }

  VisibleReply? readVisibleReply(String expectedWorkspace, String runId) {
    if (_closed ||
        workspace.path != expectedWorkspace ||
        (currentWorkspace?.call() ?? workspace.path) != expectedWorkspace) {
      return null;
    }
    // The file journal exposes only complete committed rows, including when
    // a different process is in the middle of appending a record.
    final events = Session.history(_journalDirectory).toList();
    if ((currentWorkspace?.call() ?? workspace.path) != expectedWorkspace) {
      return null;
    }
    final projected = replyHistoryRevision?.sequence ?? 0;
    final sequence = events.lastOrNull?['sequence'] as int? ?? 0;
    if (sequence == projected) return visibleReply(runId);
    final history = Transcript.fold(events);
    if (!busy && history.sequence > projected) {
      _project(history, _official);
      notifyListeners();
    }
    final turn = history.visibleTurns
        .where((turn) => turn.runId == runId)
        .firstOrNull;
    final body = turn?.answer;
    return body == null
        ? null
        : (body: _filterVisible(body), version: turn!.version);
  }

  Future<void> restore(bool official) => _exclusive((marker) async {
    _official = official;
    await _refresh(
      marker,
      official,
      recoverOtherInterruptions: capabilities.mobile,
    );
  });

  Future<String> _ask(Json proposal) async {
    if (_cancel?.cancelled != false) return 'deny';
    final item = Approval(proposal);
    _pending.add(item);
    notifyListeners();
    if (!await item._answer.future) return 'deny';
    return item._session ? 'session' : 'once';
  }

  void decide(Approval item, Decision decision) {
    if (!_pending.remove(item)) return;
    item._session =
        decision == Decision.session &&
        item.supportsSession &&
        router.settings.offerSessionApproval;
    item._answer.complete(decision != Decision.deny);
    notifyListeners();
  }

  void _reject() {
    for (final item in _pending.toList()) {
      decide(item, Decision.deny);
    }
  }

  ({String runId, String attemptId})? _streamingReply;
  ({StoppedReply reply, String attemptId, _StopAccount account})? _stopSnapshot;
  _StopAccount? _runningAccount;

  Future<void> cancelAsync() async {
    // A queued operation does not own the live Harness turn.
    if (_queued case final waiting?) {
      final done = _operations[waiting];
      waiting.cancel();
      await done?.future;
      return;
    }
    final token = _cancel;
    if (token == null) {
      final target = _pause;
      if (target != null) {
        await _exclusive((marker) async {
          await _refresh(marker, _official);
          if (target != _pause) throw StateError('暂停目标已变更，请重新确认');
          await _session.cancelPaused(newId());
          error = null;
          _recovery = null;
          await _refresh(marker, _official);
          if (!_closed) notifyListeners();
        });
      }
      return;
    }
    final done = _done;
    if (token.cancelled) {
      await done?.future;
      return;
    }
    final request = _request!;
    final stream = _streamingReply;
    final account = _runningAccount;
    if (!_closed &&
        stream != null &&
        account != null &&
        account == _stopAccount) {
      final visible = conversation.attempts[stream.attemptId]?.text ?? '';
      _stopSnapshot = (
        reply: (
          runId: stream.runId,
          requestId: request,
          text: _turnReplyFilter?.prose(visible) ?? visible,
          owner: account.owner,
        ),
        attemptId: stream.attemptId,
        account: account,
      );
    }
    final receipt = _session.cancelAsync(request);
    token.cancel();
    continueTurn();
    _reject();
    await receipt;
    await done?.future;
  }

  Future<void> _settleStoppedReply(
    Transcript history,
    AtomicJson marker,
  ) async {
    _restoreRetryState(history, marker.data);
    final snapshot = _stopSnapshot;
    if (snapshot == null || snapshot.account != _stopAccount || _closed) return;
    final reply = snapshot.reply;
    final saved = {reply.runId: stoppedReplyRecord(reply)};
    if (!history.events.any(
          (e) =>
              e['type'] == 'modelAttemptAborted' &&
              e['runId'] == reply.runId &&
              e['attemptId'] == snapshot.attemptId &&
              e['reason'] == 'cancelled',
        ) ||
        readStoppedReplies(history, saved).isEmpty) {
      return;
    }
    final key = (_journalDirectory.path, reply.runId);
    _unsavedStops[key] = (reply, snapshot.account);
    try {
      await _saveStoppedReply(marker, reply, snapshot.account);
    } on FileSystemException {
      // A journal-confirmed stop can still be displayed in this session.
    } on FormatException {
      // The history remains available if the optional sidecar is malformed.
    }
    _restoreRetryState(history, marker.data);
  }

  Future<void> _saveStoppedReply(
    AtomicJson marker,
    StoppedReply reply,
    _StopAccount account, {
    Cancellation? waiting,
  }) async {
    final stamp = _replyStamp;
    if (reply.text.isNotEmpty &&
        (!_hasCurrentReplyFilter || _storedReplyFilter!.$4.isWithheld)) {
      if (waiting != null) throw StateError(replyHistoryUnavailable);
      return;
    }
    // A pending receipt can outlive a provider or MCP credential change.
    // Before saving, filter its display copy with the current credentials.
    final safe = (
      runId: reply.runId,
      requestId: reply.requestId,
      text: _filterVisible(reply.text),
      owner: reply.owner,
    );
    await marker.update(
      (j) {
        j['stoppedReplies'] = {
          if (j['stoppedReplies'] case final Json prior) ...prior,
          reply.runId: stoppedReplyRecord(safe),
        };
      },
      canCommit: () =>
          !_closed &&
          waiting?.cancelled != true &&
          account == _stopAccount &&
          stamp == _replyStamp,
      onCommitted: () =>
          _unsavedStops.remove((_journalDirectory.path, reply.runId)),
    );
  }

  Json? _pendingQuestion(Transcript history) {
    final pause = history.pause;
    if (pause?['reason'] != 'awaitingAnswer') return null;
    final id = pause!['checkpoint']['next']['questionId'];
    return questions(history.events)
        .where((q) => q['questionId'] == id && q['status'] == 'pending')
        .firstOrNull;
  }

  Future<void> _answer(
    Json question,
    String input,
    QuestionAnswer? answer,
  ) async {
    final String id = question['questionId'];
    // Preserve the string shortcut for text and option-only prompts.
    final options = question['options'] as List? ?? [];
    final allowText = question['allowFreeText'] ?? options.isEmpty;
    answer ??= allowText
        ? QuestionAnswer.text(input)
        : QuestionAnswer.choices(input.split(','));
    final ids = answer.choices;
    if (ids != null &&
        (ids.isEmpty ||
            ids.toSet().length != ids.length ||
            ids.any((id) => id.contains(',')))) {
      throw const FormatException('无效选项');
    }
    await _session.answer(
      id,
      newId(),
      choice: ids?.join(','),
      text: answer.text == null ? null : _redact(answer.text!),
      decline: answer.decline,
    );
  }

  Future<TurnOutcome?> send(
    ModelDescriptor model,
    ThinkingLevel thinking,
    String text, {
    bool resume = false,
    QuestionAnswer? answer,
    VoidCallback? onDraftRejected,
  }) => _dispatch(
    model,
    thinking,
    text,
    resume: resume,
    answer: answer,
    onDraftRejected: onDraftRejected,
  );

  Future<TurnOutcome?> _dispatch(
    ModelDescriptor model,
    ThinkingLevel thinking,
    String text, {
    String? retryTarget,
    _StopAccount? stoppedAccount,
    bool resume = false,
    QuestionAnswer? answer,
    VoidCallback? onDraftRejected,
  }) async {
    if (_closed || busy || _switching) throw StateError('会话正忙或已关闭');
    final scheduleCreate = scheduleCreation?.call(
      _journalDirectory,
      workspace.path,
    );
    final target = _pause;
    final resumeAccount = _accountStamp;
    final waiting = _queued = Cancellation();
    try {
      return await _exclusive((marker) async {
        if (waiting.cancelled) return null;
        final history = await _refresh(marker, _official);
        if (waiting.cancelled) return null;
        if (currentRoute case final resolve?) {
          (model, thinking) = resolve();
        }
        _official = model.official;
        if (effectNeedsReview) {
          throw StateError('上一项操作的结果无法确认，请先核对工作区。');
        }
        if ((resume && resumeAccount != _accountStamp) ||
            (stoppedAccount != null && stoppedAccount != _stopAccount)) {
          throw StateError(_interrupted);
        }
        if (resume && target != _pause) {
          throw StateError('暂停目标已变更，请重新确认');
        }
        if (resume != (history.pause != null)) {
          throw StateError(resume ? '没有待恢复的回合' : '请先继续或取消暂停的任务，草稿已保留。');
        }
        if (resume) {
          final owner = _pauseOwner;
          if (owner == null) {
            if (router.account.sessionBlocked && model.official) {
              // A pre-binding journal must not cache an answer for an
              // unknown user. Ask again once the login has been verified.
              _failedSlot = router.blockedCredential(model);
              error = ModelRouter.loginRequired;
              return null;
            }
            throw StateError(_checkAccount);
          }
          if (_accountProblem(owner) case final problem?) {
            if (router.blockedCredential(model) case final slot?
                when model.official) {
              _recovery = TurnRecovery._(owner, target, null, text, answer);
              _failedSlot = slot;
              error = ModelRouter.loginRequired;
              return null;
            }
            throw StateError(problem);
          }
        }
        if (!resume && answer != null) throw StateError('当前没有待回答的问题');
        final previous = _failure;
        String? retryOf;
        if (retryTarget != null) {
          if (previous != null && previous.requestId == retryTarget) {
            text = previous.text;
            retryOf = previous.stage == FailureStage.failedTurn
                ? history.starts.keys.last
                : retryParent(previous.requestId);
          } else if (history.starts[_latestRun]?['message']
              case final String input
              when stoppedAccount != null &&
                  stoppedAccount == _stopAccount &&
                  retryTarget == stoppedRetryRequestId) {
            final run = _latestRun!;
            if (stoppedReplyUnsaved(run)) {
              try {
                await _saveStoppedReply(
                  marker,
                  _stoppedReplies[run]!,
                  stoppedAccount,
                  waiting: waiting,
                );
              } on FileSystemException {
                throw StateError('停止正文仍未保存。请检查存储空间和写入权限后重试。');
              } on FormatException {
                throw StateError('停止回执存储无法读取。请检查会话存储后重试。');
              }
              if (waiting.cancelled) return null;
              if (stoppedAccount != _stopAccount) {
                throw StateError('登录账号已变化，请回到原账号后重试。');
              }
              if (stoppedReplyUnsaved(run)) {
                throw StateError(replyHistoryUnavailable);
              }
            }
            text = input;
            retryOf = run;
          } else {
            throw StateError('重试目标已变更，请重新选择');
          }
        }
        final pendingTools = <String>{};
        final pendingIds = <String>{};
        final pause = history.pause;
        if (pause != null && pause['reason'] == 'awaitingApproval') {
          final calls = pause['checkpoint']?['next']?['calls'];
          if (calls is! List || calls.isEmpty) {
            throw StateError('审批记录不完整，请取消任务');
          }
          // A bound checkpoint includes undispatched siblings too. Only
          // unanswered local IDs require a fresh once-only decision.
          final run = pause['runId'] as String;
          final response = history.events
              .where(
                (e) =>
                    e['runId'] == run &&
                    e['sessionId'] == pause['sessionId'] &&
                    e['type'] == 'modelResponded' &&
                    e['purpose'] != 'compaction',
              )
              .lastOrNull;
          final bound = response?['successDependencies'] is Map;
          final pending = bound ? history.awaitingApproval(run) : calls;
          if (pending.isEmpty) throw StateError('审批记录不完整，请取消任务');
          for (final call in pending) {
            pendingTools.add(call['name'] as String);
            if (bound) {
              final id = call['toolCallId'];
              if (id is! String ||
                  !calls.any(
                    (c) => c['toolCallId'] == id && c['name'] == call['name'],
                  )) {
                throw StateError('审批记录不完整，请取消任务');
              }
              pendingIds.add(id);
            }
          }
          router.settings.refresh();
          if (pendingTools.any(
            (name) =>
                capabilities.disabledTools.contains(name) ||
                capabilities.modeFor(name) == ApprovalMode.deny,
          )) {
            throw StateError('当前权限不允许恢复，请取消任务或调整权限');
          }
        }
        // Preserve the checkpoint and retry marker when the bound model is gone.
        final provider = router.requireAvailable(model);
        if (waiting.cancelled) return null;
        _queued = null;
        return _submit(
          model,
          thinking,
          text,
          history,
          pendingTools,
          pendingIds,
          marker,
          answer,
          provider,
          retryOf,
          scheduleCreate: scheduleCreate,
          stoppedAccount: stoppedAccount,
          onDraftRejected: onDraftRejected,
        );
      }, waiting: waiting);
    } on StateError {
      if (waiting.cancelled) return null;
      rethrow;
    }
  }

  ({String? owner, int epoch, int revision}) get _accountStamp => (
    owner: _stopAccount?.owner,
    epoch: router.account.sessionEpoch,
    revision: router.account.credentialRevision,
  );

  String _configurationError(ModelDescriptor model) =>
      model.official && !router.account.signedIn
      ? ModelRouter.loginRequired
      : '请检查工作区、密钥和模型配置后重试';

  Future<TurnOutcome?> _submit(
    ModelDescriptor model,
    ThinkingLevel thinking,
    String text,
    Transcript history,
    Set<String> pendingTools,
    Set<String> pendingIds,
    AtomicJson marker,
    QuestionAnswer? answer,
    ModelProviderConfig? provider,
    String? retryOf, {
    Tool? scheduleCreate,
    _StopAccount? stoppedAccount,
    VoidCallback? onDraftRejected,
  }) async {
    final pause = history.pause;
    final resume = pause != null;
    final previous = _failure;
    final supersedes = previous?.stage == FailureStage.failedTurn
        ? previous!.requestId
        : null;
    final done = _done = Completer<void>();
    final token = _cancel = Cancellation();
    final request = _request = retryRequestId(retryOf);
    _activeTaskRunId = pause?['runId'] as String?;
    _taskSettled = false;
    _taskClock
      ..reset()
      ..start();
    _runningAccount = _stopAccount;
    final stamp = _accountStamp;
    final previousStop = stoppedAccount == null ? null : stoppedRetryRequestId;
    _recovery = null;
    void rememberRecovery({bool interrupted = false, bool answered = false}) {
      if ((_failedSlot != null || interrupted) &&
          (resume || stoppedAccount != null)) {
        _recovery = TurnRecovery._(
          stoppedAccount?.owner ?? _pauseOwner!,
          _pause,
          previousStop,
          resume && !answered ? text : '',
          answered ? null : answer,
        );
      }
    }

    bool accountChanged({bool answered = false}) {
      if ((!resume && stoppedAccount == null) || stamp == _accountStamp) {
        return false;
      }
      error = _interrupted;
      _failedSlot = null;
      rememberRecovery(interrupted: true, answered: answered);
      return true;
    }

    notifyListeners();
    TurnCapabilities? local;
    String? targetRequest;
    try {
      // Both credential stores can yield to a peer editing settings. Even if
      // preparation fails, distinguish a removed binding from a retryable draft.
      WireClient? client;
      String? credentialError;
      final login = router.account.api.sessionToken();
      try {
        client = await router.client(
          model,
          thinking,
          waitForResume: () => _held?.future,
        );
        if (token.cancelled) return null;
        local = await capabilities.open(workspace);
      } on ModelUnavailable {
        rethrow;
      } on ProviderCredentialsUnavailable catch (failure) {
        credentialError = failure.message;
      } on KeychainUnavailable {
        credentialError = _lockedModel;
      } catch (_) {
        // A missing key still supersedes the old failure if the binding is valid.
        client = null;
      }
      if (token.cancelled) return null;
      if (accountChanged()) return null;
      router.requireAvailable(model, expected: provider);
      if (stoppedAccount != null &&
          stoppedAccount == _stopAccount &&
          client == null &&
          router.blockedCredential(model) != null) {
        error = credentialError ?? _configurationError(model);
        _failedSlot = router.blockedCredential(model);
        rememberRecovery();
        return null;
      }
      if (stoppedAccount != null &&
          (stoppedAccount != _stopAccount || client == null || local == null)) {
        throw StateError('无法重试停止的回复。请确认原登录账号、模型和工作区后重试。');
      }

      // Stop before superseding a failed request or resuming a checkpoint.
      // A fresh prompt can still run with output and tool requests withheld.
      if (local?.credentialsComplete == false &&
          (resume ||
              stoppedAccount != null ||
              historyNeedsCredentialSnapshot(history))) {
        error = replyHistoryUnavailable;
        _failedSlot = capabilities.blockedCredentialFor(workspace)?.slot;
        rememberRecovery();
        if (!resume && stoppedAccount == null) {
          if (previous == null) {
            targetRequest = request;
          } else {
            // The earlier request still owns Retry. The caller owns this draft.
            onDraftRejected?.call();
          }
        }
        return null;
      }

      if (supersedes != null) {
        try {
          await marker.update((j) {
            // Acquiring the marker lock may itself have yielded to a peer.
            router.requireAvailable(model, expected: provider);
            j['supersededRequestId'] = supersedes;
          });
        } on FileSystemException {
          error = '无法保存重试状态，未发送新请求，请检查存储空间和权限';
          return null;
        }
      }
      error = null;
      _failedSlot = null;
      _failure = null;
      targetRequest = resume ? null : request;
      if (token.cancelled) return null;
      if (accountChanged()) return null;
      final question = _pendingQuestion(history);
      if (resume && question == null && (answer != null || text.isNotEmpty)) {
        error = '当前没有待回答的问题，请直接恢复回合';
        return null;
      }
      if (pause != null) {
        targetRequest = history.starts[pause['runId']]?['requestId'];
      }
      if (client == null || local == null) {
        error = credentialError ?? _configurationError(model);
        _failedSlot = router.blockedCredential(model);
        rememberRecovery();
        return null;
      }
      final redaction = ReplyRedaction(
        client,
        login,
        local.privateValues,
        complete:
            local.credentialsComplete &&
            login == router.account.api.sessionToken(),
      );
      _turnReplyFilter = redaction.textFilter;
      // Harness deduplicates submit IDs. The checkpoint, not a reused
      // request ID, binds a new resume operation to the paused run.
      if (question != null) {
        try {
          await _answer(question, text, answer);
        } on FormatException {
          error = '回答格式无效，请检查选项、可选数量或自由文本要求';
          return null;
        }
      }
      if (token.cancelled) return null;
      if (accountChanged(answered: question != null)) return null;
      final effectiveLevel = router.settings.profile(model).resolve(thinking);
      void receive(Json event) => conversation.accept(
        event,
        official: model.official,
        level: effectiveLevel,
      );
      void receiveDelta(Json event) {
        if (!_closed && identical(_cancel, token) && !token.cancelled) {
          receive(event);
        }
      }

      final modelClient = retryClient(client, history, redaction);
      final scripts =
          const bool.fromEnvironment('AIDEA_SCRIPT_PROBE') &&
              Platform.isMacOS &&
              !capabilities.mobile
          ? ScriptExecution(
              history,
              request,
              workspace.resolveSymbolicLinksSync(),
            )
          : null;
      final result = await _session.submit(
        request,
        resume ? '' : _redact(text),
        null,
        (_) async => false,
        client: modelClient,
        bindToolDependencies: scripts?.bind,
        cancel: token,
        onDelta: receiveDelta,
        onThinkingDelta: receiveDelta,
        onEvent: (event) {
          if (_closed || !identical(_cancel, token)) return;
          scripts?.observe(event);
          switch (event['type']) {
            case 'runStarted' || 'runResumed':
              _activeTaskRunId = event['runId'] as String?;
            case 'runFinished' || 'runPaused':
              if (event['runId'] == _activeTaskRunId) {
                _activeTaskRunId = null;
                _taskSettled = true;
                _taskClock.stop();
              }
          }
          if (event case {
            'type': 'modelRequested',
            'runId': final String runId,
            'attemptId': final String attemptId,
          } when !resume && !token.cancelled) {
            _streamingReply = (runId: runId, attemptId: attemptId);
          } else if (const {
            'modelAttemptAborted',
            'modelAttemptFailed',
            'modelResponded',
            'runFinished',
            'runPaused',
          }.contains(event['type'])) {
            _streamingReply = null;
          }
          modelClient.observe(event);
          receive(event);
          // Update progress outside the thread without rebuilding the shell on text deltas.
          if (!_closed &&
              const {
                'runStarted',
                'runResumed',
                'runPaused',
                'runFinished',
                'toolStarted',
                'toolFinished',
                'approvalDecided',
              }.contains(event['type'])) {
            notifyListeners();
          }
        },
        logDeltas: false,
        resume: resume,
        expectedPauseSequence: pause?['sequence'],
        disabled: capabilities.disabledTools,
        policy: capabilities.policy(
          local,
          _ask,
          {'provider': model.provider, 'model': model.id},
          scripts: scripts,
          pendingTools: pendingTools,
          pendingIds: pendingIds,
          scheduleCreate: scheduleCreate,
        ),
      );
      // Another Harness writer could checkpoint while model setup was
      // awaiting credentials. A pause receipt may belong to the old run.
      if (!resume &&
          result.status == 'paused' &&
          !(await _session.read()).requests.containsKey(request)) {
        onDraftRejected?.call();
        return null;
      }
      // Keep only the owning identity, never a token or the user's answer.
      // A cold launch may need to unlock account.session before resuming.
      if (result.status == 'paused' && !resume) {
        final owner =
            _runningAccount?.owner ??
            (stamp.epoch == router.account.sessionEpoch
                ? _stopAccount?.owner
                : null);
        if (owner != null) {
          _pauseBinding = (run: result.turnId, owner: owner);
          try {
            await marker.update((j) {
              j['pausedTurn'] = {'runId': result.turnId, 'owner': owner};
            });
          } on FileSystemException {
            error = '无法保存暂停账号信息，请检查存储空间和写入权限。';
          }
        }
      }
      if (model.official) unawaited(router.account.refresh());
      return result;
    } on UnknownEffect {
      targetRequest = null;
      error = '上一项操作的结果无法确认，请先核对工作区。';
      if (!resume) onDraftRejected?.call();
      return null;
    } on ModelUnavailable {
      rethrow;
    } on SessionBusy {
      error = '会话正被占用，请稍后重试';
      return null;
    } catch (_) {
      error = _configurationError(model);
      return null;
    } finally {
      _reject();
      try {
        if (local != null) await capabilities.release(local);
        final history = await _session.read();
        await _settleStoppedReply(history, marker);
        // Calling submit does not guarantee that the journal accepted it.
        // A writer lock, for example, can fail before runStarted.
        final failure = _committedFailure(history, marker);
        if (failure != null && failure.requestId == targetRequest) {
          _failure = failure;
        } else if (_failure == null &&
            // A stopped retry keeps its account-scoped receipt until a new
            // journal run exists. Never reclassify it as an ordinary draft.
            stoppedAccount == null &&
            targetRequest == request &&
            error != null &&
            !token.cancelled &&
            !history.requests.containsKey(request)) {
          _draftHead = history.starts.keys.lastOrNull;
          _failure = (
            requestId: request,
            text: text,
            stage: FailureStage.beforeSubmit,
          );
        }
        _project(history, model.official);
      } finally {
        _turnReplyFilter = null;
        _runningAccount = null;
        _streamingReply = null;
        _stopSnapshot = null;
        _cancel = null;
        continueTurn();
        _request = null;
        _done = null;
        _activeTaskRunId = null;
        _taskSettled = false;
        _taskClock.stop();
        done.complete();
        notifyListeners();
      }
    }
  }

  Future<void>? _closing;
  Future<void> close() => _closing ??= _close();
  Future<void> _close() async {
    _closed = true;
    replyContext?.removeListener(_invalidateDisplay);
    _expiry?.cancel();
    for (final token in _operations.keys) {
      token.cancel();
    }
    if (busy) await cancelAsync();
    await Future.wait(_operations.values.map((done) => done.future));
    _failure = null;
    _unsent.clear();
    _stoppedReplies = const {};
    _unsavedStops.clear();
    _storedReplyFilter = null;
    _displayRead = null;
    await _session.close();
    conversation.dispose();
    dispose();
  }
}
