import 'dart:convert';
import 'dart:io';
import 'package:aidea_design/aidea_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart';
import 'review_regression_test.dart' as host;
import 'review_r2_test.dart' show io;
import 'batch6b_r2_test.dart' as ui;
import 'batch6b_reply_harness_test.dart' show openReplyPeer, second;
import 'artifact_review_test.dart' as artifacts;
import 'session_test.dart' show reply;
import 'package:askaide/v3/capabilities/config.dart';

void main() {
  for (final (location, mode) in [
    for (final location in ['preview', 'thread', 'thread with preview'])
      for (final mode in [
        'unchanged',
        'replace',
        'same-code',
        'delete',
        'other',
      ])
        (location, mode),
  ]) {
    testWidgets('Copy reply code in $location after peer action: $mode', (
      t,
    ) async {
      final f = Fixture();
      late String id;
      late String rid;
      var count = 0;
      String? unrelated;
      const old = 'print(1)';
      await io(t, () async {
        await host.start(f);
        await f.app.settings.save(
          model: host.chat,
          catalog: [host.chat, second],
        );
        f.server.listen((req) async {
          await req.drain<void>();
          count++;
          final text =
              '~~~python\nprint(${mode == 'same-code' ? 1 : count})\n~~~';
          req.response.headers.contentType = ContentType(
            'text',
            'event-stream',
          );
          for (final end in [false, true]) {
            req.response.write(
              'data: ${jsonEncode({
                "choices": [
                  {
                    "index": 0,
                    "delta": end ? {} : {"role": "assistant", "content": text},
                    "finish_reason": end ? "stop" : null,
                  },
                ],
              })}\n\n',
            );
          }
          req.response.write('data: [DONE]\n\n');
          await req.response.close();
        });
        id = await f.app.agent.create('代码复核');
        rid = (await f.app.agent.send(id, 'Python 示例'))!.turnId;
      });
      await host.mount(t, f);
      final copies = <String>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copies.add(call.arguments['text']);
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final more = find.descendant(
        of: find.byType(AideaMessageActions),
        matching: find.byTooltip('更多'),
      );
      if (location != 'thread') {
        await ui.tap(t, more);
        await io(t, () async {
          await t.tap(find.text('预览回复'));
          await t.pump();
        });
        await host.flush(
          t,
          () => find.byType(AideaArtifactHeader).evaluate().isNotEmpty,
        );
      }
      if (mode == 'other') {
        await io(t, () async {
          unrelated = (await f.app.agent.send(id, 'other reply'))!.turnId;
        });
        await host.flush(t, () => count == 2);
      }
      Finder block() {
        if (location != 'preview') {
          final blocks = find.descendant(
            of: find.byType(AideaMessageActions),
            matching: find.byType(AideaCodeBlock),
          );
          return mode == 'other' ? blocks.first : blocks;
        }
        final panel = t
            .widget<AideaSplitPane>(find.byType(AideaSplitPane))
            .panel;
        return find.descendant(
          of: find.byWidget(panel),
          matching: find.byType(AideaCodeBlock),
        );
      }

      Finder copyButton() =>
          find.descendant(of: block(), matching: find.text('复制'));
      expect(t.widget<AideaCodeBlock>(block()).source, old);
      await io(t, () async {
        final peer = await openReplyPeer(f);
        addTearDown(peer.dispose);
        final other = await peer.agent.open(id);
        if (mode == 'replace' || mode == 'same-code') {
          expect(
            await peer.regenerateReply(
              id,
              other.replyHistoryRevision!,
              rid,
              second,
            ),
            isTrue,
          );
          expect(
            other.conversation.replyBody(rid),
            contains(mode == 'same-code' ? old : 'print(2)'),
          );
        } else if (mode == 'delete' || mode == 'other') {
          expect(
            await peer.deleteReply(
              id,
              other.replyHistoryRevision!,
              unrelated ?? rid,
            ),
            isNotNull,
          );
          expect(other.conversation.replyBody(unrelated ?? rid), isNull);
        }
      });
      await t.pumpAndSettle();
      expect(copyButton(), findsOneWidget);
      await ui.tap(t, copyButton());
      if (mode == 'replace' || mode == 'same-code') {
        expect(copies, isEmpty);
        expect(
          t.widget<AideaCodeBlock>(block()).source,
          mode == 'same-code' ? old : 'print(2)',
        );
        await ui.tap(t, copyButton());
        expect(copies, [mode == 'same-code' ? old : 'print(2)']);
      } else if (mode == 'delete') {
        expect(copies, isEmpty);
        expect(block(), findsNothing);
      } else {
        expect(copies, [old]);
      }
      await t.pumpWidget(const SizedBox());
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  }

  testWidgets(
    'fixed source history keeps copying the selected file after a peer edit',
    (t) async {
      final f = Fixture();
      late String id, target;
      const old = 'print(1)', latest = 'print(2)';
      await io(t, () async {
        await host.start(f);
        await f.app.settings.save(approval: ApprovalMode.auto);
        id = await f.app.agent.create('固定源码版本');
        final s = await f.app.agent.open(id);
        var calls = 0;
        f.server.listen((request) async {
          await request.drain<void>();
          final call = ++calls;
          await reply(
            request.response,
            tool: call == 1 || call == 3 ? 'write_file' : null,
            args: {
              'path': 'notes.py',
              'content': call == 1 ? old : latest,
              if (call == 3)
                'expectedVersion': s.conversation
                    .versions('notes.py')
                    .last
                    .hash,
            },
          );
        });
        await f.app.agent.send(id, 'first write');
        await f.app.agent.send(id, 'second write');
        target = (await f.app.agent.send(id, 'unrelated reply'))!.turnId;
      });
      await host.mount(t, f, size: const Size(1400, 1050));
      final chip = find.byType(AideaArtifactCard).last;
      await t.ensureVisible(chip);
      await t.pumpAndSettle();
      await io(t, () async {
        await t.tap(chip);
        await t.pump();
      });
      final header = find.byType(AideaArtifactHeader);
      await host.flush(t, () => header.evaluate().isNotEmpty);
      await artifacts.selectVersion(t, 'v1');
      final copies = <String>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copies.add(call.arguments['text'] as String);
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await io(t, () async {
        final peer = await openReplyPeer(f);
        addTearDown(peer.dispose);
        final s = await peer.agent.open(id);
        expect(
          await peer.deleteReply(id, s.replyHistoryRevision!, target),
          isNotNull,
        );
      });
      final panel = t.widget<AideaSplitPane>(find.byType(AideaSplitPane)).panel;
      final copy = find.descendant(
        of: find.byWidget(panel),
        matching: find.byTooltip('复制代码'),
      );
      await ui.tap(t, copy);
      expect(copies, [old]);
      expect(t.widget<AideaArtifactHeader>(header).version, 'v1');
      expect(File('${f.work.path}/notes.py').readAsStringSync(), latest);
      await t.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}
