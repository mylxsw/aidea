import 'dart:convert';
import 'dart:io';

import 'package:askaide/v3/agent/session.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:flutter_agent_harness/harness.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';
import 'session_test.dart' show reply;

void main() {
  const model = ModelDescriptor('aidea', 'demo');
  late Fixture f;
  late String id;
  late Directory dir;
  late AgentSession s;
  late File marker;

  setUp(() async {
    f = Fixture();
    await f.start();
    id = await f.app.agent.create('R3', workspace: f.work, model: model);
    s = await f.app.agent.open(id);
    dir = Directory('${f.support.path}/sessions/$id');
    marker = File('${dir.path}/retry.json');
  });

  Future<void> restart() async {
    await f.app.dispose();
    await f.boot();
    s = await f.app.agent.open(id);
  }

  List<String> serve(List<int> failures) {
    final tasks = <String>[];
    f.server.listen((r) async {
      final body = jsonDecode(await utf8.decoder.bind(r).join());
      tasks.add(body['messages'].last['content']);
      if (tasks.length > failures.length) {
        await reply(r.response);
        return;
      }
      final code = failures[tasks.length - 1];
      r.response.statusCode = code;
      if (code == 429) r.response.headers.set('Retry-After', '61');
      r.response.write(
        code == 429
            ? '{"error":{"type":"rate_limit_error","code":429}}'
            : '{"error":{"message":"invalid"}}',
      );
      await r.response.close();
    });
    return tasks;
  }

  Future<String> fail(String task) async {
    expect((await f.app.agent.send(id, task))?.status, 'failed');
    expect(s.failureStage, FailureStage.failedTurn);
    return s.failedRequestId!;
  }

  Future<void> reject(String target) => expectLater(
    f.app.agent.retry(id, expectedRequestId: target),
    throwsStateError,
  );

  test(
    'two committed failures across boots only allow the latest ID',
    () async {
      final tasks = serve([400, 400]);
      final a = await fail('A');
      await restart();
      expect(s.failedRequestId, a);
      final b = await fail('B');
      expect(b, isNot(a));
      expect(jsonDecode(marker.readAsStringSync()), {'supersededRequestId': a});
      await restart();
      expect(s.failedRequestId, b);
      await reject(a);
      expect(
        (await f.app.agent.retry(id, expectedRequestId: b))?.status,
        'completed',
      );
      expect(jsonDecode(marker.readAsStringSync()), {'supersededRequestId': b});
      await restart();
      await reject(a);
      await reject(b);
      await expectLater(f.app.agent.retry(id), throwsStateError);
      expect(tasks, ['A', 'B', 'B']);
    },
  );

  test('busy writer after failed turn leaves only a transient draft', () async {
    final tasks = serve([400]);
    final a = await fail('A');
    final writer = await FileSessionRepository(dir).open();
    try {
      expect(await f.app.agent.send(id, 'uncommitted B'), isNull);
      expect(s.error, contains('占用'));
      expect(s.failureStage, FailureStage.beforeSubmit);
      expect(
        s.conversation.timeline.where((e) => e.type == 'runStarted'),
        hasLength(1),
      );
    } finally {
      writer.close();
    }
    final b = s.failedRequestId!;
    expect(b, isNot(a));
    await reject(a);
    expect(jsonDecode(marker.readAsStringSync()), {'supersededRequestId': a});
    expect(f.contents, isNot(contains('uncommitted B')));
    await restart();
    expect(s.failedRequestId, isNull);
    await reject(a);
    await reject(b);
    await expectLater(f.app.agent.retry(id), throwsStateError);
    expect(tasks, ['A']);
  });

  test(
    'correcting configuration and double retry submits the draft once',
    () async {
      final tasks = serve([400]);
      final a = await fail('A');
      // A removed model is rejected before submission. Exercise the original
      // pre-submit configuration failure with a registered model missing its key.
      await f.app.settings.save(
        providers: [ModelProviderConfig('unkeyed', f.url)],
        customModels: [const ModelDescriptor('unkeyed', 'demo')],
      );
      await f.app.agent.edit(
        id,
        model: const ModelDescriptor('unkeyed', 'demo'),
      );
      expect(await f.app.agent.send(id, 'config draft'), isNull);
      expect(s.error, contains('重新保存凭据'));
      expect(s.error, isNot(contains('占用')));
      expect(s.failureStage, FailureStage.beforeSubmit);
      final b = s.failedRequestId!;
      expect(b, isNot(a));
      expect(f.contents, isNot(contains('config draft')));
      await s.restore(false);
      expect(s.failedRequestId, b);
      await f.app.agent.edit(id, model: model);
      await reject(a);
      final first = f.app.agent.retry(id, expectedRequestId: b);
      await reject(b);
      expect((await first)?.status, 'completed');
      expect(s.failedRequestId, isNull);
      expect(tasks, ['A', 'config draft']);
    },
  );

  test('failed resume binds retry to runStarted across reboot', () async {
    final tasks = serve([429, 400]);
    final paused = await f.app.agent.send(id, 'rate limited');
    expect(paused?.status, 'paused');
    final start = s.conversation.timeline.singleWhere(
      (e) => e.type == 'runStarted',
    );
    final String original = start.data['requestId'];
    await restart();
    expect(
      await f.app.agent.resumeWithAnswer(id, const QuestionAnswer.decline()),
      isNull,
    );
    expect(s.conversation.status, 'paused');
    expect(tasks, hasLength(1));
    final failed = await f.app.agent.resume(id);
    expect(failed?.turnId, paused?.turnId);
    expect(failed?.status, 'failed');
    expect(s.failedRequestId, original);
    final String op = s.conversation.timeline
        .singleWhere((e) => e.type == 'runResumed')
        .data['requestId'];
    expect(op, isNot(original));
    await restart();
    await reject(op);
    expect(
      (await f.app.agent.retry(id, expectedRequestId: original))?.status,
      'completed',
    );
    expect(tasks, ['rate limited', 'rate limited', 'rate limited']);
  });

  test(
    'failed marker rename stops transmission and permits a later send',
    () async {
      final tasks = serve([400]);
      final a = await fail('A');
      final obstacle = Directory(marker.path)..createSync();
      try {
        expect(await f.app.agent.send(id, 'blocked B'), isNull);
        expect(s.error, contains('无法保存重试状态'));
        expect(s.failedRequestId, a);
        expect(s.busy, isFalse);
        expect(dir.listSync().where((e) => e.path.endsWith('.tmp')), isEmpty);
        expect(tasks, ['A']);
      } finally {
        obstacle.deleteSync();
      }
      expect((await f.app.agent.send(id, 'accepted C'))?.status, 'completed');
      expect(jsonDecode(marker.readAsStringSync()), {'supersededRequestId': a});
      await restart();
      await reject(a);
      expect(tasks, ['A', 'accepted C']);
    },
  );
}
