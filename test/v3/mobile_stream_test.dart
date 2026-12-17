import 'dart:async';
import 'dart:io';
import 'package:askaide/v3/models/config.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart';
import 'package:askaide/v3/app/mobile_sample.dart';
import 'session_test.dart' show reply;

void main() {
  test('sample provider streams after a controlled failure', () async {
    final f = Fixture(mobile: true);
    await f.start(login: false);
    final server = await startSample(f.app);
    addTearDown(() => server.close(force: true));
    final agent = f.app.agent;
    final id = await agent.create(
      '样例',
      model: f.app.settings.customModels.last,
    );
    final session = await agent.open(id);
    await agent.send(id, '失败');
    expect(session.failedRequestId, isNotNull);
    await agent.retry(id, expectedRequestId: session.failedRequestId);
    expect(
      session.failedRequestId,
      isNull,
      reason: session.error ?? session.conversation.error,
    );
    expect((await agent.searchMessages(id)).join(), contains('本次对话已完成'));
  });

  test('mobile loopback stream, stop, retry and cold restore', () async {
    final f = Fixture(mobile: true);
    await f.start();
    await f.app.settings.save(model: const ModelDescriptor('aidea', 'chat'));
    await f.app.models.refreshCatalog();
    final agent = f.app.agent;
    final id = await agent.create('历史');
    final session = await agent.open(id);
    final pending = Completer<HttpResponse>();
    var calls = 0;
    f.server.listen((r) async {
      await r.drain<void>();
      calls++;
      if (calls == 1) {
        pending.complete(r.response);
      } else if (calls == 2) {
        r.response.statusCode = 400;
        await r.response.close();
      } else {
        await reply(r.response);
      }
    });
    final sending = agent.send(id, '取消');
    final response = await pending.future.timeout(const Duration(seconds: 5));
    await session.cancelAsync();
    await sending;
    await response.close();
    expect(session.busy, isFalse);
    await agent.send(id, '再试');
    expect(session.failedRequestId, isNotNull);
    await agent.retry(id, expectedRequestId: session.failedRequestId);
    expect(session.failedRequestId, isNull);
    expect(calls, 3);
    await f.app.dispose();
    await f.boot();
    expect(f.app.agent.selected, id);
    expect(await f.app.agent.searchMessages(id), contains('hello'));
  });
}
