import 'dart:async';
import 'dart:io';
import 'package:askaide/v3/app/services.dart';
import 'package:askaide/v3/security/secret_store.dart';
import 'package:aidea_design/aidea_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart';
import 'review_r2_test.dart' show io;
import 'review_regression_test.dart' as ui;
import 'session_test.dart' show reply;

/// Wait for the picker transaction, even when an alias resolves to the
/// already selected folder. A first send may still own the busy state.
Future<void> pickWorkspace(WidgetTester t, Fixture f, String picked) async {
  final canonical = Directory(picked).resolveSymbolicLinksSync();
  bool busy() => t.widget<AideaComposer>(find.byType(AideaComposer)).busy;
  final wasBusy = busy();
  var saved = false;
  void committed() => saved = true;
  await io(t, () => t.tap(find.byType(AideaWorkspacePill)));
  await t.pump();
  await t.pump(const Duration(milliseconds: 400));
  f.app.settings.addListener(committed);
  try {
    await io(t, () => t.tap(find.text('选择其他文件夹…')));
    await t.pump();
    await ui.flush(
      t,
      () => saved && f.app.settings.workspace == canonical && busy() == wasBusy,
    );
  } finally {
    f.app.settings.removeListener(committed);
  }
}

class _NativeFixture extends Fixture {
  @override
  Future<void> boot() async {
    app = await V3AppServices.bootstrap(
      home: root,
      secrets: memory,
      apiBaseUrl: url,
    );
  }
}

void main() {
  for (final (peerSelectsOtherChat, destination) in [
    (false, 'Other'),
    (true, 'Other'),
    (true, '任务'),
    (true, '查看全部'),
  ]) {
    testWidgets(
      'workspace access until navigating to $destination, peer selected another chat=$peerSelectsOtherChat',
      (t) async {
        final f = _NativeFixture();
        final a = f.work.resolveSymbolicLinksSync();
        final b = (Directory(
          '${f.root.path}/B',
        )..createSync()).resolveSymbolicLinksSync();
        Set<String> active = {};
        bool? opened;
        var picks = 0;
        final channel =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        channel.setMockMethodCallHandler(MacSecretStore.channel, (call) async {
          switch (call.method) {
            case 'appVersion':
              return '2.0.0';
            case 'support':
              return f.root.path;
            case 'directory':
              picks++;
              return b;
            case 'directories':
              // MainFlutterWindow.swift:87-117 removes roots absent from this set.
              // Treat all requested bookmarks as valid, even after a reselect.
              active = (call.arguments as List)
                  .cast<String>()
                  .map((p) => Directory(p).resolveSymbolicLinksSync())
                  .toSet();
              return <String>[];
            case 'workspaceAccess':
              return active.contains(call.arguments);
            case 'openDirectory':
              expect(call.arguments, b);
              opened = active.contains(call.arguments);
              return opened;
            default:
              throw StateError('Unexpected method ${call.method}');
          }
        });
        addTearDown(
          () => channel.setMockMethodCallHandler(MacSecretStore.channel, null),
        );
        late String x, y;
        late V3AppServices other;
        await io(t, () async {
          await ui.start(f, signedIn: false);
          await f.app.settings.save(workspace: a);
          y = await f.app.agent.create('Other');
          x = await f.app.agent.create('Visible');
          other = await V3AppServices.bootstrap(
            directory: Directory('${f.root.path}/AIdea/V3'),
            home: f.root,
            secrets: f.memory,
            apiBaseUrl: f.url,
          );
        });
        addTearDown(other.dispose);
        await ui.mount(t, f);
        expect(f.app.agent.selected, x);
        if (peerSelectsOtherChat) {
          await io(t, () async {
            await other.agent.select(y);
          });
        }
        Future<void> click(String item) async {
          await io(t, () => t.tap(find.byType(AideaWorkspacePill)));
          await t.pumpAndSettle();
          await io(t, () => t.tap(find.text(item)));
          await t.pumpAndSettle();
        }

        await click('选择其他文件夹…');
        await ui.flush(
          t,
          () =>
              f.app.agent.info(x).workspace == b &&
              !t.widget<AideaComposer>(find.byType(AideaComposer)).busy,
        );
        expect(f.app.agent.loaded(x)!.workspace.path, b);
        expect(f.app.agent.info(y).workspace, a);
        expect(
          t.widget<AideaWorkspacePill>(find.byType(AideaWorkspacePill)).label,
          'B',
        );
        await click('在访达中打开');
        expect(opened, isTrue);
        expect(find.text('无法打开文件夹'), findsNothing);
        expect(f.app.agent.selected, peerSelectsOtherChat ? y : x);
        final index = File('${f.root.path}/AIdea/V3/index.json');
        final before = index.readAsBytesSync();
        if (destination == '查看全部') {
          await io(t, () => t.tap(find.byTooltip('任务')));
          await t.pumpAndSettle();
          expect(active, contains(b));
          await io(t, () => t.tap(find.text('查看全部')));
        } else {
          await io(t, () => t.tap(find.text(destination).first));
        }
        await ui.flush(t, () => !active.contains(b));
        expect(active, contains(a));
        if (destination != 'Other') {
          expect(find.byType(AideaComposer), findsNothing);
          await io(t, f.app.syncDirectories);
          expect(active, unorderedEquals([a]));
          final searchTrigger = find.byWidgetPredicate(
            (w) => w is Semantics && w.properties.label == '搜索对话',
          );
          await io(t, () async {
            await t.tap(searchTrigger);
            await t.pump();
          });
          await t.pumpAndSettle();
          expect(find.byType(AideaPopover), findsOneWidget);
          await io(t, () async {
            await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
            await t.sendKeyEvent(LogicalKeyboardKey.keyO);
            await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
          });
          await t.pumpAndSettle();
          // Close the transient search before selecting from the sidebar.
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
          await t.pumpAndSettle();
          expect(find.byType(AideaPopover), findsNothing);
          expect(picks, 1);
          expect(index.readAsBytesSync(), before);
          expect(f.app.agent.loaded(x)!.workspace.path, b);
          await io(t, () => t.tap(find.text('Visible').first));
          await ui.flush(t, () => active.contains(b));
          expect(
            t.widget<AideaWorkspacePill>(find.byType(AideaWorkspacePill)).label,
            'B',
          );
        }
        await t.pumpWidget(const SizedBox());
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  }

  testWidgets(
    'tasks keep skill and default roots, and busy roots until completion',
    (t) async {
      final f = Fixture();
      late Completer<void> release;
      late String busyRoot, skill, id;
      late Future<void> pending;
      await io(t, () async {
        await ui.start(f);
        skill = (Directory('${f.root.path}/skills')..createSync()).path;
        await f.app.settings.save(skillDirectories: [skill]);
        final folder = Directory('${f.root.path}/running')..createSync();
        busyRoot = folder.resolveSymbolicLinksSync();
        id = await f.app.agent.create('Running', workspace: folder);
      });
      await ui.mount(t, f);
      await io(t, () async {
        final entered = Completer<void>();
        release = Completer<void>();
        f.server.listen((r) async {
          await r.drain<void>();
          entered.complete();
          await release.future;
          await reply(r.response);
        });
        pending = f.app.agent.send(id, 'task').then((result) {
          expect(result?.status, 'completed');
        });
        await entered.future.timeout(const Duration(seconds: 10));
      });
      final channel =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var active = <String>[];
      channel.setMockMethodCallHandler(MacSecretStore.channel, (call) async {
        if (call.method != 'directories') return null;
        active = (call.arguments as List).cast<String>();
        return <String>[];
      });
      addTearDown(
        () => channel.setMockMethodCallHandler(MacSecretStore.channel, null),
      );
      try {
        await io(t, () => t.tap(find.widgetWithText(AideaNavItem, '任务')));
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
        expect(find.byType(AideaComposer), findsNothing);
        await io(t, f.app.syncDirectories);
        expect(active, unorderedEquals([f.work.path, skill, busyRoot]));
      } finally {
        release.complete();
        await io(t, () => pending);
      }
      await io(t, f.app.syncDirectories);
      expect(active, unorderedEquals([f.work.path, skill]));
      await t.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  test(
    'owner without write access cannot change the workspace index',
    () async {
      final f = Fixture();
      await ui.start(f);
      final agent = f.app.agent;
      final id = await agent.create('permission');
      final session = await agent.open(id);
      final original = session.workspace.path;
      final index = File('${f.support.path}/index.json');
      final before = index.readAsBytesSync();
      final folder = Directory('${f.root.path}/group-writable')..createSync();
      expect(Process.runSync('/bin/chmod', ['0575', folder.path]).exitCode, 0);
      try {
        expect(Process.runSync('/bin/test', ['-w', folder.path]).exitCode, 1);
        await expectLater(agent.changeWorkspace(id, folder), throwsStateError);
        expect(session.workspace.path, original);
        expect(agent.info(id).workspace, original);
        expect(index.readAsBytesSync(), before);
      } finally {
        Process.runSync('/bin/chmod', ['0755', folder.path]);
      }
    },
    skip: !Platform.isMacOS,
  );

  testWidgets('switching workspaces parks text and attachments together', (
    t,
  ) async {
    final f = Fixture();
    late String id, second;
    await t.runAsync(() async {
      await ui.start(f, signedIn: false);
      id = await f.app.agent.create('Drafts');
      second = (Directory(
        '${f.root.path}/second',
      )..createSync()).resolveSymbolicLinksSync();
      await f.app.settings.rememberWorkspace(
        second,
        previous: f.work.resolveSymbolicLinksSync(),
      );
    });
    final file = File('${f.work.path}/only-first.txt')
      ..writeAsStringSync('first');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      MacSecretStore.channel,
      (call) async => call.method == 'file' ? file.path : null,
    );
    addTearDown(
      () => messenger.setMockMethodCallHandler(MacSecretStore.channel, null),
    );
    await ui.mount(t, f);
    AideaComposer editor() =>
        t.widget<AideaComposer>(find.byType(AideaComposer));
    editor().controller!.text = 'first draft';
    editor().onAttach!();
    await t.pumpAndSettle();
    expect(editor().attachments, ['only-first.txt']);
    Future<void> change(String name, String root) async {
      await t.runAsync(() async {
        t
            .widget<AideaWorkspacePill>(find.byType(AideaWorkspacePill))
            .onPressed();
      });
      await t.pumpAndSettle();
      await t.tap(find.text(name).last);
      await ui.flush(
        t,
        () => f.app.agent.info(id).workspace == root && !editor().busy,
      );
      await t.pumpAndSettle();
    }

    await change('second', second);
    expect(editor().controller!.text, isEmpty);
    expect(editor().attachments, isEmpty);
    editor().controller!.text = 'second draft';
    await change('workspace', f.work.resolveSymbolicLinksSync());
    expect(editor().controller!.text, 'first draft');
    expect(editor().attachments, ['only-first.txt']);
    await t.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets(
    'workspace and more align, narrow toolbar hides name, guest can switch auth modes',
    (t) async {
      final f = Fixture();
      await t.runAsync(() async {
        await ui.start(f, signedIn: false);
        await f.app.agent.create('设计稿');
      });
      await ui.mount(t, f);
      final pill = find.byType(AideaWorkspacePill);
      final left = t.getTopLeft(pill).dx;
      await t.tap(pill);
      await t.pumpAndSettle();
      expect(t.getTopLeft(find.byType(AideaMenu<String>)).dx, left);
      expect(find.text('复制完整路径'), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      final more = find.byTooltip('更多').first;
      final right = t.getTopRight(more).dx;
      await t.tap(more);
      await t.pumpAndSettle();
      expect(t.getTopRight(find.byType(AideaMenu<String>)).dx, right);
      await t.tapAt(const Offset(2, 2));
      await t.pumpAndSettle();
      await t.binding.setSurfaceSize(const Size(800, 700));
      await t.pumpAndSettle();
      expect(t.getSize(pill).width, lessThanOrEqualTo(42));
      expect(
        find.descendant(of: pill, matching: find.text('workspace')),
        findsNothing,
      );
      await t.binding.setSurfaceSize(const Size(1240, 820));
      await t.pumpAndSettle();
      await t.tap(find.text('游客模式'));
      await t.pumpAndSettle();
      // Preserve the design's social icons without enabling unwired login.
      expect(find.byIcon(LucideIcons.apple), findsOneWidget);
      expect(find.byIcon(LucideIcons.messagesSquare), findsOneWidget);
      expect(find.text('第三方登录暂不可用，请使用手机号或邮箱'), findsOneWidget);
      for (final label in ['通过 Apple 登录（暂不可用）', '微信登录（暂不可用）']) {
        final social = find.byTooltip(label);
        expect(social, findsOneWidget);
        expect(
          find.descendant(
            of: social,
            matching: find.byWidgetPredicate(
              (w) => w is Semantics && w.properties.enabled == false,
            ),
          ),
          findsOneWidget,
        );
        await t.tap(social);
        await t.pumpAndSettle();
        expect(f.app.account.signedIn, isFalse);
        expect(
          t.widget<AideaAuthCard>(find.byType(AideaAuthCard)).mode,
          AideaAuthMode.account,
        );
      }
      await t.tap(find.text('创建账号'));
      await t.pumpAndSettle();
      expect(find.text('获取验证码'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}
