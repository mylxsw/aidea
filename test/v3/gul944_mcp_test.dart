import 'package:askaide/v3/capabilities/config.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';

void main() {
  test(
    'mobile keeps desktop MCP settings but only warns for missing remote credentials',
    () async {
      final f = Fixture(mobile: true);
      await f.start(login: false);
      const local = McpServer(
        'pc-only',
        McpType.stdio,
        command: 'notes',
        secretEnv: ['PRIVATE'],
      );
      final remote = McpServer(
        'online',
        McpType.streamableHttp,
        url: '${f.url}/mcp',
        secretEnv: const ['TOKEN'],
      );
      await f.app.settings.replaceServer(local.id, local);
      await f.app.dispose();
      await f.boot();
      await f.app.credentialsReady;
      final app = f.app;
      final session = await app.agent.open(
        await app.agent.create(
          'MCP',
          model: const ModelDescriptor('aidea', 'demo'),
        ),
      );
      expect(app.settings.servers.single.toJson(), local.toJson());
      expect(await app.capabilities.needsLogin(local), isFalse);
      expect(session.capabilityWarning, isNull);
      final turn = await app.capabilities.open(app.capabilities.home);
      try {
        expect(turn.servers, isEmpty);
      } finally {
        await app.capabilities.release(turn);
      }
      await app.settings.replaceServer(remote.id, remote);
      await app.capabilities.refreshCredentials();
      expect(session.capabilityWarning, contains('online'));
      expect(session.capabilityWarning, isNot(contains('pc-only')));
      await app.settings.replaceServer(remote.id, remote.toggle(false));
      expect(session.capabilityWarning, isNull);
      expect(
        app.settings.servers.firstWhere((s) => s.id == local.id).enabled,
        isTrue,
      );
    },
  );
}
