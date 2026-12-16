import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:askaide/v3/capabilities/config.dart';
import 'package:askaide/v3/capabilities/service.dart';
import 'package:askaide/v3/settings/store.dart';
import 'package:flutter_agent_harness/policy_host.dart' show digest;
import 'package:flutter_test/flutter_test.dart';

import 'review_r5_test.dart' show PendingFixture;

void main() {
  late PendingFixture f;
  late CapabilityService reader, writer;
  late V3SettingsStore peer;
  McpServer notes({String path = 'notes', bool deny = false}) => McpServer(
    'notes',
    McpType.streamableHttp,
    url: '${f.url}/$path',
    secretEnv: ['TOKEN'],
    modes: deny ? {'echo': ApprovalMode.deny} : {},
  );
  const original = {'TOKEN': 'sample-original'};
  const replacement = {'TOKEN': 'sample-next'};

  setUp(() async {
    f = PendingFixture();
    await f.start(login: false);
    reader = f.app.capabilities;
    await reader.saveDraft(notes(), original);
    peer = V3SettingsStore(File('${f.support.path}/settings.json'));
    writer = CapabilityService(peer, f.memory, f.root, f.support);
    addTearDown(() async {
      await writer.dispose();
      await peer.close();
    });
  });

  for (final status in [401, 503]) {
    for (final edit in ['value', 'address', 'both', 'policy']) {
      test('peer $edit while a saved $status is pending', () async {
        final received = Completer<void>(), resume = Completer<void>();
        var hits = 0;
        f.server.listen((r) async {
          await r.drain<void>();
          hits++;
          if (!received.isCompleted) received.complete();
          await resume.future;
          r.response.statusCode = status;
          await r.response.close();
        });
        final pending = reader.probeSaved(f.work, notes());
        final changed = edit != 'policy';
        final next = notes(
          path: edit == 'address' || edit == 'both' ? 'new' : 'notes',
          deny: !changed,
        );
        final values = edit == 'value' || edit == 'both'
            ? replacement
            : original;
        try {
          await received.future.timeout(const Duration(seconds: 4));
          await writer.saveDraft(next, values);
        } finally {
          resume.complete();
        }
        final result = await pending;
        expect(
          result.state,
          status == 401 ? ProbeState.unauthorized : ProbeState.failed,
        );
        expect(f.app.settings.servers.single.url, next.url);
        expect(
          reader.resultFor(f.work, next)?.state,
          changed ? null : result.state,
        );
        expect(reader.unavailableFor(f.work), changed ? isEmpty : ['notes']);
        peer.refresh();
        expect(peer.loginRequired('notes'), !changed && status == 401);
        final active = await reader.open(f.work);
        try {
          expect(active.unavailable, changed ? isEmpty : ['notes']);
          if (changed) expect(active.environment['TOKEN'], values['TOKEN']);
        } finally {
          await active.close();
        }
        expect(hits, 1);
        expect(f.contents, isNot(contains('sample-')));
      });
    }
  }

  test(
    'cached failures follow committed versions across roots and siblings',
    () async {
      final other = McpServer(
        'other',
        McpType.streamableHttp,
        url: '${f.url}/other',
      );
      await reader.put(other);
      f.server.listen((r) async {
        await r.drain<void>();
        r.response.statusCode = 503;
        await r.response.close();
      });
      for (final root in [f.work, f.root]) {
        await reader.probeSaved(root, notes());
        await reader.probeSaved(root, other);
      }
      await writer.saveDraft(notes(), {});
      await writer.saveDraft(notes(deny: true), original);
      f.app.settings.refresh();
      expect(
        reader.unavailableFor(f.work),
        unorderedEquals(['notes', 'other']),
      );
      await writer.saveDraft(notes(), replacement);
      final active = await reader.open(f.work);
      expect(active.unavailable, ['other']);
      await active.close();
      for (final root in [f.work, f.root]) {
        expect(reader.resultFor(root, notes()), isNull);
        expect(reader.unavailableFor(root), ['other']);
      }
    },
  );

  test('stale save cannot roll back a newer credential or remove it', () async {
    await writer.saveDraft(notes(), replacement);
    await expectLater(
      reader.saveDraft(notes(), {'TOKEN': 'sample-stale'}),
      throwsStateError,
    );
    final active = await writer.open(f.work);
    expect(active.environment['TOKEN'], replacement['TOKEN']);
    await active.close();
    expect(f.memory.data.values, [replacement['TOKEN']]);
  });

  test(
    'a peer replacement during key lookup is used before the first turn',
    () async {
      f.memory.intercept = () => writer.saveDraft(notes(), replacement);
      final active = await reader.open(f.work);
      expect(active.environment['TOKEN'], replacement['TOKEN']);
      expect(active.unavailable, isEmpty);
      await active.close();
    },
  );

  test('a delayed login write cannot mark a verified replacement', () async {
    final version = f.app.settings.connectionVersion('notes');
    await writer.saveDraft(notes(), replacement);
    await f.app.settings.recordLogin(
      notes(),
      true,
      version: version,
      current: () => true,
    );
    peer.refresh();
    expect(peer.loginRequired('notes'), isFalse);
    await expectLater(
      reader.remove('notes', expectedVersion: version),
      throwsStateError,
    );
    expect(f.memory.data.values, [replacement['TOKEN']]);
  });

  test('old key names remain readable until a real replacement', () async {
    final file = File('${f.support.path}/settings.json');
    final data = jsonDecode(file.readAsStringSync()) as Map;
    data.remove('mcpVersions');
    file.writeAsStringSync(jsonEncode(data));
    final key = 'mcp.notes.${digest(notes().source)}.TOKEN';
    f.memory.data
      ..clear()
      ..[key] = original['TOKEN']!;
    final turn = await reader.open(f.work);
    expect(turn.environment['TOKEN'], original['TOKEN']);
    await turn.close();
    await reader.saveDraft(notes(deny: true), original);
    expect(f.memory.data.keys, [key]);
    await reader.saveDraft(notes(), replacement);
    expect(f.memory.data.containsKey(key), isFalse);
    expect(f.memory.data.values, [replacement['TOKEN']]);
    expect(f.contents, isNot(contains('sample-')));
  });

  test(
    'concurrent replacements publish exactly one complete credential set',
    () async {
      Future<String?> attempt(CapabilityService cap, String value) async {
        try {
          await cap.saveDraft(notes(), {'TOKEN': value});
          return value;
        } on StateError {
          return null;
        }
      }

      final outcomes = await Future.wait([
        attempt(reader, 'sample-reader'),
        attempt(writer, 'sample-writer'),
      ]);
      final saved = outcomes.whereType<String>().single;
      for (final cap in [reader, writer]) {
        final turn = await cap.open(f.work);
        expect(turn.environment['TOKEN'], saved);
        await turn.close();
      }
      expect(f.memory.data.values, [saved]);
    },
  );

  test(
    'reordering header templates keeps the same credential namespace',
    () async {
      McpServer configured(Map<String, String> headers) => McpServer(
        'notes',
        McpType.streamableHttp,
        url: '${f.url}/notes',
        secretEnv: ['TOKEN'],
        headers: headers,
      );
      const a = r'Bearer ${TOKEN}', b = r'${TOKEN}';
      await reader.saveDraft(
        configured({'Authorization': a, 'X-Token': b}),
        original,
      );
      final version = f.app.settings.connectionVersion('notes');
      await reader.saveDraft(
        configured({'X-Token': b, 'Authorization': a}),
        {},
      );
      expect(f.app.settings.connectionVersion('notes'), version);
      final turn = await writer.open(f.work);
      expect(turn.environment['TOKEN'], original['TOKEN']);
      await turn.close();
    },
  );
}
