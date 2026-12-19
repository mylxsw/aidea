import 'dart:io';
import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/app/bootstrap.dart';
import 'package:askaide/v3/capabilities/config.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart';

void main() {
  test('sandbox rejects private, external and stdio access', () async {
    final f = Fixture(mobile: true);
    await f.start(login: false);
    final app = f.app;
    expect(
      app.settings.workspace,
      app.capabilities.home.resolveSymbolicLinksSync(),
    );
    for (final root in [
      f.root,
      f.support,
      Directory('${f.root.path}/external')..createSync(),
    ]) {
      await expectLater(app.useWorkspace(null, root.path), throwsStateError);
    }
    const server = McpServer('local', McpType.stdio, command: 'echo');
    expect(() => app.capabilities.probe(f.work, server), throwsStateError);
    await expectLater(app.capabilities.saveDraft(server, {}), throwsStateError);
    expect(
      app.capabilities.disabledTools,
      containsAll(['run_command', 'run_shell']),
    );
    expect(app.capabilities.supports(McpType.streamableHttp), isTrue);
    await app.settings.replaceServer(server.id, server);
    final turn = await app.capabilities.open(app.capabilities.home);
    expect(turn.servers, isEmpty);
    expect(turn.unavailable, contains(server.id));
    await turn.close();
  });

  testWidgets('phone toolbar and multiline input share the visible viewport', (
    tester,
  ) async {
    final f = Fixture(mobile: true);
    addTearDown(() {
      services = null;
      tester.view.reset();
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    const name = 'An intentionally very long model name for narrow phones';
    await tester.runAsync(() async {
      await f.start(login: false);
      await f.app.settings.save(
        model: const ModelDescriptor('aidea', 'chat', name: name),
      );
    });
    services = Future.value(f.app);
    await tester.pumpWidget(const AideaApp());
    await tester.pumpAndSettle();
    final model = find.byType(AideaModelPickerPill);
    final drawer = find.byTooltip('打开侧栏');
    final create = find.byTooltip('新对话');
    expect(tester.widget<AideaModelPickerPill>(model).model, name);
    expect(tester.getCenter(model).dx, closeTo(160, 1));
    expect(tester.getRect(drawer).right, lessThan(tester.getRect(model).left));
    expect(
      tester.getRect(create).left,
      greaterThan(tester.getRect(model).right),
    );
    await tester.tap(drawer);
    await tester.pumpAndSettle();
    // The drawer only lists destinations: no toolbar copies, nothing to toast.
    for (final tip in ['更多', '任务', '收起侧栏', '新建任务']) {
      expect(find.byTooltip(tip).hitTestable(), findsNothing);
    }
    expect(find.widgetWithText(AideaNavItem, '任务'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    final input = find.descendant(
      of: find.byType(AideaComposer),
      matching: find.byType(EditableText),
    );
    await tester.enterText(input, 'water');
    tester.view.physicalSize = const Size(844, 390);
    tester.view.viewInsets = const FakeViewPadding(bottom: 208);
    var draft = 'water';
    for (final line in ['', 'a', 'b', 'c', 'd', 'e', 'f', 'g']) {
      if (line.isNotEmpty) draft += '\n$line';
      await tester.enterText(input, draft);
      await tester.pumpAndSettle();
      final field = tester.getRect(input);
      expect(field.top - tester.getRect(model).bottom, greaterThan(36));
      expect(
        tester.getRect(find.byType(AideaComposer)).bottom,
        lessThanOrEqualTo(182),
      );
      final render = tester.state<EditableTextState>(input).renderEditable;
      final caret = render.getLocalRectForCaret(
        TextPosition(offset: draft.length),
      );
      expect(caret.top, greaterThanOrEqualTo(-1));
      expect(caret.bottom, lessThanOrEqualTo(render.size.height + 1));
    }
    await tester.tap(find.byTooltip('收起键盘'));
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(input).focusNode.hasFocus, isFalse);
    tester.view.resetViewInsets();
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(input).controller.text, draft);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('mobile shell, drawer back, rotation, keyboard and drafts', (
    tester,
  ) async {
    final f = Fixture(mobile: true);
    addTearDown(() {
      services = null;
      tester.view.reset();
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 740);
    await tester.runAsync(() async {
      await f.start(login: false);
      await f.app.settings.save(model: const ModelDescriptor('aidea', 'chat'));
      await f.app.models.refreshCatalog();
    });
    services = Future.value(f.app);
    await tester.pumpWidget(const AideaApp());
    await tester.pumpAndSettle();
    final shell = tester.state<AideaAppShellState>(find.byType(AideaAppShell));
    expect(tester.element(find.byType(AideaComposer)).aidea.touch, isTrue);
    await tester.tap(find.byTooltip('打开侧栏'));
    await tester.pumpAndSettle();
    expect(shell.sidebarOpen, isTrue);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(shell.sidebarOpen, isFalse);
    await tester.tap(find.byType(AideaModelPickerPill));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    final input = find.descendant(
      of: find.byType(AideaComposer),
      matching: find.byType(EditableText),
    );
    await tester.enterText(input, '草稿');
    for (final size in [
      const Size(320, 640),
      const Size(740, 360),
      const Size(820, 1180),
      const Size(1180, 820),
    ]) {
      tester.view.physicalSize = size;
      tester.view.viewInsets = FakeViewPadding(
        bottom: size.height < 400 ? 175 : 260,
      );
      await tester.pumpAndSettle();
      expect(find.text('草稿'), findsOneWidget);
      expect(
        tester.getBottomRight(input).dy,
        lessThanOrEqualTo(size.height - tester.view.viewInsets.bottom),
      );
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
    }
    expect(shell.sidebarOpen, isTrue);
    await tester.runAsync(() async {
      await f.app.agent.create('历史会话');
    });
    await tester.pumpAndSettle();
    final row = find.widgetWithText(AideaButtonListItem, '历史会话');
    Future<void> selectHistory() async {
      await tester.runAsync(() async {
        tester.widget<AideaButtonListItem>(row).onPressed!();
      });
      for (
        var i = 0;
        i < 100 && find.byType(AideaEmptyState).evaluate().isNotEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump();
      }
      expect(find.byType(AideaEmptyState), findsNothing);
    }

    await selectHistory();
    expect(find.text('草稿'), findsNothing);
    await tester.enterText(input, '历史草稿');
    await tester.tap(find.text('新对话'));
    await tester.pumpAndSettle();
    expect(find.text('历史草稿'), findsNothing);
    // The welcome draft is parked until explicitly picked on a fresh chat.
    await tester.tap(find.text('切换草稿'));
    await tester.pumpAndSettle();
    expect(find.text('草稿'), findsOneWidget);
    await selectHistory();
    expect(find.text('历史草稿'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
