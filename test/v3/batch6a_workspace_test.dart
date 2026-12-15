import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart';
import 'review_regression_test.dart' as ui;
import 'session_test.dart' show reply;

void main() {
  test(
    'journal follows only this conversation, including real file reads and restart',
    () async {
      final f = Fixture();
      await ui.start(f);
      final agent = f.app.agent;
      final id = await agent.create('first'),
          other = await agent.create('second');
      final old = agent.info(id).workspace;
      final next = Directory('${f.root.path}/next')..createSync();
      final alias = Link('${f.root.path}/alias')..createSync(next.path);
      final chat = await agent.open(id);
      for (final dir in [
        f.support,
        f.root,
        Directory('${f.root.path}/missing'),
      ]) {
        await expectLater(agent.changeWorkspace(id, dir), throwsStateError);
        expect(chat.workspace.path, old);
      }
      File('$old/note').writeAsStringSync('first root');
      File('${next.path}/note').writeAsStringSync('second root');
      final requests = <String>[];
      f.server.listen((r) async {
        requests.add(await utf8.decoder.bind(r).join());
        await reply(
          r.response,
          tool: requests.length.isOdd ? 'read_file' : null,
          args: {'path': 'note'},
        );
      });
      expect((await agent.send(id, 'read old'))?.answer, 'hello');
      expect(requests.last, contains('first root'));
      await f.app.useWorkspace(id, alias.path);
      expect(agent.info(other).workspace, old);
      expect(agent.loaded(id), same(chat));
      expect(chat.workspace.path, next.resolveSymbolicLinksSync());
      expect(chat.conversation.messages, isEmpty);
      expect(
        (await agent.send(id, 'read new'))?.answer,
        'hello',
        reason: chat.error,
      );
      expect(requests.last, contains('second root'));
      expect(requests.last, isNot(contains('first root')));
      expect(await agent.taskEvents(id), isNotEmpty);
      await f.app.dispose();
      await f.boot();
      final restored = await f.app.agent.open(id);
      expect(restored.conversation.messages.first.text, 'read new');
      await f.app.agent.changeWorkspace(id, f.work);
      expect(restored.conversation.messages.first.text, 'read old');
      await f.app.agent.changeWorkspace(id, next);
      expect(f.app.settings.recentWorkspaces, [
        next.resolveSymbolicLinksSync(),
        old,
      ]);
      await f.app.agent.delete(id);
      expect(f.app.agent.sessions.single.id, other);
    },
  );
  test('approval pending blocks workspace changes', () async {
    final f = Fixture();
    await ui.start(f);
    final agent = f.app.agent, id = await agent.create('busy');
    final chat = await agent.open(id);
    f.server.listen((r) async {
      await r.drain<void>();
      await reply(
        r.response,
        tool: 'write_file',
        args: {'path': 'note', 'content': 'test'},
      );
    });
    final send = agent.send(id, 'write');
    for (int i = 0; i < 200 && chat.approvals.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(chat.approvals, isNotEmpty);
    await expectLater(
      agent.changeWorkspace(
        id,
        Directory('${f.root.path}/other')..createSync(),
      ),
      throwsStateError,
    );
    await chat.cancelAsync();
    await send;
    expect(chat.workspace.path, f.work.resolveSymbolicLinksSync());
  });
}
