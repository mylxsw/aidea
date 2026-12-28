import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/app/bootstrap.dart';
import 'package:askaide/v3/app/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';

const _markPath = 'assets/app-256-transparent.png';
final _caption = find.text('LOADING');

class _LaunchBundle extends CachingAssetBundle {
  final mark = Completer<ByteData>();

  @override
  Future<ByteData> load(String key) =>
      key == _markPath ? mark.future : rootBundle.load(key);
}

Future<void> _waitForArtwork(WidgetTester tester) async {
  for (var step = 0; step < 100 && _caption.evaluate().isEmpty; step++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump();
  }
  expect(_caption, findsOneWidget);
  expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNotNull);
}

class _LaunchTestBinding extends AutomatedTestWidgetsFlutterBinding {
  late Completer<void> rasterized;

  @override
  bool get firstFrameRasterized => rasterized.isCompleted;

  @override
  Future<void> get waitUntilFirstFrameRasterized => rasterized.future;
}

void main() {
  final binding = _LaunchTestBinding();
  final ios = TargetPlatformVariant.only(TargetPlatform.iOS);
  const launchChannel = MethodChannel('cc.aicode.aidea/v3');

  setUp(() {
    binding.rasterized = Completer<void>();
    services = Completer<V3AppServices>().future;
  });
  tearDown(() {
    services = null;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      launchChannel,
      null,
    );
  });

  test('native caption matches the shared contrast and geometry', () async {
    const assets = 'ios/Runner/Assets.xcassets';
    final ink = AideaColors.launchCaptionInk;
    final backing = AideaColors.launchCaptionBacking;
    expect(
      (backing.computeLuminance() + .05) / (ink.computeLuminance() + .05),
      greaterThanOrEqualTo(7),
    );
    final inkCatalog =
        jsonDecode(
              File(
                '$assets/LaunchCaption.colorset/Contents.json',
              ).readAsStringSync(),
            )
            as Map<String, dynamic>;
    final components =
        (inkCatalog['colors'] as List).single['color']['components']
            as Map<String, dynamic>;
    final storyboard = File(
      'ios/Runner/Base.lproj/LaunchScreen.storyboard',
    ).readAsStringSync();
    expect(components['alpha'], '1.000000');
    for (final (channel, expected) in [
      ('red', ink.r),
      ('green', ink.g),
      ('blue', ink.b),
    ]) {
      expect(
        double.parse(components[channel] as String),
        closeTo(expected, .000001),
      );
      expect(storyboard, contains('$channel="${components[channel]}"'));
    }
    expect(
      storyboard,
      contains('pointSize="${AideaLaunchCaption.initialFontSize.toInt()}"'),
    );
    expect(storyboard, contains('image="LaunchCaptionBacking"'));
    for (final (edge, inset) in [
      ('leading', AideaLaunchCaption.padding.left),
      ('trailing', AideaLaunchCaption.padding.right),
      ('top', AideaLaunchCaption.padding.top),
      ('bottom', AideaLaunchCaption.padding.bottom),
    ]) {
      expect(
        storyboard,
        contains('constant="${inset.toInt()}" id="GUL-caption-$edge"'),
      );
    }

    const folder = '$assets/LaunchCaptionBacking.imageset';
    final catalog =
        jsonDecode(File('$folder/Contents.json').readAsStringSync())
            as Map<String, dynamic>;
    final images = catalog['images'] as List;
    expect(images.map((asset) => asset['scale']), ['1x', '2x', '3x']);
    for (final asset in images) {
      final scale = int.parse((asset['scale'] as String).replaceAll('x', ''));
      final codec = await ui.instantiateImageCodec(
        File('$folder/${asset['filename']}').readAsBytesSync(),
      );
      try {
        final png = (await codec.getNextFrame()).image;
        try {
          expect(png.width, 80 * scale);
          expect(png.height, 25 * scale);
          final rgba = (await png.toByteData())!;
          int offset(int x, int y) => (y * png.width + x) * 4;
          int alpha(int x, int y) => rgba.getUint8(offset(x, y) + 3);
          final center = offset(png.width ~/ 2, png.height ~/ 2);
          expect(
            Color.fromARGB(
              rgba.getUint8(center + 3),
              rgba.getUint8(center),
              rgba.getUint8(center + 1),
              rgba.getUint8(center + 2),
            ),
            backing,
          );
          final radius = AideaRadii.subtleBadge.toInt() * scale;
          expect(alpha(0, 0), 0);
          expect(alpha(radius, 0), 255);
          expect(alpha(0, radius), 255);
          expect(alpha(radius ~/ 3, 0), lessThan(64));
        } finally {
          png.dispose();
        }
      } finally {
        codec.dispose();
      }
    }
  });

  testWidgets(
    'first loading frame contains the decoded mark and storyboard type size',
    (tester) async {
      final bundle = _LaunchBundle();
      tester.binding.resetFirstFrameSent();
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        DefaultAssetBundle(bundle: bundle, child: createLaunchApp()),
      );
      expect(_caption, findsNothing);
      expect(tester.binding.sendFramesToEngine, isFalse);
      bundle.mark.complete(
        ByteData.sublistView(File(_markPath).readAsBytesSync()),
      );
      await _waitForArtwork(tester);
      expect(tester.binding.sendFramesToEngine, isTrue);
      expect(tester.getSize(find.byType(RawImage)), const Size.square(128));
      expect(tester.widget<Text>(_caption).style!.fontSize, 14);
      await tester.pumpWidget(const SizedBox());
    },
    variant: ios,
  );

  testWidgets(
    'iOS loading follows system appearance until bootstrap completes',
    (tester) async {
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      await tester.pumpWidget(const AideaApp());
      await _waitForArtwork(tester);

      for (final (brightness, surface) in const [
        (Brightness.light, Color(0xffffffff)),
        (Brightness.dark, Color(0xff1e1e1f)),
        (Brightness.light, Color(0xffffffff)),
      ]) {
        tester.platformDispatcher.platformBrightnessTestValue = brightness;
        await tester.pump();
        expect(
          Theme.of(tester.element(_caption)).scaffoldBackgroundColor,
          surface,
        );
        expect(
          tester.widget<Text>(_caption).style!.color,
          AideaColors.launchCaptionInk,
        );
        final badge = find.byType(AideaLaunchCaption);
        final backing =
            tester
                    .widget<DecoratedBox>(
                      find.descendant(
                        of: badge,
                        matching: find.byType(DecoratedBox),
                      ),
                    )
                    .decoration
                as BoxDecoration;
        expect(backing.color, AideaColors.launchCaptionBacking);
        expect(
          backing.borderRadius,
          BorderRadius.circular(AideaRadii.subtleBadge),
        );
        final material = tester.widget<Material>(
          find.ancestor(of: _caption, matching: find.byType(Material)).first,
        );
        expect(material.color, surface);
        expect(material.animationDuration, Duration.zero);

        expect(
          tester.widget<Image>(find.byType(Image)).image,
          const AssetImage(_markPath),
        );
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
    variant: ios,
  );

  for (final (name, flags) in const [
    ('default', FakeAccessibilityFeatures()),
    ('disableAnimations', FakeAccessibilityFeatures(disableAnimations: true)),
    ('reduceMotion', FakeAccessibilityFeatures(reduceMotion: true)),
  ]) {
    testWidgets('caption handoff respects $name', (tester) async {
      binding.rasterized = Completer<void>();
      binding.resetFirstFrameSent();
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      tester.platformDispatcher.accessibilityFeaturesTestValue = flags;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );

      await tester.pumpWidget(createLaunchApp());
      await _waitForArtwork(tester);
      double size() => tester.widget<Text>(_caption).style!.fontSize!;
      expect(size(), 14);
      binding.rasterized.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 239));
      expect(size(), 14);
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 48));
      if (flags.disableAnimations || flags.reduceMotion) {
        expect(size(), 28);
      } else {
        expect(size(), inExclusiveRange(14, 28));
      }
      await tester.pump(const Duration(milliseconds: 240));
      expect(size(), 28);
      await tester.pumpWidget(const SizedBox());
    }, variant: ios);
  }

  testWidgets('reduceMotion changes while loading stop active size animation', (
    tester,
  ) async {
    final dispatcher = tester.platformDispatcher;
    dispatcher.textScaleFactorTestValue = 2;
    dispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures();
    addTearDown(dispatcher.clearTextScaleFactorTestValue);
    addTearDown(dispatcher.clearAccessibilityFeaturesTestValue);

    await tester.pumpWidget(const AideaApp());
    await _waitForArtwork(tester);
    double size() => tester.widget<Text>(_caption).style!.fontSize!;
    expect(size(), 28);

    dispatcher.textScaleFactorTestValue = 3;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(size(), inExclusiveRange(28, 42));

    dispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      reduceMotion: true,
    );
    await tester.pump();
    expect(size(), 42);

    dispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures();
    await tester.pump();
    dispatcher.textScaleFactorTestValue = 2;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(size(), inExclusiveRange(28, 42));
    await tester.pump(const Duration(milliseconds: 240));
    expect(size(), 28);
    await tester.pumpWidget(const SizedBox());
  }, variant: ios);

  testWidgets(
    'failed launch artwork releases the first frame and can still reach home',
    (tester) async {
      final bundle = _LaunchBundle();
      final ready = Completer<V3AppServices>();
      services = ready.future;
      final fixture = Fixture(mobile: true);
      await tester.runAsync(() => fixture.start(login: false));
      await tester.pumpWidget(
        DefaultAssetBundle(bundle: bundle, child: createLaunchApp()),
      );

      bundle.mark.completeError(StateError('unavailable test artwork'));
      await tester.pump();
      expect(tester.binding.sendFramesToEngine, isTrue);
      expect(find.byType(AideaProgressRing), findsOneWidget);
      expect(_caption, findsNothing);

      ready.complete(fixture.app);
      await tester.pumpAndSettle();
      expect(find.byType(AideaAppShell), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
    variant: ios,
  );

  for (final deadlineExpired in [false, true]) {
    testWidgets(
      'early bootstrap failure waits for native splash with stalled artwork '
      '${deadlineExpired ? 'after' : 'before'} the artwork deadline',
      (tester) async {
        binding.rasterized = Completer<void>();
        binding.resetFirstFrameSent();
        final bundle = _LaunchBundle();
        final ready = Completer<V3AppServices>();
        final native = Completer<bool>();
        var requests = 0;
        binding.defaultBinaryMessenger.setMockMethodCallHandler(launchChannel, (
          call,
        ) {
          expect(call.method, 'waitForLaunchHandoff');
          requests++;
          return native.future;
        });
        services = ready.future;
        await tester.pumpWidget(
          DefaultAssetBundle(bundle: bundle, child: createLaunchApp()),
        );
        if (deadlineExpired) {
          await tester.pump(const Duration(seconds: 1));
        }
        expect(tester.binding.sendFramesToEngine, deadlineExpired);
        expect(find.byType(AideaProgressRing), findsOneWidget);
        ready.completeError(StateError('unavailable test bootstrap'));
        await tester.pump();
        final retry = find.widgetWithText(AideaButton, '重试');
        final error = find.text('AIdea 初始化失败，请重试。');
        expect(retry, findsNothing);
        expect(error, findsNothing);
        expect(requests, 0);

        // The artwork succeeds in neither case. The fallback frame unblocks the
        // renderer, but first rasterization does not mean the splash has faded.
        await tester.pump(const Duration(seconds: 1));
        expect(tester.binding.sendFramesToEngine, isTrue);
        binding.rasterized.complete();
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(requests, 1);
        expect(find.byType(AideaProgressRing), findsOneWidget);
        expect(retry, findsNothing);
        expect(error, findsNothing);

        native.complete(true);
        await tester.pump();
        await tester.pump();
        expect(tester.widget<AideaButton>(retry).onPressed, isNotNull);
        expect(error, findsOneWidget);
        expect(_caption, findsNothing);
        expect(find.byType(AideaProgressRing), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
      variant: ios,
    );
  }

  testWidgets('a missing native handoff reply cannot strand launch recovery', (
    tester,
  ) async {
    binding.rasterized = Completer<void>();
    binding.resetFirstFrameSent();
    final ready = Completer<V3AppServices>();
    services = ready.future;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      launchChannel,
      (_) => Completer<bool>().future,
    );
    await tester.pumpWidget(createLaunchApp());
    await _waitForArtwork(tester);
    binding.rasterized.complete();
    ready.completeError(StateError('unavailable test bootstrap'));
    await tester.pump();
    final retry = find.widgetWithText(AideaButton, '重试');
    expect(retry, findsNothing);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(tester.widget<AideaButton>(retry).onPressed, isNotNull);
    expect(_caption, findsNothing);
  }, variant: ios);
}
