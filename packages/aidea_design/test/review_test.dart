import 'package:aidea_design/aidea_design.dart';
import 'package:aidea_design/gallery.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host(Widget child) => MaterialApp(
  theme: const AideaThemeData(density: AideaDensity.pointer).toMaterialTheme(),
  home: Scaffold(
    body: SingleChildScrollView(child: SizedBox(width: 390, child: child)),
  ),
);

const hosted = AideaModelOption(
  'same',
  'Shared',
  AideaProvider.claude,
  tag: '均衡',
  contextWindow: '200K',
  isDefault: true,
  vision: true,
  levels: [AideaReasoning.off, AideaReasoning.low, AideaReasoning.medium, AideaReasoning.high],
);
const byok = AideaModelOption(
  'same',
  'Shared',
  AideaProvider.claude,
  byok: true,
  tools: false,
  levels: [AideaReasoning.always],
);

void main() {
  testWidgets('picker keeps static and adjustable segments aligned without selecting a placeholder', (
    t,
  ) async {
    const empty = AideaModelOption('', '选择模型', AideaProvider.custom);
    const plain = AideaModelOption('k2', 'Kimi K2', AideaProvider.kimi);
    Size? size;
    for (final model in [empty, plain, byok, hosted]) {
      await t.pumpWidget(
        _host(
          AideaModelPicker(
            model: model,
            models: const [plain, hosted, byok],
            onChanged: (_) => fail('unexpected change'),
          ),
        ),
      );
      await t.tap(find.byType(AideaModelPickerPill));
      await t.pumpAndSettle();
      final segment = find.byWidgetPredicate((w) => w is AideaSegmentedControl);
      final control = t.widget<AideaSegmentedControl>(segment);
      expect(control.expanded, isTrue);
      expect(control.style, AideaSegmentStyle.flat);
      if (model == hosted) {
        expect(t.widget<AideaSegmentedControl<AideaReasoning>>(segment).onChanged, isNotNull);
      } else {
        expect(t.widget<AideaSegmentedControl<int>>(segment).onChanged, isNull);
      }
      size ??= t.getSize(segment);
      expect(t.getSize(segment), size);
      expect(find.byIcon(LucideIcons.gauge), findsOneWidget);
      if (model == empty) {
        expect(find.text('请先选择模型'), findsOneWidget);
        expect(find.byIcon(LucideIcons.check), findsNothing);
        final marks = find.descendant(
          of: find.byType(AideaPopover),
          matching: find.byType(AideaProviderMark),
        );
        final heights = <double>{};
        for (final mark in marks.evaluate()) {
          final row = find
              .ancestor(of: find.byElementPredicate((e) => e == mark), matching: find.byType(Container))
              .first;
          heights.add(t.getSize(row).height);
          expect((t.widget<Container>(row).decoration! as BoxDecoration).color, isNull);
        }
        expect(heights, hasLength(1));
      }
      if (model != hosted) {
        await t.tap(
          find.text(
            model == empty
                ? '未选择模型'
                : model == plain
                ? '不支持'
                : '始终开启',
          ),
          warnIfMissed: false,
        );
      }
      await t.tapAt(const Offset(799, 599));
      await t.pumpAndSettle();
    }
  });

  test('prototype weights preserve exact levels and stable ties', () {
    const auto = AideaModelOption(
      'auto',
      'auto',
      AideaProvider.doubao,
      levels: [AideaReasoning.off, AideaReasoning.auto, AideaReasoning.enabled],
    );
    const binary = AideaModelOption(
      'v3',
      'V3',
      AideaProvider.deepSeek,
      levels: [AideaReasoning.off, AideaReasoning.enabled],
    );
    expect(hosted.nearest(AideaReasoning.always), AideaReasoning.medium);
    expect(hosted.nearest(null), AideaReasoning.medium);
    expect(hosted.nearest(AideaReasoning.enabled), AideaReasoning.medium);
    expect(hosted.nearest(AideaReasoning.auto), AideaReasoning.low);
    expect(auto.nearest(AideaReasoning.low), AideaReasoning.auto);
    expect(binary.nearest(AideaReasoning.high), AideaReasoning.enabled);
    expect(auto.nearest(AideaReasoning.auto), AideaReasoning.auto);
  });
  for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.numpadEnter, null]) {
    testWidgets('empty search keeps BYOK on ${key?.keyLabel ?? "Done"} without a selection write', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(
          AideaModelPicker(
            model: byok,
            models: const [byok, hosted],
            onChanged: (_) => fail('empty confirmation must not change the billing channel'),
          ),
        ),
      );
      await tester.tap(find.byType(AideaModelPickerPill));
      await tester.pumpAndSettle();
      expect(
        tester.getCenter(find.byIcon(LucideIcons.check)).dy,
        greaterThan(tester.getCenter(find.text('自有 Key · BYOK')).dy),
      );
      if (key == null) {
        await tester.testTextInput.receiveAction(TextInputAction.done);
      } else {
        await tester.sendKeyEvent(key);
      }
      await tester.pumpAndSettle();
      expect(find.byType(AideaPopover), findsNothing);
    });
  }
  testWidgets('arrows start at the exact channel, vendor, provider and model after clearing search', (
    tester,
  ) async {
    const otherVendor = AideaModelOption('same', 'Shared', AideaProvider.claude, byok: true, vendor: 'Other');
    const otherProvider = AideaModelOption(
      'same',
      'Shared',
      AideaProvider.gpt,
      byok: true,
      vendor: 'Anthropic',
    );
    const otherId = AideaModelOption('next', 'Next', AideaProvider.claude, byok: true, vendor: 'Anthropic');
    const current = AideaModelOption('same', 'Shared', AideaProvider.claude, byok: true, vendor: 'Anthropic');
    final choices = <AideaModelSelection>[];
    await tester.pumpWidget(
      _host(
        AideaModelPicker(
          model: current,
          models: const [otherVendor, otherProvider, current, otherId, hosted],
          onChanged: choices.add,
        ),
      ),
    );
    final pill = find.byType(AideaModelPickerPill);
    await tester.tap(pill);
    await tester.pumpAndSettle();
    expect(find.byIcon(LucideIcons.check), findsOneWidget);
    await tester.enterText(find.byType(EditableText), 'next');
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), '');
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
    await tester.pumpAndSettle();
    expect(choices.single.model, same(otherId));
    await tester.tap(pill);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(choices.last.model, same(otherProvider));
  });
  for (final customFirst in [true, false]) {
    testWidgets('keyboard follows visible billing order, BYOK first = $customFirst', (tester) async {
      final choices = <AideaModelSelection>[];
      await tester.pumpWidget(
        _host(
          AideaModelPicker(
            model: byok,
            models: customFirst ? [byok, hosted] : [hosted, byok],
            level: AideaReasoning.always,
            onChanged: choices.add,
          ),
        ),
      );
      Future<void> open() async {
        await tester.tap(find.byType(AideaModelPickerPill));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(EditableText), 'shared');
        await tester.pumpAndSettle();
      }

      await open();
      expect(
        tester.getTopLeft(find.text('AIdea · 智慧果')).dy,
        lessThan(tester.getTopLeft(find.text('自有 Key · BYOK')).dy),
      );
      expect(find.text('默认'), findsOneWidget);
      expect(find.text('均衡 · 200K · 看图 · 可调思考'), findsOneWidget);
      expect(find.text('始终思考 · 无工具'), findsOneWidget);
      expect(find.text('2 个可用'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(choices.single.model, same(hosted));
      expect(choices.single.level, AideaReasoning.medium);
      expect(find.byType(AideaPopover), findsNothing);
      await open();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(choices.last.model, same(byok));
      expect(choices.length, 2);
    });
  }
  testWidgets('no results do not submit and manage dismisses menu', (tester) async {
    var managed = false;
    await tester.pumpWidget(
      _host(
        AideaModelPicker(
          model: hosted,
          models: const [hosted],
          onChanged: (_) => fail('unexpected selection'),
          onManage: () => managed = true,
        ),
      ),
    );
    await tester.tap(find.byType(AideaModelPickerPill));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), 'missing');
    await tester.pumpAndSettle();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('没有匹配的模型'), findsOneWidget);
    await tester.tap(find.text('管理模型与服务商'));
    await tester.pumpAndSettle();
    expect(managed, isTrue);
    expect(find.byType(AideaPopover), findsNothing);
  });
  testWidgets('controlled auth waits for account discovery, protects resend and submits code with Enter', (
    tester,
  ) async {
    final submissions = <AideaAuthInput>[];
    final events = <String>[];
    Future<void> show(AideaAuthMode mode, {bool busy = false, String? error}) => tester.pumpWidget(
      _host(
        AideaAuthCard(
          mode: mode,
          busy: busy,
          error: error,
          onModeChanged: (m) => events.add(m.name),
          onSubmit: submissions.add,
          onSendCode: (_, _) => events.add('sent'),
          onTerms: () => events.add('terms'),
          onPrivacy: () => events.add('privacy'),
          onApple: () {},
          onWechat: () {},
        ),
      ),
    );
    await show(AideaAuthMode.account);
    await tester.tap(find.text('用户协议'));
    await tester.tap(find.text('隐私政策'));
    expect(events, ['terms', 'privacy']);
    await tester.tap(find.byType(AideaCheckbox));
    await tester.enterText(find.byType(EditableText), 'demo@example.org');
    await tester.pump();
    await tester.tap(find.text('继续'));
    await tester.tap(find.text('继续'));
    expect(submissions, hasLength(1));
    await show(AideaAuthMode.account, busy: true);
    expect(find.text('获取验证码'), findsNothing);
    await show(AideaAuthMode.account, error: '查询失败');
    expect(find.text('查询失败'), findsOneWidget);
    await show(AideaAuthMode.verify);
    expect(find.text('demo@example.org'), findsOneWidget);
    await tester.tap(find.text('获取验证码'));
    await tester.tap(find.text('获取验证码'));
    await tester.pump();
    expect(events.where((s) => s == 'sent'), hasLength(1));
    expect(find.text('60 秒后重发'), findsOneWidget);
    await tester.pump(const Duration(seconds: 59));
    expect(find.text('1 秒后重发'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('获取验证码'));
    expect(events.where((s) => s == 'sent'), hasLength(2));
    await tester.enterText(find.byType(EditableText), '123456');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(submissions.last.code, '123456');
    expect(submissions.last.mode, AideaAuthMode.verify);
    await tester.tap(find.text('更换'));
    expect(events.last, 'account');
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('remove has a separate tab stop and sits at upper right', (tester) async {
    var previewed = false, removed = false;
    await tester.pumpWidget(
      _host(
        AideaAttachmentBar([
          AideaAttachmentChip(
            'route.dart',
            onPreview: () => previewed = true,
            onRemove: () => removed = true,
          ),
        ]),
      ),
    );
    final chip = tester.getRect(find.byType(AideaAttachmentChip));
    final icon = tester.getCenter(find.byIcon(LucideIcons.x));
    expect(icon.dx, chip.right - 12);
    expect(icon.dy, chip.top + 12);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(removed, isTrue);
    expect(previewed, isFalse);
  });
  testWidgets('gallery removes only the requested attachment', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1240, 820));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      const MaterialApp(home: AideaDesignGallery(initialComponent: 'AideaAttachmentBar')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('移除 行程.pdf'));
    await tester.pumpAndSettle();
    expect(find.text('行程.pdf'), findsNothing);
    expect(find.text('route.dart'), findsOneWidget);
  });
}
