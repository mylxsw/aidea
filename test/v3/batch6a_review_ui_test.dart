import 'dart:async';
import 'package:askaide/v3/agent/session_lock.dart';
import 'review_r3_test.dart' show byok;
import 'review_r5_test.dart' show serve;
import 'dart:io';
import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/security/secret_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart';
import 'review_r2_test.dart' show LoginFixture, press, io;
import 'review_regression_test.dart' as ui;

void main() {
  final mac = TargetPlatformVariant.only(TargetPlatform.macOS);
  testWidgets(
    'real settings model menu stays isolated on Esc, outside and selection',
    (t) async {
      final f = Fixture();
      await io(t, () => ui.start(f, signedIn: false));
      await ui.mount(t, f);
      await t.tap(find.byTooltip('设置'));
      await t.pumpAndSettle();
      final menu = find.byType(AideaPopover);
      final trigger = find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(AideaModelPickerPill),
      );
      for (final how in ['escape', 'outside', 'select']) {
        await t.tap(trigger);
        await t.pumpAndSettle();
        expect(menu, findsOneWidget);
        expect(t.getTopRight(trigger).dx, closeTo(t.getTopRight(menu).dx, 0.1));
        if (how == 'escape') {
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
        }
        if (how == 'outside') {
          await t.tapAt(const Offset(2, 2));
        }
        if (how == 'select') {
          await io(
            t,
            () => t.tap(
              find.descendant(of: menu, matching: find.text('alt')).first,
            ),
          );
          await ui.flush(t, () => f.app.settings.model?.id == 'alt');
        }
        await t.pumpAndSettle();
        expect(menu, findsNothing);
        expect(find.text('设置'), findsOneWidget);
        expect(trigger, findsOneWidget);
      }
      await t.pumpWidget(const SizedBox());
    },
    variant: mac,
  );
  testWidgets('change account clears verification and password', (t) async {
    final f = LoginFixture();
    await io(t, () => ui.start(f, signedIn: false));
    await ui.mount(t, f);
    await t.tap(find.text('游客模式'));
    await t.pumpAndSettle();
    final fields = find.descendant(
      of: find.byType(AideaAuthCard),
      matching: find.byType(TextField),
    );
    await t.enterText(fields.first, 'person@example.com');
    await t.tap(find.byType(AideaCheckbox));
    await t.pumpAndSettle();
    await press(t, '继续');
    await ui.flush(t, () => find.text('密码登录').evaluate().isNotEmpty);
    await t.enterText(find.byKey(const ValueKey('code')), '123456');
    await t.tap(find.text('密码登录'));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('password')), 'temporary');
    await t.tap(find.text('更换'));
    await t.pumpAndSettle();
    expect(t.widget<TextField>(fields.first).controller!.text, isEmpty);
    await t.enterText(fields.first, 'other@example.com');
    await press(t, '继续');
    await ui.flush(t, () => find.text('密码登录').evaluate().isNotEmpty);
    expect(t.widget<TextField>(fields.first).controller!.text, isEmpty);
    expect(find.text('获取验证码'), findsOneWidget);
    await t.tap(find.text('密码登录'));
    await t.pumpAndSettle();
    expect(t.widget<TextField>(fields.first).controller!.text, isEmpty);
    await t.pumpWidget(const SizedBox());
  }, variant: mac);
  for (final width in [800.0, 1240.0]) {
    testWidgets('Command K focuses search at width $width', (t) async {
      final f = Fixture();
      await io(t, () => ui.start(f, signedIn: false));
      await ui.mount(t, f, size: Size(width, 700));
      if (width > 1000) {
        await t.tap(find.byTooltip('收起侧栏'));
        await t.pumpAndSettle();
      }
      await t.tap(
        find
            .descendant(
              of: find.byType(AideaComposer),
              matching: find.byType(TextField),
            )
            .first,
      );
      await t.pumpAndSettle();
      await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyK);
      await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await t.pumpAndSettle();
      final search = find.byWidgetPredicate(
        (w) => w is AideaTextField && w.placeholder == '搜索对话、任务和成果物',
      );
      expect(search, findsOneWidget);
      final initial = t.widget<AideaTextField>(search).focusNode!.hasFocus;
      final composer = t
          .widget<AideaComposer>(find.byType(AideaComposer))
          .focusNode!
          .hasFocus;
      await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyK);
      await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await t.pumpAndSettle();
      final repeat = t.widget<AideaTextField>(search).focusNode!.hasFocus;
      expect(
        [initial, composer, repeat],
        [true, false, true],
        reason: 'search after first, composer after first, search after second',
      );
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(search, findsNothing);
      expect(
        t.state<AideaAppShellState>(find.byType(AideaAppShell)).sidebarOpen,
        isFalse,
      );
      expect(
        t.widget<AideaComposer>(find.byType(AideaComposer)).focusNode!.hasFocus,
        isTrue,
      );
      await t.pumpWidget(const SizedBox());
    }, variant: mac);
  }
  testWidgets('Command O calls picker and Command N starts a chat', (t) async {
    final f = Fixture();
    await io(t, () async {
      await ui.start(f, signedIn: false);
      await f.app.agent.create('selected');
    });
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var calls = 0;
    m.setMockMethodCallHandler(MacSecretStore.channel, (call) async {
      if (call.method == 'directory') calls++;
      return null;
    });
    addTearDown(() => m.setMockMethodCallHandler(MacSecretStore.channel, null));
    await ui.mount(t, f);
    expect(find.byTooltip('更多'), findsWidgets);
    await t.tap(
      find
          .descendant(
            of: find.byType(AideaComposer),
            matching: find.byType(TextField),
          )
          .first,
    );
    await t.pumpAndSettle();
    for (final key in [LogicalKeyboardKey.keyO, LogicalKeyboardKey.keyN]) {
      await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await t.sendKeyEvent(key);
      await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await t.pumpAndSettle();
    }
    expect(calls, 1);
    expect(find.byType(AideaEmptyState), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  }, variant: mac);

  testWidgets('rejected send after peer switch must preserve original draft', (
    t,
  ) async {
    final f = Fixture();
    late String id;
    await io(t, () async {
      await ui.start(f, signedIn: false);
      id = await f.app.agent.create('Draft');
    });
    final original = f.app;
    await ui.mount(t, f);
    addTearDown(original.dispose);
    AideaComposer editor() =>
        t.widget<AideaComposer>(find.byType(AideaComposer));
    editor().controller!.text = 'unsent in A';
    await t.pumpAndSettle();
    await io(t, () async {
      await f.boot();
      final b = Directory('${f.root.path}/other')..createSync();
      await f.app.agent.changeWorkspace(id, b);
      await (editor().onSend as Future<void> Function(String))('unsent in A');
    });
    await t.pumpAndSettle();
    expect(find.textContaining('工作区已在其他窗口更改'), findsOneWidget);
    expect(original.agent.loaded(id)!.conversation.messages, isEmpty);
    await io(t, () async {
      await f.app.agent.changeWorkspace(id, f.work);
    });
    await io(t, () => t.tap(find.text('Draft').first));
    await ui.flush(
      t,
      () =>
          original.agent.info(id).workspace ==
          f.work.resolveSymbolicLinksSync(),
    );
    final text = editor().controller!.text;
    final parked = find.text('切换草稿').evaluate().isNotEmpty;
    await t.pumpWidget(const SizedBox());
    expect(
      text == 'unsent in A' || parked,
      isTrue,
      reason: 'draft should remain in A after stale request was rejected',
    );
  }, variant: mac);

  testWidgets('R9 opening-text with the new workspace menu', (t) async {
    final f = Fixture();
    late String a, b;
    await io(t, () async {
      await byok(f);
      a = f.work.resolveSymbolicLinksSync();
      b = (Directory(
        '${f.root.path}/B',
      )..createSync()).resolveSymbolicLinksSync();
      await f.app.settings.save(workspace: a);
      serve(f, [], []);
    });
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var picks = 0;
    m.setMockMethodCallHandler(MacSecretStore.channel, (call) async {
      if (call.method == 'directory') {
        picks++;
        return b;
      }
      return null;
    });
    addTearDown(() => m.setMockMethodCallHandler(MacSecretStore.channel, null));
    await ui.mount(t, f);
    final agent = f.app.agent;
    AideaComposer editor() =>
        t.widget<AideaComposer>(find.byType(AideaComposer));
    editor().controller!.text = 'first-A';
    await t.pumpAndSettle();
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
      sent = (editor().onSend as Future<void> Function(String))('first-A');
      await acquired.future.timeout(const Duration(seconds: 10));
    });
    try {
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(editor().busy, isTrue);
      // The menu continuation performs real filesystem I/O outside fake time.
      await io(t, () => t.tap(find.byType(AideaWorkspacePill)));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(find.text('选择其他文件夹…'), findsOneWidget);
      await io(t, () => t.tap(find.text('选择其他文件夹…')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(find.byType(AideaMenu<String>), findsNothing);
      expect(picks, 1, reason: 'enabled action must invoke directory picker');
      await ui.flush(t, () => f.app.settings.workspace == b);
    } finally {
      agent.removeListener(created);
      await io(t, () async {
        release.complete();
        await held;
        await sent;
      });
      await t.pumpWidget(const SizedBox());
    }
  }, variant: mac);
}
