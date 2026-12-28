import 'dart:io';

import 'package:flutter_agent_harness/credential_redaction.dart';
import 'package:flutter_agent_harness/harness.dart';
import '../capabilities/service.dart';
import '../models/config.dart';
import '../models/router.dart';
import '../security/secret_store.dart';
import 'credential_text_stream.dart';
import 'reply_text_filter.dart';

/// Read the current noninteractive sources before projecting stored replies.
/// A value can become a credential after a plain-text reply was written.
Future<ReplyTextFilter> storedReplyFilter(
  Transcript history,
  ModelRouter router,
  CapabilityService capabilities,
  Directory workspace,
  ModelDescriptor? Function() currentModel, {
  bool hasStoppedReplies = false,
}) async {
  final hasReplies = history.events.any(
    (event) =>
        const {
          'runFinished',
          'modelResponded',
          'replyRegenerated',
        }.contains(event['type']) &&
        const ['answer', 'text', 'content'].any((key) => event[key] is String),
  );
  return hasReplies || hasStoppedReplies
      ? replyContextFilter(router, capabilities, workspace, currentModel())
      : ReplyTextFilter([?router.account.api.sessionToken()]);
}

Future<ReplyTextFilter> replyContextFilter(
  ModelRouter router,
  CapabilityService capabilities,
  Directory workspace,
  ModelDescriptor? model,
) async {
  final login = router.account.api.sessionToken();
  final epoch = router.account.credentialRevision;
  final credentials = <String>{?login};
  if (model != null) {
    try {
      final client = await router.client(model, ThinkingLevel.off);
      credentials.addAll([client.key, ...client.credentialValues]);
    } on ProviderCredentialsUnavailable {
      return ReplyTextFilter.withheld();
    } on KeychainUnavailable {
      return ReplyTextFilter.withheld();
    } catch (_) {
      // A model configured in historical metadata may no longer be usable.
    }
  }
  final mcp = await capabilities.replyCredentials(workspace);
  if (!mcp.complete ||
      epoch != router.account.credentialRevision ||
      login != router.account.api.sessionToken()) {
    return ReplyTextFilter.withheld();
  }
  credentials.addAll(mcp.values);
  return ReplyTextFilter(credentials);
}

const replyHistoryUnavailable = '暂无法确认历史内容中的凭据，请恢复凭据访问后重试。';

bool _needsCredentialSnapshot(Json message) =>
    message['role'] != 'user' ||
    !const {null, 'steer', 'queue'}.contains(message['origin']);

bool historyNeedsCredentialSnapshot(Transcript history, {String? beforeRun}) =>
    history
        .modelHistory(beforeRunId: beforeRun, includeTools: beforeRun == null)
        .any(_needsCredentialSnapshot) ||
    beforeRun == null &&
        history.effectiveEvents.any((e) => e['type'] == 'compactionCommitted');

/// A single turn's authorized credentials. The adapter exposes them as
/// evidence filters only and never includes them in the wire request.
class ReplyRedaction {
  ReplyRedaction(
    WireClient client,
    String? login,
    Iterable<String> mcp, {
    required this.complete,
  }) : _credentials = {client.key, ...client.credentialValues, ?login, ...mcp};

  final Set<String> _credentials;
  late final Set<String> values = replyCredentialForms(_credentials);
  late final ReplyTextFilter textFilter = ReplyTextFilter(_credentials);
  final bool complete;
  static const _hidden = '回复已隐藏，无法确认凭据脱敏。';

  String known(String text) => textFilter.known(text);

  String _prose(String text) => textFilter.prose(text);

  bool _sensitive(Object? value) => switch (value) {
    String text => _prose(text) != text,
    List data => data.any(_sensitive),
    Map data => data.entries.any(
      (entry) => _sensitive(entry.key) || _sensitive(entry.value),
    ),
    _ => matchesCredentialScalar(value, values),
  };

  Object? continuation(Object? value, String adapter) {
    if (!complete) return null;
    if (adapter == 'openai-chat' && value is String) return _prose(value);
    // Provider continuations may have signatures. Never modify their fields.
    return _sensitive(value) ? null : value;
  }

  // The Harness keeps live tool results and preambles in the current turn
  // before they go through journal projection. Sanitize only the wire copy.
  Json requestHistory(Json message) {
    if (!complete && _needsCredentialSnapshot(message)) {
      throw const ModelError('credentialRedactionUnavailable');
    }
    final safe = Json.of(message);
    for (final field in const [
      'text',
      'preamble',
      'arguments',
      'calls',
      'result',
      'name',
      'providerId',
      'toolCallId',
    ]) {
      if (safe[field] case final String text
          when field == 'preamble' ||
              field == 'text' && message['role'] == 'assistant') {
        safe[field] = _prose(text);
      } else if (safe.containsKey(field)) {
        safe[field] = _knownPayload(safe[field]);
      }
    }
    if (safe.remove('continuation') case {
      'adapter': final String adapter,
      'data': final data,
    }) {
      if (continuation(data, adapter) case final sanitized?) {
        safe['continuation'] = {'adapter': adapter, 'data': sanitized};
      }
    }
    return safe;
  }

  Object? _knownPayload(Object? value) => switch (value) {
    String text => known(text),
    List data => data.map(_knownPayload).toList(),
    Map data => {
      for (final entry in data.entries)
        known(entry.key as String): _knownPayload(entry.value),
    },
    _ => matchesCredentialScalar(value, values) ? redactedCredential : value,
  };

  Stream<ModelDelta> stream(
    Stream<ModelDelta> source,
    Cancellation cancel, {
    required String adapter,
    void Function(String, Duration)? onThinking,
  }) async* {
    final answer = textFilter.stream();
    final syntax = CredentialTextStream();
    final thinking = StringBuffer();
    final elapsed = Stopwatch();
    var withheld = false;
    await for (final event in source) {
      if (cancel.cancelled) return;
      switch (event) {
        case TextDelta(:final text):
          if (complete) {
            final safe = answer.add(syntax.add(text));
            if (safe.isNotEmpty) yield TextDelta(safe);
          } else if (!withheld && text.isNotEmpty) {
            withheld = true;
            yield TextDelta(_hidden);
          }
        case ThinkingDelta(:final text):
          if (complete) {
            elapsed.start();
            thinking.write(text);
          }
        case ResponseModelReported(:final model):
          if (complete) yield ResponseModelReported(_prose(model));
        case AttemptCompleted(:final reason, :final raw, :final continuation):
          final tail = answer.add(syntax.flush(), flush: true);
          if (tail.isNotEmpty) yield TextDelta(tail);
          if (thinking.isNotEmpty) {
            // Headers, URLs and JSON escapes can span arbitrary chunks.
            final safe = _prose(thinking.toString());
            thinking.clear();
            if (safe.isNotEmpty && !cancel.cancelled) {
              onThinking?.call(safe, elapsed.elapsed);
              yield ThinkingDelta(safe);
            }
          }
          if (cancel.cancelled) return;
          yield AttemptCompleted(
            reason,
            complete ? _prose(raw) : reason,
            continuation: this.continuation(continuation, adapter),
          );
        case CallFragment():
          // A proposal can reach approvals and the journal before a final
          // answer. Without a reliable snapshot its raw fields are not safe.
          if (!complete) {
            throw const ModelError('credentialRedactionUnavailable');
          }
          yield event;
        case UsageReported():
          yield event;
      }
    }
  }
}
