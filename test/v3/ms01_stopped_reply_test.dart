import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:askaide/v3/agent/reply_text_filter.dart';
import 'package:askaide/v3/agent/session.dart';
import 'package:askaide/v3/capabilities/config.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';
import 'review_regression_test.dart' as host;
import 'session_test.dart' show reply;

const _partial = '已经显示的部分回复';
const _late = '已经取消后送达的内容';
const _thinking = 'fixture-private-thinking';

void _delta(HttpResponse response, Map<String, Object> delta) {
  response.write(
    'data: ${jsonEncode({
      'choices': [
        {'index': 0, 'delta': delta},
      ],
    })}\n\n',
  );
}

Future<void> _until(bool Function() ready) async {
  final timer = Stopwatch()..start();
  while (!ready() && timer.elapsed < const Duration(seconds: 5)) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(ready(), isTrue);
}

void main() {
  test(
    'stopped prose masks mixed escapes and preserves unrelated Markdown',
    () {
      const encoded = r'demo\u002Dva\u006Cue';
      const normal = r'**正文** `\u0061`';
      final sanitized = filterReplyText(
        '$normal\n$encoded\nAuthorization: Bearer dummy-fragment',
        ['demo-value', 'demo'],
      );
      expect(
        sanitized,
        '$normal\n[redacted]\nAuthorization: Bearer [redacted]',
      );
    },
  );

  test('an unsaved stop cannot be retried across an account change', () async {
    final f = Fixture();
    await host.start(f);
    final agent = f.app.agent;
    final id = await agent.create('会话归属');
    final other = await agent.create('另一个会话');
    final session = await agent.open(id);
    final release = Completer<void>();
    addTearDown(() {
      if (!release.isCompleted) release.complete();
    });
    var calls = 0;
    f.server.listen((r) async {
      await r.drain<void>();
      if (++calls > 1) {
        await reply(r.response);
        return;
      }
      final response = r.response
        ..bufferOutput = false
        ..headers.contentType = ContentType('text', 'event-stream');
      _delta(response, {'content': 'safe partial'});
      await response.flush();
      await release.future;
      await response.close();
    });
    final sending = agent.send(id, '等待停止');
    await _until(
      () => session.conversation.attempts.values.any((a) => a.text.isNotEmpty),
    );
    final events = f.root
        .listSync(recursive: true)
        .whereType<File>()
        .singleWhere(
          (file) =>
              file.path.endsWith('/events.jsonl') &&
              file.readAsStringSync().contains('等待停止'),
        );
    final lock = Directory('${events.parent.path}/retry.json.lock')
      ..createSync();
    await session.cancelAsync();
    expect((await sending)?.status, 'cancelled');
    final receipt = session.stoppedReplies.values.single;
    expect(session.stoppedReplyUnsaved(receipt.runId), isTrue);
    await expectLater(
      agent.retry(other, expectedRequestId: receipt.requestId),
      throwsStateError,
    );
    await f.app.account.logout();
    expect(session.stoppedReplies, isEmpty);
    await expectLater(
      agent.retry(id, expectedRequestId: receipt.requestId),
      throwsStateError,
    );
    await f.memory.write('account.session', 'test-login-secret');
    await f.app.account.restore();
    lock.deleteSync();
    await expectLater(
      agent.retry(id, expectedRequestId: receipt.requestId),
      throwsStateError,
    );
    expect(calls, 1);
    expect((await agent.send(other, '仍可发送'))?.status, 'completed');
    expect(calls, 2);
  });

  test(
    'a saved stop uses the current workspace credentials on every read',
    () async {
      final f = Fixture();
      await host.start(f);
      var agent = f.app.agent;
      final id = await agent.create('Saved receipt');
      var session = await agent.open(id);
      const value = 'fixture-plum-stopped';
      const encoded = r'fixture-plum-sto\u0070ped';
      const partial = 'visible $value and $encoded end';
      final release = Completer<void>();
      addTearDown(() {
        if (!release.isCompleted) release.complete();
      });
      final requests = <String>[];
      f.server.listen((request) async {
        final body = await utf8.decoder.bind(request).join();
        if (request.uri.path == '/unused-mcp') {
          request.response.statusCode = 503;
          await request.response.close();
          return;
        }
        requests.add(body);
        if (requests.length > 1) {
          await reply(request.response);
          return;
        }
        final response = request.response
          ..bufferOutput = false
          ..headers.contentType = ContentType('text', 'event-stream');
        _delta(response, {'content': partial});
        await response.flush();
        await release.future;
        await response.close();
      });

      final sending = agent.send(id, 'retained original input');
      await _until(
        () => session.conversation.attempts.values.any(
          (attempt) => attempt.text == partial,
        ),
      );
      await session.cancelAsync();
      expect((await sending)?.status, 'cancelled');
      release.complete();
      final target = session.stoppedRetryRequestId!;
      expect(session.stoppedReplies.values.single.text, partial);
      final receipt = f.support
          .listSync(recursive: true)
          .whereType<File>()
          .singleWhere((file) => file.path.endsWith('/retry.json'));
      final original = receipt.readAsStringSync();

      final mcp = McpServer(
        'notes',
        McpType.streamableHttp,
        url: '${f.url}/unused-mcp',
        secretEnv: ['TOKEN'],
      );
      await f.app.capabilities.saveDraft(mcp, {'TOKEN': value});
      const masked = 'visible [redacted] and [redacted] end';
      await _until(() => session.stoppedReplies.values.single.text == masked);
      expect(receipt.readAsStringSync(), original);
      final slot = mcp.slot('TOKEN', f.app.settings.connectionVersion(mcp.id));
      await f.memory.delete(slot);

      await f.app.dispose();
      await f.boot();
      agent = f.app.agent;
      session = await agent.open(id);
      expect(session.stoppedReplies.values.single.text, contains('回复已隐藏'));
      expect(session.stoppedRetryRequestId, target);
      expect(await agent.retry(id, expectedRequestId: target), isNull);
      expect(session.stoppedRetryRequestId, target);
      expect(session.failedRequestId, isNull);
      expect(requests, hasLength(1));
      expect(receipt.readAsStringSync(), original);

      await f.app.capabilities.saveDraft(mcp, {'TOKEN': value});
      await _until(() => session.stoppedReplies.values.single.text == masked);
      expect(requests, hasLength(1));
      expect(
        (await agent.retry(id, expectedRequestId: target))?.status,
        'completed',
      );
      expect(requests, hasLength(2));
      expect(requests.last, contains('retained original input'));
      expect(requests.last, isNot(contains(value)));
      expect(requests.last, isNot(contains('visible')));
      expect(session.stoppedRetryRequestId, isNull);
    },
  );

  for (final missing in [false, true]) {
    test(
      'reselecting an unsaved stop masks the destination credentials (missing=$missing)',
      () async {
        final f = Fixture();
        await host.start(f);
        final app = f.app;
        final agent = app.agent;
        final id = await agent.create('Unsaved receipt');
        final session = await agent.open(id);
        const value = 'fixture-workspace-plum';
        const encoded = r'fixture-workspace-plu\u006d';
        const partial = 'visible $value and $encoded end';
        const masked = 'visible [redacted] and [redacted] end';
        final release = Completer<void>();
        addTearDown(() {
          if (!release.isCompleted) release.complete();
        });
        var requests = 0;
        f.server.listen((request) async {
          await request.drain<void>();
          requests++;
          final response = request.response
            ..bufferOutput = false
            ..headers.contentType = ContentType('text', 'event-stream');
          _delta(response, {'content': partial});
          await response.flush();
          await release.future;
          await response.close();
        });
        final sending = agent.send(id, 'Original input');
        await _until(
          () => session.conversation.attempts.values.any(
            (attempt) => attempt.text == partial,
          ),
        );
        final events = f.support
            .listSync(recursive: true)
            .whereType<File>()
            .singleWhere((file) => file.path.endsWith('/events.jsonl'));
        Directory('${events.parent.path}/retry.json.lock').createSync();
        await session.cancelAsync();
        expect((await sending)?.status, 'cancelled');
        release.complete();
        final run = session.stoppedReplies.keys.single;
        final target = session.stoppedRetryRequestId;
        expect(target, isNotNull);
        expect(session.stoppedReplyUnsaved(run), isTrue);
        final original = events.readAsStringSync();

        final mcp = McpServer(
          'notes',
          McpType.streamableHttp,
          url: '${f.url}/unused-mcp',
          secretEnv: ['TOKEN'],
        );
        await app.capabilities.saveDraft(mcp, {'TOKEN': value});
        await _until(() => session.stoppedReplies[run]?.text == masked);
        await agent.changeWorkspace(id, f.root.createTempSync('other-root-'));
        expect(session.stoppedReplies, isEmpty);
        if (missing) {
          await f.memory.delete(
            mcp.slot('TOKEN', app.settings.connectionVersion(mcp.id)),
          );
        }

        await f.boot();
        final peer = f.app;
        f.app = app;
        try {
          await peer.agent.changeWorkspace(id, f.work);
        } finally {
          await peer.dispose();
        }
        final published = <String>{};
        void observe() {
          if (session.stoppedReplies[run]?.text case final body?) {
            published.add(body);
          }
        }

        session.conversation.addListener(observe);
        session.addListener(observe);
        try {
          await agent.select(id);
          observe();
          expect(published, isNotEmpty);
          expect(
            published.any(
              (body) => body.contains(value) || body.contains(encoded),
            ),
            isFalse,
          );
          expect(
            session.stoppedReplies[run]?.text,
            missing ? contains('回复已隐藏') : masked,
          );
        } finally {
          session.conversation.removeListener(observe);
          session.removeListener(observe);
        }
        expect(session.stoppedReplyUnsaved(run), isTrue);
        expect(session.stoppedRetryRequestId, target);
        expect(requests, 1);
        expect(events.readAsStringSync(), original);
      },
    );
  }

  for (final mobile in [false, true]) {
    test(
      'stopped reply has a durable, scoped retry target (mobile=$mobile)',
      () async {
        final f = Fixture(mobile: mobile);
        await host.start(f);
        var agent = f.app.agent;
        final id = await agent.create('停止');
        final other = await agent.create('独立会话');
        var session = await agent.open(id);
        final requests = <String>[];
        final releaseLate = Completer<void>();
        final lateAttempted = Completer<void>();
        final retryStarted = Completer<void>();
        final releaseRetry = Completer<void>();
        addTearDown(() {
          if (!releaseLate.isCompleted) releaseLate.complete();
          if (!releaseRetry.isCompleted) releaseRetry.complete();
        });
        f.server.listen((r) async {
          requests.add(await utf8.decoder.bind(r).join());
          if (requests.length == 1) {
            final response = r.response
              ..bufferOutput = false
              ..headers.contentType = ContentType(
                'text',
                'event-stream',
                charset: 'utf-8',
              );
            _delta(response, {'reasoning_content': _thinking});
            _delta(response, {'content': '$_partial。 account='});
            _delta(response, {'content': 'test-login-'});
            _delta(response, {'content': 'secret。余下内容'});
            await response.flush();
            await releaseLate.future;
            try {
              _delta(response, {'content': _late});
              response.write('data: [DONE]\n\n');
              await response.close();
            } on IOException {
              // Some hosts close the socket before the controlled tail arrives.
            } finally {
              lateAttempted.complete();
            }
          } else if (requests.length == 2) {
            retryStarted.complete();
            await releaseRetry.future;
            await reply(r.response);
          } else if (requests.length == 3) {
            r.response.statusCode = 400;
            await r.response.close();
          } else {
            await reply(r.response);
          }
        });

        final sending = agent.send(id, '在生成中停止');
        await _until(
          () => session.conversation.attempts.values.any(
            (attempt) => attempt.text.contains('余下内容'),
          ),
        );
        final visible = session.conversation.attempts.values.single.text;
        final requestId = session.requestId!;
        await Future.wait([session.cancelAsync(), session.cancelAsync()]);
        final outcome = (await sending)!;
        expect(outcome.status, 'cancelled');
        final receipt = session.stoppedReplies[outcome.turnId]!;
        expect(receipt.requestId, requestId);
        expect(
          receipt.text,
          visible.replaceAll('test-login-secret', '[redacted]'),
        );
        expect(session.stoppedRetryRequestId, requestId);
        expect(session.failedRequestId, isNull);
        expect(session.conversation.attempts, isEmpty);
        expect(session.conversation.replyBody(receipt.runId), isNull);
        expect(requests, hasLength(1));

        await expectLater(
          agent.retry(other, expectedRequestId: requestId),
          throwsStateError,
        );
        expect((await agent.open(other)).stoppedReplies, isEmpty);
        if (!mobile) {
          final otherRoot = Directory('${f.root.path}/another')..createSync();
          await agent.changeWorkspace(id, otherRoot);
          expect(session.stoppedReplies, isEmpty);
          await expectLater(
            agent.retry(id, expectedRequestId: requestId),
            throwsStateError,
          );
          await agent.changeWorkspace(id, f.work);
          expect(session.stoppedReplies.values.single, receipt);
        }
        expect(requests, hasLength(1));
        await f.app.dispose();
        await f.boot();
        agent = f.app.agent;
        session = await agent.open(id);
        expect(session.stoppedReplies.values.single, receipt);
        expect(session.stoppedRetryRequestId, requestId);
        expect(f.contents, isNot(contains(_thinking)));
        expect(f.contents, isNot(contains('test-login-secret')));

        final retried = agent.retry(id, expectedRequestId: requestId);
        await retryStarted.future.timeout(const Duration(seconds: 5));
        releaseLate.complete();
        await lateAttempted.future.timeout(const Duration(seconds: 5));
        expect(requests, hasLength(2));
        expect(requests.last, contains('在生成中停止'));
        expect(requests.last, isNot(contains(_partial)));
        expect(requests.last, isNot(contains(_late)));
        expect(session.stoppedReplies.values.single, receipt);
        releaseRetry.complete();
        final newTurn = (await retried)!;
        expect(newTurn.status, 'completed');
        expect(newTurn.turnId, isNot(receipt.runId));
        expect(session.conversation.messages.map((m) => m.text), [
          '在生成中停止',
          'hello',
        ]);
        expect(session.stoppedRetryRequestId, isNull);
        expect(session.stoppedReplies.values.single, receipt);
        await expectLater(
          agent.retry(id, expectedRequestId: requestId),
          throwsStateError,
        );
        expect(requests, hasLength(2));

        expect((await agent.send(id, '服务失败'))?.status, 'failed');
        expect(session.failureStage, FailureStage.failedTurn);
        expect(session.failedRequestId, isNotNull);
        expect(session.stoppedRetryRequestId, isNull);
        expect(
          (await agent.retry(
            id,
            expectedRequestId: session.failedRequestId,
          ))?.status,
          'completed',
        );
        expect(requests, hasLength(4));
        expect(session.stoppedReplies.values.single, receipt);
      },
    );
  }

  test(
    'stopping at approval does not grant a streaming retry target',
    () async {
      final f = Fixture();
      await host.start(f);
      final agent = f.app.agent;
      final id = await agent.create('审批');
      final session = await agent.open(id);
      var calls = 0;
      f.server.listen((r) async {
        await r.drain<void>();
        calls++;
        await reply(
          r.response,
          tool: 'write_file',
          args: {'path': 'approval.txt', 'content': 'must not write'},
        );
      });
      final sending = agent.send(id, '写入一个文件');
      await _until(() => session.approvals.isNotEmpty);
      await session.cancelAsync();
      expect((await sending)?.status, 'cancelled');
      expect(session.stoppedReplies, isEmpty);
      expect(session.stoppedRetryRequestId, isNull);
      expect(session.failedRequestId, isNull);
      expect(calls, 1);
      expect(File('${f.work.path}/approval.txt').existsSync(), isFalse);
    },
  );

  test(
    'closing an app during generation does not create a user stop receipt',
    () async {
      final f = Fixture();
      await host.start(f);
      final agent = f.app.agent;
      final id = await agent.create('退出期间');
      final session = await agent.open(id);
      final pending = Completer<HttpResponse>();
      f.server.listen((r) async {
        await r.drain<void>();
        final response = r.response
          ..bufferOutput = false
          ..headers.contentType = ContentType('text', 'event-stream');
        _delta(response, {'content': 'app is closing'});
        await response.flush();
        pending.complete(response);
      });
      final sending = agent.send(id, '等待退出');
      final response = await pending.future.timeout(const Duration(seconds: 5));
      await _until(() => session.conversation.attempts.isNotEmpty);
      await f.app.dispose();
      await sending;
      await response.close();
      await f.boot();
      final restored = await f.app.agent.open(id);
      expect(restored.stoppedReplies, isEmpty);
      expect(restored.stoppedRetryRequestId, isNull);
    },
  );
}
