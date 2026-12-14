import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_agent_harness/harness.dart';
import '../capabilities/service.dart';
import '../models/config.dart';
import '../models/router.dart';
import 'projection.dart';

enum Decision { once, session, deny }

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
    if (!busy && !_closed) conversation.restore(history, official: official);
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

  Future<TurnOutcome?> send(
    ModelDescriptor model,
    ThinkingLevel thinking,
    String text, {
    bool resume = false,
  }) async {
    if (_closed || busy) throw StateError('会话正忙或已关闭');
    _official = model.official;
    final done = _done = Completer<void>();
    final token = _cancel = Cancellation();
    final request = _request = newId();
    error = null;
    notifyListeners();
    LocalCapabilities? local;
    try {
      final pause = resume ? (await _session.read()).pause : null;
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
      if (pause?['reason'] == 'awaitingAnswer' && text.isNotEmpty) {
        await _session.answer(
          pause!['checkpoint']['next']['questionId'],
          newId(),
          text: _redact(text),
        );
      }
      void receive(Json event) =>
          conversation.accept(event, official: model.official);
      final result = await _session.submit(
        request,
        _redact(text),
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
      error = model.official && !router.account.signedIn
          ? '请先登录 AIdea 或选择自配模型'
          : '请检查工作区、密钥和模型配置后重试';
      return null;
    } finally {
      _reject();
      try {
        if (local != null) await capabilities.release(local);
        conversation.restore(await _session.read(), official: model.official);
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
    await _session.close();
    conversation.dispose();
    dispose();
  }
}
