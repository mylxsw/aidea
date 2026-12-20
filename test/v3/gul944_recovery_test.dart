import 'dart:async';
import 'dart:convert';

import 'package:askaide/v3/agent/session.dart';

import 'package:askaide/v3/models/config.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';
import 'session_test.dart' show reply;

void main() {
  for (final mobile in [true, false]) {
    test(
      'retry preserves attempts but sends one user turn (mobile=$mobile)',
      () async {
        final f = Fixture(mobile: mobile);
        await f.start();
        await f.app.credentialsReady;
        final id = await f.app.agent.create(
          'retry',
          workspace: mobile ? f.app.capabilities.home : f.work,
          model: const ModelDescriptor('aidea', 'demo'),
        );
        final counts = <int>[];
        final live = <int>[];
        const prompt = 'same question';
        f.server.listen((request) async {
          final payload = jsonDecode(await utf8.decoder.bind(request).join());
          final messages = payload['messages'] as List;
          // Sample before the response, while the conversation is live.
          live.add(
            f.app.agent
                .loaded(id)!
                .conversation
                .messages
                .where((m) => m.role == 'user' && m.text == prompt)
                .length,
          );
          counts.add(
            messages
                .where((m) => m['role'] == 'user' && m['content'] == prompt)
                .length,
          );
          if (counts.length <= 2) {
            request.response.statusCode = counts.length == 1 ? 401 : 402;
            request.response.write('{"error":{"message":"retry"}}');
            await request.response.close();
          } else {
            await reply(request.response);
          }
        });
        Future<void> check(int visible, int attempts) async {
          final agent = f.app.agent;
          final session = await agent.open(id);
          expect(
            session.conversation.messages.where(
              (m) => m.role == 'user' && m.text == prompt,
            ),
            hasLength(visible),
          );
          expect(
            (await agent.searchMessages(id)).where((m) => m == prompt),
            hasLength(visible),
          );
          final events = await agent.taskEvents(id);
          expect(
            events
                .where((e) => e['type'] == 'runStarted')
                .map((e) => e['requestId'])
                .toSet(),
            hasLength(attempts),
          );
          expect(counts, hasLength(attempts));
          expect(live, counts);
        }

        Future<void> restart() async {
          await f.app.dispose();
          await f.boot();
          await f.app.credentialsReady;
        }

        expect((await f.app.agent.send(id, prompt))?.status, 'failed');
        await check(1, 1);
        for (final n in [2, 3]) {
          if (!mobile) await restart();
          final session = await f.app.agent.open(id);
          final target = session.failedRequestId;
          expect(target, isNotNull);
          final result = await f.app.agent.retry(id, expectedRequestId: target);
          expect(result?.status, n == 2 ? 'failed' : 'completed');
          expect(counts, List.filled(n, 1));
          await check(1, n);
        }
        await restart();
        await check(1, 3);
        expect((await f.app.agent.send(id, prompt))?.status, 'completed');
        expect(counts, [1, 1, 1, 2]);
        await restart();
        await check(2, 4);
      },
    );
  }
  for (final code in [401, 402]) {
    test(
      'tool receipt and wire order survive $code, retries and reload',
      () async {
        final f = Fixture(mobile: true);
        await f.start();
        await f.app.credentialsReady;
        final id = await f.app.agent.create(
          'receipt',
          model: const ModelDescriptor('aidea', 'demo'),
        );
        final session = await f.app.agent.open(id);
        final payloads = <List>[];
        final retryReceived = Completer<void>();
        final release = Completer<void>();
        f.server.listen((r) async {
          final body = jsonDecode(await utf8.decoder.bind(r).join());
          final messages = body['messages'] as List;
          payloads.add(messages);
          if (payloads.length == 1) {
            await reply(
              r.response,
              tool: 'write_file',
              args: {'path': 'note.txt', 'content': 'saved'},
            );
          } else if (payloads.length == 2 || payloads.length == 3) {
            r.response.statusCode = code;
            r.response.write('{"error":{"message":"retry"}}');
            await r.response.close();
          } else {
            if (payloads.length == 4) {
              retryReceived.complete();
              await release.future;
            }
            await reply(r.response);
          }
        });
        final pending = Completer<Approval>();
        session.addListener(() {
          if (session.approvals.isNotEmpty && !pending.isCompleted) {
            pending.complete(session.approvals.single);
          }
        });
        final send = f.app.agent.send(id, 'write once');
        session.decide(await pending.future, Decision.once);
        expect((await send)?.status, 'failed');
        void check() {
          final c = f.app.agent.loaded(id)!.conversation;
          final root = c.messages.first.runId;
          expect(
            c.messages.where((m) => m.role == 'user' && m.text == 'write once'),
            hasLength(1),
          );
          final receipt = c.timeline.singleWhere(
            (e) => e.type == 'toolFinished',
          );
          expect(receipt.data['result']['status'], 'ok');
          expect(receipt.runId, root);
          for (final event in c.timeline.where((e) => e.type == 'runStarted')) {
            expect(c.inputRun(event.runId!), root);
          }
        }

        check();
        expect((await f.app.agent.retry(id))?.status, 'failed');
        check();
        final retry = f.app.agent.retry(id);
        await retryReceived.future;
        try {
          check();
        } finally {
          release.complete();
        }
        expect((await retry)?.status, 'completed');
        check();
        await f.app.dispose();
        await f.boot();
        await f.app.credentialsReady;
        await f.app.agent.open(id);
        check();
        expect(await f.app.agent.searchMessages(id), ['write once', 'hello']);
        expect((await f.app.agent.send(id, 'follow up'))?.status, 'completed');
        expect(payloads, hasLength(5));
        final original = payloads[1];
        expect(original.map((m) => m['role']), ['user', 'assistant', 'tool']);
        for (final p in payloads.skip(2).take(2)) {
          expect(p, original);
        }
        // The harness omits ephemeral reasoning after reopening the journal.
        expect(payloads.last[0], original[0]);
        expect(payloads.last[1]['tool_calls'], original[1]['tool_calls']);
        expect(payloads.last[2], original[2]);
        expect(payloads.last.map((m) => m['role']), [
          'user',
          'assistant',
          'tool',
          'assistant',
          'user',
        ]);
        final events = await f.app.agent.taskEvents(id);
        expect(events.where((e) => e['type'] == 'toolStarted'), hasLength(1));
        expect(events.where((e) => e['type'] == 'runStarted'), hasLength(4));
      },
    );
  }
}
