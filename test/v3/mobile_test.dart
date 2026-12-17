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
