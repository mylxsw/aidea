import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/agent/session.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:askaide/v3/security/secret_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart';
import 'review_regression_test.dart' as ui;
import 'review_r2_test.dart' show io;
import 'review_r3_test.dart' show byok, removeInPeer;
import 'review_r4_test.dart' show notes;
import 'session_test.dart' show reply;

const keep = ModelDescriptor('local', 'keep');

class PendingStore extends Memory {
  Future<void> Function()? intercept;
  @override
  Future<String?> read(String key) async {
    final value = await super.read(key);
    final pause = intercept;
    if (key.startsWith('mcp.') && pause != null) {
      intercept = null;
      await pause();
    }
    return value;
  }
}

class PendingFixture extends Fixture {
  final _store = PendingStore();
  @override
  PendingStore get memory => _store;
}

void serve(Fixture f, List<String> models, List<String> prompts) {
  f.server.listen((req) async {
    final raw = await utf8.decoder.bind(req).join();
    if (req.uri.path == '/mcp') {
      if (req.method != 'POST') {
        req.response.statusCode = 405;
      } else {
        final msg = jsonDecode(raw);
        if (msg['id'] == null) {
          req.response.statusCode = 202;
        } else {
          req.response.headers.contentType = ContentType.json;
          req.response.write(
            jsonEncode({
              'jsonrpc': '2.0',
              'id': msg['id'],
              'result': msg['method'] == 'initialize'
                  ? {
                      'protocolVersion': '2025-06-18',
                      'capabilities': {'tools': {}},
                      'serverInfo': {'name': 'notes', 'version': '1'},
                    }
                  : {'tools': []},
            }),
          );
        }
      }
      await req.response.close();
      return;
    }

    final payload = jsonDecode(raw);
    models.add(payload['model']);
    prompts.add(payload['messages'].last['content']);
    await reply(req.response);
  });
}

void main() {
  for (final attached in [false, true]) {
    for (final nextFirst in [false, true]) {
      testWidgets(
        'MCP peer edit preserves both drafts and their files (nextFirst=$nextFirst attached=$attached)',
        (t) async {
          final f = PendingFixture();
          final models = <String>[], prompts = <String>[];
          late String id;
          late AgentSession s;
          late Completer<void> reached, release;
          await io(t, () async {
            reached = Completer<void>();
            release = Completer<void>();
            await byok(f);
            final a = f.app;
            id = await a.agent.create('current');
            s = await a.agent.open(id);
            serve(f, models, prompts);
            final server = notes(f);
            await a.capabilities.put(server);
            await a.capabilities.secret(server, 'NOTES', 'test-only');
            f.memory.intercept = () async {
              reached.complete();
              await release.future.timeout(const Duration(seconds: 10));
              await removeInPeer(f);
            };
          });
          await ui.mount(t, f);
          if (attached) {
            final doc = File('${f.work.path}/doc.txt')
              ..writeAsStringSync('local test document');
            final channel = TestDefaultBinaryMessengerBinding
                .instance
                .defaultBinaryMessenger;
            channel.setMockMethodCallHandler(
              MacSecretStore.channel,
              (call) async => call.method == 'file' ? doc.path : null,
            );
            addTearDown(
              () => channel.setMockMethodCallHandler(
                MacSecretStore.channel,
                null,
              ),
            );
            t.widget<AideaComposer>(find.byType(AideaComposer)).onAttach!();
            await t.pumpAndSettle();
            expect(
              t.widget<AideaComposer>(find.byType(AideaComposer)).attachments,
              ['doc.txt'],
            );
          }
          final field = find.descendant(
            of: find.byType(AideaComposer),
            matching: find.byType(TextField),
          );
          final c = t
              .widget<AideaComposer>(find.byType(AideaComposer))
              .controller!;
          await t.enterText(field, 'original-draft');
          await t.pumpAndSettle();
          await io(t, () async {
            await t.tap(find.byIcon(LucideIcons.arrowUp));
            await reached.future.timeout(const Duration(seconds: 6));
          });
          await t.pump();
          await t.pump(const Duration(milliseconds: 100));
          expect(s.busy, isTrue);
          final pending = t.widget<TextField>(field);
          expect(pending.enabled, isNot(false));
          expect(pending.readOnly, isFalse);
          expect(pending.decoration!.hintText, '任务进行中，可以先写下一条');
          expect(c.text, isEmpty);
          await t.enterText(field, 'next-draft');
          await t.pump();
          expect(c.text, 'next-draft');
          await io(t, () async {
            release.complete();
            for (int i = 0; i < 300 && s.busy; i++) {
              await Future<void>.delayed(const Duration(milliseconds: 10));
            }
          });
          await ui.flush(
            t,
            () => find.text('模型配置已变更，请重新选择模型').evaluate().isNotEmpty,
          );
          expect(s.busy, isFalse);
          expect(find.text('请重新选择模型').hitTestable(), findsOneWidget);
          expect(models, isEmpty);
          expect(
            s.conversation.timeline.where((e) => e.type == 'runStarted'),
            isEmpty,
          );
          expect(s.conversation.messages, isEmpty);
          expect(s.failedRequestId, isNull);
          void checkEditor(bool original) {
            expect(c.text, original ? 'original-draft' : 'next-draft');
            expect(
              t.widget<AideaComposer>(find.byType(AideaComposer)).attachments,
              [if (attached && original) 'doc.txt'],
            );
          }

          // Rejected sends park the original without replacing the newer draft.
          checkEditor(false);
          await t.pump(const Duration(seconds: 5));
          await t.pumpAndSettle();
          await t.tap(find.byType(AideaModelPickerPill));
          await t.pumpAndSettle();
          expect(find.text('alt'), findsNothing);
          expect(find.text('keep').hitTestable(), findsOneWidget);
          await io(t, () async {
            await t.tap(find.text('keep'));
          });
          await ui.flush(t, () => f.app.agent.info(id).model.id == 'keep');
          Future<void> swap() async {
            await t.tap(find.text('切换草稿'));
            await t.pumpAndSettle();
          }

          await swap();
          checkEditor(true);
          if (nextFirst) await swap();
          final original = attached
              ? 'original-draft\n工作区附件：["doc.txt"]'
              : 'original-draft';
          for (final isOriginal in [!nextFirst, nextFirst]) {
            checkEditor(isOriginal);
            final before = models.length;
            await io(t, () async {
              await t.tap(find.byIcon(LucideIcons.arrowUp));
              for (
                int i = 0;
                i < 500 && (s.busy || models.length == before);
                i++
              ) {
                await Future<void>.delayed(const Duration(milliseconds: 10));
              }
            });
            await t.pumpAndSettle();
            expect(models.length, before + 1);
            expect(prompts.last, isOriginal ? original : 'next-draft');
            expect(c.text, isEmpty);
            if (before == 0) await swap();
          }
          expect(models, ['keep', 'keep']);
          expect(find.text('切换草稿'), findsNothing);
          await t.pumpWidget(const SizedBox());
        },
      );
    }
  }
}
