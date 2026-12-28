import 'package:flutter_agent_harness/harness.dart';
import 'package:flutter_agent_harness/model.dart' show ModelCredentialSource;
import 'reply_redaction.dart';

// The journal persists requestId atomically with runStarted. Give each attempt
// its own idempotency key and link only explicit retries to the failed run.
String retryRequestId(String? parent) =>
    parent == null ? newId() : 'retry:$parent:${newId()}';

String? retryParent(Object? request) {
  if (request is! String || !request.startsWith('retry:')) return null;
  return RegExp(
    r'^retry:([a-f0-9]{32}):[a-f0-9]{32}$',
  ).firstMatch(request)?.group(1);
}

// A retry is a new journal attempt, but its synthetic user input must not
// move the original question past tool calls already made on its behalf.
RetryClient retryClient(
  WireClient wire,
  Transcript history,
  ReplyRedaction redaction, {
  bool regenerating = false,
  void Function(String, Duration)? onThinking,
}) {
  final omit = <int>{};
  var index = 0;
  for (final e in history.effectiveEvents) {
    if (e['type'] != 'runStarted' && e['type'] != 'inputApplied') continue;
    if (e['type'] == 'runStarted' && retryParent(e['requestId']) != null) {
      omit.add(regenerating ? index : e['sequence'] as int);
    }
    index++;
  }
  return RetryClient._(wire, omit, regenerating, redaction, onThinking);
}

class RetryClient
    implements
        ModelClient,
        ModelInstructions,
        TokenCounter,
        StreamingMode,
        ModelCredentialSource {
  RetryClient._(
    this.wire,
    this.omit,
    this.regenerating,
    this.redaction,
    this._onThinking,
  );
  final WireClient wire;
  final Set<int> omit;
  final bool regenerating;
  final ReplyRedaction redaction;
  final void Function(String, Duration)? _onThinking;

  // The current attempt is appended after the history snapshot. Use the
  // actual journal sequence so later steering inputs are never suppressed.
  void observe(Json event) {
    if (event['type'] == 'runStarted' &&
        retryParent(event['requestId']) != null) {
      omit.add(event['sequence'] as int);
    }
  }

  // ContextPlanner tags user inputs with their journal sequence. Regeneration
  // instead supplies an uncompressed prefix with just role and text.
  List<Json> _filter(List<Json> messages) {
    var index = 0;
    return [
      for (final message in messages)
        if (message['role'] != 'user' ||
            !omit.contains(regenerating ? index++ : message['sourceSequence']))
          redaction.requestHistory(message),
    ];
  }

  @override
  String get adapter => wire.adapter;
  @override
  String? get instructions => wire.instructions;
  @override
  bool get streaming => wire.streaming;
  @override
  Iterable<String> get credentialValues => redaction.values;

  @override
  Future<int?> countInput(
    List<Json> messages,
    Map<String, Json> schemas,
    Cancellation cancel,
  ) => wire.countInput(_filter(messages), schemas, cancel);

  @override
  Stream<ModelDelta> stream(
    List<Json> history,
    Map<String, Json> schemas,
    Cancellation cancel,
  ) => redaction.stream(
    wire.stream(_filter(history), schemas, cancel),
    cancel,
    adapter: adapter,
    onThinking: _onThinking,
  );
}
