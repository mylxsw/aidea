import 'dart:async';
import 'dart:io';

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

  double captionScale(WidgetTester tester) =>
      tester
          .widget<AideaLaunchCaption>(find.byType(AideaLaunchCaption))
          .fontSize /
      AideaLaunchCaption.initialFontSize;

  for (final (name, flags) in const [
    ('default', FakeAccessibilityFeatures()),
    ('disableAnimations', FakeAccessibilityFeatures(disableAnimations: true)),
    ('reduceMotion', FakeAccessibilityFeatures(reduceMotion: true)),
  ]) {
    testWidgets('caption handoff respects $name', (tester) async {
      binding.rasterized = Completer<void>();
      final dispatcher = tester.platformDispatcher;
      dispatcher.textScaleFactorTestValue = 2;
      dispatcher.accessibilityFeaturesTestValue = flags;
      addTearDown(dispatcher.clearTextScaleFactorTestValue);
      addTearDown(dispatcher.clearAccessibilityFeaturesTestValue);
      binding.resetFirstFrameSent();
      await tester.pumpWidget(createLaunchApp());
      await _waitForArtwork(tester);
      expect(binding.sendFramesToEngine, isTrue);
      expect(captionScale(tester), 1);
      binding.rasterized.complete();
      await tester.pump();
      await tester.pump();
      // Allow the native splash to leave, then check the first Flutter update.
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      if (flags.disableAnimations || flags.reduceMotion) {
        expect(captionScale(tester), 2);
      } else {
        expect(captionScale(tester), lessThan(2));
      }
      await tester.pumpAndSettle();
      expect(captionScale(tester), 2);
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
    dispatcher.textScaleFactorTestValue = 3;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(captionScale(tester), inExclusiveRange(2, 3));
    dispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      reduceMotion: true,
    );
    await tester.pump();
    expect(captionScale(tester), 3);
    dispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures();
    await tester.pump();
    dispatcher.textScaleFactorTestValue = 2;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(captionScale(tester), inExclusiveRange(2, 3));
    await tester.pumpAndSettle();
    expect(captionScale(tester), 2);
    await tester.pumpWidget(const SizedBox());
  }, variant: ios);

  testWidgets('first frame waits for the launch image to decode', (
    tester,
  ) async {
    final bundle = _LaunchBundle();
    tester.binding.resetFirstFrameSent();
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
