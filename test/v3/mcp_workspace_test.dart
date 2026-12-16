import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:askaide/v3/capabilities/config.dart';
import 'package:askaide/v3/capabilities/service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';
import 'review_regression_test.dart' as ui;

void main() {
  test(
    'saved MCP status follows the root before sending and survives policy edits',
    () async {
      final f = Fixture();
      await ui.start(f);
      final a = f.work;
      final b = f.root.createTempSync('B');
      final agent = f.app.agent;
      final chat = await agent.create('A');
      final session = await agent.open(chat);
      final peer = await agent.open(await agent.create('B', workspace: b));
      final cap = f.app.capabilities;
      McpServer notes({bool deny = false}) => McpServer(
        'notes',
        McpType.streamableHttp,
        url: '${f.url}/notes',
        secretEnv: ['TOKEN'],
        modes: deny ? {'echo': ApprovalMode.deny} : {},
      );
      final other = McpServer(
        'other',
        McpType.streamableHttp,
        url: '${f.url}/other',
      );
      const values = {'TOKEN': 'sample'};
      await cap.saveDraft(notes(), values);
      await cap.put(other);
      var status = 503;
      final hits = <String>[];
      f.server.listen((req) async {
        hits.add(req.uri.path);
        final response = req.response;
        final raw = await utf8.decoder.bind(req).join();
        if (status != 200 || req.method != 'POST') {
          response.statusCode = status == 200 ? 405 : status;
        } else {
          final message = jsonDecode(raw);
          if (message['id'] == null) {
            response.statusCode = 202;
          } else {
            response.headers.contentType = ContentType.json;
            response.write(
              jsonEncode({
                'jsonrpc': '2.0',
                'id': message['id'],
                'result': message['method'] == 'initialize'
                    ? {
                        'protocolVersion': '2025-06-18',
                        'capabilities': {'tools': {}},
                      }
                    : {'tools': []},
              }),
            );
          }
        }
        await response.close();
      });
      Future<void> check(Directory root, List<String> excluded) async {
        final turn = await cap.open(root);
        try {
          expect(turn.unavailable, unorderedEquals(excluded));
          expect(cap.unavailableFor(root), unorderedEquals(excluded));
          expect(
            turn.servers.keys,
            unorderedEquals({'other', 'notes'}.difference(excluded.toSet())),
          );
        } finally {
          await cap.release(turn);
        }
      }

      await cap.probeSaved(a, notes());
      expect(session.capabilityWarning, contains('notes'));
      expect(peer.capabilityWarning, isNull);
      await agent.changeWorkspace(chat, b);
      expect(session.capabilityWarning, isNull);
      await check(b, []);
      await agent.changeWorkspace(chat, a);
      expect(session.capabilityWarning, contains('notes'));
      await cap.probeSaved(b, notes());
      await cap.probeSaved(b, other);
      final policy = notes(deny: true);
      await cap.saveDraft(notes(), {});
      await cap.saveDraft(policy, values);
      await cap.put(policy);
      await check(a, ['notes']);
      await check(b, ['notes', 'other']);
      expect(cap.resultFor(a, policy)?.state, ProbeState.failed);
      expect(hits, ['/notes', '/notes', '/other']);
      status = 200;
      final verified = await cap.probe(a, policy, draft: values);
      expect(verified.state, ProbeState.online);
      await check(a, ['notes']); // A cancelled draft has no effect.
      await cap.saveDraft(
        policy,
        values,
        verified: (workspace: a, result: verified),
      );
      await check(a, []);
      expect(session.capabilityWarning, isNull);
      await check(b, ['notes', 'other']);
      expect(peer.capabilityWarning, contains('notes'));
      await cap.probeSaved(b, policy);
      await check(b, ['other']);
      expect(peer.capabilityWarning, isNot(contains('notes')));
      expect(peer.capabilityWarning, contains('other'));
      expect(hits.where((path) => path == '/other'), hasLength(1));
    },
  );

  for (final code in [401, 503]) {
    for (final replace in [true, false]) {
      test(
        'late $code after ${replace ? "endpoint change" : "approval-only save"}',
        () async {
          final f = Fixture();
          await f.start(login: false);
          final cap = f.app.capabilities;
          final notes = McpServer(
            'notes',
            McpType.streamableHttp,
            url: '${f.url}/old',
          );
          await cap.put(notes);
          final started = Completer<void>(), resume = Completer<void>();
          f.server.listen((req) async {
            await req.drain<void>();
            if (!started.isCompleted) started.complete();
            await resume.future;
            req.response.statusCode = code;
            await req.response.close();
          });
          final probe = cap.probeSaved(f.work, notes);
          final next = McpServer(
            'notes',
            McpType.streamableHttp,
            url: replace ? '${f.url}/new' : notes.url,
            modes: {'echo': ApprovalMode.deny},
          );
          try {
            await started.future.timeout(const Duration(seconds: 5));
            await cap.saveDraft(next, {});
          } finally {
            resume.complete();
          }
          await probe;
          expect(cap.unavailableFor(f.work), replace ? isEmpty : ['notes']);
          expect(cap.resultFor(f.work, next) == null, replace);
          expect(
            f.app.settings.loginRequired('notes'),
            !replace && code == 401,
          );
          expect(cap.serverFailed(f.work, next), !replace && code == 503);
        },
      );
    }
  }
}
