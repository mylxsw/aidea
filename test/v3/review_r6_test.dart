import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/agent/session.dart';
import 'package:askaide/v3/security/secret_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'batch6a_desktop_test.dart' show pickWorkspace;
import 'review_r2_test.dart' show io;
import 'review_r3_test.dart' show byok, removeInPeer;
import 'review_r4_test.dart' show notes;
import 'review_r5_test.dart' show PendingFixture, keep, serve;
import 'review_regression_test.dart' as ui;

void main() {
  for (final alias in [true, false]) {
    for (final attached in [true, false]) {
      for (final nextFirst in [true, false]) {
        testWidgets(
          'welcome drafts survive model removal (symlink=$alias, files=$attached, nextFirst=$nextFirst)',
          (t) async {
            final f = PendingFixture();
            final models = <String>[], prompts = <String>[];
            late Completer<void> reached, release;
            late String root, picked;
            await io(t, () async {
              await byok(f);
              root = f.work.resolveSymbolicLinksSync();
              // Reproduce the picker / realpath mismatch independently of macOS temp paths.
              picked = alias
                  ? (Link('${f.root.path}/picker')..createSync(root)).path
                  : root;
              expect(Directory(picked).resolveSymbolicLinksSync(), root);
              reached = Completer<void>();
              release = Completer<void>();
              serve(f, models, prompts);
              final server = notes(f);
              await f.app.capabilities.put(server);
              await f.app.capabilities.secret(server, 'NOTES', 'local-only');
              f.memory.intercept = () async {
                reached.complete();
                await release.future.timeout(const Duration(seconds: 20));
                await removeInPeer(f);
              };
            });
            final channel = TestDefaultBinaryMessengerBinding
                .instance
                .defaultBinaryMessenger;
            String? file;
            channel.setMockMethodCallHandler(
              MacSecretStore.channel,
              (call) async => switch (call.method) {
                'directory' => picked,
                'file' => file,
                _ => null,
              },
            );
            addTearDown(
              () => channel.setMockMethodCallHandler(
                MacSecretStore.channel,
                null,
              ),
            );
            await ui.mount(t, f);
            await pickWorkspace(t, f, picked);
            AideaComposer composer() =>
                t.widget<AideaComposer>(find.byType(AideaComposer));
            String body(bool next) => next ? 'next-draft' : 'original-draft';
            List<String> files(bool next) => [
              if (attached) next ? 'next.txt' : 'doc.txt',
            ];
            void check(bool next) {
              expect(composer().controller!.text, body(next));
              expect(composer().attachments, files(next));
            }

            Future<void> write(bool next) async {
              await t.enterText(
                find.descendant(
                  of: find.byType(AideaComposer),
                  matching: find.byType(TextField),
                ),
                body(next),
              );
              if (attached) {
                file = '$picked/${files(next).single}';
                File(file!).writeAsStringSync(body(next));
                composer().onAttach!();
              }
              await t.pump();
              await t.pump(const Duration(milliseconds: 200));
              check(next);
            }

            await write(false);
            late AgentSession session;
            final agent = f.app.agent;
            await io(t, () async {
              await t.tap(find.byIcon(LucideIcons.arrowUp));
              await reached.future.timeout(const Duration(seconds: 10));
              session = await agent.open(agent.selected!);
            });
            await t.pump();
            final id = agent.selected!;
            expect(agent.info(id).workspace, root);
            await write(true);
            await io(t, () async {
              release.complete();
              await sessionIdle(session);
            });
            // The model label updates before the rejected send unwinds.
            await ui.flush(
              t,
              () =>
                  find.text('请重新选择模型').evaluate().isNotEmpty &&
                  find.text('切换草稿').evaluate().isNotEmpty,
            );
            expect(models, isEmpty);
            expect(session.conversation.messages, isEmpty);
            expect(session.failedRequestId, isNull);
            check(false);
            await t.pump(const Duration(seconds: 5));
            await t.pumpAndSettle();
            await io(t, () => agent.edit(id, model: keep));
            await t.pumpAndSettle();
            Future<void> swap() async {
              await t.tap(find.text('切换草稿'));
              await t.pumpAndSettle();
            }

            if (nextFirst) await swap();
            for (final next in [nextFirst, !nextFirst]) {
              check(next);
              final send = composer().onSend as Future<void> Function(String);
              await io(t, () => send(composer().controller!.text));
              await t.pumpAndSettle();
              expect(
                prompts.last,
                [
                  body(next),
                  if (attached) '工作区附件：${jsonEncode(files(next))}',
                ].join('\n'),
              );
              if (next == nextFirst) await swap();
            }
            expect(models, ['keep', 'keep']);
            expect(find.text('切换草稿'), findsNothing);
            await t.pumpWidget(const SizedBox());
          },
        );
      }
    }
  }
}

Future<void> sessionIdle(AgentSession session) async {
  for (int n = 0; n < 500 && session.busy; n++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(session.busy, isFalse);
}
