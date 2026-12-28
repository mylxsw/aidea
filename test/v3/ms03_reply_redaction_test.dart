import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:askaide/v3/agent/projection.dart';
import 'package:askaide/v3/agent/reply_redaction.dart';
import 'package:askaide/v3/agent/retry.dart';
import 'package:askaide/v3/agent/session.dart';
import 'package:askaide/v3/capabilities/config.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:flutter_agent_harness/harness.dart'
    show Cancellation, Json, ModelError, ThinkingLevel, Transcript;
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';
import 'review_regression_test.dart' as host;
import 'session_test.dart' show reply;

const _login = 'test-login-secret';
const _modelKey = 'fixture-ms03-provider-key';
const _header = r'fixture-ms03-gateway\path';
const _mcp = r'fixture-ms03-mcp\path';
const _second = ModelDescriptor('local', 'second');

String _escaped(String text) {
  final json = jsonEncode(text);
  return json.substring(1, json.length - 1);
}

bool _containsMarker(String text) => [
  _login,
  _modelKey,
  _header,
  _escaped(_header),
  _mcp,
  _escaped(_mcp),
].any(text.contains);

String? _thought(Conversation c) => c
    .thought(
      c.timeline.lastWhere(
        (event) => event.kind == TimelineKind.modelResponded,
      ),
    )
    ?.text;

Future<McpServer> _addMcp(Fixture f, [String value = _mcp]) async {
  final server = McpServer(
    'notes',
    McpType.streamableHttp,
    url: '${f.url}/isolated-mcp',
    secretEnv: ['TOKEN'],
  );
  await f.app.capabilities.saveDraft(server, {'TOKEN': value});
  return server;
}

Future<void> _respond(
  HttpResponse response, {
  required List<String> thinking,
  required List<String> text,
  bool tool = false,
  String toolName = 'read_file',
}) async {
  response.headers.contentType = ContentType('text', 'event-stream');
  response.bufferOutput = false;
  void emit(Map<String, Object> delta, [String? finish]) {
    response.write(
      'data: ${jsonEncode({
        'choices': [
          {'index': 0, 'delta': delta, 'finish_reason': finish},
        ],
      })}\n\n',
    );
  }

  for (final part in thinking) {
    emit({'reasoning_content': part});
  }
  for (final part in text) {
    emit({'content': part});
  }
  if (tool) {
    emit({
      'tool_calls': [
        {
          'index': 0,
          'id': 'fixture-read',
          'type': 'function',
          'function': {
            'name': toolName,
            'arguments': toolName == 'ask_user'
                ? '{"question":"continue?","allowFreeText":true}'
                : '{"path":"note.txt"}',
          },
        },
      ],
    });
  }
  emit({}, tool ? 'tool_calls' : 'stop');
  response.write('data: [DONE]\n\n');
  await response.close();
}

Iterable<String> _chunks(String text) sync* {
  final split = text.length ~/ 2;
  yield text.substring(0, split);
  yield text.substring(split);
}

void main() {
  test(
    'cold read masks plain replies that predate credential registration',
    () async {
      const header = 'fixture-reopen-header';
      const mcp = 'fixture-reopen-mcp';
      const markers = [_modelKey, header, mcp];
      bool seen(String text) => markers.any(text.contains);
      final f = Fixture();
      await host.start(f);
      final provider = ModelProviderConfig('local', f.url);
      await f.app.models.credentials(
        provider,
        key: 'fixture-previous-provider',
      );
      final agent = f.app.agent;
      final id = await agent.create('旧回复', model: host.custom);
      final requests = <String>[];
      f.server.listen((request) async {
        requests.add(await utf8.decoder.bind(request).join());
        await _respond(
          request.response,
          thinking: [],
          text: [requests.length <= 2 ? 'plain ${markers.join(' ')}' : 'done'],
        );
      });
      final run = (await agent.send(id, 'first'))!.turnId;
      final original = await agent.open(id);
      expect(
        await f.app.regenerateReply(
          id,
          original.replyHistoryRevision!,
          run,
          host.custom,
        ),
        isTrue,
      );
      final journal = File('${f.support.path}/sessions/$id/events.jsonl');
      final before = journal.readAsStringSync();
      expect(seen(before), isTrue);
      await f.app.models.credentials(
        provider,
        key: _modelKey,
        headers: {'X-Gateway': header},
      );
      await _addMcp(f, mcp);

      const masked = 'plain [redacted] [redacted] [redacted]';
      final reselected = await agent.select(id);
      expect(reselected.visibleReply(run)?.body == masked, isTrue);

      await f.app.dispose();
      await f.boot();
      final restored = await f.app.agent.open(id);
      expect(restored.conversation.messages.last.text == masked, isTrue);
      expect(restored.visibleReply(run)?.body == masked, isTrue);
      expect(
        restored.readVisibleReply(restored.workspace.path, run)?.body == masked,
        isTrue,
      );
      final found = await f.app.agent.searchMessages(id);
      expect(
        found.length == 2 && found.first == 'first' && found.last == masked,
        isTrue,
      );
      expect(journal.readAsStringSync() == before, isTrue);
      expect((await f.app.agent.send(id, 'follow-up'))?.status, 'completed');
      expect(requests, hasLength(3));
      expect(seen(requests.last), isFalse);
      expect(journal.readAsStringSync().startsWith(before), isTrue);
    },
  );

  test(
    'syntax-only output keeps safe tool continuation across restart',
    () async {
      final f = Fixture();
      await host.start(f);
      final id = await f.app.agent.create('恢复工具续接');
      const marker = 'synthetic-restart-value';
      final requests = <Map>[];
      f.server.listen((r) async {
        final body = await utf8.decoder.bind(r).join();
        expect(body.contains(marker), isFalse);
        requests.add(jsonDecode(body) as Map);
        if (requests.length == 1) {
          await _respond(
            r.response,
            thinking: [
              'safe reasoning\nAuthoriz',
              'ation: Bearer ',
              ..._chunks(marker),
            ],
            text: [
              'safe preamble\nhttps://example.invalid/?api_',
              'key=',
              ..._chunks(marker),
            ],
            tool: true,
            toolName: 'ask_user',
          );
        } else {
          await _respond(r.response, thinking: [], text: ['done']);
        }
      });
      final paused = (await f.app.agent.send(id, 'pause with question'))!;
      expect(paused.status, 'paused');
      final blobs = Directory('${f.support.path}/sessions/$id/continuations')
          .listSync()
          .whereType<File>()
          .map((file) => file.readAsStringSync())
          .join();
      expect(blobs.contains(marker), isFalse);
      expect(blobs, contains('safe reasoning'));
      expect(f.contents.contains(marker), isFalse);

      await f.app.dispose();
      await f.boot();
      final reopened = await f.app.agent.open(id);
      expect(_thought(reopened.conversation), isNull);
      final resumed = await f.app.agent.resume(id, 'yes');
      expect(resumed?.turnId, paused.turnId);
      expect(resumed?.status, 'completed');
      expect(requests, hasLength(2));
      final row = (requests.last['messages'] as List)
          .whereType<Map>()
          .lastWhere(
            (row) => row['role'] == 'assistant' && row['tool_calls'] != null,
          );
      expect(
        row['reasoning_content'],
        'safe reasoning\nAuthorization: Bearer [redacted]',
      );
      expect(
        row['content'],
        'safe preamble\nhttps://example.invalid/?api_key=[redacted]',
      );
      final call = (row['tool_calls'] as List).single as Map;
      expect(call['function']['name'], 'ask_user');
      expect(jsonDecode(call['function']['arguments'] as String), {
        'question': 'continue?',
        'allowFreeText': true,
      });
      expect(f.contents.contains(marker), isFalse);
    },
  );

  test(
    'normal, same model and switched model share the display filter',
    () async {
      final f = Fixture();
      await host.start(f);
      await _addMcp(f);
      await f.app.settings.save(customModels: [host.custom, _second]);
      await f.app.models.credentials(
        ModelProviderConfig('local', f.url),
        key: _modelKey,
        headers: {'X-Gateway': _header},
      );
      final agent = f.app.agent;
      final id = await agent.create('脱敏', model: host.custom);
      final session = await agent.open(id);
      final c = session.conversation;
      var unsafeProjection = false;
      c.addListener(() {
        unsafeProjection |= c.attempts.values.any(
          (part) =>
              _containsMarker(part.text) || _containsMarker(part.thinking),
        );
      });
      final requests = <Map>[];
      var mcpCalls = 0;
      f.server.listen((r) async {
        if (r.uri.path == '/isolated-mcp') {
          mcpCalls++;
          r.response.statusCode = 400;
          await r.response.close();
          return;
        }
        expect(r.headers.value('X-Gateway') == _header, isTrue);
        expect(r.headers.value('Authorization') == 'Bearer $_modelKey', isTrue);
        final body = await utf8.decoder.bind(r).join();
        expect(_containsMarker(body), isFalse);
        requests.add(jsonDecode(body) as Map);
        final markers = [
          _login,
          _modelKey,
          _header,
          _escaped(_header),
          _mcp,
          _escaped(_mcp),
        ];
        await _respond(
          r.response,
          thinking: [
            'Think ${requests.length} ',
            for (final marker in markers) ...[..._chunks(marker), ' '],
            'Authorization: Bear',
            'er synthetic-unknown',
          ],
          text: [
            'Reply ${requests.length} ',
            for (final marker in markers) ...[..._chunks(marker), ' '],
            'done',
          ],
        );
      });
      final result = (await agent.send(id, 'starting question'))!;
      expect(result.status, 'completed');
      for (final (number, model) in [
        (1, host.custom),
        (2, host.custom),
        (3, _second),
      ]) {
        if (number > 1) {
          expect(
            await f.app.regenerateReply(
              id,
              session.replyHistoryRevision!,
              result.turnId,
              model,
            ),
            isTrue,
          );
          expect(requests.last['tools'] as List? ?? [], isEmpty);
        }
        final thought = _thought(c)!;
        expect(_containsMarker(thought), isFalse);
        expect(thought.contains('synthetic-unknown'), isFalse);
        expect(thought, contains('Think $number'));
        expect(c.messages.last.text, startsWith('Reply $number [redacted]'));
        expect(_containsMarker(c.messages.last.text), isFalse);
      }
      expect(unsafeProjection, isFalse);
      expect(requests.map((request) => request['model']), [
        'alt',
        'alt',
        'second',
      ]);
      expect(mcpCalls, 0);
      expect(_containsMarker(f.contents), isFalse);
      expect(f.contents.contains('Think 1'), isFalse);
    },
  );

  test(
    'tool follow-up receives redacted preamble, continuation and result',
    () async {
      final f = Fixture();
      await host.start(f);
      await _addMcp(f);
      File(
        '${f.work.path}/note.txt',
      ).writeAsStringSync('public note plus $_mcp');
      final agent = f.app.agent;
      final id = await agent.create('工具续轮');
      var requests = 0;
      f.server.listen((r) async {
        final body = await utf8.decoder.bind(r).join();
        expect(_containsMarker(body), isFalse);
        final request = jsonDecode(body) as Map;
        if (++requests == 1) {
          await _respond(
            r.response,
            thinking: ['safe reasoning ', ..._chunks(_mcp)],
            text: ['reading now ', ..._chunks(_login)],
            tool: true,
          );
        } else {
          final messages = request['messages'] as List;
          final call = messages.whereType<Map>().singleWhere(
            (row) => row['tool_calls'] != null,
          );
          expect(call['content'], 'reading now [redacted]');
          expect(call['reasoning_content'], 'safe reasoning [redacted]');
          expect(
            messages.last['content'],
            contains('public note plus [redacted]'),
          );
          await _respond(r.response, thinking: [], text: ['done']);
        }
      });
      expect((await agent.send(id, 'read note'))?.answer, 'done');
      expect(requests, 2);
      expect(_containsMarker(f.contents), isFalse);
    },
  );

  test(
    'an unreadable active credential withholds output until it is available',
    () async {
      final f = Fixture();
      await host.start(f);
      final server = await _addMcp(f);
      final slot = server.slot(
        'TOKEN',
        f.app.capabilities.settings.connectionVersion(server.id),
      );
      await f.memory.delete(slot);
      final agent = f.app.agent;
      final id = await agent.create('脱敏不可确认');
      final session = await agent.open(id);
      var requests = 0;
      f.server.listen((r) async {
        final body = await utf8.decoder.bind(r).join();
        expect(_containsMarker(body), isFalse);
        requests++;
        await _respond(
          r.response,
          thinking: ['hidden thought ', ..._chunks(_mcp)],
          text: ['credential echo ', ..._chunks(_mcp)],
          tool: requests == 4,
        );
      });
      final result = (await agent.send(id, 'check'))!;
      expect(result.status, 'completed');
      expect(session.conversation.messages.last.text, contains('回复已隐藏'));
      expect(_thought(session.conversation), isNull);
      Future<bool> regenerate() => f.app.regenerateReply(
        id,
        session.replyHistoryRevision!,
        result.turnId,
        host.chat,
      );
      expect(await regenerate(), isTrue);
      expect(session.conversation.messages.last.text, contains('回复已隐藏'));
      expect(_thought(session.conversation), isNull);

      await f.memory.write(slot, _mcp);
      expect(await regenerate(), isTrue);
      expect(
        session.conversation.messages.last.text,
        'credential echo [redacted]',
      );
      expect(_thought(session.conversation), 'hidden thought [redacted]');
      expect(_containsMarker(f.contents), isFalse);

      await f.memory.delete(slot);
      var rejectedDrafts = 0;
      void rejectDraft() => rejectedDrafts++;
      expect(
        await agent.send(
          id,
          'continue old reply',
          onDraftRejected: rejectDraft,
        ),
        isNull,
      );
      final retryTarget = session.failedRequestId;
      expect(retryTarget, isNotNull);
      expect(rejectedDrafts, 0);
      expect(
        await agent.send(id, 'another draft', onDraftRejected: rejectDraft),
        isNull,
      );
      expect(rejectedDrafts, 1);
      expect(session.failedRequestId, retryTarget);
      expect(requests, 3);
      final fresh = await agent.create('新对话');
      final freshSession = await agent.open(fresh);
      expect((await agent.send(fresh, 'check tool'))?.status, 'failed');
      expect(freshSession.conversation.error, contains('已停止工具请求'));
      expect(freshSession.approvals, isEmpty);
      expect(
        freshSession.conversation.timeline.any(
          (event) => event.kind == TimelineKind.toolStarted,
        ),
        isFalse,
      );
      expect(_containsMarker(f.contents), isFalse);
      expect(requests, 4);
    },
  );

  test(
    'unreadable MCP credentials hold retry and regeneration history',
    () async {
      final f = Fixture();
      await host.start(f);
      final agent = f.app.agent;
      final id = await agent.create('历史失败恢复');
      final session = await agent.open(id);
      final requests = <String>[];
      f.server.listen((r) async {
        requests.add(await utf8.decoder.bind(r).join());
        if (requests.length == 3) {
          r.response.statusCode = 400;
          await r.response.close();
        } else {
          await _respond(
            r.response,
            thinking: [],
            text: [requests.length < 3 ? 'earlier $_mcp' : 'done'],
          );
        }
      });
      await agent.send(id, 'first');
      final second = (await agent.send(id, 'second'))!.turnId;
      expect((await agent.send(id, 'third'))?.status, 'failed');
      final failed = session.failedRequestId;
      expect(failed, isNotNull);
      expect(requests, hasLength(3));
      final mcp = await _addMcp(f);
      final slot = mcp.slot(
        'TOKEN',
        f.app.capabilities.settings.connectionVersion(mcp.id),
      );
      await f.memory.delete(slot);
      final journal = File('${f.support.path}/sessions/$id/events.jsonl');
      final original = journal.readAsStringSync();

      Future<bool> regenerate() => f.app.regenerateReply(
        id,
        session.replyHistoryRevision!,
        second,
        host.chat,
      );
      expect(await agent.retry(id, expectedRequestId: failed), isNull);
      expect(session.failedRequestId, failed);
      await expectLater(regenerate(), throwsStateError);
      expect(requests, hasLength(3));
      expect(journal.readAsStringSync() == original, isTrue);

      await f.memory.write(slot, _mcp);
      await f.app.capabilities.refreshCredentials();
      expect(requests, hasLength(3));
      expect(
        (await agent.retry(id, expectedRequestId: failed))?.status,
        'completed',
      );
      expect(await regenerate(), isTrue);
      expect(requests, hasLength(5));
      expect(
        requests.skip(3).any((body) => body.contains(_escaped(_mcp))),
        isFalse,
      );
      expect(journal.readAsStringSync().startsWith(original), isTrue);
    },
  );

  test(
    'unverified generated context never reaches counting or streaming',
    () async {
      final f = Fixture();
      await host.start(f);
      final wire = await f.app.models.client(host.chat, ThinkingLevel.off);
      final client = retryClient(
        wire,
        Transcript.fold([]),
        ReplyRedaction(wire, null, const [], complete: false),
      );
      var calls = 0;
      f.server.listen((r) async {
        calls++;
        await r.drain<void>();
        await reply(r.response);
      });
      final failure = throwsA(
        isA<ModelError>().having(
          (e) => e.kind,
          'kind',
          'credentialRedactionUnavailable',
        ),
      );
      for (final evidence in <Json>[
        {'role': 'assistant', 'text': _mcp},
        {
          'role': 'tool',
          'result': {'content': _mcp},
        },
        for (final origin in ['summary', 'compaction', 'context'])
          {'role': 'user', 'origin': origin, 'text': _mcp},
      ]) {
        final messages = [
          {'role': 'user', 'text': 'question'},
          evidence,
        ];
        expect(() => client.countInput(messages, {}, Cancellation()), failure);
        expect(() => client.stream(messages, {}, Cancellation()), failure);
      }
      expect(calls, 0);
    },
  );

  test(
    'unreadable MCP credentials preserve a recovered tool checkpoint',
    () async {
      final f = Fixture(mobile: true);
      await host.start(f);
      final id = await f.app.agent.create('审批恢复');
      var requests = 0;
      f.server.listen((r) async {
        await r.drain<void>();
        await reply(
          r.response,
          tool: ++requests == 1 ? 'write_file' : null,
          args: {'path': 'only-once.txt', 'content': 'approved'},
        );
      });
      Future<Approval> nextApproval(AgentSession session) {
        final pending = Completer<Approval>();
        void check() {
          if (session.approvals.isEmpty) return;
          session.removeListener(check);
          pending.complete(session.approvals.single);
        }

        session.addListener(check);
        check();
        return pending.future.timeout(const Duration(seconds: 5));
      }

      final initial = await f.app.agent.open(id);
      final effect = File('${initial.workspace.path}/only-once.txt');
      final journal = File('${f.support.path}/sessions/$id/events.jsonl');
      final initialApproval = nextApproval(initial);
      final sending = f.app.agent.send(id, 'write');
      await initialApproval;
      final checkpoint = journal.readAsBytesSync();
      await initial.cancelAsync();
      await sending;
      final mcp = await _addMcp(f);
      final slot = mcp.slot(
        'TOKEN',
        f.app.capabilities.settings.connectionVersion(mcp.id),
      );
      await f.app.dispose();
      journal.writeAsBytesSync(checkpoint);
      await f.memory.delete(slot);
      await f.boot();
      final agent = f.app.agent;
      final recovered = await agent.open(id);
      final paused = journal.readAsBytesSync();
      expect(recovered.conversation.status, 'paused');
      expect(await agent.resume(id), isNull);
      expect(recovered.conversation.status, 'paused');
      expect(recovered.approvals, isEmpty);
      expect(effect.existsSync(), isFalse);
      expect(journal.readAsBytesSync(), paused);
      expect(requests, 1);

      await f.memory.write(slot, _mcp);
      await f.app.capabilities.refreshCredentials();
      expect(requests, 1);
      expect(effect.existsSync(), isFalse);
      final approval = nextApproval(recovered);
      final resuming = agent.resume(id);
      final item = await approval;
      expect(effect.existsSync(), isFalse);
      recovered.decide(item, Decision.once);
      expect((await resuming)?.status, 'completed');
      expect(effect.readAsStringSync(), 'approved');
      expect(requests, 2);
    },
  );
}
