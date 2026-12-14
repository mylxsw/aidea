import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/agent/session.dart';
import 'package:askaide/v3/app/services.dart';
import 'package:askaide/v3/capabilities/config.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:askaide/v3/security/secret_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';
import 'review_regression_test.dart' as r;
import 'review_r2_test.dart' show io, press;
import 'session_test.dart' show reply;

class _PeerMemory extends Memory {
  Future<void> Function()? duringRead;
  @override
  Future<String?> read(String key) async {
    final action = duringRead;
    if (key.startsWith('byok.') && action != null) {
      duringRead = null;
      await action();
    }
    return super.read(key);
  }
}

class _PeerFixture extends Fixture {
  final _peer = _PeerMemory();
  @override
  _PeerMemory get memory => _peer;
}

Future<void> byok(Fixture f) async {
  await r.start(f, signedIn: false);
  await f.app.models.credentials(
    f.app.settings.providers.single,
    key: 'local-test',
  );
  await f.app.settings.save(
    model: r.custom,
    customModels: [r.custom, const ModelDescriptor('local', 'keep')],
  );
}

Future<void> removeInPeer(Fixture f) async {
  final file = File('${f.support.path}/settings.json');
  final peer = await V3AppServices.bootstrap(
    directory: f.support,
    home: f.root,
    secrets: f.memory,
    apiBaseUrl: f.url,
  );
  try {
    expect(peer.settings.customModels.map((m) => m.id), ['alt', 'keep']);
    await peer.settings.save(
      providers: peer.settings.providers,
      customModels: [const ModelDescriptor('local', 'keep')],
    );
  } finally {
    await peer.dispose();
  }
  final disk = jsonDecode(await file.readAsString());
  expect(disk['customModels'].single['id'], 'keep');
  expect(disk['providers'].single['id'], 'local');
}

void main() {
  testWidgets('peer removes alt before desktop send', (t) async {
    final f = Fixture();
    final received = <String>[];
    await io(t, () async {
      await byok(f);
      final id = await f.app.agent.create('old');
      await f.app.agent.open(id);
      f.server.listen((req) async {
        final body = jsonDecode(await utf8.decoder.bind(req).join());
        received.add(body['model'] as String);
        await reply(req.response);
      });
    });
    await r.mount(t, f);
    final composer = t.widget<AideaComposer>(find.byType(AideaComposer));
    await io(t, () async {
      await removeInPeer(f);
      composer.controller!.text = 'draft';
      await (composer.onSend as Future<void> Function(String))('draft');
    });
    await t.pumpAndSettle();
    expect(received, isEmpty);
    expect(composer.controller!.text, 'draft');
    expect(f.app.settings.customModels.single.id, 'keep');
    expect(
      t.widget<AideaModelPickerPill>(find.byType(AideaModelPickerPill)).model,
      '请重新选择模型',
    );
    await t.tap(find.byType(AideaModelPickerPill));
    await t.pumpAndSettle();
    expect(find.text('alt'), findsNothing);
    expect(find.text('keep'), findsOneWidget);
    await io(t, () async {
      await t.tap(find.text('keep'));
    });
    final agent = f.app.agent;
    await r.flush(t, () => agent.info(agent.selected!).model.id == 'keep');
    await io(t, () async {
      await (composer.onSend as Future<void> Function(String))(
        composer.controller!.text,
      );
    });
    expect(received, ['keep']);
    expect(composer.controller!.text, isEmpty);
    await t.pumpWidget(const SizedBox());
  });

  for (final duringRead in [false, true]) {
    for (final resume in [true, false]) {
      test(
        'peer removes alt ${duringRead ? "during key lookup for" : "before"} ${resume ? "resume" : "retry"}',
        () => HttpOverrides.runWithHttpOverrides(() async {
          final f = _PeerFixture();
          await byok(f);
          final agent = f.app.agent;
          final id = await agent.create('old');
          final session = await agent.open(id);
          final received = <String>[];
          f.server.listen((req) async {
            final body = jsonDecode(await utf8.decoder.bind(req).join());
            received.add(body['model'] as String);
            if (received.length == 1) {
              if (resume) {
                await reply(
                  req.response,
                  tool: 'ask_user',
                  args: {'question': 'Continue?', 'allowFreeText': true},
                );
              } else {
                req.response.statusCode = 400;
                await req.response.close();
              }
            } else {
              await reply(req.response);
            }
          });
          expect(
            (await agent.send(id, 'start'))?.status,
            resume ? 'paused' : 'failed',
          );
          final question = session.pendingQuestion?['questionId'];
          final failure = session.failedRequestId;
          expect(resume ? question : failure, isNotNull);
          expect(received, ['alt']);
          if (duringRead) {
            f.memory.duringRead = () => removeInPeer(f);
          } else {
            await removeInPeer(f);
          }
          Future<String?> submit() async =>
              (await (resume
                      ? agent.resume(id, 'yes')
                      : agent.retry(id, expectedRequestId: failure)))
                  ?.status;
          await expectLater(
            submit(),
            throwsA(
              isA<StateError>().having(
                (e) => e.message,
                'message',
                contains('重新选择'),
              ),
            ),
          );
          expect(
            (
              received.join(','),
              session.pendingQuestion?['questionId'] == question,
              session.failedRequestId == failure,
            ),
            ('alt', true, true),
          );
          expect(f.app.settings.customModels.single.id, 'keep');
          await agent.edit(id, model: f.app.settings.customModels.single);
          expect(await submit(), 'completed');
          expect(received, ['alt', 'keep']);
        }, r.LocalHttp()),
      );
    }
  }
  test(
    'session isolation, deselection, same text but new question ID',
    () => HttpOverrides.runWithHttpOverrides(() async {
      final f = Fixture();
      await r.start(f);
      final agent = f.app.agent;
      final a = await agent.create('A'), b = await agent.create('B');
      f.server.listen((req) async {
        await req.drain<void>();
        await reply(
          req.response,
          tool: 'ask_user',
          args: {
            'question': 'Same?',
            'multiSelect': true,
            'allowFreeText': false,
            'options': [
              {'id': '1', 'label': 'First'},
              {'id': '2', 'label': 'Second'},
            ],
          },
        );
      });
      expect((await agent.send(a, 'a'))?.status, 'paused');
      final sa = await agent.select(a);
      final oldId = sa.pendingQuestion!['questionId'];
      sa.toggleChoice(oldId, '1');
      sa.toggleChoice(oldId, '2');
      sa.toggleChoice(oldId, '2');
      expect((await agent.send(b, 'b'))?.status, 'paused');
      final sb = await agent.select(b);
      expect(sb.choices, isEmpty);
      sb.toggleChoice(sb.pendingQuestion!['questionId'], '2');
      await agent.select(a);
      expect(sa.choices, {'1'});
      expect(
        (await agent.resumeWithAnswer(
          a,
          QuestionAnswer.choices(sa.choices.toList()),
        ))?.status,
        'paused',
      );
      expect(sa.pendingQuestion!['questionId'], isNot(oldId));
      sa.toggleChoice(oldId, '1');
      expect(sa.choices, isEmpty);
      expect(sb.choices, {'2'});
    }, r.LocalHttp()),
  );

  testWidgets('MCP config A to B to A ignores the earlier result', (t) async {
    final f = Fixture();
    late Completer<void> requested, release, responded;
    var count = 0;
    await io(t, () async {
      requested = Completer<void>();
      release = Completer<void>();
      responded = Completer<void>();
      await r.start(f, signedIn: false);
      await f.app.capabilities.put(
        McpServer('notes', McpType.streamableHttp, url: '${f.url}/mcp'),
      );
      f.server.listen((req) async {
        final res = req.response;
        if (req.method != 'POST') {
          res.statusCode = 405;
          return res.close();
        }
        final msg = jsonDecode(await utf8.decoder.bind(req).join());
        if (msg['id'] == null) {
          res.statusCode = 202;
          return res.close();
        }
        final list = msg['method'] == 'tools/list';
        final old = list && ++count == 1;
        if (old) {
          requested.complete();
          await release.future;
        }
        res.headers.contentType = ContentType.json;
        res.write(
          jsonEncode({
            'jsonrpc': '2.0',
            'id': msg['id'],
            'result': !list
                ? {
                    'protocolVersion': '2025-06-18',
                    'capabilities': {'tools': {}},
                  }
                : {
                    'tools': [
                      {
                        'name': old ? 'old_result' : 'new_result',
                        'description': 'test',
                        'inputSchema': {'type': 'object'},
                      },
                    ],
                  },
          }),
        );
        await res.close();
        if (old) responded.complete();
      });
    });
    await r.mount(t, f);
    await t.tap(find.byTooltip('设置'));
    await t.pumpAndSettle();
    await t.tap(find.text('MCP 服务器').first);
    await t.pumpAndSettle();
    await press(t, '探测测试');
    for (var i = 0; i < 120 && !requested.isCompleted; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await t.pump(const Duration(milliseconds: 25));
    }
    expect(requested.isCompleted, isTrue);
    await io(t, () async {
      final server = f.app.settings.servers.single;
      await f.app.capabilities.put(server.toggle(false));
      await f.app.capabilities.put(server);
    });
    await t.pumpAndSettle();
    await press(t, '探测测试');
    await r.flush(t, () => find.text('new_result').evaluate().isNotEmpty);
    await io(t, () async {
      release.complete();
      await responded.future.timeout(const Duration(seconds: 5));
      await Future<void>.delayed(const Duration(milliseconds: 150));
    });
    await t.pumpAndSettle();
    expect(count, 2);
    expect(find.text('old_result'), findsNothing);
    expect(find.text('new_result'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('HTML .col remains centered at 700 when inspector closes', (
    t,
  ) async {
    final f = Fixture();
    await io(t, () async {
      await r.start(f);
      f.server.listen((req) async {
        await req.drain<void>();
        await reply(req.response);
      });
      final id = await f.app.agent.create('layout');
      expect(
        (await f.app.agent.send(id, 'report\n工作区附件：["weekly.md"]'))?.status,
        'completed',
      );
    });
    await r.mount(t, f);
    await t.tap(find.byTooltip('检视面板'));
    await t.pumpAndSettle();
    expect(t.getRect(find.byType(AideaMessageBubble)).left, closeTo(280, .1));
    final title = t.widget<Text>(find.text('AIdea'));
    expect(title.style?.fontSize, 15);
    final logo = find.descendant(
      of: find.byType(AideaSidebar),
      matching: find.byType(Image),
    );
    expect(t.getSize(logo.first), const Size.square(30));
    expect(
      t.getBottomLeft(find.byTooltip('收起侧栏')).dy,
      lessThan(t.getTopLeft(find.text('AIdea')).dy),
    );
    await t.tap(find.byTooltip('检视面板'));
    await t.pumpAndSettle();
    final col = t.getRect(find.byType(AideaMessageBubble));
    final input = t.getRect(find.byType(AideaComposer));
    expect(col.center.dx, closeTo(input.center.dx, .1));
    await t.pumpWidget(const SizedBox());
    expect((col.left, col.width), (396.0, 700.0));
  });

  testWidgets('two failed folders, the first folder was moved', (t) async {
    final f = Fixture();
    await io(t, () => r.start(f, signedIn: false));
    final missing = '${f.root.path}/a-missing';
    await io(t, () => f.app.settings.save(skillDirectories: [missing]));
    final channel =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var granted = false;
    channel.setMockMethodCallHandler(MacSecretStore.channel, (call) async {
      if (call.method == 'directory') {
        granted = true;
        return f.work.path;
      }
      expect(call.method, 'directories');
      expect(call.arguments, containsAll([missing, f.work.path]));
      return [missing, if (!granted) f.work.path];
    });
    addTearDown(
      () => channel.setMockMethodCallHandler(MacSecretStore.channel, null),
    );
    await f.app.syncDirectories();
    await r.mount(t, f);
    expect(f.app.failedDirectories.value, [missing, f.work.path]);
    final controls = find.widgetWithText(AideaButtonListItem, '目录授权失效，请重新授权');
    final rows = t
        .widgetList<AideaButtonListItem>(controls)
        .map((w) => w.subtitle)
        .toList();
    expect(rows, hasLength(2));
    expect(rows.first, endsWith('/a-missing'));
    await t.tap(controls.last);
    await t.pumpAndSettle();
    expect(granted, isTrue);
    expect(f.app.failedDirectories.value, [missing]);
    expect(controls, findsOneWidget);
    expect(
      t.widget<AideaButtonListItem>(controls).subtitle,
      endsWith('/a-missing'),
    );
    expect(find.textContaining('请重新授权原目录'), findsNothing);
    await t.tap(controls);
    await t.pumpAndSettle();
    expect(find.textContaining('请重新授权原目录'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('modified non-UTF8 artifact must not promise a visible body', (
    t,
  ) async {
    final f = Fixture();
    var calls = 0;
    await io(t, () async {
      await r.start(f);
      await f.app.settings.save(approval: ApprovalMode.auto);
      final id = await f.app.agent.create('preview');
      f.server.listen((req) async {
        await req.drain<void>();
        await reply(
          req.response,
          tool: ++calls == 1 ? 'write_file' : null,
          args: {'path': 'weekly.md', 'content': '# Week'},
        );
      });
      expect((await f.app.agent.send(id, 'make report'))?.status, 'completed');
      final file = File('${f.work.path}/weekly.md');
      expect(file.readAsStringSync(), '# Week');
      file.writeAsBytesSync([0xff, 0xfe]);
    });
    await r.mount(t, f);
    await t.tap(find.byTooltip('检视面板'));
    await t.pumpAndSettle();
    await io(t, () async {
      await t.tap(find.widgetWithText(AideaButtonListItem, 'weekly.md'));
      await t.pump();
    });
    await r.flush(
      t,
      () => find.textContaining('仅预览 256 KB').evaluate().isNotEmpty,
    );
    expect(find.textContaining('文件已在磁盘上更改'), findsOneWidget);
    final misleading = find.textContaining('以下为当前内容').evaluate().length;
    await t.pumpWidget(const SizedBox());
    expect(misleading, 0);
  });
}
