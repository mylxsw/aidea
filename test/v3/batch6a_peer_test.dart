import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart';
import 'review_regression_test.dart' as ui;
import 'session_test.dart' show reply;

void main() {
  late Fixture f;
  late Directory b, c;
  late String id;
  setUp(() async {
    f = Fixture();
    await ui.start(f);
    id = await f.app.agent.create('GUL906');
    await f.app.agent.open(id);
    b = Directory('${f.root.path}/B')..createSync();
    c = Directory('${f.root.path}/C')..createSync();
  });
  test('other owner must not drop B after an A-B-A sequence', () async {
    final one = f.app;
    addTearDown(one.dispose);
    await f.boot();
    final two = f.app;
    await two.agent.open(id);
    f.server.listen((r) async {
      await r.drain<void>();
      await reply(r.response);
    });
    await one.agent.changeWorkspace(id, b);
    expect((await one.agent.send(id, 'B persisted'))?.answer, 'hello');
    expect((await one.agent.taskEvents(id)).length, 2);
    await one.agent.changeWorkspace(id, f.work);
    await two.agent.changeWorkspace(id, b);
    final visible = (await two.agent.open(
      id,
    )).conversation.messages.map((m) => m.text).toList();
    await two.dispose();
    await f.boot();
    final afterRestart = (await f.app.agent.open(
      id,
    )).conversation.messages.map((m) => m.text).toList();
    expect([
      visible,
      afterRestart,
    ], everyElement(equals(['B persisted', 'hello'])));
  });
  test('reselect after peer switch must match current workspace', () async {
    final one = f.app;
    addTearDown(one.dispose);
    await f.boot();
    final two = f.app;
    await two.agent.open(id);
    await one.agent.changeWorkspace(id, b);
    await expectLater(two.agent.send(id, 'stale'), throwsStateError);
    final actual = await two.agent.select(id);
    expect(actual.workspace.path, two.agent.info(id).workspace);
  });
  test('restore failed request when returning to A', () async {
    final a = f.app.agent;
    f.server.listen((r) async {
      await r.drain<void>();
      r.response.statusCode = 401;
      r.response.write('{"error":{"message":"expired"}}');
      await r.response.close();
    });
    expect((await a.send(id, 'original'))?.status, 'failed');
    final chat = await a.open(id);
    final failure = chat.failedRequestId;
    expect(failure, isNotNull);
    await a.changeWorkspace(id, b);
    expect(chat.failedRequestId, isNull);
    await a.changeWorkspace(id, f.work);
    expect(chat.conversation.messages.first.text, 'original');
    final before = chat.failedRequestId;
    await f.app.dispose();
    await f.boot();
    expect((await f.app.agent.open(id)).failedRequestId, failure);
    expect(before, failure, reason: 'retry after switch should match restart');
  });
  test('restore unsent draft when returning to A', () async {
    final a = f.app.agent;
    await a.edit(id, model: ui.custom);
    await a.send(id, 'not submitted');
    final chat = await a.open(id);
    final failure = chat.failedRequestId;
    expect(chat.failureStage?.name, 'beforeSubmit');
    expect(failure, isNotNull);
    await a.changeWorkspace(id, b);
    expect(chat.failedRequestId, isNull);
    await a.changeWorkspace(id, f.work);
    expect(chat.failedRequestId, failure, reason: 'only copy of unsent draft');
  });
  test('paused journal stays in A including after restart', () async {
    f.server.listen((r) async {
      await r.drain<void>();
      await reply(
        r.response,
        tool: 'ask_user',
        args: {'question': 'continue?', 'allowFreeText': true},
      );
    });
    expect((await f.app.agent.send(id, 'pause'))?.status, 'paused');
    await f.app.dispose();
    await f.boot();
    await expectLater(f.app.agent.changeWorkspace(id, b), throwsStateError);
    expect(f.app.agent.info(id).workspace, f.work.resolveSymbolicLinksSync());
    await (await f.app.agent.open(id)).cancelAsync();
    await f.app.agent.changeWorkspace(id, b);
    expect(f.app.agent.info(id).workspace, b.resolveSymbolicLinksSync());
  });
  test('running request blocks switch', () async {
    final entered = Completer<void>(), release = Completer<void>();
    f.server.listen((r) async {
      await r.drain<void>();
      entered.complete();
      await release.future;
      await reply(r.response);
    });
    final a = f.app.agent;
    final pending = a.send(id, 'running');
    await entered.future.timeout(const Duration(seconds: 10));
    try {
      await expectLater(a.changeWorkspace(id, b), throwsStateError);
    } finally {
      release.complete();
    }
    expect((await pending)?.status, 'completed');
    expect(a.info(id).workspace, f.work.resolveSymbolicLinksSync());
  });
  test(
    'recent aliases, cap, canonical children of support, persistence',
    () async {
      final private = Directory('${f.support.path}/child')..createSync();
      await expectLater(
        f.app.agent.changeWorkspace(id, private),
        throwsStateError,
      );
      for (int i = 0; i < 10; i++) {
        await f.app.agent.changeWorkspace(
          id,
          Directory('${c.path}/d$i')..createSync(),
        );
      }
      final link = Link('${f.root.path}/alias')..createSync('${c.path}/d4');
      await f.app.agent.changeWorkspace(id, Directory(link.path));
      await f.app.dispose();
      await f.boot();
      final list = f.app.settings.recentWorkspaces;
      expect(list.length, 8);
      expect(list.toSet().length, 8);
      expect(list.first, link.resolveSymbolicLinksSync());
    },
  );

  test('direct changeWorkspace rejects read-only destination', () async {
    if (!Platform.isMacOS) return;
    final before = f.app.agent.info(id).workspace;
    expect(Process.runSync('/bin/chmod', ['0555', b.path]).exitCode, 0);
    try {
      expect(Process.runSync('/bin/test', ['-w', b.path]).exitCode, 1);
      await expectLater(f.app.agent.changeWorkspace(id, b), throwsA(anything));
      expect(f.app.agent.info(id).workspace, before);
    } finally {
      Process.runSync('/bin/chmod', ['0755', b.path]);
    }
  });
}
