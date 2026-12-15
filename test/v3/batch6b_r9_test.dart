import 'dart:io';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/security/secret_store.dart';
import 'package:askaide/v3/agent/session.dart';
import 'fixture.dart';
import 'review_regression_test.dart' as host;
import 'review_r2_test.dart' show io;
import 'batch6b_r2_test.dart' as ui;

void main() {
  for (final mode in [
    'switch',
    'direct',
    'preview-retry',
    'preview-delete',
    'preview-other',
  ]) {
    testWidgets('R9 $mode', (t) async {
      final f = Fixture()
        ..modelResponse = [
          for (final id in ['chat', 'second'])
            {
              'id': id,
              'name': id == 'chat' ? 'Model A' : 'Model B',
              'is_chat': true,
              'is_image': false,
              'category': 'chat',
            },
        ];
      late AgentSession s;
      late String id;
      final models = <String>[];
      await io(t, () async {
        await host.start(f);
        await f.app.models.refreshCatalog();
        id = await f.app.agent.create('R9');
        s = await f.app.agent.open(id);
        f.server.listen((req) async {
          final body = jsonDecode(await utf8.decoder.bind(req).join());
          models.add(body['model']);
          final res = req.response;
          res.headers.contentType = ContentType('text', 'event-stream');
          for (final end in [false, true]) {
            res.write(
              'data: ${jsonEncode({
                "choices": [
                  {
                    "index": 0,
                    "delta": end ? {} : {"role": "assistant", "content": "response-${models.length}"},
                    "finish_reason": end ? "stop" : null,
                  },
                ],
              })}\n\n',
            );
          }
          res.write('data: [DONE]\n\n');
          await res.close();
        });
        await f.app.agent.send(id, 'first');
      });
      await host.mount(t, f);
      final actions = find.byType(AideaMessageActions).first;
      final more = find.descendant(of: actions, matching: find.byTooltip('更多'));
      final hdr = find.byType(AideaArtifactHeader);
      final copies = <String>[], exports = <String>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
        if (c.method == 'Clipboard.setData') copies.add(c.arguments['text']);
        return null;
      });
      messenger.setMockMethodCallHandler(MacSecretStore.channel, (c) async {
        if (c.method == 'exportMarkdown') exports.add(c.arguments['body']);
        return true;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
        messenger.setMockMethodCallHandler(MacSecretStore.channel, null);
      });
      Future<void> press(Finder button) async {
        await io(t, () async {
          await t.tap(button);
          await t.pump();
        });
        await t.pump(const Duration(milliseconds: 350));
      }

      AideaArtifactHeader? originalHeader;
      if (mode.startsWith('preview')) {
        await ui.tap(t, more);
        await press(find.text('预览回复'));
        await host.flush(t, () => hdr.evaluate().isNotEmpty);
        originalHeader = t.widget<AideaArtifactHeader>(hdr);
        if (mode == 'preview-other') {
          await io(t, () async {
            await f.app.agent.send(id, 'later');
          });
          await host.flush(t, () => !s.busy && models.length == 2);
        }
      }
      if (mode == 'switch') {
        await press(more);
        await t.pumpAndSettle();
        await press(find.text('Model B'));
        await t.pump(const Duration(milliseconds: 350));
      } else if (mode == 'preview-delete' || mode == 'preview-other') {
        final toDelete = mode == 'preview-delete'
            ? more
            : find.descendant(
                of: find.byType(AideaMessageActions).last,
                matching: find.byTooltip('更多'),
              );
        await ui.tap(t, toDelete);
        await press(find.text('删除这条回复'));
      } else {
        await press(
          find.descendant(of: actions, matching: find.byTooltip('重试')),
        );
      }
      expect(find.text('重新发送'), findsNothing);
      await host.flush(
        t,
        () =>
            !s.busy &&
            switch (mode) {
              'preview-delete' => s.conversation.messages.length == 1,
              'preview-other' => s.conversation.messages.length == 3,
              _ => models.length == 2,
            },
      );
      final messages = s.conversation.messages.map((m) => m.text).toList();
      if (mode == 'preview-delete' || mode == 'preview-retry') {
        originalHeader!.onCopyMarkdown!();
        originalHeader.onExport!();
        await t.pump();
        expect(copies, isEmpty);
        expect(exports, isEmpty);
      }
      if (mode.startsWith('preview') && hdr.evaluate().isNotEmpty) {
        final h = t.widget<AideaArtifactHeader>(hdr);
        if (h.onCopyMarkdown != null) {
          await ui.tap(
            t,
            find.descendant(of: hdr, matching: find.byTooltip('复制为 Markdown')),
          );
        }
        if (h.onExport != null) {
          await ui.tap(
            t,
            find.descendant(of: hdr, matching: find.byTooltip('导出')),
          );
        }
      }
      final title = t
          .widget<AideaModelPickerPill>(find.byType(AideaModelPickerPill))
          .model;
      if (mode == 'switch') {
        await io(t, () async {
          await f.app.agent.send(id, 'follow up');
        });
        await t.pumpAndSettle();
      }
      await t.pumpWidget(const SizedBox());
      switch (mode) {
        case 'switch':
          expect(title, 'Model B');
          expect(f.app.agent.info(id).model.id, 'second');
          expect(models, ['chat', 'second', 'second']);
        case 'direct':
          expect(models, ['chat', 'chat']);
          expect(messages, ['first', 'response-2']);
        case 'preview-retry':
          expect(copies, ['response-2']);
          expect(exports, ['response-2']);
        case 'preview-delete':
          expect(copies, isEmpty);
          expect(exports, isEmpty);
        case 'preview-other':
          expect(copies, ['response-1']);
          expect(exports, ['response-1']);
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  }
}
