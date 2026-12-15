import 'dart:io';

import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/security/secret_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'batch6a_desktop_test.dart' show pickWorkspace;
import 'fixture.dart';
import 'review_r2_test.dart' show io;
import 'review_r3_test.dart' show byok, removeInPeer;
import 'review_r5_test.dart' show serve;
import 'review_regression_test.dart' as ui;

void main() {
  for (final event in [
    'model choice',
    'appearance',
    'peer edit',
    'attachment only',
    'reselect root',
    'welcome queue',
    'retarget link',
    'broken link',
    'deleted file',
    'file outside root',
  ]) {
    testWidgets('welcome workspace alias: $event', (t) async {
      final f = Fixture();
      final models = <String>[], prompts = <String>[];
      late String root, picked;
      late Link alias;
      late File doc;
      late Directory other;
      await io(t, () async {
        await byok(f);
        root = f.work.resolveSymbolicLinksSync();
        alias = Link('${f.root.path}/chosen')..createSync(root);
        picked = alias.path;
        doc = File('$root/doc.txt')..writeAsStringSync('A');
        other = Directory('${f.root.path}/other')..createSync();
        File('${other.path}/doc.txt').writeAsStringSync('B');
        serve(f, models, prompts);
      });
      final channel =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      channel.setMockMethodCallHandler(
        MacSecretStore.channel,
        (call) async => switch (call.method) {
          'directory' => picked,
          'file' => doc.path,
          _ => null,
        },
      );
      addTearDown(
        () => channel.setMockMethodCallHandler(MacSecretStore.channel, null),
      );
      await ui.mount(t, f);
      AideaComposer editor() =>
          t.widget<AideaComposer>(find.byType(AideaComposer));
      Future<void> choose(String path) async {
        picked = path;
        await pickWorkspace(t, f, picked);
      }

      Future<void> submit() async {
        final send = editor().onSend as Future<void> Function(String);
        await io(t, () => send(editor().controller!.text));
        await t.pumpAndSettle();
      }

      Future<void> selectKeep() async {
        await t.tap(find.byType(AideaModelPickerPill));
        await t.pumpAndSettle();
        await io(t, () => t.tap(find.text('keep').hitTestable()));
        await ui.flush(t, () => f.app.settings.model?.id == 'keep');
      }

      await choose(alias.path);
      // Legacy defaults may still contain picker aliases. Keep testing
      // retargeting and deletion even though new selections are canonical.
      if (event == 'broken link' || event == 'retarget link') {
        await io(t, () => f.app.settings.save(workspace: alias.path));
        await t.pumpAndSettle();
      }
      final text = event == 'attachment only' ? '' : 'review document';
      editor().controller!.text = text;
      editor().onAttach!();
      await t.pumpAndSettle();
      expect(editor().attachments, ['doc.txt']);
      var model = 'alt';
      switch (event) {
        case 'peer edit':
        case 'attachment only':
          await io(t, () => removeInPeer(f));
          await submit();
          expect(models, isEmpty);
          expect(f.app.agent.sessions, isEmpty);
          expect(find.text('模型配置已变更，请重新选择模型'), findsOneWidget);
          expect(editor().attachments, ['doc.txt']);
          await t.pump(const Duration(seconds: 5));
          await t.pumpAndSettle();
          await selectKeep();
          model = 'keep';
        case 'model choice':
          await selectKeep();
          model = 'keep';
        case 'appearance':
          await io(t, () => f.app.settings.save(reducedTransparency: true));
          await t.pumpAndSettle();
        case 'reselect root':
          await choose(root);
        case 'welcome queue':
          await t.tap(find.text('新对话'));
          await t.pumpAndSettle();
          expect(find.text('切换草稿'), findsOneWidget);
          await choose(other.path);
          expect(find.text('切换草稿'), findsNothing);
          await choose(root);
          expect(find.text('切换草稿'), findsOneWidget);
          await t.tap(find.text('切换草稿'));
          await t.pumpAndSettle();
        default:
          switch (event) {
            case 'broken link':
              alias.deleteSync();
            case 'retarget link':
              alias.updateSync(other.path);
            case 'deleted file':
              doc.deleteSync();
            case 'file outside root':
              doc.deleteSync();
              Link(doc.path).createSync('${other.path}/doc.txt');
          }
          await submit();
          expect(models, isEmpty);
          expect(f.app.agent.sessions, isEmpty);
          expect(editor().controller!.text, text);
          expect(editor().attachments, isEmpty);
          expect(find.text('工作区或附件已更改，请重新选择文件'), findsOneWidget);
          await t.pumpWidget(const SizedBox());
          return;
      }
      expect(editor().controller!.text, text);
      expect(editor().attachments, ['doc.txt']);
      await submit();
      expect(models, [model]);
      expect(prompts, [
        [if (text.isNotEmpty) text, '工作区附件：["doc.txt"]'].join('\n'),
      ]);
      expect(f.app.agent.sessions.single.workspace, root);
      await t.pumpWidget(const SizedBox());
    });
  }
}
