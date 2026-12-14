import 'package:aidea_design/aidea_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Widget host(Widget child, {bool touch = false}) => MaterialApp(
  theme: AideaThemeData(density: touch ? AideaDensity.touch : AideaDensity.pointer).toMaterialTheme(),
  home: Scaffold(
    body: SingleChildScrollView(child: SizedBox(width: 380, child: child)),
  ),
);

void main() {
  testWidgets('live deltas stay open until completion, then disclose on demand', (tester) async {
    Future<void> show(String s, bool live) =>
        tester.pumpWidget(host(AideaThinkingBlock(s, live: live, elapsed: const Duration(seconds: 4))));
    await show('一步', true);
    await tester.pump(const Duration(milliseconds: 200));
    await show('一步两步', true);
    expect(find.text('一步两步'), findsOneWidget);
    await show('完成', false);
    expect(find.text('完成'), findsNothing);
    expect(
      find.descendant(of: find.byType(AideaThinkingBlock), matching: find.byType(AideaGlassSurface)),
      findsNothing,
    );
    await tester.tap(find.text('已思考 4 秒'));
    await tester.pumpAndSettle();
    expect(find.text('完成'), findsOneWidget);
  });
  testWidgets('GFM selection, links, lists, wide table and unfinished fence', (tester) async {
    String? url, copy;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copy = call.arguments['text'];
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    const source =
        '## Title\n\n> **bold** *italic* `inline` [link](https://example.org)\n\n1. One\n2. Two\n\n- A\n- B\n\n---\n\nA | B\n--- | ---\nvery-long-value-with-no-spaces-at-all | wide\n\n```dart\nfinal x = 2;';
    Future<void> render(String s) => tester.pumpWidget(host(AideaMarkdownBody(s, onLink: (v) => url = v)));
    await render(source);
    expect(find.byType(SelectionArea), findsOneWidget);
    expect(find.byType(Table), findsOneWidget);
    await tester.tap(find.text('link'));
    expect(url, 'https://example.org');
    await render('$source\n```');
    await tester.ensureVisible(find.text('复制'));
    await tester.tap(find.text('复制'));
    await tester.pumpAndSettle();
    expect(copy, 'final x = 2;');
    expect(find.text('已复制'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('复制'), findsOneWidget);
  });
  testWidgets('touch actions, preview and removal are independent', (tester) async {
    final calls = <int>[];
    await tester.pumpWidget(
      host(
        AideaMessageActions(
          actions: {AideaMessageAction.edit: () => calls.add(3)},
          child: AideaAttachmentBar([
            AideaAttachmentChip(
              'route.dart',
              detail: '12 KB',
              onPreview: () => calls.add(1),
              onRemove: () => calls.add(2),
            ),
            const AideaAttachmentChip('plan.pdf'),
          ]),
        ),
        touch: true,
      ),
    );
    await tester.tap(find.text('route.dart'));
    await tester.tap(find.byIcon(LucideIcons.x));
    await tester.tap(find.byIcon(LucideIcons.pencil));
    expect(calls, [1, 2, 3]);
  });
  testWidgets('provider key is obscured, MCP tools expand and toggle', (tester) async {
    var tested = 0, enabled = true;
    await tester.pumpWidget(
      host(
        Column(
          children: [
            AideaProviderCard(
              provider: AideaProvider.gpt,
              status: AideaConnection.failed,
              onChanged: (_) {},
              onTest: () => tested++,
            ),
            AideaCapabilityCard(
              'calendar',
              tags: const ['HTTP'],
              enabled: true,
              onChanged: (v) => enabled = v,
              tools: const ['list_events'],
              status: AideaConnection.connected,
              onTest: () => tested++,
            ),
          ],
        ),
      ),
    );
    expect(tester.widget<EditableText>(find.byType(EditableText)).obscureText, isTrue);
    await tester.tap(find.text('测试连接').first);
    await tester.tap(find.text('测试连接').last);
    await tester.tap(find.text('1 个工具'));
    await tester.pump();
    expect(find.text('list_events'), findsOneWidget);
    await tester.tap(find.byType(AideaSwitch));
    expect(enabled, isFalse);
    expect(tested, 2);
  });
  testWidgets('model search, nearest effort, fixed and unsupported choices', (tester) async {
    const models = [
      AideaModelOption(
        'a',
        'Claude',
        AideaProvider.claude,
        levels: [AideaReasoning.off, AideaReasoning.medium, AideaReasoning.high],
      ),
      AideaModelOption('b', 'R1', AideaProvider.deepSeek, byok: true, levels: [AideaReasoning.always]),
      AideaModelOption('c', 'K2', AideaProvider.kimi),
    ];
    AideaModelSelection? selected;
    expect(models.first.nearest(AideaReasoning.low), AideaReasoning.off);
    await tester.pumpWidget(
      host(AideaModelPicker(models: models, model: models.first, onChanged: (v) => selected = v)),
    );
    await tester.tap(find.byType(AideaModelPickerPill));
    await tester.pumpAndSettle();
    final mark = find
        .descendant(of: find.byType(AideaPopover), matching: find.byType(AideaProviderMark))
        .first;
    expect(tester.getSize(mark), const Size.square(28));
    final name = find.descendant(of: find.byType(AideaPopover), matching: find.text('Claude')).last;
    expect(tester.getTopLeft(name).dx - tester.getTopRight(mark).dx, 10);
    final row = tester.widget<Container>(find.ancestor(of: mark, matching: find.byType(Container)).first);
    final style = row.decoration! as BoxDecoration;
    expect(style.borderRadius, BorderRadius.circular(12));
    expect(style.color, tester.element(mark).colors.glassLens);
    await tester.tap(find.text('高').first);
    await tester.pumpAndSettle();
    expect(selected!.level, AideaReasoning.high);
    await tester.tap(find.text('R1'));
    await tester.pumpAndSettle();
    expect(selected!.level, AideaReasoning.always);
    expect(find.byType(AideaPopover), findsNothing);
    await tester.tap(find.byType(AideaModelPickerPill));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), 'K2');
    await tester.pump();
    expect(find.text('自有 Key · BYOK'), findsNothing);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(selected!.model.id, 'c');
    expect(selected!.level, isNull);
    // A stale off slot on an unsupported model is not an explicit choice.
    await tester.pumpWidget(
      host(
        AideaModelPicker(
          models: models,
          model: models.last,
          level: AideaReasoning.off,
          onChanged: (v) => selected = v,
        ),
      ),
    );
    await tester.tap(find.byType(AideaModelPickerPill));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Claude').last);
    await tester.pumpAndSettle();
    expect(selected!.level, AideaReasoning.medium);
  });
  testWidgets('account validation, consent, social buttons and password login', (tester) async {
    AideaAuthInput? sent;
    int social = 0;
    await tester.pumpWidget(
      host(
        AideaAuthCard(
          onSubmit: (v) => sent = v,
          onSendCode: (_, _) {},
          onApple: () => social++,
          onWechat: () => social++,
        ),
      ),
    );
    await tester.tap(find.text('继续'));
    await tester.pump();
    expect(find.textContaining('11 位'), findsOneWidget);
    await tester.enterText(find.byType(EditableText), 'demo@example.org');
    await tester.tap(find.text('继续'));
    await tester.pump();
    expect(sent, isNull);
    await tester.tap(find.byType(AideaCheckbox));
    await tester.pump();
    await tester.tap(find.byIcon(LucideIcons.apple));
    await tester.tap(find.byIcon(LucideIcons.messagesSquare));
    expect(social, 2);
    await tester.tap(find.text('继续'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('密码登录').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), 'sample');
    await tester.tap(find.text('登录'));
    await tester.pump();
    expect(sent!.password, 'sample');
    expect(sent!.code, isEmpty);
  });
  for (final mode in [AideaAuthMode.signup, AideaAuthMode.reset]) {
    testWidgets('phone code and password policy $mode', (tester) async {
      AideaAuthInput? sent;
      String? account;
      await tester.pumpWidget(
        host(
          AideaAuthCard(
            initialMode: mode,
            onSubmit: (v) => sent = v,
            onSendCode: (a, _) => account = a,
            onApple: () {},
            onWechat: () {},
          ),
        ),
      );
      if (mode == AideaAuthMode.signup) {
        await tester.tap(find.byType(AideaCheckbox));
        await tester.pump();
      }
      final fields = find.byType(EditableText);
      await tester.enterText(fields.first, '13800138000');
      await tester.tap(find.text('获取验证码'));
      expect(account, '13800138000');
      await tester.enterText(fields.at(1), '123456');
      await tester.enterText(fields.at(2), 'short');
      final submit = find.text(mode == AideaAuthMode.signup ? '创建账号' : '重置密码').last;
      await tester.tap(submit);
      await tester.pump();
      expect(sent, isNull);
      await tester.enterText(fields.at(2), 'sample123');
      await tester.tap(submit);
      expect(sent!.mode, mode);
      expect(sent!.code, '123456');
    });
  }
}
