import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_agent_harness/harness.dart';
import 'package:flutter_agent_harness/questions.dart' show questions, wallClock;
import 'package:flutter_agent_harness/session.dart' show Session;
import '../capabilities/config.dart' show ApprovalMode;
import '../capabilities/service.dart';
import '../models/config.dart';
import '../models/router.dart';
import '../security/secret_store.dart';
import '../settings/store.dart';
import 'projection.dart';
import 'retry.dart';
import 'session_lock.dart';

enum Decision { once, session, deny }

enum FailureStage { beforeSubmit, failedTurn }

typedef FailedRequest = ({String requestId, String text, FailureStage stage});

enum ReplyHistoryAction { regenerate, delete, undo }

typedef ReplyHistoryRevision = ({String workspace, int sequence});

class ReplyHistoryEdit {
  const ReplyHistoryEdit.regenerate({
    required this.operationId,
    required this.expected,
    required String runId,
    required ModelDescriptor this.model,
  }) : action = ReplyHistoryAction.regenerate,
       target = runId;

  const ReplyHistoryEdit.delete({
    required this.operationId,
    required this.expected,
    required String runId,
  }) : action = ReplyHistoryAction.delete,
       target = runId,
       model = null;

  const ReplyHistoryEdit.undo({
    required this.operationId,
    required this.expected,
    required String deletedOperationId,
  }) : action = ReplyHistoryAction.undo,
       target = deletedOperationId,
       model = null;

  final ReplyHistoryAction action;
  final String operationId, target;
  final ReplyHistoryRevision expected;
  final ModelDescriptor? model;

  // The app uses the Harness model tag to correlate the reply commit with
  // the route prepared in its own index.
  String get modelBinding =>
      jsonEncode([model!.provider, model!.id, operationId]);
}

typedef VisibleReply = ({String body, int? version});

typedef SessionRoute = (ModelDescriptor, ThinkingLevel);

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
    this.scheduleCreation,
  }) : _workspace = workspace,
       _directory = (lockDirectory ?? dir).resolveSymbolicLinksSync() {
    _session = _openJournal(dir, store, workspace);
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
  ({String runId, int sequence, String? questionId})? _pause;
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

  bool get acceptsText {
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
    _replyRouteCommits = {
      for (final event in history.events)
        if (event['type'] == 'replyRegenerated')
          if (event['model'] case final String binding) binding,
    };
  }

  void _project(Transcript history, bool official) {
    _recordReplyRouteCommits(history);
    _replyVersions = {
      for (final turn in history.visibleTurns)
        if (turn.answer != null) turn.runId: turn.version,
    };
    _replyHistoryRevision = (
      workspace: workspace.path,
      sequence: history.sequence,
    );
    final pause = history.pause;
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
    conversation.restore(history, official: official);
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
          final history = await next.read();
          if (history.workspace != root.path ||
              (!reload && history.pause != null)) {
            throw StateError('目标工作区状态异常');
          }
          final retry = AtomicJson(File('${directory.path}/retry.json'));
          final FailedRequest? committed;
          try {
            committed = _committedFailure(history, retry);
          } finally {
            await retry.close();
          }
          if (_closed) throw StateError('会话已关闭');
          await commit(() {
            // Only pre-submit failures lack a durable copy. Never journal
            // their original text or replay it against a different root.
            if (_failure?.stage == FailureStage.beforeSubmit) {
              _unsent[workspace.path] = (_failure!, _draftHead, error);
            }
            _workspace = root;
            _session = next;
            final parked = _unsent.remove(root.path);
            final valid =
                parked != null && parked.$2 == history.starts.keys.lastOrNull;
            _failure = valid ? parked.$1 : committed;
            _draftHead = valid ? parked.$2 : null;
            error = valid ? parked.$3 : null;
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
  final conversation = Conversation();
  final _pending = <Approval>[];
  List<Approval> get approvals => List.unmodifiable(_pending);
  Cancellation? _queued;
  Cancellation? _cancel;
  Completer<void>? _held;
  Timer? _timer;
  DateTime? _scheduled;
  DateTime? get scheduled => _scheduled;
  bool get held => _held != null;
  bool get canHold => _cancel?.cancelled == false && approvals.isEmpty;

  void hold({Duration? resumeAfter}) {
    if (!canHold || _closed) return;
    _held ??= Completer<void>();
    _timer?.cancel();
    _scheduled = null;
    if (resumeAfter != null) {
      _scheduled = DateTime.now().add(resumeAfter);
      _timer = Timer(resumeAfter, continueTurn);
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
    if (!_closed) notifyListeners();
  }

  Completer<void>? _done;
  bool _closed = false;
  String? _request;
  String? get requestId => _request;
  bool get busy => _queued != null || _done != null;
  String? error;
  String? get capabilityWarning {
    final unavailable = capabilities.unavailableFor(workspace);
    return unavailable.isEmpty
        ? null
        : '部分 MCP 服务不可用（${unavailable.join('、')}），请检查服务器配置和凭据。其余功能可用。';
  }

  FailedRequest? _failure;
  String? _draftHead;
  final _unsent = <String, (FailedRequest, String?, String?)>{};
  String? get failedRequestId => _failure?.requestId;
  FailureStage? get failureStage => _failure?.stage;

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

  Future<Transcript> _refresh(
    AtomicJson marker,
    bool official, {
    ReplyHistoryWriter? replyWriter,
    bool recoverInterrupted = false,
  }) async {
    var history = replyWriter == null
        ? await _session.read()
        : await replyWriter.read(_session);
    // Under the session lock, checkpoint unanswered approvals without
    // resubmitting the prompt or executing the proposed effect.
    if (recoverInterrupted &&
        history.interrupted.isNotEmpty &&
        await _session.recover()) {
      history = await _session.read();
    }
    if (_closed) throw StateError('会话已关闭');
    final head = history.starts.keys.lastOrNull;
    if (_failure?.stage != FailureStage.beforeSubmit || _draftHead != head) {
      _failure = _committedFailure(history, marker);
    }
    _project(history, official);
    return history;
  }

  Future<TurnOutcome?> retry(
    ModelDescriptor model,
    ThinkingLevel thinking, {
    String? expectedRequestId,
  }) async {
    // Pin even an implicit retry to the selection visible before queuing.
    final target = expectedRequestId ?? failedRequestId;
    if (target == null) {
      throw StateError(_pause == null ? '没有可重试的失败请求' : '回合已暂停，请使用 resume 恢复');
    }
    return _dispatch(model, thinking, '', retryTarget: target);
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
          if (edit.model case final model?) {
            if (conversation.replyUsedTools(history, edit.target)) {
              throw StateError('包含工具调用的回复不能重新生成');
            }
            final provider = router.requireAvailable(model);
            final wire = await router.client(model, thinking);
            if (token.cancelled) return null;
            router.requireAvailable(model, expected: provider);
            _private = {
              wire.key,
              ...wire.credentialValues,
              router.account.api.sessionToken() ?? '',
            }..remove('');
            client = retryClient(wire, history, regenerating: true);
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
                latest = await _refresh(marker, _official, replyWriter: writer);
              } else {
                _project(committed.history, _official);
              }
            }
            return committed;
          } catch (_) {
            // Failed edits can still append accounting evidence, and a fault
            // after the journal commit must preserve the prepared route.
            if (!_closed) {
              latest = await _refresh(marker, _official, replyWriter: writer);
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
          _private.clear();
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
  Set<String> _private = {};
  String _redact(String text) {
    for (final value in _private) {
      text = text.replaceAll(value, '[redacted]');
    }
    return text;
  }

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
    return body == null ? null : (body: body, version: turn!.version);
  }

  Future<void> restore(bool official) => _exclusive((marker) async {
    _official = official;
    // A desktop journal may still have another live owner.
    await _refresh(marker, official, recoverInterrupted: capabilities.mobile);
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
          await _refresh(marker, _official);
          if (!_closed) notifyListeners();
        });
      }
      return;
    }
    final done = _done;
    final receipt = _session.cancelAsync(_request!);
    token.cancel();
    continueTurn();
    _reject();
    await receipt;
    await done?.future;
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
  }) => _dispatch(model, thinking, text, resume: resume, answer: answer);

  Future<TurnOutcome?> _dispatch(
    ModelDescriptor model,
    ThinkingLevel thinking,
    String text, {
    String? retryTarget,
    bool resume = false,
    QuestionAnswer? answer,
  }) async {
    if (_closed || busy || _switching) throw StateError('会话正忙或已关闭');
    final scheduleCreate = scheduleCreation?.call(
      _journalDirectory,
      workspace.path,
    );
    final target = _pause;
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
        if (resume && target != _pause) {
          throw StateError('暂停目标已变更，请重新确认');
        }
        if (resume != (history.pause != null)) {
          throw StateError(resume ? '没有待恢复的回合' : '回合已暂停，请使用 resume 恢复');
        }
        if (!resume && answer != null) throw StateError('当前没有待回答的问题');
        final previous = _failure;
        String? retryOf;
        if (retryTarget != null) {
          if (previous == null || previous.requestId != retryTarget) {
            throw StateError('重试目标已变更，请重新选择失败请求');
          }
          text = previous.text;
          retryOf = previous.stage == FailureStage.failedTurn
              ? history.starts.keys.last
              : retryParent(previous.requestId);
        }
        final pendingTools = <String>{};
        final pause = history.pause;
        if (pause != null && pause['reason'] == 'awaitingApproval') {
          final calls = pause['checkpoint']?['next']?['calls'];
          if (calls is! List || calls.isEmpty) {
            throw StateError('审批记录不完整，请取消任务');
          }
          for (final call in calls) {
            pendingTools.add(call['name'] as String);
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
          marker,
          answer,
          provider,
          retryOf,
          scheduleCreate,
        );
      }, waiting: waiting);
    } on StateError {
      if (waiting.cancelled) return null;
      rethrow;
    }
  }

  String _configurationError(ModelDescriptor model) =>
      model.official && !router.account.signedIn
      ? '请先登录 AIdea 或选择自配模型'
      : '请检查工作区、密钥和模型配置后重试';

  Future<TurnOutcome?> _submit(
    ModelDescriptor model,
    ThinkingLevel thinking,
    String text,
    Transcript history,
    Set<String> pendingTools,
    AtomicJson marker,
    QuestionAnswer? answer,
    ModelProviderConfig? provider,
    String? retryOf,
    Tool? scheduleCreate,
  ) async {
    final pause = history.pause;
    final resume = pause != null;
    final previous = _failure;
    final done = _done = Completer<void>();
    final token = _cancel = Cancellation();
    final request = _request = retryRequestId(retryOf);
    notifyListeners();
    TurnCapabilities? local;
    String? targetRequest;
    try {
      // Both credential stores can yield to a peer editing settings. Even if
      // preparation fails, distinguish a removed binding from a retryable draft.
      WireClient? client;
      String? credentialError;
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
      } on KeychainUnavailable {
        credentialError = '模型密钥暂时无法读取。请先授权访问钥匙串，再重试消息。';
      } catch (_) {
        // A missing key still supersedes the old failure if the binding is valid.
        client = null;
      }
      if (token.cancelled) return null;
      router.requireAvailable(model, expected: provider);

      if (previous != null && previous.stage == FailureStage.failedTurn) {
        try {
          await marker.update((j) {
            // Acquiring the marker lock may itself have yielded to a peer.
            router.requireAvailable(model, expected: provider);
            j['supersededRequestId'] = previous.requestId;
          });
        } on FileSystemException {
          error = '无法保存重试状态，未发送新请求，请检查存储空间和权限';
          return null;
        }
      }
      error = null;
      _failure = null;
      targetRequest = resume ? null : request;
      if (token.cancelled) return null;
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
        return null;
      }
      _private = {
        client.key,
        ...client.credentialValues,
        ...local.privateValues,
        router.account.api.sessionToken() ?? '',
      }..remove('');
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
      final effectiveLevel = router.settings.profile(model).resolve(thinking);
      void receive(Json event) => conversation.accept(
        event,
        official: model.official,
        level: effectiveLevel,
      );
      final modelClient = retryClient(
        client,
        history,
        retrying: retryOf != null,
      );
      final result = await _session.submit(
        request,
        resume ? '' : _redact(text),
        null,
        (_) async => false,
        client: modelClient,
        cancel: token,
        onDelta: receive,
        onThinkingDelta: receive,
        onEvent: (event) {
          if (modelClient is RetryClient) modelClient.observe(event);
          receive(event);
          // Update progress outside the thread without rebuilding the shell on text deltas.
          if (!_closed &&
              const {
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
          pendingTools: pendingTools,
          scheduleCreate: scheduleCreate,
        ),
      );
      if (model.official) unawaited(router.account.refresh());
      return result;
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
        // Calling submit does not guarantee that the journal accepted it.
        // A writer lock, for example, can fail before runStarted.
        final failure = _committedFailure(history, marker);
        if (failure != null && failure.requestId == targetRequest) {
          _failure = failure;
        } else if (_failure == null &&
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
        _private.clear();
        _cancel = null;
        continueTurn();
        _request = null;
        _done = null;
        done.complete();
        notifyListeners();
      }
    }
  }

  Future<void>? _closing;
  Future<void> close() => _closing ??= _close();
  Future<void> _close() async {
    _closed = true;
    _expiry?.cancel();
    for (final token in _operations.keys) {
      token.cancel();
    }
    if (busy) await cancelAsync();
    await Future.wait(_operations.values.map((done) => done.future));
    _failure = null;
    _unsent.clear();
    await _session.close();
    conversation.dispose();
    dispose();
  }
}
