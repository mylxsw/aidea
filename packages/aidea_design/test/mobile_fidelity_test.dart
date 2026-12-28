import 'package:aidea_design/aidea_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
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
  const photos = ['IMG_0001.jpeg', 'IMG_0002.jpeg', 'IMG_0003.jpeg'];

  Widget composer(
    List<String> files, {
    required double scale,
    AideaDensity density = AideaDensity.touch,
    bool sendEnabled = true,
    ValueChanged<String>? onSend,
  }) => _host(
    StatefulBuilder(
      builder: (context, update) => SizedBox(
        width: 700,
        child: AideaComposer(
          onSend: onSend ?? (_) {},
          sendEnabled: sendEnabled,
          attachments: files,
          onRemove: (file) => update(() => files = [...files]..remove(file)),
        ),
      ),
    ),
    density: density,
    textScaler: TextScaler.linear(scale),
  );

  Finder card(String file) =>
      find.descendant(of: find.byType(AideaComposer), matching: find.byKey(ValueKey(file)));

  testWidgets('enlarged text lists attachments whose cards would hide their names', (tester) async {
    _viewport(tester, 820);
    final sent = <String>[];
    // A paused approval keeps the draft editable while sending stays blocked.
    await tester.pumpWidget(composer(photos, scale: 3.12, sendEnabled: false, onSend: sent.add));
    for (final file in photos) {
      expect(card(file), findsNothing);
    }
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

  for (final (reason, files, scale, density) in [
    ('the names still fit', ['a.txt'], 1.2, AideaDensity.touch),
    ('the text is not enlarged', ['A very long attachment name.pdf'], 1.0, AideaDensity.touch),
    ('the window is pointer driven', photos, 3.12, AideaDensity.pointer),
  ]) {
    testWidgets('attachment cards stay while $reason', (tester) async {
      _viewport(tester, 820);
      await tester.pumpWidget(composer(files, scale: scale, density: density));
      for (final file in files) {
        expect(card(file), findsOneWidget);
      }
      expect(find.byTooltip('附件 · ${files.length}'), findsNothing);
    });
  }

  for (final scale in [1.0, 3.12]) {
    testWidgets('model pill keeps its whole line inside the capsule at ${scale}x', (tester) async {
      _viewport(tester, 820);
      var opened = 0;
      await tester.pumpWidget(
        _host(
          AideaModelPickerPill(provider: AideaProvider.custom, model: 'mock-chat', onPressed: () => opened++),
          textScaler: TextScaler.linear(scale),
        ),
      );
      final pill = find.byType(AideaModelPickerPill);
      final label = tester.renderObject<RenderParagraph>(
        find.descendant(of: find.text('mock-chat'), matching: find.byType(RichText)),
      );
      expect(label.size.height, greaterThanOrEqualTo(label.getMaxIntrinsicHeight(double.infinity)));
      if (scale == 1.0) expect(label.textScaler.scale(16), 16);
      await tester.tap(pill);
      expect(opened, 1);
    });
  }

  for (final brightness in Brightness.values) {
    for (final hero in [false, true]) {
      testWidgets('app icon uses the shared asset, 23% corners and $brightness hero=$hero shadows', (
        tester,
      ) async {
        final size = hero ? 80.0 : 56.0;
        await tester.pumpWidget(
          _host(
            AideaAppIcon(size: size, hero: hero),
            brightness: brightness,
          ),
        );
        await tester.pumpAndSettle();

        final icon = find.byType(AideaAppIcon);
        final image = tester.widget<Image>(find.descendant(of: icon, matching: find.byType(Image)));
        final asset = image.image as AssetImage;
        expect(asset.assetName, 'assets/aidea.webp');
        expect(asset.package, 'aidea_design');
        expect(asset.keyName, 'packages/aidea_design/assets/aidea.webp');
        expect(image.width, size);
        expect(image.height, size);
        expect(image.excludeFromSemantics, isTrue);
        await tester.runAsync(() => precacheImage(image.image, tester.element(icon)));
        await tester.pumpAndSettle();
        expect(
          tester.widget<RawImage>(find.descendant(of: icon, matching: find.byType(RawImage))).image,
          isNotNull,
        );
        expect(tester.getSize(icon), Size.square(size));
        expect(
          tester.widget<ClipRRect>(find.descendant(of: icon, matching: find.byType(ClipRRect))).borderRadius,
          BorderRadius.circular(size * .23),
        );
        final decoration =
            tester
                    .widget<DecoratedBox>(find.descendant(of: icon, matching: find.byType(DecoratedBox)))
                    .decoration
                as BoxDecoration;
        expect(decoration.borderRadius, BorderRadius.circular(size * .23));
        expect(
          decoration.boxShadow,
          brightness == Brightness.dark
              ? const [BoxShadow(offset: Offset(0, 4), blurRadius: 12, color: Color.fromRGBO(0, 0, 0, .4))]
              : hero
              ? const [
                  BoxShadow(offset: Offset(0, 12), blurRadius: 24, color: Color.fromRGBO(200, 80, 40, .25)),
                ]
              : const [
                  BoxShadow(blurRadius: .5, color: Color.fromRGBO(0, 0, 0, .28)),
                  BoxShadow(offset: Offset(0, 3), blurRadius: 8, color: Color.fromRGBO(60, 40, 20, .10)),
                ],
        );
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('card radius 16 overrides the touch default on its fill, rim and clip', (tester) async {
    const standard = Key('standard');
    const override = Key('override');
    await tester.pumpWidget(
      _host(
        const SizedBox(
          width: 240,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AideaCard(key: standard, child: Text('default')),
              AideaCard(key: override, radius: 16, child: Text('starter')),
            ],
          ),
        ),
      ),
    );
    for (final (key, radius) in [(standard, 22.0), (override, 16.0)]) {
      final card = find.byKey(key);
      final decorations = tester.widgetList<DecoratedBox>(
        find.descendant(of: card, matching: find.byType(DecoratedBox)),
      );
      expect(decorations, hasLength(2));
      for (final box in decorations) {
        expect((box.decoration as BoxDecoration).borderRadius, BorderRadius.circular(radius));
      }
      expect(
        tester.widget<ClipRRect>(find.descendant(of: card, matching: find.byType(ClipRRect))).borderRadius,
        BorderRadius.circular(radius),
      );
    }
  });

  for (final density in [AideaDensity.touch, AideaDensity.pointer]) {
    for (final brightness in Brightness.values) {
      testWidgets('text field keeps translucent fill and caption hint size in $density $brightness', (
        tester,
      ) async {
        const translucent = Key('translucent');
        const opaque = Key('opaque');
        await tester.pumpWidget(
          _host(
            const SizedBox(
              width: 300,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AideaTextField(key: translucent, translucent: true, hint: 'search hint'),
                  AideaTextField(key: opaque, hint: 'form hint'),
                ],
              ),
            ),
            density: density,
            brightness: brightness,
          ),
        );
        final colors = AideaThemeData(density: density, brightness: brightness).colors;
        for (final (key, fill) in [
          (translucent, colors.fillSecondary),
          (opaque, Color.alphaBlend(colors.fillSecondary, colors.card)),
        ]) {
          final container = tester.widget<AnimatedContainer>(
            find.descendant(of: find.byKey(key), matching: find.byType(AnimatedContainer)),
          );
          expect((container.decoration as BoxDecoration).color, fill);
        }
        for (final hint in ['search hint', 'form hint']) {
          final style = tester.widget<Text>(find.text(hint)).style!;
          expect(style.fontSize, density == AideaDensity.touch ? 12.5 : 11.5);
          expect(style.color, colors.labelTertiary);
        }
        expect(tester.takeException(), isNull);
      });
    }
  }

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
    testWidgets('HUD lookup returns the ancestor and phone HUD stays at y=110 with inset $top', (
      tester,
    ) async {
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
      final hud = tester.getRect(find.byType(AideaHud));
      expect(hud.top, closeTo(110, .01));
      expect(hud.center.dx, closeTo(195, .01));
      expect(tester.takeException(), isNull);
      controller.dismiss();
      await tester.pumpAndSettle();
      expect(find.byType(AideaHud), findsNothing);
    });
  }

  for (final width in [390.0, 600.0]) {
    testWidgets('phone starters use one column, gap 8 and radius 16 at width $width', (tester) async {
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
      expect(tester.widget<AideaAppIcon>(find.byType(AideaAppIcon)).size, 64);
      final wrap = tester.widget<Wrap>(find.byType(Wrap));
      expect(wrap.spacing, 8);
      expect(wrap.runSpacing, 8);
      final cards = find.byType(AideaCard);
      expect(cards, findsNWidgets(3));
      Rect? previous;
      for (var i = 0; i < 3; i++) {
        final card = cards.at(i);
        final rect = tester.getRect(card);
        expect(rect.left, closeTo(14, .01));
        expect(rect.width, closeTo(width - 28, .01));
        if (previous != null) expect(rect.top - previous.bottom, closeTo(8, .01));
        expect(tester.widget<AideaCard>(card).radius, 16);
        expect(
          tester.widget<ClipRRect>(find.descendant(of: card, matching: find.byType(ClipRRect))).borderRadius,
          BorderRadius.circular(16),
        );
        previous = rect;
        await tester.tap(card);
        await tester.pumpAndSettle();
      }
      expect(prompts, ['安排京都行程', '写一份周报', '查找资料']);
      expect(tester.takeException(), isNull);
    });
  }

  for (final width in [320.0, 390.0]) {
    for (final count in [5, 123]) {
      testWidgets('phone composer fits tools $count, thinking, attach and voice at width $width', (
        tester,
      ) async {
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
        final composer = find.byType(AideaComposer);
        final bounds = tester.getRect(composer);
        expect(bounds.width, closeTo(width - 20, .01));
        expect(find.descendant(of: composer, matching: find.textContaining('工具')), findsNothing);
        final tools = _actionFor(LucideIcons.wrench);
        final thinking = _actionFor(LucideIcons.gauge);
        expect(
          find.descendant(of: tools, matching: find.text(count > 99 ? '99+' : '$count')),
          findsOneWidget,
        );
        expect(find.descendant(of: tools, matching: find.byIcon(LucideIcons.chevronDown)), findsNothing);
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
          final rect = tester.getRect(action);
          expect(rect.left, greaterThanOrEqualTo(bounds.left));
          expect(rect.right, lessThanOrEqualTo(bounds.right));
          expect(rect.top, greaterThanOrEqualTo(bounds.top));
          expect(rect.bottom, lessThanOrEqualTo(bounds.bottom));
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
      testWidgets('phone auth $mode has full-width bottom glass and safe controls at $width', (tester) async {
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
        final surface = find.byKey(const ValueKey('phone-auth-glass-card'));
        final rect = tester.getRect(surface);
        expect(rect.left, 8);
        expect(rect.right, width - 8);
        expect(rect.bottom, closeTo(992, .1));
        final glass = tester.widget<AideaGlassSurface>(surface);
        expect(glass.tier, AideaGlassTier.thick);
        expect(
          glass.radius,
          const BorderRadius.vertical(top: Radius.circular(38), bottom: Radius.circular(46)),
        );
        expect(tester.widget<AideaAppIcon>(find.byType(AideaAppIcon)).size, 92);
        expect(tester.getRect(find.byType(AideaAppIcon)).top, greaterThanOrEqualTo(59));
        expect(find.byKey(const ValueKey('phone-auth-hero')), findsOneWidget);
        expect(find.textContaining('演示环境'), findsNothing);
        for (final field in find.byType(AideaTextField).evaluate()) {
          final bounds = tester.getRect(find.byWidget(field.widget));
          expect(bounds.left, greaterThanOrEqualTo(28));
          expect(bounds.right, lessThanOrEqualTo(width - 28));
          expect(bounds.bottom, lessThan(966));
        }
        if (mode != AideaAuthMode.account) {
          expect(find.byTooltip('返回'), findsOneWidget);
          final code = tester.getRect(find.byKey(const ValueKey('code')));
          final send = tester.getRect(find.widgetWithText(AideaButton, '获取验证码'));
          expect(send.left - code.right, closeTo(8, .1));
          expect(send.width, 118);
          expect(send.center.dy, closeTo(code.center.dy, .1));
        }
        expect(tester.takeException(), isNull);
      }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
    }
  }

  testWidgets('phone signup scrolls the whole hero and card above the keyboard', (tester) async {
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
    expect(submit.bottom, lessThanOrEqualTo(432));
    expect(find.byType(AideaAppIcon), findsOneWidget);
    expect(find.byKey(const ValueKey('phone-auth-glass-card')), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
