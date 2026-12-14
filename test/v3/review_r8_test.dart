import 'dart:io';

import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/security/secret_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';
import 'review_r2_test.dart' show io;
import 'review_r3_test.dart' show byok;
import 'review_r5_test.dart' show serve;
import 'review_regression_test.dart' as ui;

void main() {
  testWidgets('new chat keeps unbound text when no directory was available', (
    t,
  ) async {
    final f = Fixture();
    await io(t, () async {
      await byok(f);
      await f.app.settings.save(workspace: '${f.root.path}/missing');
    });
    await ui.mount(t, f);
    final input = t
        .widget<AideaComposer>(find.byType(AideaComposer))
        .controller!;
    input.text = 'unbound';
    await t.tap(find.text('新对话'));
    await t.pumpAndSettle();
    expect(input.text, 'unbound');
    expect(find.text('无法暂存草稿，请先选择可用的工作区'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  for (final change in ['rename', 'unlink', 'retarget']) {
    for (final content in ['text', 'file', 'both']) {
      testWidgets('welcome draft stays with A after $change ($content)', (
        t,
      ) async {
        final f = Fixture();
        late String a, b;
        late Link link;
        final prompts = <String>[], models = <String>[];
        await io(t, () async {
          await byok(f);
          a = f.work.resolveSymbolicLinksSync();
          b = (Directory(
            '${f.root.path}/other',
          )..createSync()).resolveSymbolicLinksSync();
          link = Link('${f.root.path}/alias')..createSync(a);
          File('$a/doc.txt').writeAsStringSync('A');
          File('$b/doc.txt').writeAsStringSync('B');
          await f.app.settings.save(
            workspace: change == 'rename' ? a : link.path,
          );
          serve(f, models, prompts);
        });
        final channel =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        channel.setMockMethodCallHandler(
          MacSecretStore.channel,
          (call) async => call.method == 'file' ? '$a/doc.txt' : null,
        );
        addTearDown(
          () => channel.setMockMethodCallHandler(MacSecretStore.channel, null),
        );
        await ui.mount(t, f);
        AideaComposer editor() =>
            t.widget<AideaComposer>(find.byType(AideaComposer));
        final text = content == 'file' ? '' : 'draft-A';
        final files = [if (content != 'text') 'doc.txt'];
        if (text.isNotEmpty) {
          await t.enterText(
            find.descendant(
              of: find.byType(AideaComposer),
              matching: find.byType(TextField),
            ),
            text,
          );
        }
        if (files.isNotEmpty) editor().onAttach!();
        await t.pumpAndSettle();
        expect(editor().attachments, files);
        Directory? moved;
        switch (change) {
          case 'rename':
            moved = Directory(a).renameSync('$a-offline');
          case 'unlink':
            link.deleteSync();
          case 'retarget':
            link.updateSync(b);
        }
        final toggle = find.text('切换草稿');
        try {
          await t.tap(find.text('新对话'));
          await t.pumpAndSettle();
          expect(editor().controller!.text, isEmpty);
          expect(editor().attachments, isEmpty);
          expect(toggle, findsNothing);
        } finally {
          moved?.renameSync(a);
        }
        if (change != 'rename') {
          await io(t, () => f.app.settings.save(workspace: b));
          await t.pumpAndSettle();
          expect(toggle, findsNothing);
        }
        await io(
          t,
          () => f.app.settings.save(workspace: a, reducedTransparency: true),
        );
        await t.pumpAndSettle();
        expect(toggle, findsOneWidget);
        await t.tap(toggle);
        await t.pumpAndSettle();
        expect(editor().controller!.text, text);
        expect(editor().attachments, files);
        expect(models, isEmpty);
        await io(
          t,
          () => (editor().onSend as Future<void> Function(String))(text),
        );
        await t.pumpAndSettle();
        expect(f.app.agent.sessions.single.workspace, a);
        expect(models, ['alt']);
        expect(prompts, [
          [
            if (text.isNotEmpty) text,
            if (files.isNotEmpty) '工作区附件：["doc.txt"]',
          ].join('\n'),
        ]);
        await t.pumpWidget(const SizedBox());
      });
    }
  }
}
