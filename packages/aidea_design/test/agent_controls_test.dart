import 'package:aidea_design/aidea_design.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget host(
  Widget child, {
  bool reduced = true,
  Brightness brightness = Brightness.light,
  AideaDensity density = AideaDensity.pointer,
}) => MaterialApp(
  theme: AideaThemeData(density: density, reducedMotion: reduced, brightness: brightness).toMaterialTheme(),
  home: Scaffold(body: child),
);

void main() {
  testWidgets('mouse selection quotes the highlighted range only', (t) async {
    String? quote;
    await t.pumpWidget(
      host(Center(child: AideaMarkdownBody('first second third', onQuote: (v) => quote = v))),
    );
    final text = find.descendant(of: find.byType(AideaMarkdownBody), matching: find.byType(RichText)).first;
    final rect = t.getRect(text);
    final start = rect.centerLeft + const Offset(1, 0);
    final drag = await t.startGesture(start, kind: PointerDeviceKind.mouse);
    await drag.moveTo(start + Offset(rect.width * 5 / 18, 0));
    await t.pump();
    await drag.up();
    await t.pumpAndSettle();
    expect(find.text('引用追问'), findsOneWidget);
    await t.tap(find.text('引用追问'));
    await t.pumpAndSettle();
    expect(quote, 'first');
    expect(find.text('引用追问'), findsNothing);
  });

  testWidgets('a removed inspector stays closed until explicitly opened', (t) async {
    final key = GlobalKey<AideaAppShellState>();
    Future<void> mount(bool available) async {
      await t.pumpWidget(
        host(
          AideaAppShell(key: key, inspector: available ? const Text('详情') : null, child: const Text('对话')),
        ),
      );
      await t.pumpAndSettle();
    }

    await mount(true);
    key.currentState!.showInspector(true);
    await t.pumpAndSettle();
    expect(find.byType(AideaSplitPane), findsOneWidget);
    await mount(false);
    await mount(true);
    expect(find.byType(AideaSplitPane), findsNothing);
    key.currentState!
      ..showInspector(true)
      ..showInspector(true);
    await t.pumpAndSettle();
    expect(find.text('详情'), findsOneWidget);
  });

  testWidgets('single task badge stays outside the glass clip and passes taps through', (t) async {
    var taps = 0;
    for (final count in [1, 100]) {
      await t.pumpWidget(
        host(AideaAppShell(taskCount: count, onTasks: () => taps++, child: const Text('任务页'))),
      );
      await t.pumpAndSettle();
      final badge = find.text(count == 1 ? '1' : '99+');
      expect(find.ancestor(of: badge, matching: find.byType(AideaGlassSurface)), findsNothing);
      final rect = t.getRect(badge);
      expect(rect.right, lessThanOrEqualTo(t.getRect(find.byType(AideaAppShell)).right));
      expect(rect.top, greaterThan(0));
      await t.tapAt(t.getRect(find.byTooltip('任务')).topRight + const Offset(-6, 6));
      await t.pumpAndSettle();
    }
    expect(taps, 2);
  });

  testWidgets('preview is opt-in and toolbar actions preserve the draft', (t) async {
    final calls = <String>[];
    await t.pumpWidget(
      host(
        AideaAppShell(
          inspector: const Text('预览'),
          onTasks: () => calls.add('tasks'),
          taskProgress: .25,
          taskCount: 2,
          onMore: () => calls.add('more'),
          dock: AideaComposer(
            onSend: (_) {},
            onVoice: () => calls.add('voice'),
            onAttach: () => fail('menu takes precedence'),
            onAttachMenu: (anchor) {
              expect(anchor.mounted, isTrue);
              calls.add('attach');
            },
            onTools: (_) {},
            tools: true,
            toolCount: 5,
            onThinking: (_) {},
          ),
          child: const Text('对话'),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.byType(AideaSplitPane), findsNothing);
    expect(find.text('预览'), findsNothing);
    expect(t.widget<AideaProgressRing>(find.byType(AideaProgressRing)).value, .25);
    expect(find.text('2'), findsOneWidget);
    expect(find.text('5'), findsOneWidget);
    expect(find.byIcon(LucideIcons.wrench), findsOneWidget);
    await t.enterText(find.byType(TextField), 'draft');
    for (final tip in ['任务', '更多', '检视面板', '语音输入', '添加附件']) {
      await t.tap(find.byTooltip(tip));
      await t.pumpAndSettle();
    }
    expect(find.text('预览'), findsOneWidget);
    expect(find.text('draft'), findsOneWidget);
    expect(calls, ['tasks', 'more', 'voice', 'attach']);
    expect(t.takeException(), isNull);
  });

  testWidgets('conversation markers yield to hover and restore after exit', (t) async {
    int more = 0, open = 0;
    for (final status in [AideaTaskStatus.waitingConfirm, AideaTaskStatus.running, AideaTaskStatus.paused]) {
      await t.pumpWidget(
        host(
          AideaConversationRow(
            '行程',
            status: status,
            progress: .4,
            onPressed: () => open++,
            onMore: () => more++,
          ),
        ),
      );
      expect(find.byTooltip('更多').hitTestable(), findsNothing);
      if (status == AideaTaskStatus.paused) expect(find.byIcon(LucideIcons.pause), findsOneWidget);
      if (status == AideaTaskStatus.running) {
        expect(t.getSize(find.byType(AideaProgressRing)), const Size.square(12));
      }
      final pointer = await t.createGesture(kind: PointerDeviceKind.mouse);
      await pointer.addPointer(location: const Offset(500, 200));
      await pointer.moveTo(t.getCenter(find.text('行程')));
      await t.pumpAndSettle();
      expect(find.byType(AideaProgressRing), findsNothing);
      await t.tap(find.byTooltip('更多'));
      await pointer.removePointer();
      await t.pumpAndSettle();
      expect(find.byTooltip('更多').hitTestable(), findsNothing);
    }
    expect(more, 3);
    expect(open, 0);
  });

  testWidgets('message actions distinguish local keys and billed usage and dispatch follow-ups', (t) async {
    final calls = <String>[];
    for (final byok in [false, true]) {
      await t.pumpWidget(
        host(
          AideaMessageActions(
            alwaysVisible: true,
            meta: AideaMessageMeta(
              provider: AideaProvider.custom,
              model: 'Example',
              thinking: '高',
              cost: 4,
              byok: byok,
            ),
            actions: {
              for (final action in [
                AideaMessageAction.copy,
                AideaMessageAction.retry,
                AideaMessageAction.more,
              ])
                action: () => calls.add(action.name),
            },
            suggestions: {'继续': () => calls.add('next')},
            child: const Text('回答'),
          ),
        ),
      );
      expect(find.text('Example · 思考 高 · ${byok ? "自有 Key" : "4 智慧果"}'), findsOneWidget);
      expect(
        find.descendant(of: find.byType(AideaMessageMeta), matching: find.byType(AideaProviderMark)),
        findsNothing,
      );
      for (final icon in [
        LucideIcons.copy,
        LucideIcons.rotateCcw,
        LucideIcons.ellipsis,
        LucideIcons.sparkles,
      ]) {
        await t.tap(find.byIcon(icon));
      }
      expect(calls, ['copy', 'retry', 'more', 'next']);
      calls.clear();
    }
  });

  for (final reduced in [false, true]) {
    testWidgets('step and thought details toggle independently, reduced motion $reduced', (t) async {
      await t.pumpWidget(
        host(
          const Column(
            children: [
              AideaMessageBubble('答复', thinking: '核对日历'),
              AideaTaskCard(
                title: '安排活动',
                status: AideaTaskStatus.running,
                progress: .5,
                steps: [
                  AideaTaskStep('同步', AideaTaskStatus.running, progress: .5, description: '日历详情'),
                  AideaTaskStep('审核', AideaTaskStatus.queued),
                ],
              ),
            ],
          ),
          reduced: reduced,
        ),
      );
      expect(find.text('日历详情'), findsNothing);
      expect(t.getSize(find.byType(AideaProgressBar)).height, 2);
      await t.tap(find.text('同步'));
      await t.pumpAndSettle();
      expect(find.text('日历详情'), findsOneWidget);
      await t.tap(find.text('思考过程'));
      await t.pumpAndSettle();
      expect(find.text('核对日历'), findsOneWidget);
      await t.tap(find.text('同步'));
      await t.pumpAndSettle();
      expect(find.text('日历详情'), findsNothing);
      expect(find.text('核对日历'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('approval includes the target and safety note on narrow screens', (t) async {
    AideaDecision? result;
    await t.pumpWidget(
      host(
        SizedBox(
          width: 245,
          child: AideaConfirmCard(
            title: '写入行程',
            tool: '日历',
            safetyNote: '可随时删除',
            details: const {'11/20 周五': '京都站'},
            detailColors: const {'11/20 周五': Colors.orange},
            onDecision: (d) => result = d,
          ),
        ),
      ),
    );
    expect(find.text('需要你确认 · 日历'), findsOneWidget);
    expect(find.text('可随时删除'), findsOneWidget);
    await t.tap(find.text('批准'));
    expect(result, AideaDecision.approved);
    expect(t.takeException(), isNull);
  });

  testWidgets('stop keeps its circular action and a filled twelve-pixel square', (t) async {
    var stops = 0;
    await t.pumpWidget(
      host(
        AideaComposer(busy: true, onSend: (_) {}, onStop: () => stops++),
        density: AideaDensity.touch,
      ),
    );
    final stop = find.bySemanticsLabel('停止');
    expect(find.byIcon(LucideIcons.square), findsNothing);
    final square = find.descendant(
      of: stop,
      matching: find.byWidgetPredicate(
        (w) => w is Container && w.constraints?.maxWidth == 12 && w.constraints?.maxHeight == 12,
      ),
    );
    expect(square, findsOneWidget);
    expect(t.getSize(square), const Size.square(12));
    expect((t.widget<Container>(square).decoration as BoxDecoration).color, isNotNull);
    await t.tap(stop);
    expect(stops, 1);
  });

  for (final width in [320.0, 393.0]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('approval is compact but exact at $width/$scale', (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = Size(width, 852);
        addTearDown(t.view.reset);
        final decisions = <String>[];
        final content = List.generate(8, (i) => 'print(${i + 1})').join('\n');
        await t.pumpWidget(
          host(
            MediaQuery.withClampedTextScaling(
              minScaleFactor: scale,
              maxScaleFactor: scale,
              child: SingleChildScrollView(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: AideaConfirmCard(
                    title: '写入脚本',
                    tool: '写入文件',
                    details: const {'位置': 'rename.py', '本会话放行范围': '仅限 rename.py'},
                    longContent: {'内容': content},
                    safetyNote: '只新建文件，不覆盖已有文件',
                    onApproveSession: () => decisions.add('session'),
                    onDecision: (d) => decisions.add(d.name),
                  ),
                ),
              ),
            ),
            density: AideaDensity.touch,
          ),
        );
        expect(find.text('内容'), findsNothing);
        expect(find.text('放行范围'), findsOneWidget);
        expect(t.getSize(find.text('放行范围')).width, 76);
        final radio = find.byWidgetPredicate(
          (w) => w is Container && w.constraints?.maxWidth == 20 && w.constraints?.maxHeight == 20,
        );
        expect(radio, findsOneWidget);
        expect(t.getSize(radio), const Size.square(20));
        await t.ensureVisible(find.text('展开全部 8 行'));
        await t.tap(find.text('展开全部 8 行'));
        await t.pumpAndSettle();
        expect(find.text(content), findsOneWidget);
        await t.ensureVisible(find.text('收起'));
        await t.tap(find.text('收起'));
        await t.pumpAndSettle();
        if (scale == 1) {
          expect(t.getCenter(find.text('只新建文件，不覆盖已有文件')).dy, closeTo(t.getCenter(find.text('批准')).dy, .1));
        }
        await t.ensureVisible(find.text('批准'));
        await t.pumpAndSettle();
        await t.tap(find.text('批准'));
        await t.tap(find.text('这个对话里，同类操作不再询问'));
        await t.pump();
        await t.tap(find.text('拒绝'));
        await t.tap(find.text('批准'));
        expect(decisions, ['approved', 'rejected', 'session']);
        expect(t.takeException(), isNull);
      });
    }
  }

  testWidgets('resolved approval uses the real receipt and never reports failures as success', (t) async {
    for (final (decision, outcome, text, icon) in [
      (AideaDecision.approved, AideaTaskStatus.done, '已完成 · rename.py', LucideIcons.check),
      (AideaDecision.approved, AideaTaskStatus.failed, '文件冲突，未覆盖 rename.py', LucideIcons.circleAlert),
      (AideaDecision.rejected, AideaTaskStatus.denied, '未执行 · rename.py', LucideIcons.x),
    ]) {
      await t.pumpWidget(
        host(
          AideaConfirmCard(
            title: '写入文件',
            details: const {},
            onDecision: (_) {},
            decision: decision,
            outcome: outcome,
            resolution: text,
          ),
        ),
      );
      expect(find.byType(AideaCard), findsNothing);
      expect(find.text('${decision == AideaDecision.approved ? '已批准' : '已拒绝'} · $text'), findsOneWidget);
      expect(find.byIcon(icon), findsOneWidget);
      expect(find.text('批准'), findsNothing);
      expect(t.takeException(), isNull);
    }
  });

  testWidgets('compact phone task has inline action and a reachable status-tile menu', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 852);
    addTearDown(t.view.reset);
    var opened = 0, menus = 0, paused = 0;
    await t.pumpWidget(
      host(
        Align(
          alignment: Alignment.topCenter,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: AideaCard(
              padding: EdgeInsets.zero,
              child: AideaTaskListItem(
                title: '核对部门预算',
                subtitle: '第 2/3 步 · 正在核对',
                status: AideaTaskStatus.running,
                leading: const AideaTaskStatusGlyph(AideaTaskStatus.running, progress: .4),
                source: const Row(
                  children: [
                    AideaProviderMark(AideaProvider.custom, size: 14),
                    Expanded(child: Text('会话 · 预算')),
                  ],
                ),
                onPressed: () => opened++,
                onMore: () => menus++,
                action: AideaButton('暂停', size: AideaSize.small, onPressed: () => paused++),
              ),
            ),
          ),
        ),
        density: AideaDensity.touch,
      ),
    );
    expect(t.getSize(find.byType(AideaTaskListItem)).height, lessThan(130));
    expect(t.getCenter(find.text('暂停')).dy, closeTo(t.getCenter(find.byType(AideaTaskListItem)).dy, .1));
    expect(t.getSize(find.byTooltip('任务操作')), const Size.square(44));
    for (final f in [find.text('核对部门预算'), find.byTooltip('任务操作'), find.text('暂停')]) {
      await t.tap(f);
      await t.pump();
    }
    expect([opened, menus, paused], [1, 1, 1]);
    expect(t.takeException(), isNull);
  });

  testWidgets('version lens slides and resizes, header buttons stay reachable', (t) async {
    final calls = <String>[];
    var version = 'v1';
    await t.pumpWidget(
      host(
        SizedBox(
          width: 295,
          child: StatefulBuilder(
            builder: (context, set) => AideaArtifactHeader(
              title: '周报',
              subtitle: '初稿',
              versions: const ['v1', 'v200'],
              version: version,
              onVersionChanged: (v) => set(() => version = v),
              onCopyMarkdown: () => calls.add('copy'),
              onExport: () => calls.add('export'),
              onClose: () => calls.add('close'),
            ),
          ),
        ),
        reduced: false,
      ),
    );
    final lens = find.byType(AnimatedPositionedDirectional);
    final start = t.getRect(lens);
    await t.tap(find.text('v200'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 65));
    final middle = t.getRect(lens);
    await t.pumpAndSettle();
    expect(version, 'v200');
    expect(middle.left, greaterThan(start.left));
    expect(t.getRect(lens).width, greaterThan(start.width));
    expect(t.getRect(lens).center.dx, closeTo(t.getCenter(find.text('v200')).dx, .1));
    for (final tip in ['复制为 Markdown', '导出', '关闭']) {
      await t.tap(find.byTooltip(tip));
    }
    expect(calls, ['copy', 'export', 'close']);
  });

  for (final width in [320.0, 393.0]) {
    for (final scale in [1.0, 2.0]) {
      for (final brightness in Brightness.values) {
        testWidgets('phone artifact header centers its title and versions at $width/$scale/$brightness', (
          t,
        ) async {
          t.view.devicePixelRatio = 1;
          t.view.physicalSize = Size(width, 852);
          addTearDown(t.view.reset);
          final calls = <String>[];
          await t.pumpWidget(
            host(
              MediaQuery.withClampedTextScaling(
                minScaleFactor: scale,
                maxScaleFactor: scale,
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: AideaArtifactHeader(
                    title: '京都 5 日行程',
                    subtitle: 'v2 · 历史版本 · 与当前磁盘内容不同',
                    versions: const ['v1', 'v2'],
                    version: 'v2',
                    onVersionChanged: (v) => calls.add(v),
                    onCopyMarkdown: () => calls.add('copy'),
                    onExport: () => calls.add('export'),
                    onClose: () => calls.add('close'),
                  ),
                ),
              ),
              density: AideaDensity.touch,
              brightness: brightness,
            ),
          );
          await t.pumpAndSettle();
          final header = find.byType(AideaArtifactHeader);
          final title = find.text('京都 5 日行程');
          final close = find.byTooltip('关闭');
          final export = find.byTooltip('导出');
          final copy = find.byTooltip('复制为 Markdown');
          final versions = find.byType(AideaSegmentedControl<String>);
          expect(close, findsOneWidget);
          expect(copy, findsOneWidget);
          expect(export, findsOneWidget);
          expect(t.getCenter(title).dx, closeTo(t.getCenter(header).dx, .1));
          expect(t.getCenter(title).dy, closeTo(t.getCenter(close).dy, .1));
          expect(t.getCenter(title).dy, closeTo(t.getCenter(export).dy, .1));
          expect(t.getCenter(close).dx, lessThan(t.getCenter(title).dx));
          expect(t.getCenter(export).dx, greaterThan(t.getCenter(title).dx));
          expect(t.getCenter(versions).dx, closeTo(t.getCenter(header).dx, .1));
          expect(t.getTopLeft(versions).dy, greaterThan(t.getBottomLeft(title).dy));
          expect(t.getTopLeft(copy).dy, greaterThan(t.getBottomLeft(versions).dy));
          expect(find.text('v2 · 历史版本 · 与当前磁盘内容不同'), findsOneWidget);
          expect(t.getSize(close), const Size.square(44));
          expect(t.getSize(copy), const Size.square(44));
          for (final target in [find.text('v1'), copy, export, close]) {
            await t.tap(target);
            await t.pumpAndSettle();
          }
          expect(calls, ['v1', 'copy', 'export', 'close']);
          expect(t.takeException(), isNull);
        });
      }
    }
  }

  testWidgets('phone versions scroll without shrinking text or hiding export formats', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 852);
    addTearDown(t.view.reset);
    final calls = <String>[];
    final labels = ['v1', 'v2', 'v3', '当前磁盘文件'];
    await t.pumpWidget(
      host(
        MediaQuery.withClampedTextScaling(
          minScaleFactor: 2,
          maxScaleFactor: 2,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: AideaArtifactHeader(
              title: '一个很长的成果物文件标题.py',
              subtitle: '当前磁盘文件 · 未核对版本',
              versions: labels,
              version: 'v1',
              onVersionChanged: (v) => calls.add(v),
              onCopyMarkdown: null,
              onExport: null,
              exportFormats: {'CSV': () => calls.add('csv'), 'Markdown': () => calls.add('markdown')},
              onClose: () {},
            ),
          ),
        ),
        density: AideaDensity.touch,
      ),
    );
    await t.ensureVisible(find.text(labels.last));
    await t.pumpAndSettle();
    await t.tap(find.text(labels.last));
    await t.tap(find.byTooltip('导出'));
    await t.pumpAndSettle();
    expect(find.text('导出 CSV'), findsOneWidget);
    expect(find.text('导出 Markdown'), findsOneWidget);
    await t.tap(find.text('导出 Markdown'));
    await t.pumpAndSettle();
    expect(calls, [labels.last, 'markdown']);
    expect(t.takeException(), isNull);
  });

  testWidgets('desktop artifact header keeps the label and actions in one trailing row', (t) async {
    for (final density in [AideaDensity.pointer, AideaDensity.touch]) {
      await t.pumpWidget(
        host(
          Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 600,
              child: AideaArtifactHeader(
                title: '周报',
                subtitle: 'v2 · 磁盘内容与记录版本一致',
                versions: const ['v1', 'v2'],
                version: 'v2',
                onVersionChanged: (_) {},
                onCopyMarkdown: () {},
                onExport: () {},
                onClose: () {},
              ),
            ),
          ),
          density: density,
        ),
      );
      await t.pumpAndSettle();
      final header = find.byType(AideaArtifactHeader);
      final title = find.text('周报');
      final versions = find.byType(AideaSegmentedControl<String>);
      expect(find.byTooltip('关闭'), findsOneWidget);
      expect(find.byTooltip('复制为 Markdown'), findsOneWidget);
      expect(t.getTopLeft(title).dx, t.getTopLeft(header).dx);
      expect(t.getCenter(versions).dx, greaterThan(t.getCenter(title).dx));
      expect(t.getCenter(versions).dy, closeTo(t.getCenter(find.byTooltip('导出')).dy, .1));
      expect(t.getCenter(find.byTooltip('复制为 Markdown')).dx, lessThan(t.getCenter(find.byTooltip('导出')).dx));
      expect(t.getCenter(find.byTooltip('关闭')).dx, greaterThan(t.getCenter(find.byTooltip('导出')).dx));
      expect(t.takeException(), isNull);
    }
  });

  testWidgets('chart handles singleton, flat, missing and invalid samples, table uses only inner rules', (
    t,
  ) async {
    for (final mini in [false, true]) {
      await t.pumpWidget(
        host(
          SizedBox(
            width: 380,
            child: Column(
              children: [
                const AideaKpiCard(value: '4', label: '发布'),
                AideaLineChart(
                  label: '趋势',
                  points: const [('一', 2), ('二', double.nan), ('三', 2)],
                  ticks: const [1, 2],
                  mini: mini,
                ),
                AideaLineChart(label: '单点', points: const [('一', 2)], mini: mini),
                AideaLineChart(label: '无数据', points: const [], mini: mini),
                const AideaMarkdownBody('| 名称 | 金额 |\n| --- | --- |\n| A | 42 |'),
              ],
            ),
          ),
          brightness: mini ? Brightness.dark : Brightness.light,
        ),
      );
      expect(find.bySemanticsLabel('趋势'), findsOneWidget);
      expect(find.bySemanticsLabel('无数据'), findsNothing);
      final border = t.widget<Table>(find.byType(Table)).border!;
      expect(border.horizontalInside.width, .5);
      expect(border.left, BorderSide.none);
      expect(border.verticalInside, BorderSide.none);
      expect(t.takeException(), isNull);
    }
  });
}
