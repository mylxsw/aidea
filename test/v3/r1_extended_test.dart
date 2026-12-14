import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:askaide/v3/account/controller.dart';
import 'package:askaide/v3/account/responses.dart';
import 'package:askaide/v3/agent/projection.dart';
import 'package:askaide/v3/agent/session.dart';
import 'package:askaide/v3/capabilities/config.dart';
import 'package:askaide/v3/capabilities/service.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:askaide/v3/models/router.dart';
import 'package:askaide/v3/settings/store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'fixture.dart';
import 'session_test.dart' show reply;

void main() {
  late Fixture f;
  late String id;
  late AgentSession s;
  setUp(() async {
    f = Fixture();
    await f.start();
    id = await f.app.agent.create(
      'Review',
      workspace: f.work,
      model: const ModelDescriptor('aidea', 'demo'),
    );
    s = await f.app.agent.open(id);
  });
  test('public protocol word in ordinary task and history', () async {
    final reqs = <String>[];
    f.server.listen((r) async {
      final body = jsonDecode(await utf8.decoder.bind(r).join());
      expect(r.headers.value('X-AIdea-Protocol'), 'openai');
      reqs.add(body['messages'].last['content']);
      await reply(r.response);
    });
    final task = await f.app.agent.send(id, 'read openai.md');
    expect(task?.status, 'completed');
    expect(reqs.single, 'read openai.md');
    expect(s.conversation.messages.first.text, 'read openai.md');
  });
  test('resume choice-only question across restart', () async {
    int count = 0;
    f.server.listen((r) async {
      await r.drain<void>();
      if (++count == 1) {
        await reply(
          r.response,
          tool: 'ask_user',
          args: {
            'question': 'Which color?',
            'options': [
              {'id': 'blue', 'label': 'Blue'},
              {'id': 'red', 'label': 'Red'},
            ],
            'allowFreeText': false,
          },
        );
      } else {
        await reply(r.response);
      }
    });
    final paused = await f.app.agent.send(id, 'pick');
    expect(paused?.status, 'paused');
    await f.app.dispose();
    await f.boot();
    s = await f.app.agent.open(id);
    final task = await f.app.agent.resume(id, 'blue');
    expect(
      task?.status,
      'completed',
      reason: 'state=${s.conversation.status} calls=$count error=${s.error}',
    );
    expect(task?.turnId, paused?.turnId);
  });
  for (final decline in [false, true]) {
    test('reject invalid answers, then resume with decline=$decline', () async {
      var calls = 0;
      f.server.listen((r) async {
        final body = jsonDecode(await utf8.decoder.bind(r).join());
        if (++calls == 1) {
          await reply(
            r.response,
            tool: 'ask_user',
            args: {
              'question': 'Colors?',
              'options': [
                for (final id in ['red', 'blue']) {'id': id, 'label': id},
              ],
              'multiSelect': true,
              'allowFreeText': false,
            },
          );
        } else {
          final result = jsonDecode(body['messages'].last['content']);
          expect(result['status'], decline ? 'declined' : 'answered');
          if (!decline) expect(result['choiceIds'], ['red', 'blue']);
          await reply(r.response);
        }
      });
      final paused = await f.app.agent.send(id, 'pick');
      await expectLater(f.app.agent.retry(id), throwsStateError);
      for (final invalid in [
        QuestionAnswer.choices(['bad']),
        QuestionAnswer.choices(['blue', 'blue']),
        const QuestionAnswer.text('blue'),
      ]) {
        expect(await f.app.agent.resumeWithAnswer(id, invalid), isNull);
        expect(s.error, contains('回答格式'));
        expect(s.conversation.status, 'paused');
        expect(calls, 1);
      }
      final result = await f.app.agent.resumeWithAnswer(
        id,
        decline
            ? const QuestionAnswer.decline()
            : QuestionAnswer.choices(['red', 'blue']),
      );
      expect(result?.turnId, paused?.turnId);
      expect(result?.status, 'completed');
      expect(calls, 2);
    });
  }

  test('only active credentials are masked in official messages', () async {
    final server = McpServer(
      'notes',
      McpType.streamableHttp,
      url: f.url,
      secretEnv: ['TOKEN'],
    );
    await f.app.capabilities.put(server);
    await f.app.capabilities.secret(server, 'TOKEN', 'test-mcp-value');
    f.server.listen((r) async {
      final body = await utf8.decoder.bind(r).join();
      expect(body, isNot(contains('test-login-secret')));
      expect(body, isNot(contains('test-mcp-value')));
      expect(body, contains('openai.md'));
      await reply(r.response);
    });
    expect(
      (await f.app.agent.send(
        id,
        'openai.md test-login-secret test-mcp-value',
      ))?.status,
      'completed',
    );
    expect(f.contents, isNot(contains('test-login-secret')));
    expect(f.contents, isNot(contains('test-mcp-value')));
  });

  test('pre-submit failure, restore configuration and retry', () async {
    final reqs = <String>[];
    f.server.listen((r) async {
      final body = jsonDecode(await utf8.decoder.bind(r).join());
      reqs.add(body['messages'].last['content']);
      await reply(r.response);
    });
    expect((await f.app.agent.send(id, 'first task'))?.status, 'completed');
    await f.app.account.logout();
    expect(await f.app.agent.send(id, 'second task'), isNull);
    expect(s.error, isNotNull);
    expect(s.failureStage, FailureStage.beforeSubmit);
    expect(f.contents, isNot(contains('second task')));
    await s.restore(true);
    await f.app.account.login('sam', 'password');
    final result = await f.app.agent.retry(id);
    expect(result?.status, 'completed');
    expect(reqs, ['first task', 'second task']);
    expect(s.failureStage, isNull);
    await expectLater(f.app.agent.retry(id), throwsStateError);
    expect(reqs, hasLength(2));
  });
  for (final staleError in [false, true]) {
    test('latest refresh wins with older error=$staleError', () async {
      final gate = Completer<void>();
      final started = Completer<void>();
      int n = 0;
      final client = MockClient((r) async {
        if (r.url.path.endsWith('current')) {
          return http.Response('{"user":{"id":7},"control":{}}', 200);
        }
        final i = ++n;
        if (i == 2) {
          started.complete();
          await gate.future;
          if (staleError) return http.Response("error", 503);
        }
        return http.Response('{"total":$i,"details":[]}', 200);
      });
      final acc = AccountController(
        Memory(),
        client,
        Uri.parse(f.url),
        version: '3',
      );
      addTearDown(() {
        acc.dispose();
        client.close();
      });
      await acc.authenticate(
        Future.value(SignInResp(id: 7, name: 'user', token: 'simulated-login')),
      );
      final older = acc.refresh();
      await started.future;
      await acc.refresh();
      expect(acc.quota?.total, 3);
      gate.complete();
      await older;
      expect(acc.quota?.total, 3);
      expect(acc.error, isNull);
    });
  }
  test('session approval applies to the next turn', () async {
    int count = 0;
    int asks = 0;
    f.server.listen((r) async {
      await r.drain<void>();
      count++;
      await reply(
        r.response,
        tool: count.isOdd ? 'write_file' : null,
        args: {'path': 'file.md', 'content': 'saved'},
      );
    });
    s.addListener(() {
      if (s.approvals.isNotEmpty) {
        final item = s.approvals.single;
        asks++;
        s.decide(item, Decision.session);
      }
    });
    for (final text in ['first', 'second']) {
      expect((await f.app.agent.send(id, text))?.status, 'completed');
      if (text == 'first') File('${f.work.path}/file.md').deleteSync();
    }
    expect(File('${f.work.path}/file.md').existsSync(), true);
    expect(asks, 1);
  });
  test('paused question cancellation and then new task', () async {
    var n = 0;
    f.server.listen((r) async {
      await r.drain<void>();
      await reply(
        r.response,
        tool: ++n == 1 ? 'ask_user' : null,
        args: {'question': 'go?'},
      );
    });
    expect((await f.app.agent.send(id, 'pick'))?.status, 'paused');
    await s.cancelAsync();
    expect(s.conversation.status, 'cancelled');
    expect((await f.app.agent.send(id, 'next'))?.status, 'completed');
  });
  test('official continuation after restart', () async {
    final original = f.app.agent;
    final reqs = <Map<String, dynamic>>[];
    f.server.listen((r) async {
      expect(r.headers.value('X-AIdea-Protocol'), 'openai');
      reqs.add(jsonDecode(await utf8.decoder.bind(r).join()));
      await reply(
        r.response,
        tool: reqs.length == 1 ? 'ask_user' : null,
        args: {'question': 'continue?', 'allowFreeText': true},
      );
    });
    final paused = await original.send(id, 'pick');
    expect(paused?.status, 'paused');
    await f.app.dispose();
    await f.boot();
    final restored = f.app.agent;
    s = await restored.open(id);
    final adapter = s.conversation.timeline
        .firstWhere((e) => e.type == 'modelResponded')
        .data['continuation']?['adapter'];
    final result = await restored.resume(id, 'yes');
    expect(result?.turnId, paused?.turnId);
    expect(result?.status, 'completed');
    final messages = reqs.last['messages'] as List;
    final assistant = messages.lastWhere((m) => m['role'] == 'assistant');
    expect(
      assistant['reasoning_content'],
      'thought',
      reason: 'saved adapter=$adapter',
    );
    expect(adapter, 'openai-chat');
  });
  test('close waits for deletion and index update', () async {
    final saving = f.app.settings.save(appearance: Appearance.dark);
    final deleting = f.app.agent.delete(id);
    expect(f.app.agent.delete(id), same(deleting));
    final closing = f.app.dispose();
    await expectLater(f.app.agent.edit(id, title: 'late'), throwsStateError);
    await expectLater(f.app.agent.delete(id), throwsStateError);
    await expectLater(
      f.app.settings.save(appearance: Appearance.light),
      throwsStateError,
    );
    await Future.wait([deleting, saving, closing]);
    await f.boot();
    expect(f.app.settings.appearance, Appearance.dark);
    expect(f.app.agent.sessions, isEmpty);
    expect(Directory('${f.support.path}/sessions/$id').existsSync(), false);
  });
  test('deletion while waiting on approval', () async {
    final pending = Completer<void>();
    s.addListener(() {
      if (s.approvals.isNotEmpty && !pending.isCompleted) pending.complete();
    });
    f.server.listen((r) async {
      await r.drain<void>();
      await reply(
        r.response,
        tool: 'write_file',
        args: {'path': 'output.txt', 'content': 'example'},
      );
    });
    final sending = f.app.agent.send(id, 'write');
    await pending.future.timeout(const Duration(seconds: 4));
    final deletion = f.app.agent.delete(id);
    await expectLater(f.app.agent.open(id), throwsStateError);
    await deletion.timeout(const Duration(seconds: 4));
    expect((await sending)?.status, 'cancelled');
    expect(s.approvals, isEmpty);
    expect(f.app.agent.sessions, isEmpty);
    expect(File('${f.work.path}/output.txt').existsSync(), false);
  });
  test('429 with long Retry-After can resume the same turn', () async {
    int count = 0;
    f.server.listen((r) async {
      await r.drain<void>();
      if (++count == 1) {
        r.response.statusCode = 429;
        r.response.headers.set('Retry-After', '61');
        r.response.write('{"error":{"type":"rate_limit_error","code":429}}');
        await r.response.close();
      } else {
        await reply(r.response);
      }
    });
    final paused = await f.app.agent.send(id, 'hello');
    expect(paused?.status, 'paused');
    expect(s.conversation.error, contains('频繁'));
    final next = await f.app.agent.resume(id);
    expect(next?.turnId, paused?.turnId);
    expect(next?.status, 'completed');
    expect(s.conversation.error, isNull);
  });
  test('one model per ID despite recommendation grouping', () async {
    final client = MockClient(
      (r) async => http.Response(
        jsonEncode([
          for (final category in ['Best', 'Other', 'Example'])
            {
              'category': category,
              'id': category == 'Other' ? 'other' : 'chat',
              'name': category,
              'recommend': category == 'Best',
              'is_chat': true,
              'is_image': false,
              'support_reasoning': category == 'Example',
            },
        ]),
        200,
      ),
    );
    final acc = AccountController(
      Memory(),
      client,
      Uri.parse(f.url),
      version: '2.0.0',
    );
    addTearDown(() {
      acc.dispose();
      client.close();
    });
    final router = ModelRouter(acc, f.app.settings, Memory());
    final items = await router.refreshCatalog();
    expect(items.map((m) => m.id).toList(), ['chat', 'other']);
    expect(items.first.name, 'Best');
    expect(items.first.recommended, isTrue);
    expect(items.first.supportReasoning, isTrue);
    expect(items.last.recommended, isFalse);
    await f.app.dispose();
    await f.boot();
    expect(f.app.settings.catalog.first.supportReasoning, isTrue);
    expect(f.app.settings.catalog.first.recommended, isTrue);
  });
  test('multiple opens share instance and permit one delete', () async {
    final next = await f.app.agent.create(
      'Other',
      workspace: f.work,
      model: const ModelDescriptor('aidea', 'demo'),
    );
    final sessions = await Future.wait([
      f.app.agent.open(next),
      f.app.agent.open(next),
    ]);
    expect(sessions.first, same(sessions.last));
    await f.app.agent.delete(next);
    expect(f.app.agent.sessions.single.id, id);
  });
  test('invalid base URL cannot replace a working provider', () async {
    final settings = f.app.settings;
    final previous = ModelProviderConfig('example', f.url);
    await settings.save(providers: [previous]);
    for (final invalid in [
      const ModelProviderConfig('example', 'http://example.invalid'),
      for (final path in [
        '',
        'bad path',
        '//example.org',
        '/test#frag',
        '/test?key=private',
        r'bad\path',
      ])
        ModelProviderConfig('example', f.url, endpointPath: path),
    ]) {
      expect(invalid.transport, throwsFormatException);
      await expectLater(
        settings.save(providers: [invalid]),
        throwsA(isA<JsonUnsupportedObjectError>()),
      );
      expect(settings.providers.single.toJson(), previous.toJson());
    }
    await f.app.dispose();
    await f.boot();
    expect(f.app.settings.providers.single.toJson(), previous.toJson());
  });
  test('unknown timeline data is retained and immutable', () {
    final data = {
      'type': 'futureEvent',
      'nested': {
        'items': [1, 2],
      },
    };
    s.conversation.accept(data, official: true);
    final last = s.conversation.timeline.last;
    expect(last.kind, TimelineKind.other);
    expect(last.data['nested']['items'], [1, 2]);
    expect(() => last.data['nested']['items'].add(3), throwsUnsupportedError);
  });
  test('dispose cancels an active MCP probe', () async {
    final started = Completer<void>();
    f.server.listen((r) async {
      await r.drain<void>();
      if (!started.isCompleted) started.complete();
    });
    final result = f.app.capabilities.probe(
      f.work,
      McpServer('slow', McpType.streamableHttp, url: f.url),
    );
    await started.future.timeout(const Duration(seconds: 4));
    await f.app.dispose().timeout(const Duration(seconds: 4));
    expect((await result).state, ProbeState.cancelled);
  });
}
