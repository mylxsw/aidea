import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:askaide/v3/agent/session.dart';
import 'package:askaide/v3/app/services.dart';
import 'package:askaide/v3/capabilities/config.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:askaide/v3/settings/store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart';
import 'session_test.dart' show reply;

void main() {
  const model = ModelDescriptor('aidea', 'demo');
  late Fixture f;
  late V3AppServices first, second;
  late String a;
  late File index;

  setUp(() async {
    f = Fixture();
    await f.start();
    first = f.app;
    addTearDown(first.dispose);
    a = await first.agent.create('A', workspace: f.work, model: model);
    index = File('${f.support.path}/index.json');
    await f.boot();
    second = f.app;
    addTearDown(second.dispose);
    await second.agent.open(a);
  });

  Directory dir(String id) => Directory("${f.support.path}/sessions/$id");
  for (final select in [true, false]) {
    test('unopened deletion refreshes index (select=$select)', () async {
      await second.agent.delete(a);
      var changes = 0;
      first.agent.addListener(() => changes++);
      await expectLater(
        select ? first.agent.select(a) : first.agent.open(a),
        throwsA(
          isA<StateError>().having((e) => e.message, 'message', '会话不存在或已删除'),
        ),
      );
      expect(first.agent.sessions, isEmpty);
      expect(first.agent.selected, isNull);
      expect(changes, 1);
    });
  }

  test('missing storage with surviving row keeps original error', () async {
    await dir(a).rename('${dir(a).path}.missing');
    await expectLater(
      first.agent.open(a),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('Unknown session'),
        ),
      ),
    );
    expect(first.agent.info(a).title, 'A');
  });

  Future<void> restart() async {
    await first.dispose();
    await second.dispose();
    await f.boot();
  }

  Map<String, dynamic> disk() => jsonDecode(index.readAsStringSync());

  test(
    'deleting A from an older instance keeps a completed independent B after restart',
    () async {
      f.server.listen((r) async {
        await r.drain<void>();
        await reply(r.response);
      });
      final b = await first.agent.create('B', workspace: f.work, model: model);
      expect(
        (await first.agent.send(b, 'keep this conversation'))?.status,
        'completed',
      );
      expect(disk().keys, containsAll([a, b]));
      expect(disk()['selected'], b);
      await second.agent.delete(a);
      expect(dir(a).existsSync(), isFalse);
      expect(dir(b).existsSync(), isTrue);
      await restart();
      expect(f.contents, contains('keep this conversation'));
      final lookup = await f.app.agent
          .open(b)
          .then(
            (_) => 'opened',
            onError: (Object e) => e.runtimeType.toString(),
          );
      expect(
        f.app.agent.sessions.map((s) => s.id),
        [b],
        reason:
            'after deleting only A: keys=${disk().keys.toList()}, open(B)=$lookup',
      );
      expect(lookup, 'opened');
      expect(f.app.agent.selected, b);
      final saved = await f.app.agent.open(b);
      expect(
        saved.conversation.messages.map((m) => m.text),
        contains('keep this conversation'),
      );
    },
  );

  test(
    'retry after a busy deletion preserves the new conversation from the holder',
    () async {
      final s = await first.agent.open(a);
      final pending = Completer<Approval>();
      s.addListener(() {
        if (s.approvals.isNotEmpty && !pending.isCompleted) {
          pending.complete(s.approvals.single);
        }
      });
      var calls = 0;
      f.server.listen((r) async {
        await r.drain<void>();
        await reply(
          r.response,
          tool: ++calls == 1 ? 'write_file' : null,
          args: {'path': 'once.txt', 'content': 'one'},
        );
      });
      final writing = first.agent.send(a, 'write');
      final approval = await pending.future.timeout(
        const Duration(seconds: 12),
      );
      final blocked = second.agent
          .delete(a)
          .then((_) => false, onError: (Object e) => e is StateError);
      final rejected = await blocked.timeout(
        const Duration(seconds: 4),
        onTimeout: () => false,
      );
      s.decide(approval, Decision.once);
      expect((await writing)?.status, 'completed');
      expect(rejected, isTrue);
      expect(File('${f.work.path}/once.txt').readAsStringSync(), 'one');
      final b = await first.agent.create('B', workspace: f.work, model: model);
      expect(disk().containsKey(b), isTrue);
      await second.agent.delete(a);
      await restart();
      expect(dir(a).existsSync(), isFalse);
      expect(dir(b).existsSync(), isTrue);
      expect(f.app.agent.sessions.map((s) => s.title), ['B']);
    },
  );

  test(
    'a later create must not republish an already deleted session',
    () async {
      await second.agent.delete(a);
      expect(dir(a).existsSync(), isFalse);
      expect(disk().containsKey(a), isFalse);
      final b = await first.agent.create('B', workspace: f.work, model: model);
      await restart();
      expect(dir(a).existsSync(), isFalse);
      expect(f.app.agent.sessions.map((s) => s.title), ['B']);
      expect(f.app.agent.selected, b);
    },
  );

  test('concurrent creates preserve both independent sessions', () async {
    final ids = await Future.wait([
      first.agent.create('B', workspace: f.work, model: model),
      second.agent.create('C', workspace: f.work, model: model),
    ]);
    expect(ids.toSet(), hasLength(2));
    await restart();
    for (final id in ids) {
      expect(dir(id).existsSync(), isTrue);
      await f.app.agent.open(id);
    }
    expect(
      f.app.agent.sessions.map((s) => s.title),
      unorderedEquals(['A', 'B', 'C']),
    );
    expect(ids, contains(f.app.agent.selected));
  });

  test(
    'edits merge individual fields and preserve the latest selection',
    () async {
      final b = await first.agent.create('B', workspace: f.work, model: model);
      await Future.wait([
        first.agent.edit(a, title: 'renamed'),
        second.agent.edit(a, pinned: true),
      ]);
      expect(disk()['selected'], b);
      await second.agent.select(a);
      expect(second.agent.info(b).title, 'B');
      expect(second.agent.info(a).pinned, isTrue);
      expect(second.agent.info(a).title, 'renamed');
      await restart();
      expect(f.app.agent.selected, a);
      expect(f.app.agent.info(a).pinned, isTrue);
      expect(f.app.agent.info(a).title, 'renamed');
    },
  );

  test(
    'select discovers new rows and rejects a deleted cached session',
    () async {
      final b = await first.agent.create('B', workspace: f.work, model: model);
      await second.agent.select(b);
      await first.agent.delete(b);
      await first.agent.select(a);
      await expectLater(second.agent.select(b), throwsStateError);
      expect(second.agent.selected, a);
      expect(second.agent.sessions.single.id, a);
      await expectLater(second.agent.edit(b, title: 'stale'), throwsStateError);
      expect(disk().containsKey(b), isFalse);
      await second.agent.edit(a, archived: true);
      expect(disk()[a]['archived'], isTrue);
      expect(disk()['selected'], a);
    },
  );

  test(
    'shared settings merge independent fields, skills and MCP servers',
    () async {
      await first.settings.save(appearance: Appearance.dark);
      await second.settings.save(workspace: f.work.path);
      await Future.wait([
        first.settings.enableSkill('one', false),
        second.settings.enableSkill('two', false),
      ]);
      await Future.wait([
        first.settings.replaceServer(
          'one',
          const McpServer('one', McpType.stdio, command: 'notes'),
        ),
        second.settings.replaceServer(
          'two',
          const McpServer('two', McpType.stdio, command: 'notes'),
        ),
      ]);
      await restart();
      expect(f.app.settings.appearance, Appearance.dark);
      expect(f.app.settings.workspace, f.work.path);
      expect(f.app.settings.disabledSkills, {'one', 'two'});
      expect(
        f.app.settings.servers.map((s) => s.id),
        unorderedEquals(['one', 'two']),
      );
    },
  );

  test(
    'a second process can commit before a waiting edit re-reads the index',
    () async {
      final writer = await Process.start('/usr/bin/python3', [
        '-c',
        '''
import fcntl, json, os, sys
path, key = sys.argv[1:]
with open(path + '.lock', 'a+b') as lock:
    fcntl.lockf(lock, fcntl.LOCK_EX)
    with open(path) as src:
        data = json.load(src)
    print('locked', flush=True)
    sys.stdin.readline()
    data[key]['title'] = 'external'
    with open(path + '.external', 'w') as tmp:
        json.dump(data, tmp)
    os.replace(path + '.external', path)
''',
        index.path,
        a,
      ]);
      late Future<void> edit;
      try {
        expect(
          await writer.stdout
              .transform(utf8.decoder)
              .transform(const LineSplitter())
              .first
              .timeout(const Duration(seconds: 5)),
          'locked',
        );
        edit = first.agent.edit(a, pinned: true);
        final early = await edit
            .then((_) => true)
            .timeout(const Duration(milliseconds: 150), onTimeout: () => false);
        expect(early, isFalse);
      } finally {
        await writer.stdin.close();
        expect(
          await writer.exitCode,
          0,
          reason: await writer.stderr.transform(utf8.decoder).join(),
        );
      }
      await edit;
      expect(first.agent.info(a).title, 'external');
      expect(disk()[a]['title'], 'external');
      expect(disk()[a]['pinned'], isTrue);
    },
    skip: !Platform.isMacOS,
  );
}
