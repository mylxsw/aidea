import 'dart:convert';
import 'dart:io';

import 'package:askaide/v3/agent/service.dart';
import 'package:askaide/v3/agent/session.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';
import 'session_test.dart' show reply;

void main() {
  late Fixture f;
  late String id;
  late AgentService first;
  late AgentService second;
  late List<String> prompts;

  setUp(() async {
    f = Fixture();
    await f.start();
    first = f.app.agent;
    id = await first.create(
      'R3',
      workspace: f.work,
      model: const ModelDescriptor('aidea', 'demo'),
    );
    second = AgentService(f.support, f.app.models, f.app.capabilities);
    addTearDown(second.close);
    prompts = [];
    f.server.listen((r) async {
      final body = jsonDecode(await utf8.decoder.bind(r).join());
      prompts.add(body['messages'].last['content']);
      if (prompts.length == 1) {
        r.response.statusCode = 400;
        r.response.write('{"error":{"message":"invalid"}}');
        await r.response.close();
      } else {
        await reply(r.response);
      }
    });
  });

  Future<void> draft(AgentService agent) async {
    final s = await agent.open(id);
    await f.app.account.logout();
    expect(await agent.send(id, 'B'), isNull);
    expect(s.failureStage, FailureStage.beforeSubmit);
    await f.app.account.login('sam', 'password');
    expect(prompts, ['A']);
  }

  test(
    'session opened before A should retire A when its own draft B fails',
    () async {
      await second.open(id);
      expect((await first.send(id, 'A'))?.status, 'failed');
      final a = (await first.open(id)).failedRequestId!;
      await first.close();
      await draft(second);
      await second.close();
      await f.app.dispose();
      await f.boot();
      final fresh = await f.app.agent.open(id);
      final target = fresh.failedRequestId;
      try {
        await f.app.agent.retry(id);
      } on StateError {
        // Expected, as draft B should be forgotten and A retired.
      }
      expect(prompts, ['A'], reason: 'restored A: ${target == a}');
      expect(target, isNull);
    },
  );

  test(
    'bound retry should observe retirement by another session owner',
    () async {
      expect((await first.send(id, 'A'))?.status, 'failed');
      final a = (await second.open(id)).failedRequestId!;
      await draft(first);
      final marker = File('${f.support.path}/sessions/$id/retry.json');
      expect(jsonDecode(marker.readAsStringSync()), {'supersededRequestId': a});
      await first.close();
      final old = await second.open(id);
      await old.restore(true);
      try {
        await second.retry(id, expectedRequestId: a);
      } on StateError {
        // Expected when another owner has retired A.
      }
      expect(prompts, ['A']);
    },
  );
}
