import 'dart:async';
import 'dart:convert';
import 'package:askaide/v3/capabilities/config.dart';
import 'package:askaide/v3/capabilities/service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart';

void main() {
  test(
    '401 persists until verified replacement, 503 is not authentication',
    () async {
      final f = Fixture();
      await f.start(login: false);
      final s = McpServer(
        'notes',
        McpType.streamableHttp,
        url: '${f.url}/mcp',
        headers: {'Authorization': r'Bearer ${TOKEN}'},
        secretEnv: ['TOKEN'],
      );
      var status = 503;
      f.server.listen((r) async {
        await r.drain<void>();
        r.response.statusCode = status;
        await r.response.close();
      });
      final c = f.app.capabilities;
      await c.saveDraft(s, {'TOKEN': 'demo'});
      expect((await c.probeSaved(f.work, s)).state, ProbeState.failed);
      expect(await c.needsLogin(s), isFalse);
      expect(c.serverFailed(f.work, s), isTrue);
      await c.put(s.toggle(false));
      await c.put(s);
      expect(c.serverFailed(f.work, s), isFalse);
      expect((await c.probe(f.work, s)).state, ProbeState.failed);
      expect(c.serverFailed(f.work, s), isFalse);
      status = 401;
      expect((await c.probeSaved(f.work, s)).state, ProbeState.unauthorized);
      await f.app.dispose();
      await f.boot();
      final restored = f.app.capabilities;
      expect(await restored.needsLogin(s), isTrue);
      final blocked = await restored.open(f.work);
      expect(blocked.unavailable, ['notes']);
      expect(blocked.servers, isEmpty);
      await blocked.close();
      expect(f.memory.data.values.single, 'demo');
      await restored.saveDraft(s, {'TOKEN': 'renewed'});
      expect(await restored.needsLogin(s), isFalse);
      final repaired = await restored.open(f.work);
      expect(repaired.servers.keys, ['notes']);
      await repaired.close();
    },
  );
  test(
    'a late saved probe cannot quarantine a replacement credential',
    () async {
      final f = Fixture();
      await f.start(login: false);
      final server = McpServer(
        'notes',
        McpType.streamableHttp,
        url: '${f.url}/mcp',
        secretEnv: ['TOKEN'],
      );
      final c = f.app.capabilities;
      await c.saveDraft(server, {'TOKEN': 'first'});
      final received = Completer<void>();
      final release = Completer<void>();
      f.server.listen((r) async {
        await r.drain<void>();
        if (!received.isCompleted) received.complete();
        await release.future;
        r.response.statusCode = 503;
        await r.response.close();
      });
      final probe = c.probeSaved(f.work, server);
      try {
        await received.future.timeout(const Duration(seconds: 3));
        await c.saveDraft(server, {'TOKEN': 'second'});
      } finally {
        release.complete();
      }
      expect((await probe).state, ProbeState.failed);
      expect(c.serverFailed(f.work, server), isFalse);
    },
  );

  test(
    'outer env stays in draft until save and survives restart privately',
    () async {
      final f = Fixture();
      await f.start(login: false);
      final values = <String, String>{};
      final s = McpServer.importJson({
        'mcpServers': {
          'notes': {
            'command': 'npx',
            'args': ['-y', 'example'],
            'env': {'LANG': 'zh_CN.UTF-8'},
          },
        },
      }, values: values);
      expect(values, {'LANG': 'zh_CN.UTF-8'});
      expect(f.app.settings.servers, isEmpty);
      expect(f.memory.data, isEmpty);
      await f.app.capabilities.saveDraft(s, values);
      await f.app.dispose();
      await f.boot();
      expect(
        jsonEncode(f.app.settings.servers.single.toJson()),
        isNot(contains('zh_CN.UTF-8')),
      );
      final local = await f.app.capabilities.open(f.work);
      expect(local.environment['LANG'], 'zh_CN.UTF-8');
      await f.app.capabilities.release(local);
    },
  );
}
