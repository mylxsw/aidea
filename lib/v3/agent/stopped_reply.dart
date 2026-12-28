import 'package:flutter_agent_harness/harness.dart';
import 'reply_text_filter.dart';

/// Display evidence for a user-stopped streaming reply. It isn't a completed
/// assistant message and never participates in model context.
typedef StoppedReply = ({
  String runId,
  String requestId,
  String text,
  String? owner,
});

const _filteredVersion = 1;
Json stoppedReplyRecord(StoppedReply reply) => {
  'version': _filteredVersion,
  'owner': reply.owner,
  'requestId': reply.requestId,
  'text': reply.text,
};

Map<String, StoppedReply> readStoppedReplies(
  Transcript history,
  Object? saved,
) {
  final replies = <String, StoppedReply>{};
  if (saved is! Map) return replies;
  for (final event in history.events) {
    if (event case {
      'type': 'cancelRequested',
      'runId': final String runId,
      'requestId': final String requestId,
    }) {
      if (history.finishes[runId]?['status'] != 'cancelled' ||
          history.starts[runId]?['requestId'] != requestId) {
        continue;
      }
      if (saved[runId] case final Map row when row['requestId'] == requestId) {
        final trusted = switch (row) {
          {'version': _filteredVersion, 'owner': String owner, 'text': String _}
              when owner.isNotEmpty =>
            true,
          _ => false,
        };
        replies[runId] = (
          runId: runId,
          requestId: requestId,
          // Legacy rows have neither a credential snapshot nor account
          // provenance. Keep their position without exposing their text.
          text: trusted ? filterReplySyntax(row['text'] as String) : '',
          owner: trusted ? row['owner'] as String : null,
        );
      }
    }
  }
  return replies;
}
