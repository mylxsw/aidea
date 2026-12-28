import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:aidea_design/aidea_design.dart';
import 'package:aidea_design/src/foundation/action.dart' show AideaAction;
import 'package:askaide/v3/app/bootstrap.dart';
import 'package:askaide/v3/capabilities/config.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:askaide/v3/settings/store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';
import 'gul943_touch_test.dart' show openDrawer;
import 'review_r2_test.dart' show io;
import 'review_regression_test.dart' as host;
import 'session_test.dart' show reply;

class _GatedMemory extends Memory {
  String? readToPause;
  final entered = Completer<void>();
  final released = Completer<void>();

  @override
  Future<String?> read(String key) async {
    final value = await super.read(key);
    if (key == readToPause) {
      readToPause = null;
      entered.complete();
      await released.future;
    }
    return value;
  }
}

class _Fixture extends Fixture {
  _Fixture({required super.mobile})
    : super(disposeTimeout: const Duration(seconds: 5));

  final _gated = _GatedMemory();

  @override
  _GatedMemory get memory => _gated;
}

void main() {
  testWidgets('loaded journals keep workspace-scoped reply credentials', (
    t,
  ) async {
    await io(t, () async {
      final f = Fixture();
      await host.start(f);
      final agent = f.app.agent;
      final rootB = f.root.createTempSync('other-root');
      final active = await agent.create('active');
      final peer = await agent.create('peer', workspace: rootB);
      const marker = 'workspaceProbeMarker';
      var calls = 0;
      f.server.listen((r) async {
        calls++;
        await r.drain<void>();
        if (r.uri.path == '/disabled-here') {
          r.response.statusCode = 503;
          await r.response.close();
        } else {
          await _echo(r.response, 'workspace locator $marker');
        }
      });
      for (final id in [active, peer]) {
        expect((await agent.send(id, 'seed'))?.status, 'completed');
      }
      final a = agent.loaded(active)!;
      final b = agent.loaded(peer)!;
      final original = File('${f.support.path}/sessions/$active/events.jsonl');
      final bytes = original.readAsStringSync();
      final mcp = McpServer(
        'workspace',
        McpType.streamableHttp,
        url: '${f.url}/disabled-here',
        secretEnv: ['TOKEN'],
      );
      await f.app.capabilities.saveDraft(mcp, {'TOKEN': marker});
      await f.app.capabilities.probeSaved(rootB, mcp);
      final before = calls;
      Future<void> waitForBody(bool Function() ready) async {
        for (var i = 0; i < 200 && !ready(); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(ready(), isTrue);
      }

      await waitForBody(
        () =>
            a.conversation.messages.last.text ==
                'workspace locator [redacted]' &&
            b.conversation.messages.last.text == 'workspace locator $marker',
      );
      expect(
        (await agent.searchMessages(active)).last.contains(marker),
        isFalse,
      );
      expect((await agent.searchMessages(peer)).last.contains(marker), isTrue);
      await agent.changeWorkspace(active, rootB);
      expect(a.conversation.messages, isEmpty);
      await agent.changeWorkspace(active, f.work);
      await waitForBody(
        () =>
            a.conversation.messages.lastOrNull?.text ==
            'workspace locator [redacted]',
      );
      expect(original.readAsStringSync() == bytes, isTrue);
      expect(calls, before);
    });
  });

  for (final mode in [
    'mcp',
    'route',
    'provider',
    'login',
    'desktop race',
    'session race',
    'phone race',
    'phone shown',
  ]) {
    final phone = mode.startsWith('phone');
    testWidgets(
      'visible answer and search use the latest authorized context: $mode',
      (t) async {
        final f = _Fixture(mobile: phone);
        const neighbour = 'locator';
        final tag = mode == 'login' ? 'test-login-secret' : 'hotFixture8n51';
        final echo = mode == 'mcp' ? r'\u0068' + tag.substring(1) : tag;
        final requests = <String>[];
        final local = mode != 'route';
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = phone
            ? const Size(390, 820)
            : const Size(1240, 820);
        addTearDown(() {
          services = null;
          t.view.reset();
          if (!f.memory.released.isCompleted) f.memory.released.complete();
        });

        late ModelProviderConfig endpoint;
        await io(t, () async {
          if (mode == 'login') f.testLoginToken = 'first-fixture-identity';
          await host.start(f);
          endpoint = ModelProviderConfig('local', f.url);
          if (phone) {
            await f.app.settings.save(workspace: '${f.root.path}/Workspace');
          }
          await f.app.models.credentials(endpoint, key: local ? '' : tag);
          if (local) await f.app.settings.save(model: host.custom);
          f.server.listen((r) async {
            requests.add(await utf8.decoder.bind(r).join());
            if (requests.length > 1) {
              await reply(r.response);
              return;
            }
            await _echo(r.response, '$neighbour $echo end.');
          });
        });

        services = Future.value(f.app);
        await t.runAsync(() => t.pumpWidget(const AideaApp()));
        final agent = f.app.agent;
        final composer = find.byType(AideaComposer);
        await host.flush(t, () => composer.evaluate().isNotEmpty);
        Future<void> tap(Finder finder) => io(t, () async {
          await t.tap(finder.hitTestable().first);
          await t.pump();
        });
        Future<void> send(String text) async {
          await t.enterText(
            find.descendant(of: composer, matching: find.byType(EditableText)),
            text,
          );
          await t.pump();
          await tap(
            find.byWidgetPredicate((w) => w is AideaAction && w.label == '发送'),
          );
        }

        String body() => t
            .widgetList<AideaMarkdownBody>(find.byType(AideaMarkdownBody))
            .map((w) => w.source)
            .join();
        bool hit(String text) => text.replaceAll(r'\u0068', 'h').contains(tag);
        String snippets() => phone
            ? t
                  .widgetList<RichText>(find.byType(RichText))
                  .map((w) => w.text.toPlainText())
                  .where((t) => t.contains(neighbour))
                  .join()
            : t
                  .widgetList<AideaConversationRow>(
                    find.byType(AideaConversationRow),
                  )
                  .map((w) => w.subtitle ?? '')
                  .join();

        await send('seed turn');
        await host.flush(
          t,
          () =>
              body().contains(neighbour) &&
              agent.loaded(agent.selected!)?.busy == false,
        );
        final id = agent.selected!;
        final journal = File('${f.support.path}/sessions/$id/events.jsonl');
        final original = journal.readAsStringSync();
        expect(hit(body()), isTrue);
        expect(hit(original), isTrue);

        if (phone) {
          await openDrawer(t);
          if (mode == 'phone race') {
            f.memory.readToPause = V3SettingsStore.providerSlot(endpoint);
          }
          await io(t, () async {
            await t.tap(
              find
                  .byWidgetPredicate(
                    (widget) =>
                        widget is Semantics &&
                        widget.properties.label == '搜索对话',
                  )
                  .first,
            );
            await t.pump();
          });
          await t.pump(const Duration(milliseconds: 550));
        }
        final field = find.descendant(
          of: find.byWidgetPredicate(
            (w) =>
                w is AideaTextField &&
                w.placeholder == (phone ? '搜索对话、任务和成果物' : '搜索对话'),
          ),
          matching: find.byType(EditableText),
        );
        await t.enterText(field, neighbour);
        await t.pump(const Duration(milliseconds: 240));
        if (mode != 'phone race') {
          await host.flush(t, () => hit(snippets()));
          if (mode == 'desktop race') {
            f.memory.readToPause = V3SettingsStore.providerSlot(endpoint);
            await t.enterText(field, 'locato');
            await t.pump(const Duration(milliseconds: 240));
          } else if (mode == 'session race') {
            f.memory.readToPause = V3SettingsStore.providerSlot(endpoint);
            await io(t, () async {
              unawaited(agent.loaded(id)!.withCurrentHistory(() async {}));
            });
          }
        }
        if (mode.endsWith('race')) {
          await host.flush(t, () => f.memory.entered.isCompleted);
        }

        if (mode == 'route') {
          await tap(find.byType(AideaModelPickerPill));
          await t.pumpAndSettle();
          await tap(find.text('alt'));
        } else {
          var ready = false;
          await io(t, () async {
            unawaited(
              Future<void>(() async {
                if (mode == 'login') {
                  await f.app.account.logout();
                  f.testLoginToken = tag;
                  f.testUserId = 8;
                  await f.memory.write('account.session', tag);
                  await f.app.account.restore();
                  expect(f.app.account.user?.user.id, 8);
                } else if (mode == 'provider') {
                  await f.app.models.credentials(
                    endpoint,
                    key: '',
                    headers: {'X-Gateway': tag},
                  );
                } else {
                  final server = McpServer(
                    'hot',
                    McpType.streamableHttp,
                    url: '${f.url}/unused-mcp',
                    secretEnv: ['TOKEN'],
                  );
                  await f.app.capabilities.saveDraft(server, {'TOKEN': tag});
                }
                ready = true;
              }),
            );
          });
          await host.flush(t, () => ready);
        }
        await host.flush(
          t,
          () =>
              snippets().contains('$neighbour [redacted]') &&
              (phone || body().contains('$neighbour [redacted]')),
        );
        if (mode.endsWith('race')) {
          await io(t, () async => f.memory.released.complete());
          for (var i = 0; i < 8; i++) {
            await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 25)),
            );
            await t.pump(const Duration(milliseconds: 50));
          }
        }
        expect(hit(snippets()), isFalse);
        if (phone) {
          // Selecting a search result would reload the chat. Dismiss the
          // sheet instead so the original open mobile projection is tested.
          FocusManager.instance.primaryFocus?.unfocus();
          Navigator.of(t.element(field)).pop();
          await t.pumpAndSettle();
        }
        await host.flush(t, () => body().contains('$neighbour [redacted]'));
        expect(hit(body()), isFalse);
        expect(agent.selected, id);
        expect(journal.readAsStringSync() == original, isTrue);
        expect(requests, hasLength(1));
        await send('follow-up');
        await host.flush(
          t,
          () => requests.length == 2 && agent.loaded(id)?.busy == false,
        );
        expect(hit(requests.last), isFalse);
        await t.pumpWidget(const SizedBox());
        var disposed = false;
        await io(t, () async {
          unawaited(f.app.dispose().then((_) => disposed = true));
        });
        await host.flush(t, () => disposed);
      },
      variant: TargetPlatformVariant.only(
        phone ? TargetPlatform.iOS : TargetPlatform.macOS,
      ),
    );
  }
}

Future<void> _echo(HttpResponse response, String text) async {
  response.headers.contentType = ContentType('text', 'event-stream');
  final payload = {
    'choices': [
      {
        'index': 0,
        'delta': {'content': text},
        'finish_reason': 'stop',
      },
    ],
  };
  response.write('data: ${jsonEncode(payload)}\n\n');
  response.write('data: [DONE]\n\n');
  await response.close();
}
