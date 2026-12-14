import 'package:aidea_design/aidea_design.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget host(Widget child, {bool reduced = true, Brightness brightness = Brightness.light}) => MaterialApp(
  theme: AideaThemeData(
    density: AideaDensity.pointer,
    reducedMotion: reduced,
    brightness: brightness,
  ).toMaterialTheme(),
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
