import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_agent_harness/harness.dart';
import 'package:flutter_agent_harness/questions.dart' show questions;
import '../capabilities/service.dart';
import '../models/config.dart';
import '../models/router.dart';
import 'projection.dart';

enum Decision { once, session, deny }

enum FailureStage { beforeSubmit, failedTurn }

typedef FailedRequest = ({String requestId, String text, FailureStage stage});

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
    this.workspace,
    this.router,
    this.capabilities,
  ) {
    _session = DurableSession(dir, store: store, redactJournal: _redact);
  }
  late final DurableSession _session;
  final Directory workspace;
  final ModelRouter router;
  final CapabilityService capabilities;
  final conversation = Conversation();
  final _pending = <Approval>[];
  List<Approval> get approvals => List.unmodifiable(_pending);
  Cancellation? _cancel;
  Completer<void>? _done;
  bool _closed = false;
  String? _request;
  String? get requestId => _request;
  bool get busy => _done != null;
  String? error;
  FailedRequest? _failure;
  FailureStage? get failureStage => _failure?.stage;

  // Only the latest failed run can be replayed. Never search backwards
  // through successful messages for a candidate.
  FailedRequest? _committedFailure(Transcript history) {
    final start = history.starts.values.lastOrNull;
    if (start == null ||
        history.finishes[start['runId']]?['status'] != 'failed' ||
        start['requestId'] is! String ||
        start['message'] is! String) {
      return null;
    }
    return (
      requestId: start['requestId'] as String,
      text: start['message'] as String,
      stage: FailureStage.failedTurn,
    );
  }

  Future<TurnOutcome?> retry(
    ModelDescriptor model,
    ThinkingLevel thinking,
  ) async {
    if (conversation.status == 'paused') {
      throw StateError('回合已暂停，请使用 resume 恢复');
    }
    final failure = _failure;
    if (failure == null) throw StateError('没有可重试的失败请求');
    return send(model, thinking, failure.text);
  }

  bool _official = false;
  Set<String> _private = {};
  String _redact(String text) {
    for (final value in _private) {
      text = text.replaceAll(value, '[redacted]');
    }
    return text;
  }

  Future<void> restore(bool official) async {
    _official = official;
    final history = await _session.read();
    if (!busy && !_closed) {
      if (_failure?.stage != FailureStage.beforeSubmit) {
        _failure = _committedFailure(history);
      }
      conversation.restore(history, official: official);
    }
  }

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
    item._session = decision == Decision.session && item.supportsSession;
    item._answer.complete(decision != Decision.deny);
    notifyListeners();
  }

  void _reject() {
    for (final item in _pending.toList()) {
      decide(item, Decision.deny);
    }
  }

  Future<void> cancelAsync() async {
    final token = _cancel;
    if (token == null) {
      if (conversation.status == 'paused') {
        await _session.cancelPaused(newId());
        await restore(_official);
      }
      return;
    }
    final done = _done;
    final receipt = _session.cancelAsync(_request!);
    token.cancel();
    _reject();
    await receipt;
    await done?.future;
  }

  Future<void> _answer(
    Transcript history,
    String input,
    QuestionAnswer? answer,
  ) async {
    final id = history.pause!['checkpoint']['next']['questionId'];
    final question = questions(
      history.events,
    ).singleWhere((q) => q['questionId'] == id);
    if (question['status'] != 'pending') return;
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
  }) async {
    if (_closed || busy) throw StateError('会话正忙或已关闭');
    if (resume != (conversation.status == 'paused')) {
      throw StateError(resume ? '没有待恢复的回合' : '回合已暂停，请使用 resume 恢复');
    }
    _failure = null;
    _official = model.official;
    final done = _done = Completer<void>();
    final token = _cancel = Cancellation();
    final request = _request = newId();
    error = null;
    notifyListeners();
    LocalCapabilities? local;
    var submitted = false;
    try {
      final history = resume ? await _session.read() : null;
      final pause = history?.pause;
      if (resume && pause == null) throw StateError('没有待恢复的回合');
      final client = await router.client(model, thinking);
      local = await capabilities.open(workspace);
      if (token.cancelled) return null;
      _private = {
        client.key,
        ...client.credentialValues,
        ...local.environment.values,
        router.account.api.sessionToken() ?? '',
      }..remove('');
      // Harness deduplicates submit IDs. The checkpoint, not a reused
      // request ID, binds a new resume operation to the paused run.
      if (pause?['reason'] == 'awaitingAnswer') {
        try {
          await _answer(history!, text, answer);
        } on FormatException {
          error = '回答格式无效，请检查选项、可选数量或自由文本要求';
          return null;
        }
      }
      if (token.cancelled) return null;
      void receive(Json event) =>
          conversation.accept(event, official: model.official);
      submitted = true;
      final result = await _session.submit(
        request,
        resume ? '' : _redact(text),
        null,
        (_) async => false,
        client: client,
        cancel: token,
        onDelta: receive,
        onThinkingDelta: receive,
        onEvent: receive,
        logDeltas: false,
        resume: resume,
        expectedPauseSequence: pause?['sequence'],
        disabled: capabilities.settings.disabledTools,
        policy: capabilities.policy(local, _ask, {
          'provider': model.provider,
          'model': model.id,
        }),
      );
      if (model.official) unawaited(router.account.refresh());
      return result;
    } catch (_) {
      if (!submitted && !resume && !token.cancelled) {
        _failure = (
          requestId: request,
          text: text,
          stage: FailureStage.beforeSubmit,
        );
      }
      error = model.official && !router.account.signedIn
          ? '请先登录 AIdea 或选择自配模型'
          : '请检查工作区、密钥和模型配置后重试';
      return null;
    } finally {
      _reject();
      try {
        if (local != null) await capabilities.release(local);
        final history = await _session.read();
        if (submitted) {
          final failure = _committedFailure(history);
          if (failure != null && (failure.requestId == request || resume)) {
            _failure = failure;
          }
        }
        conversation.restore(history, official: model.official);
      } finally {
        _private.clear();
        _cancel = null;
        _request = null;
        _done = null;
        done.complete();
        notifyListeners();
      }
    }
  }

  Future<void> close() async {
    _closed = true;
    if (busy) await cancelAsync();
    _failure = null;
    await _session.close();
    conversation.dispose();
    dispose();
  }
}
