import 'dart:io';
import 'package:askaide/v3/security/secret_store.dart';
import 'package:aidea_design/aidea_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart';
import 'review_r2_test.dart' show io;
import 'review_regression_test.dart' as ui;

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

void main() {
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
      await t.tap(find.byIcon(LucideIcons.apple));
      await t.pumpAndSettle();
      expect(find.textContaining('Apple 登录尚未配置'), findsOneWidget);
      await t.tap(find.byIcon(LucideIcons.messagesSquare));
      await t.pumpAndSettle();
      expect(find.textContaining('微信登录尚未配置'), findsOneWidget);
      await t.tap(find.text('创建账号'));
      await t.pumpAndSettle();
      expect(find.text('获取验证码'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}
