import 'package:aidea_design/aidea_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host(
  Widget child, {
  AideaDensity density = AideaDensity.touch,
  Brightness brightness = Brightness.light,
  EdgeInsets padding = EdgeInsets.zero,
  TextScaler? textScaler,
}) => MaterialApp(
  theme: AideaThemeData(density: density, brightness: brightness).toMaterialTheme(),
  builder: (context, app) => MediaQuery(
    data: MediaQuery.of(context).copyWith(padding: padding, viewPadding: padding, textScaler: textScaler),
    child: app!,
  ),
  home: Scaffold(body: Center(child: child)),
);

void _viewport(WidgetTester tester, double width) {
  addTearDown(tester.view.reset);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 852);
}

Finder _actionFor(IconData icon) =>
    find.ancestor(of: find.byIcon(icon), matching: find.byType(GestureDetector)).first;

void main() {
  testWidgets('removing an attachment by name keeps the draft while sending is blocked', (tester) async {
    _viewport(tester, 820);
    const photos = ['IMG_0001.jpeg', 'IMG_0002.jpeg', 'IMG_0003.jpeg'];
    var files = photos;
    final sent = <String>[];
    await tester.pumpWidget(
      _host(
        StatefulBuilder(
          builder: (context, update) => SizedBox(
            width: 700,
            child: AideaComposer(
              onSend: sent.add,
              sendEnabled: false,
              attachments: files,
              onRemove: (file) => update(() => files = [...files]..remove(file)),
            ),
          ),
        ),
        textScaler: const TextScaler.linear(3.12),
      ),
    );
    await tester.enterText(find.byType(EditableText), 'Draft');
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('发送'), warnIfMissed: false);
    expect(sent, isEmpty);

    await tester.tap(find.byTooltip('附件 · 3'));
    await tester.pumpAndSettle();
    final sheet = find.byType(AideaSheet);
    for (final file in photos) {
      expect(find.descendant(of: sheet, matching: find.text(file)), findsOneWidget);
    }
    await tester.tap(find.byTooltip('移除 IMG_0002.jpeg'));
    await tester.pumpAndSettle();
    expect(find.descendant(of: sheet, matching: find.text('IMG_0002.jpeg')), findsNothing);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('附件 · 2'), findsOneWidget);
    expect(find.text('Draft'), findsOneWidget);
  });

  testWidgets('tapping the model pill opens the picker once', (tester) async {
    var opened = 0;
    await tester.pumpWidget(
      _host(
        AideaModelPickerPill(provider: AideaProvider.custom, model: 'mock-chat', onPressed: () => opened++),
      ),
    );
    await tester.tap(find.byType(AideaModelPickerPill));
    expect(opened, 1);
  });

  testWidgets('the decorative app mark adds no duplicate accessibility label', (tester) async {
    await tester.pumpWidget(_host(const AideaAppIcon(size: 56)));
    final image = find.descendant(of: find.byType(AideaAppIcon), matching: find.byType(Image));
    expect(tester.widget<Image>(image).excludeFromSemantics, isTrue);
  });

  testWidgets('tools panel rows toggle their tool and dispatch the settings callback', (tester) async {
    _viewport(tester, 390);
    final enabled = {'search': true, 'calendar': false};
    final changes = <(String, bool)>[];
    var settings = 0;
    await tester.pumpWidget(
      _host(
        StatefulBuilder(
          builder: (context, setState) => AideaToolsPanel(
            tools: [
              AideaToolOption(
                'search',
                '网页搜索',
                description: '查找资料',
                icon: LucideIcons.search,
                enabled: enabled['search']!,
              ),
              AideaToolOption(
                'calendar',
                '日历',
                description: '创建日程',
                icon: LucideIcons.calendar,
                enabled: enabled['calendar']!,
                confirms: true,
              ),
            ],
            onChanged: (tool, value) {
              changes.add((tool.id, value));
              setState(() => enabled[tool.id] = value);
            },
            onSettings: () => settings++,
          ),
        ),
      ),
    );
    expect(tester.widgetList<AideaSwitch>(find.byType(AideaSwitch)).map((w) => w.value), [true, false]);
    expect(find.text('需确认'), findsOneWidget);
    await tester.tap(find.text('网页搜索'));
    await tester.pumpAndSettle();
    expect(tester.widget<AideaSwitch>(find.byType(AideaSwitch).first).value, isFalse);
    // The visual switch is ignored; its enclosing row must still handle this tap.
    await tester.tapAt(tester.getCenter(find.byType(AideaSwitch).last));
    await tester.pumpAndSettle();
    expect(tester.widget<AideaSwitch>(find.byType(AideaSwitch).last).value, isTrue);
    await tester.tap(find.text('工具与审批设置'));
    await tester.pumpAndSettle();
    expect(changes, [('search', false), ('calendar', true)]);
    expect(settings, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('HUD maybeOf returns null without an overlay ancestor', (tester) async {
    AideaHudController? found = AideaHudController();
    final sentinel = found;
    addTearDown(sentinel.dispose);
    await tester.pumpWidget(
      _host(
        Builder(
          builder: (context) {
            found = AideaHudOverlay.maybeOf(context);
            return const SizedBox();
          },
        ),
      ),
    );
    expect(found, isNull);
    expect(tester.takeException(), isNull);
  });

  for (final top in [0.0, 59.0]) {
    testWidgets('HUD lookup and dismissal at inset $top', (tester) async {
      _viewport(tester, 390);
      final controller = AideaHudController();
      addTearDown(controller.dispose);
      AideaHudController? found;
      await tester.pumpWidget(
        _host(
          AideaHudOverlay(
            controller: controller,
            child: Builder(
              builder: (context) {
                found = AideaHudOverlay.maybeOf(context);
                expect(AideaHudOverlay.of(context), same(controller));
                return const SizedBox.expand();
              },
            ),
          ),
          padding: EdgeInsets.only(top: top, bottom: 34),
        ),
      );
      expect(found, same(controller));
      controller.show('已保存');
      await tester.pumpAndSettle();
      expect(find.text('已保存'), findsOneWidget);
      expect(tester.takeException(), isNull);
      controller.dismiss();
      await tester.pumpAndSettle();
      expect(find.byType(AideaHud), findsNothing);
    });
  }

  for (final width in [390.0, 600.0]) {
    testWidgets('phone starters dispatch the chosen prompt at width $width', (tester) async {
      _viewport(tester, width);
      final prompts = <String>[];
      await tester.pumpWidget(
        _host(
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: AideaEmptyState(
              starters: const [
                AideaStarter('计划旅行', icon: LucideIcons.mapPin, prompt: '安排京都行程'),
                AideaStarter('写一份周报', icon: LucideIcons.fileText),
                AideaStarter('查找资料', icon: LucideIcons.search),
              ],
              onPrompt: prompts.add,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final cards = find.byType(AideaCard);
      expect(cards, findsNWidgets(3));
      for (var i = 0; i < 3; i++) {
        final card = cards.at(i);
        await tester.tap(card);
        await tester.pumpAndSettle();
      }
      expect(prompts, ['安排京都行程', '写一份周报', '查找资料']);
      expect(tester.takeException(), isNull);
    });
  }

  for (final width in [320.0, 390.0]) {
    for (final count in [5, 123]) {
      testWidgets('phone tool count and composer actions for $count tools at width $width', (tester) async {
        _viewport(tester, width);
        final calls = <String>[];
        await tester.pumpWidget(
          _host(
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: AideaComposer(
                onSend: (_) {},
                tools: true,
                toolCount: count,
                thinking: true,
                thinkingLevel: '高',
                onTools: (value) => calls.add('tools:$value'),
                onThinking: (value) => calls.add('thinking:$value'),
                onAttach: () => calls.add('attach'),
                onVoice: () => calls.add('voice'),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final tools = _actionFor(LucideIcons.wrench);
        final thinking = _actionFor(LucideIcons.gauge);
        expect(
          find.descendant(of: tools, matching: find.text(count > 99 ? '99+' : '$count')),
          findsOneWidget,
        );
        if (width == 320) {
          expect(find.byTooltip('思考 · 高'), findsOneWidget);
          expect(find.text('思考 · 高'), findsNothing);
        } else if (count == 5) {
          expect(find.text('思考 · 高'), findsOneWidget);
        }
        final attach = find.byTooltip('添加附件');
        final voice = find.byTooltip('语音输入');
        for (final action in [attach, tools, thinking, voice, _actionFor(LucideIcons.arrowUp)]) {
          expect(action.hitTestable(), findsOneWidget);
        }
        for (final action in [attach, tools, thinking, voice]) {
          await tester.tap(action);
          await tester.pumpAndSettle();
        }
        expect(calls, ['attach', 'tools:false', 'thinking:false', 'voice']);
        expect(tester.takeException(), isNull);
      });
    }
  }

  for (final width in [320.0, 393.0]) {
    for (final mode in [AideaAuthMode.account, AideaAuthMode.signup, AideaAuthMode.reset]) {
      testWidgets('phone auth $mode exposes the expected navigation at $width', (tester) async {
        _viewport(tester, width);
        tester.view.physicalSize = Size(width, 1000);
        final brightness = width == 320 ? Brightness.dark : Brightness.light;
        await tester.pumpWidget(
          _host(
            SingleChildScrollView(
              child: AideaAuthCard(
                initialMode: mode,
                phoneMinHeight: 1000,
                socialUnavailable: true,
                onSubmit: (_) {},
                onSendCode: (_, _) {},
              ),
            ),
            brightness: brightness,
            padding: const EdgeInsets.only(top: 59, bottom: 34),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('演示环境'), findsNothing);
        if (mode != AideaAuthMode.account) {
          expect(find.byTooltip('返回'), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
      }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
    }
  }
  testWidgets('phone signup scrolls the submit action above the keyboard', (tester) async {
    _viewport(tester, 393);
    tester.view.viewInsets = const FakeViewPadding(bottom: 420);
    await tester.pumpWidget(
      _host(
        Builder(
          builder: (context) => Padding(
            padding: MediaQuery.viewInsetsOf(context),
            child: SingleChildScrollView(
              child: AideaAuthCard(
                initialMode: AideaAuthMode.signup,
                phoneMinHeight: 432,
                onSubmit: (_) {},
                onSendCode: (_, _) {},
              ),
            ),
          ),
        ),
        padding: const EdgeInsets.only(top: 59, bottom: 34),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.widgetWithText(AideaButton, '创建账号'));
    await tester.pumpAndSettle();
    final submit = tester.getRect(find.widgetWithText(AideaButton, '创建账号'));
    expect(submit.bottom, lessThanOrEqualTo(tester.view.physicalSize.height - tester.view.viewInsets.bottom));
    expect(submit.top, greaterThanOrEqualTo(0));
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
