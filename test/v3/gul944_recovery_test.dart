import 'dart:convert';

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
}
