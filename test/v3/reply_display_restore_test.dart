import 'dart:async';
import 'dart:io';

import 'package:askaide/v3/agent/projection.dart';
import 'package:askaide/v3/agent/reply_text_filter.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:askaide/v3/settings/store.dart';
import 'package:flutter_agent_harness/harness.dart';
import 'package:flutter_test/flutter_test.dart';

import 'batch6b_reply_harness_test.dart' show openReplyPeer;
import 'fixture.dart';
import 'review_regression_test.dart' as host;

class _ReadGate extends Memory {
  String? holdSlot;
  final started = Completer<void>();
  final release = Completer<void>();
  final returned = Completer<void>();

  @override
  Future<String?> read(String key) async {
    final value = await super.read(key);
    if (key == holdSlot) {
      holdSlot = null;
      started.complete();
      await release.future;
      returned.complete();
    }
    return value;
  }
}

class _Fixture extends Fixture {
  final _gate = _ReadGate();
  @override
  _ReadGate get memory => _gate;
}

void main() {
  test('restoration updates only eligible historical reply text', () {
    const value = 'fixture-private-display-value';
    final unreadable = ReplyTextFilter.withheld();
    final history = Transcript.fold([
      {
        'type': 'runStarted',
        'sequence': 1,
        'runId': 'original',
        'message': 'question',
      },
      {
        'type': 'runFinished',
        'sequence': 2,
        'runId': 'original',
        'status': 'completed',
        'answer': 'superseded $value',
      },
      {
        'type': 'replyRegenerated',
        'sequence': 3,
        'runId': 'original',
        'attemptId': 'replacement',
        'answer': 'replacement $value',
        'model': '["local","alternate"]',
      },
      {
        'type': 'runStarted',
        'sequence': 4,
        'runId': 'removed',
        'message': 'old question',
      },
      {
        'type': 'runFinished',
        'sequence': 5,
        'runId': 'removed',
        'status': 'completed',
        'answer': 'deleted $value',
      },
      {
        'type': 'replyDeleted',
        'sequence': 6,
        'runId': 'removed',
        'operationId': 'delete-original',
      },
    ]);
    final conversation = Conversation();
    addTearDown(conversation.dispose);
    conversation.restore(
      history,
      official: false,
      filterReply: unreadable.prose,
    );
    expect(conversation.replyBody('original'), contains('回复已隐藏'));
    expect(conversation.replyBody('removed'), isNull);
    conversation.accept({
      'type': 'runStarted',
      'sequence': 7,
      'runId': 'live',
      'message': 'currently running',
    }, official: false);
    conversation.accept({
      'type': 'textDelta',
      'runId': 'live',
      'attemptId': 'live-attempt',
      'text': 'live prefix',
    }, official: false);
    conversation.accept({
      'type': 'approvalRequested',
      'sequence': 8,
      'runId': 'live',
      'toolCallId': 'pending',
    }, official: false);
    final approval = conversation.timeline.last;

    final edited = Transcript.fold([
      ...history.events,
      {
        'type': 'replyRegenerated',
        'sequence': 9,
        'runId': 'original',
        'attemptId': 'peer-replacement',
        'answer': 'peer replacement $value',
        'model': '["local","alternate"]',
      },
    ]);
    conversation.restoreReplyText(
      edited,
      ReplyTextFilter([value]).prose,
      settledRuns: {'original', 'removed'},
    );

    expect(conversation.replyBody('original'), 'peer replacement [redacted]');
    expect(conversation.replyBody('removed'), isNull);
    expect(conversation.deletedReply('removed'), 'delete-original');
    final receipts = conversation.timeline.where(
      (entry) =>
          entry.kind == TimelineKind.modelResponded &&
          entry.runId == 'original',
    );
    expect(receipts.single.data['answer'], 'peer replacement [redacted]');
    expect(receipts.single.data['model'], {
      'provider': 'local',
      'model': 'alternate',
    });
    expect(
      conversation.timeline.any(
        (entry) => entry.data['answer'].toString().startsWith('deleted '),
      ),
      isFalse,
    );
    expect(conversation.status, 'running');
    expect(conversation.attempts['live-attempt']?.text, 'live prefix');
    expect(identical(conversation.timeline.last, approval), isTrue);
  });

  test(
    'late recovery cannot restore a superseded workspace projection',
    () async {
      final f = _Fixture();
      await host.start(f);
      addTearDown(() {
        if (!f.memory.release.isCompleted) f.memory.release.complete();
      });

      final agent = f.app.agent;
      final provider = ModelProviderConfig('local', f.url);
      const marker = 'fixture-withheld-marker';
      final id = await agent.create('workspace replay', model: host.custom);
      final directory = Directory('${f.support.path}/sessions/$id');
      final writer = await FileSessionRepository(directory).open();
      try {
        writer.record({'type': 'runStarted', 'runId': 'r', 'message': 'seed'});
        writer.record({
          'type': 'runFinished',
          'runId': 'r',
          'status': 'completed',
          'answer': 'locator $marker end.',
        });
      } finally {
        writer.close();
      }
      final journal = File('${directory.path}/events.jsonl');
      final before = journal.readAsBytesSync();
      final session = await agent.open(id);
      expect(session.visibleReply('r')?.body, contains('回复已隐藏'));

      f.memory.holdSlot = V3SettingsStore.providerSlot(provider);
      await f.app.models.credentials(
        provider,
        key: '',
        headers: {'X-Gateway': marker},
      );
      await f.memory.started.future.timeout(const Duration(seconds: 5));
      final other = f.root.createTempSync('other-scope');
      await agent.changeWorkspace(id, other);
      expect(session.visibleReply('r'), isNull);
      await f.app.models.forget(provider);
      await agent.changeWorkspace(id, f.work);
      expect(session.visibleReply('r')?.body, contains('回复已隐藏'));

      f.memory.release.complete();
      await f.memory.returned.future;
      await Future<void>.delayed(Duration.zero);
      expect(session.visibleReply('r')?.body, contains('回复已隐藏'));

      await f.app.models.credentials(
        provider,
        key: '',
        headers: {'X-Gateway': marker},
      );
      for (var i = 0; i < 100; i++) {
        if (session.visibleReply('r')?.body == 'locator [redacted] end.') break;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(session.visibleReply('r')?.body, 'locator [redacted] end.');
      expect(journal.readAsBytesSync(), before);
    },
  );

  for (final (peerEdit, undo, preload) in [
    (false, false, true),
    (false, true, true),
    (true, false, true),
    (true, true, true),
    (true, false, false),
    (true, true, false),
  ]) {
    test('search discards a read started before ${undo ? 'undo' : 'delete'} '
        '(peer edit: $peerEdit, preloaded: $preload)', () async {
      final f = _Fixture();
      await host.start(f);
      addTearDown(() {
        if (!f.memory.release.isCompleted) f.memory.release.complete();
      });
      final provider = ModelProviderConfig('local', f.url);
      const privateValue = 'fixture-search-edit-credential';
      const answer = 'locator [redacted] end.';
      await f.app.models.credentials(
        provider,
        key: '',
        headers: {'X-Gateway': privateValue},
      );
      final agent = f.app.agent;
      final id = await agent.create('search edit', model: host.custom);
      final directory = Directory('${f.support.path}/sessions/$id');
      final writer = await FileSessionRepository(directory).open();
      try {
        writer.record({'type': 'runStarted', 'runId': 'r', 'message': 'seed'});
        writer.record({
          'type': 'runFinished',
          'runId': 'r',
          'status': 'completed',
          'answer': 'locator $privateValue end.',
        });
      } finally {
        writer.close();
      }
      final editor = peerEdit ? await openReplyPeer(f) : f.app;
      if (peerEdit) {
        addTearDown(editor.dispose);
        await editor.credentialsReady;
      }
      final editingSession = await editor.agent.open(id);
      final deletion = undo
          ? await editor.deleteReply(
              id,
              editingSession.replyHistoryRevision!,
              'r',
            )
          : null;
      if (undo) expect(deletion, isNotNull);
      final loaded = preload ? await agent.open(id) : null;
      final oldContext = agent.searchContext.value;
      final oldCredentials = agent.replyContext.value;
      f.memory.holdSlot = V3SettingsStore.providerSlot(provider);
      final pending = agent.searchMessages(id);
      await f.memory.started.future.timeout(const Duration(seconds: 5));
      expect(agent.loaded(id), same(loaded));

      if (undo) {
        expect(
          await editor.undoReply(
            id,
            editingSession.replyHistoryRevision!,
            deletion!,
          ),
          isTrue,
        );
      } else {
        expect(
          await editor.deleteReply(
            id,
            editingSession.replyHistoryRevision!,
            'r',
          ),
          isNotNull,
        );
      }
      final log = File('${directory.path}/events.jsonl');
      final edited = log.readAsBytesSync();
      if (peerEdit) expect(agent.searchContext.value, oldContext);
      final session = await agent.select(id);
      if (loaded != null) expect(session, same(loaded));
      expect(session.replyHistoryRevision, editingSession.replyHistoryRevision);
      expect(agent.searchContext.value, oldContext + 1);
      expect(await agent.select(id), same(session));
      expect(agent.searchContext.value, oldContext + 1);
      expect(agent.replyContext.value, oldCredentials);
      f.memory.release.complete();
      final expected = ['seed', if (undo) answer];
      expect(await pending, expected);
      expect(await agent.searchMessages(id), expected);
      expect(log.readAsBytesSync(), edited);
    });
  }

  for (final (restoreInPeer, uncommittedAttempt) in [
    (false, false),
    (true, false),
    (false, true),
  ]) {
    test(
      'withheld display reconciles deletion and undo '
      '(peer undo: $restoreInPeer, uncommitted attempt: $uncommittedAttempt)',
      () async {
        final f = Fixture();
        await host.start(f);
        final provider = ModelProviderConfig('local', f.url);
        const marker = 'fixture-peer-undo-credential';
        const safe = 'locator [redacted] end.';
        final agent = f.app.agent;
        final id = await agent.create('peer undo', model: host.custom);
        final directory = Directory('${f.support.path}/sessions/$id');
        final writer = await FileSessionRepository(directory).open();
        try {
          writer.record({
            'type': 'runStarted',
            'runId': 'r',
            'message': 'seed',
          });
          writer.record({
            'type': 'runFinished',
            'runId': 'r',
            'status': 'completed',
            'answer': 'locator $marker end.',
          });
        } finally {
          writer.close();
        }
        final peer = await openReplyPeer(f);
        addTearDown(peer.dispose);
        await peer.credentialsReady;
        final remote = await peer.agent.open(id);
        final revision = remote.replyHistoryRevision!;
        final local = restoreInPeer ? null : await agent.open(id);
        final originalRevision = local?.replyHistoryRevision;
        final deletion = await peer.deleteReply(id, revision, 'r');
        expect(deletion, isNotNull);
        final session = local ?? await agent.open(id);
        if (restoreInPeer) {
          expect(session.visibleReply('r'), isNull);
          expect(
            await peer.undoReply(id, remote.replyHistoryRevision!, deletion!),
            isTrue,
          );
        } else {
          expect(session.visibleReply('r')?.body, contains('回复已隐藏'));
        }
        if (uncommittedAttempt) {
          final log = await FileSessionRepository(directory).open();
          try {
            log.record({
              'type': 'budgetReserved',
              'runId': 'r',
              'attemptId': 'uncommitted',
              'reservationId': 'uncommitted',
              'purpose': 'regeneration',
              'tokens': 1,
            });
          } finally {
            log.close();
          }
        }
        final journal = File('${directory.path}/events.jsonl');
        final edited = journal.readAsBytesSync();
        await f.app.models.credentials(
          provider,
          key: '',
          headers: {'X-Gateway': marker},
        );
        bool ready() => restoreInPeer
            ? session.visibleReply('r')?.body == safe
            : session.visibleReply('r') == null &&
                  session.conversation.deletedReply('r') == deletion;
        for (var i = 0; i < 100 && !ready(); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(ready(), isTrue);
        expect(journal.readAsBytesSync(), edited);
        if (uncommittedAttempt) {
          expect(session.replyHistoryRevision, originalRevision);
          await expectLater(
            f.app.undoReply(id, session.replyHistoryRevision!, deletion!),
            throwsA(
              isA<StateError>().having(
                (e) => e.message,
                'message',
                contains('回复历史已变更'),
              ),
            ),
          );
          expect(journal.readAsBytesSync(), edited);
          return;
        }
        expect(session.replyHistoryRevision, remote.replyHistoryRevision);
        if (!restoreInPeer) {
          expect(
            await f.app.undoReply(id, session.replyHistoryRevision!, deletion!),
            isTrue,
          );
        }
        expect(session.visibleReply('r')?.body, safe);
        expect(session.conversation.deletedReply('r'), isNull);
        expect((await agent.searchMessages(id)).last, safe);
      },
    );
  }
}
