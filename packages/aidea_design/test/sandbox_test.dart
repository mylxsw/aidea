import 'package:aidea_design/aidea_design.dart';
import 'package:aidea_design/gallery.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _tap(WidgetTester t, Finder target) async {
  if (target.hitTestable().evaluate().isEmpty) {
    // Keep scrolled controls clear of the floating toolbar.
    await Scrollable.ensureVisible(t.element(target), alignment: .5);
    await t.pumpAndSettle();
  }
  await t.tap(target);
  await t.pumpAndSettle();
}

Future<void> _open(WidgetTester t, {Brightness brightness = Brightness.light}) async {
  await t.binding.setSurfaceSize(const Size(1280, 800));
  addTearDown(() => t.binding.setSurfaceSize(null));
  await t.pumpWidget(
    MaterialApp(
      home: AideaDesignGallery(
        initialComponent: 'AideaAppShell',
        initialTheme: AideaThemeData(
          density: AideaDensity.pointer,
          reducedMotion: true,
          brightness: brightness,
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
  await _tap(t, find.byTooltip('全屏预览'));
}

void main() {
  testWidgets('preview v2 → v1 → v2 preserves the attached trip and all pending calendar rows', (t) async {
    await _open(t);
    final approval = find.byType(AideaConfirmCard);
    String? copied;
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = call.arguments['text'] as String;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final original = t.widget<AideaConfirmCard>(approval).details;
    expect(original, hasLength(5));
    expect(original['11/22 周日'], '京都 · 锦市场 · 高台寺');
    for (final version in ['v2', 'v1', 'v2']) {
      await _tap(t, find.text(version));
      final updated = version == 'v2';
      final card = t.widget<AideaArtifactCard>(find.byType(AideaArtifactCard));
      expect(card.kind, '行程单 · v2');
      expect(card.subtitle, '5 天 · 平均 4,320 步 · 预算 ¥18,120');
      expect(card.selected, updated);
      expect(t.widget<AideaConfirmCard>(approval).details, original);
      expect(t.widget<AideaConfirmCard>(approval).decision, AideaDecision.pending);
      expect(find.descendant(of: approval, matching: find.text('京都 · 锦市场 · 高台寺')), findsOneWidget);
      for (final text
          in updated
              ? ['4,320', '5,600', '¥1,880', '高台寺夜间点灯', '4,100 步']
              : ['4,680', '5,900', '¥2,360', '竹林小径 · 天龙寺', '5,900 步']) {
        expect(find.text(text), findsOneWidget);
      }
      for (var i = 1; i <= 5; i++) {
        expect(find.text('第 $i 天'), findsOneWidget);
      }
      await _tap(t, find.byTooltip('复制为 Markdown'));
      expect(copied, contains('京都 5 日行程 · $version'));
      expect(copied, contains(updated ? '高台寺夜间点灯' : '渡月桥午餐'));
      expect(copied, isNot(contains(updated ? '渡月桥午餐' : '高台寺夜间点灯')));
      final place = updated ? '锦市场' : '岚山';
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is Semantics &&
              (w.properties.label ?? '').startsWith('京都行程示意图 · $version') &&
              w.properties.label!.contains(place),
        ),
        updated ? findsNWidgets(2) : findsOneWidget,
      );
    }
    await _tap(t, find.text('v1'));
    await _tap(t, find.text('11/22'));
    expect(find.text('第 1 天'), findsNothing);
    expect(find.text('渡月桥午餐'), findsOneWidget);
    await _tap(t, find.byType(AideaArtifactCard));
    expect(t.widget<AideaArtifactHeader>(find.byType(AideaArtifactHeader)).version, 'v2');
    expect(find.text('高台寺夜间点灯'), findsOneWidget);
  });

  for (final approve in [false, true]) {
    testWidgets('queued calendar waits through pause and resume, approve=$approve', (t) async {
      await _open(t);
      await _tap(t, find.text('任务'));
      AideaTaskCard task() => t.widget<AideaTaskCard>(find.byType(AideaTaskCard));
      AideaArtifactHeader header() => t.widget<AideaArtifactHeader>(find.byType(AideaArtifactHeader));
      expect(task().progress, .64);
      expect(task().steps[2].progress, .56);
      expect(task().steps.last.status, AideaTaskStatus.queued);
      final rings = find.descendant(of: find.byType(AideaTaskCard), matching: find.byType(AideaProgressRing));
      expect(t.widgetList<AideaProgressRing>(rings).map((w) => w.value), [.64, .56]);
      expect(find.text('第 3/4 步 · 更新行程单'), findsOneWidget);
      expect(header().versions, ['v1']);
      expect(header().version, 'v1');
      expect(find.byType(AideaConfirmCard), findsNothing);
      await _tap(t, find.text('暂停'));
      await t.pump(const Duration(seconds: 5));
      expect(task().status, AideaTaskStatus.paused);
      expect(task().progress, .64);
      expect(find.text('已暂停 · 第 3/4 步'), findsOneWidget);
      expect(find.byType(AideaConfirmCard), findsNothing);
      for (final step in task().steps) {
        final description = find.text(step.description!);
        expect(description, findsNothing);
        await _tap(t, find.text(step.title));
        expect(description, findsOneWidget);
        await _tap(t, find.text(step.title));
        expect(description, findsNothing);
      }
      await _tap(t, find.text('继续'));
      expect(task().status, AideaTaskStatus.running);
      await t.pump(const Duration(seconds: 4));
      await t.pumpAndSettle();
      expect(task().status, AideaTaskStatus.waitingConfirm);
      expect(task().progress, .75);
      expect(task().steps.last.status, AideaTaskStatus.waitingConfirm);
      expect(find.text('等你确认 · 写入日历'), findsOneWidget);
      expect(header().version, 'v2');
      expect(find.byType(AideaConfirmCard), findsOneWidget);
      final cards = find.byType(AideaArtifactCard);
      expect(t.widgetList<AideaArtifactCard>(cards).map((c) => c.selected), [false, true]);
      await _tap(t, cards.first);
      expect(header().version, 'v1');
      expect(t.widgetList<AideaArtifactCard>(cards).map((c) => c.selected), [true, false]);
      expect(find.text('京都 · 锦市场 · 高台寺'), findsOneWidget);
      await _tap(t, find.text(approve ? '批准' : '拒绝'));
      final result = approve ? AideaTaskStatus.done : AideaTaskStatus.denied;
      expect(task().status, result);
      expect(task().steps.last.status, result);
      expect(
        find.descendant(
          of: find.byType(AideaConfirmCard),
          matching: find.textContaining(approve ? '已批准 ·' : '已拒绝 ·'),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('已暂停'), findsNothing);
      await _tap(t, find.text('京都五日行程'));
      expect(t.widget<AideaConfirmCard>(find.byType(AideaConfirmCard)).decision, AideaDecision.pending);
    });
  }

  testWidgets('model selection only changes future replies', (t) async {
    await _open(t);
    await _tap(t, find.text('本周工作周报'));
    void verifyHistory() {
      expect(find.text('Claude Sonnet 5.5 · 思考 中 · 4 智慧果'), findsOneWidget);
      expect(t.widget<AideaThinkingBlock>(find.byType(AideaThinkingBlock)).summary, '中');
    }

    verifyHistory();
    final picker = find.byType(AideaModelPickerPill);
    await _tap(t, picker);
    expect(find.text('低'), findsNothing);
    await _tap(t, find.text('GPT-5'));
    expect(t.widget<AideaModelPickerPill>(picker).thinking, isNull);
    expect(t.widget<AideaModelPickerPill>(picker).provider, AideaProvider.gpt);
    verifyHistory();
    await _tap(t, find.text('京都五日行程'));
    await _tap(t, find.text('本周工作周报'));
    verifyHistory();
  });

  testWidgets('dark welcome starters prefill a focused draft until explicit send', (t) async {
    await _open(t, brightness: Brightness.dark);
    await _tap(t, find.text('新对话'));
    expect(find.text('下午好，林夏'), findsOneWidget);
    expect(find.text('今天想让我帮你做点什么？'), findsOneWidget);
    await _tap(t, find.text('读文件并总结'));
    final composer = find.byType(AideaComposer);
    expect(t.widget<AideaComposer>(composer).attachments, ['服务合同.pdf']);
    final field = find.descendant(of: composer, matching: find.byType(TextField));
    final draft = t.widget<TextField>(field);
    expect(draft.focusNode!.hasFocus, isTrue);
    expect(draft.controller!.text, '总结这份合同里的付款和违约条款');
    expect(find.byType(AideaMessageBubble), findsNothing);
    await t.enterText(field, '只列出付款日期');
    await _tap(t, find.descendant(of: composer, matching: find.byIcon(LucideIcons.arrowUp)));
    expect(t.widget<AideaMessageBubble>(find.byType(AideaMessageBubble)).text, '只列出付款日期');
  });

  testWidgets('small light approval and settings text uses secondary contrast', (t) async {
    await _open(t);
    void check(Finder f) {
      expect(t.widget<Text>(f).style!.color, const Color(0xff636366));
    }

    check(find.descendant(of: find.byType(AideaConfirmCard), matching: find.text('11/22 周日')));
    check(find.text('可在日历中随时删除'));
    await _tap(t, find.byTooltip('设置'));
    check(find.text('回复上方显示思考摘要'));
    check(find.text('写日历、发邮件等操作前询问'));
  });
}
