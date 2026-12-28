import 'dart:convert';
import 'dart:io';

import 'package:askaide/v3/agent/session.dart';
import 'package:askaide/v3/app/services.dart';
import 'package:askaide/v3/capabilities/config.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';
import 'session_test.dart' show reply;

void main() {
  late Fixture f;
  late String id;
  late V3AppServices first, second;
  late List<String> prompts;
  late List<List> continuations;
  const model = ModelDescriptor('aidea', 'demo');
  const task = 'Create one new note';

  File note(int n) => File('${f.work.path}/note-$n.md');

  setUp(() async {
    f = Fixture();
    await f.start();
    first = f.app;
    addTearDown(first.dispose);
    await first.settings.save(approval: ApprovalMode.auto);
    id = await first.agent.create('R3', workspace: f.work, model: model);
    // Independently bootstrap two services using the same temporary support directory.
    await f.boot();
    second = f.app;
    addTearDown(second.dispose);
    prompts = [];
    continuations = [];
    f.server.listen((r) async {
      final body = jsonDecode(await utf8.decoder.bind(r).join());
      final messages = body['messages'] as List;
      final last = messages.last;
      if (last['role'] == 'user') {
        prompts.add(last['content']);
        await reply(
          r.response,
          tool: 'write_file',
          args: {'path': 'note-${prompts.length}.md', 'content': 'example'},
        );
        return;
      }
      // Only the first continuation after a tool receipt fails.
      continuations.add(messages);
      if (continuations.length == 1) {
        r.response.statusCode = 400;
        r.response.write('{"error":{"message":"invalid"}}');
        await r.response.close();
      } else {
        await reply(r.response);
      }
    });
  });

  Future<String> failA() async {
    expect((await first.agent.send(id, task))?.status, 'failed');
    expect(note(1).readAsStringSync(), 'example');
    return (await first.agent.open(id)).failedRequestId!;
  }

  Future<void> draftB(V3AppServices app) async {
    final s = await app.agent.open(id);
    // A removed model is rejected before submission. Exercise the original
    // pre-submit configuration failure with a registered model missing its key.
    await app.settings.save(
      providers: [ModelProviderConfig('unkeyed', f.url)],
      customModels: [const ModelDescriptor('unkeyed', 'demo')],
    );
    await app.agent.edit(id, model: const ModelDescriptor('unkeyed', 'demo'));
    expect(await app.agent.send(id, 'Draft B'), isNull);
    expect(s.error, contains('重新保存凭据'));
    expect(s.failureStage, FailureStage.beforeSubmit);
    expect(f.contents, isNot(contains('Draft B')));
    await app.agent.edit(id, model: model);
    expect(prompts, [task]);
    expect(note(2).existsSync(), isFalse);
  }

  test(
    'a pre-opened session should retire committed failure A on draft B',
    () async {
      await second.agent.open(id);
      final a = await failA();
      await first.dispose();
      await draftB(second);
      await second.dispose();
      await f.boot();
      final fresh = await f.app.agent.open(id);
      final target = fresh.failedRequestId;
      var rejected = false;
      try {
        await f.app.agent.retry(id);
      } on StateError {
        rejected = true;
      }
      expect(
        note(2).existsSync(),
        isFalse,
        reason: 'restored A: ${target == a}, prompts: $prompts',
      );
      expect(prompts, [task]);
      expect(rejected, isTrue);
      expect(target, isNull);
    },
  );

  test(
    'restore and bound retry should honor an already persisted retirement',
    () async {
      final a = await failA();
      final old = await second.agent.open(id);
      expect(old.failedRequestId, a);
      await draftB(first);
      final marker = File('${f.support.path}/sessions/$id/retry.json');
      expect(jsonDecode(marker.readAsStringSync()), {'supersededRequestId': a});
      await first.dispose();
      await old.restore(true);
      final target = old.failedRequestId;
      var rejected = false;
      try {
        await second.agent.retry(id, expectedRequestId: a);
      } on StateError {
        rejected = true;
      }
      expect(
        note(2).existsSync(),
        isFalse,
        reason: 'restored retired A: ${target == a}, prompts: $prompts',
      );
      expect(prompts, [task]);
      expect(rejected, isTrue);
      expect(target, isNull);
    },
  );
  test('retry checks retirement even without explicit restore', () async {
    final a = await failA();
    final stale = await second.agent.open(id);
    await draftB(first);
    expect(stale.failedRequestId, a);
    await expectLater(second.agent.retry(id), throwsStateError);
    expect(stale.failedRequestId, isNull);
    await expectLater(
      second.agent.retry(id, expectedRequestId: a),
      throwsStateError,
    );
    expect(prompts, [task]);
    expect(note(2).existsSync(), isFalse);
  });

  test('two concurrent retries of one failure submit only once', () async {
    final a = await failA();
    expect(prompts, [task]);
    expect(continuations, hasLength(1));
    expect((await second.agent.open(id)).failedRequestId, a);
    Future<String?> retry(V3AppServices owner) async {
      try {
        return (await owner.agent.retry(id, expectedRequestId: a))?.status;
      } on StateError {
        return 'rejected';
      }
    }

    final results = await Future.wait([retry(first), retry(second)]);
    expect(results, unorderedEquals(['completed', 'rejected']));
    for (final owner in [first, second]) {
      final s = await owner.agent.open(id);
      expect(s.failedRequestId, isNull);
      expect(s.busy, isFalse);
    }
    // The retry resumes from the persisted receipt instead of re-asking.
    expect(prompts, [task]);
    expect(continuations, hasLength(2));
    expect(continuations[1], continuations[0]);
    final wire = continuations.first;
    expect(wire.map((m) => m['role']), ['user', 'assistant', 'tool']);
    expect(wire[0]['content'], task);
    final call = (wire[1]['tool_calls'] as List).single;
    expect(call['id'], 'call1');
    expect(call['function']['name'], 'write_file');
    expect(jsonDecode(call['function']['arguments']), {
      'path': 'note-1.md',
      'content': 'example',
    });
    expect(wire[2]['tool_call_id'], 'call1');

    final events = await first.agent.taskEvents(id);
    expect(await second.agent.taskEvents(id), events);
    List<Map> of(String type) =>
        events.where((e) => e['type'] == type).cast<Map>().toList();
    for (final type in ['toolProposed', 'toolStarted', 'toolFinished']) {
      expect(of(type), hasLength(1), reason: type);
      expect(of(type).single['providerId'], 'call1');
      expect(of(type).single['name'], 'write_file');
      expect(of(type).single['arguments'], {
        'path': 'note-1.md',
        'content': 'example',
      });
    }
    // Auto approval without custom tool modes bypasses the prompt.
    final policy = of('policyEvaluated');
    expect(policy.map((p) => p['phase']), ['proposal', 'execution']);
    for (final p in policy) {
      expect(p['permissionMode'], 'bypassPermissions');
      expect(p['verdict'], 'allow');
    }
    expect(of('approvalRequested'), isEmpty);
    expect(of('approvalDecided'), isEmpty);
    final receipt = of('toolFinished').single['result'] as Map;
    expect(receipt['status'], 'ok');
    expect(jsonDecode(wire[2]['content']), receipt);
    final runs = of('runStarted');
    expect(runs.map((e) => e['message']), [task, task]);
    expect(runs.last['requestId'], startsWith('retry:'));
    expect(of('runFinished').map((e) => e['status']), ['failed', 'completed']);

    expect(note(1).readAsStringSync(), 'example');
    expect(note(2).existsSync(), isFalse);
    expect(f.work.listSync().map((e) => e.uri.pathSegments.last), [
      'note-1.md',
    ]);
  });

  test('a newer completed turn invalidates a stale bound retry', () async {
    final a = await failA();
    final stale = await second.agent.open(id);
    expect(stale.failedRequestId, a);
    expect((await first.agent.send(id, 'other'))?.status, 'completed');
    await expectLater(
      second.agent.retry(id, expectedRequestId: a),
      throwsStateError,
    );
    expect(stale.failedRequestId, isNull);
    expect(prompts, [task, 'other']);
    expect(note(3).existsSync(), isFalse);
  });
}
