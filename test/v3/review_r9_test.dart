import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/agent/session_lock.dart';
import 'package:askaide/v3/security/secret_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart';
import 'review_r2_test.dart' show io;
import 'review_r3_test.dart' show byok;
import 'review_r5_test.dart' show serve;
import 'review_regression_test.dart' as ui;

void main() {
  for (final scenario in [
    'opening-same',
    'opening-text',
    'opening-file',
    'opening-both',
  ]) {
    testWidgets('R9 $scenario', (t) async {
      final f = Fixture();
      final models = <String>[], prompts = <String>[];
      late String a, b, picked;
      await io(t, () async {
        await byok(f);
        a = f.work.resolveSymbolicLinksSync();
        b = (Directory(
          '${f.root.path}/second',
        )..createSync()).resolveSymbolicLinksSync();
        picked = a;
        File('$a/doc.txt').writeAsStringSync('A');
        File('$b/doc.txt').writeAsStringSync('B');
        await f.app.settings.save(workspace: picked);
        serve(f, models, prompts);
      });
      final channel =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      channel.setMockMethodCallHandler(
        MacSecretStore.channel,
        (call) async => switch (call.method) {
          'directory' => picked,
          'file' => '$picked/doc.txt',
          _ => null,
        },
      );
      addTearDown(
        () => channel.setMockMethodCallHandler(MacSecretStore.channel, null),
      );
      await ui.mount(t, f);
      final agent = f.app.agent;
      AideaComposer editor() =>
          t.widget<AideaComposer>(find.byType(AideaComposer));
      final field = find.descendant(
        of: find.byType(AideaComposer),
        matching: find.byType(TextField),
      );
      final toggle = find.text('切换草稿');
      Finder row(String title) =>
          find.widgetWithText(AideaButtonListItem, title);
      bool selected(String title) =>
          t.widget<AideaButtonListItem>(row(title)).selected;
      void check(String text, bool file) {
        expect(editor().controller!.text, text);
        expect(editor().attachments, [if (file) 'doc.txt']);
      }

      Future<void> type(String text) async {
        await t.enterText(field, text);
        await t.pumpAndSettle();
      }

      Future<void> attach() async {
        await t.tap(
          find
              .descendant(
                of: find.byType(AideaComposer),
                matching: find.byIcon(LucideIcons.plus),
              )
              .hitTestable(),
        );
        await t.pumpAndSettle();
        await t.tap(find.text('添加工作区文件'));
        await t.pumpAndSettle();
        expect(editor().attachments, ['doc.txt']);
      }

      Future<void> park() async {
        await t.tap(find.text('新对话'));
        await t.pumpAndSettle();
      }

      Future<void> swap() async {
        await t.tap(toggle.hitTestable());
        await t.pumpAndSettle();
      }

      Future<void> choose(String path) async {
        picked = path;
        await io(t, () async {
          await t.tap(find.byType(AideaWorkspacePill));
        });
        await ui.flush(t, () => f.app.settings.workspace == path);
      }

      Future<void> invoke() =>
          (editor().onSend as Future<void> Function(String))(
            editor().controller!.text,
          );
      Future<void> send() async {
        await io(t, invoke);
        await t.pumpAndSettle();
      }

      String message(String text, bool file) =>
          [if (text.isNotEmpty) text, if (file) '工作区附件：["doc.txt"]'].join('\n');
      // Hold session.restore open long enough to use the visible workspace
      // picker and editor. All transitions after this point are UI operations.
      await type('first-A');
      final same = scenario == 'opening-same';
      final withFile = scenario == 'opening-file' || scenario.endsWith('-both');
      final next = scenario == 'opening-file'
          ? ''
          : same
          ? 'next-A'
          : 'next-B';
      late Completer<void> acquired, release;
      late Future<void> held, sent;
      String? id;
      void created() {
        if (id != null || agent.selected == null) return;
        id = agent.selected;
        final dir = Directory(
          '${f.support.path}/sessions/$id',
        ).resolveSymbolicLinksSync();
        held = SessionLock.run(dir, () async {
          acquired.complete();
          await release.future;
        });
      }

      await io(t, () async {
        acquired = Completer<void>();
        release = Completer<void>();
        agent.addListener(created);
        sent = invoke();
        await acquired.future.timeout(const Duration(seconds: 10));
      });
      try {
        await t.pump();
        await t.pump(const Duration(milliseconds: 300));
        expect(editor().busy, isTrue);
        expect(editor().enabled, isTrue);
        if (!same) await choose(b);
        if (next.isNotEmpty) await type(next);
        if (withFile) await attach();
        check(next, withFile);
        expect(models, isEmpty);
      } finally {
        agent.removeListener(created);
        await io(t, () async {
          release.complete();
          await held;
          await sent;
        });
      }
      await t.pumpAndSettle();
      expect(agent.info(id!).workspace, a);
      expect(prompts, ['first-A']);
      expect(editor().busy, isFalse);
      expect(toggle, findsNothing);
      if (same) {
        check(next, false);
        await send();
        expect(prompts, ['first-A', next]);
      } else {
        check('', false);
        expect(agent.sessions, hasLength(1));
        expect(f.app.settings.workspace, b);
        await park();
        expect(toggle, findsOneWidget);
        await choose(a);
        expect(toggle, findsNothing);
        await io(t, () => t.tap(row('first-A')));
        await ui.flush(t, () => selected('first-A'));
        check('', false);
        expect(toggle, findsNothing);
        await park();
        await choose(b);
        expect(toggle, findsOneWidget);
        await swap();
        check(next, withFile);
        expect(prompts, ['first-A']);
        await send();
        expect(prompts, ['first-A', message(next, withFile)]);
        expect(agent.sessions.map((s) => s.workspace), [a, b]);
      }
      expect(models, ['alt', 'alt']);
      await t.pumpWidget(const SizedBox());
    });
  }
  for (final rejected in [false, true]) {
    testWidgets('R9 remount rejected=$rejected', (t) async {
      final f = Fixture();
      late String a, b;
      await io(t, () async {
        await byok(f);
        b = await f.app.agent.create(
          'session-B',
          workspace: Directory('${f.root.path}/second')..createSync(),
        );
        a = await f.app.agent.create('session-A', workspace: f.work);
        await f.app.settings.save(workspace: '${f.root.path}/missing');
      });
      await ui.mount(t, f);
      Finder row(String title) =>
          find.widgetWithText(AideaButtonListItem, title);
      bool selected(String title) =>
          t.widget<AideaButtonListItem>(row(title)).selected;
      expect(selected('session-A'), isTrue);
      await t.tap(find.text('新对话'));
      await t.pumpAndSettle();
      await t.enterText(
        find.descendant(
          of: find.byType(AideaComposer),
          matching: find.byType(TextField),
        ),
        'unbound',
      );
      await t.pumpAndSettle();
      if (rejected) {
        await io(t, () async {
          await t.tap(row('session-B'));
        });
      } else {
        await t.tap(find.text('新对话'));
      }
      await ui.flush(
        t,
        () => find.text('无法暂存草稿，请先选择可用的工作区').evaluate().isNotEmpty,
      );
      expect(selected('session-B'), isFalse);
      expect(
        t.widget<AideaComposer>(find.byType(AideaComposer)).controller!.text,
        'unbound',
      );
      final disk = jsonDecode(
        File('${f.support.path}/index.json').readAsStringSync(),
      )['selected'];
      expect(f.app.agent.selected, a);
      expect(disk, a);
      await io(t, () => f.app.settings.save(workspace: f.work.path));
      await t.pumpAndSettle();
      await t.tap(find.text('新对话'));
      await t.pumpAndSettle();
      await t.tap(find.text('切换草稿'));
      await t.pumpAndSettle();
      expect(
        t.widget<AideaComposer>(find.byType(AideaComposer)).controller!.text,
        'unbound',
      );
      await t.pumpWidget(const SizedBox());
      await io(t, () async {
        await f.app.dispose();
        await f.boot();
      });
      await ui.mount(t, f);
      await ui.flush(t, () => selected('session-A') || selected('session-B'));
      expect(disk, a);
      expect(disk, isNot(b));
      expect(selected('session-B'), isFalse);
      expect(disk, f.app.agent.selected);
      expect(
        selected('session-A'),
        isTrue,
        reason: 'Rejected navigation must not change restart selection.',
      );
      expect(f.app.agent.selected, a);
      // A valid navigation must still persist the new restart target.
      await io(t, () => t.tap(row('session-B')));
      await ui.flush(
        t,
        () => selected('session-B') && f.app.agent.selected == b,
      );
      expect(
        jsonDecode(
          File('${f.support.path}/index.json').readAsStringSync(),
        )['selected'],
        b,
      );
      await t.pumpWidget(const SizedBox());
    });
  }
}
