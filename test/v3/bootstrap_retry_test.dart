import 'dart:async';
import 'dart:io';

import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/main.dart' as product;
import 'package:askaide/v3/app/bootstrap.dart' as launch;
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _native = MethodChannel('cc.aicode.aidea/v3');
final _retry = find.widgetWithText(AideaButton, '重试');
final _failure = find.text('AIdea 初始化失败，请重试。');

class _RetryTestBinding extends AutomatedTestWidgetsFlutterBinding {
  @override
  Future<void> get waitUntilFirstFrameRasterized => Future<void>.value();
}

List<Completer<String>> _startMain(WidgetTester tester) {
  final root = Directory.systemTemp.createTempSync('aidea-startup-test-');
  final attempts = <Completer<String>>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(_native, (call) async {
    switch (call.method) {
      case 'appVersion':
        final attempt = Completer<String>();
        attempts.add(attempt);
        return attempt.future;
      case 'waitForLaunchHandoff':
        return true;
      case 'support':
        return root.path;
      case 'directories':
        return <String>[];
      default:
        return null;
    }
  });
  addTearDown(() {
    messenger.setMockMethodCallHandler(_native, null);
    launch.services = null;
    root.deleteSync(recursive: true);
  });
  product.main();
  return attempts;
}

Future<void> _reachHome(WidgetTester tester) async {
  final shell = find.byType(AideaAppShell);
  for (var i = 0; i < 120 && shell.evaluate().isEmpty; ++i) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 15)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(shell, findsOneWidget);
}

Future<void> _closeApp(WidgetTester tester) async {
  var closed = false;
  await tester.pumpWidget(const SizedBox());
  unawaited(
    launch.services!.then((app) => app.dispose()).then((_) {
      closed = true;
    }),
  );
  for (var i = 0; i < 120 && !closed; ++i) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(closed, isTrue);
}

void main() {
  _RetryTestBinding();
  const platforms = TargetPlatformVariant({
    TargetPlatform.iOS,
    TargetPlatform.macOS,
    TargetPlatform.android,
  });

  testWidgets(
    'main goes from initial loading to one home',
    (tester) async {
      tester.binding.resetEpoch();
      await tester.pump(const Duration(milliseconds: 16));
      final attempts = _startMain(tester);
      await tester.pump();
      expect(attempts, hasLength(1));
      expect(_retry, findsNothing);
      expect(find.byType(AideaAppShell), findsNothing);
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget is Semantics && widget.properties.label == '正在加载 AIdea',
          ),
          findsOneWidget,
        );
      } else {
        expect(find.byType(AideaProgressRing), findsOneWidget);
      }
      attempts.single.complete('2.0.0');
      await _reachHome(tester);
      expect(attempts, hasLength(1));
      await _closeApp(tester);
    },
    variant: platforms,
    skip: !Platform.isMacOS,
  );

  testWidgets(
    'main serializes retry from pointer, keyboard and semantics',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        tester.binding.resetEpoch();
        await tester.pump(const Duration(milliseconds: 16));
        final attempts = _startMain(tester);
        await tester.pump();
        attempts.single.completeError(StateError('isolated initial failure'));
        await tester.pumpAndSettle();
        expect(_failure, findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final first = tester.widget<AideaButton>(_retry).onPressed!;
        final firstNode = tester.getSemantics(_retry);
        final owner = tester.binding.renderViews.single.owner!.semanticsOwner!;
        expect(firstNode.label, '重试');

        // All three inputs address the same failed attempt before its UI repaints.
        await tester.tap(_retry);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        owner.performAction(firstNode.id, SemanticsAction.tap);
        first();
        await tester.pump(const Duration(milliseconds: 800));
        expect(attempts, hasLength(2));
        expect(find.text('正在重试…'), findsOneWidget);
        expect(find.byType(AideaProgressRing), findsOneWidget);
        expect(_failure, findsNothing);
        expect(_retry, findsNothing);
        expect(find.byType(AideaAppShell), findsNothing);

        attempts[1].completeError(StateError('isolated retry failure'));
        await tester.pumpAndSettle();
        expect(_failure, findsOneWidget);
        expect(_retry, findsOneWidget);
        first();
        expect(
          attempts,
          hasLength(2),
          reason: 'old failed attempt stays invalid',
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final second = tester.widget<AideaButton>(_retry).onPressed!;
        final secondNode = tester.getSemantics(_retry);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        owner.performAction(secondNode.id, SemanticsAction.tap);
        second();
        await tester.pump(const Duration(milliseconds: 800));
        expect(attempts, hasLength(3));
        expect(find.text('正在重试…'), findsOneWidget);
        attempts.last.complete('2.0.0');
        await _reachHome(tester);
        second();
        await tester.pump();
        expect(attempts, hasLength(3));
        expect(_retry, findsNothing);
        expect(find.byType(AideaAppShell), findsOneWidget);
        expect(tester.takeException(), isNull);
        await _closeApp(tester);
      } finally {
        semantics.dispose();
      }
    },
    variant: platforms,
    skip: !Platform.isMacOS,
  );

  testWidgets('error wraps and exposes a full-size retry at maximum type', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      final pending = Completer<Never>();
      launch.services = pending.future;
      addTearDown(() => launch.services = null);
      tester.platformDispatcher.textScaleFactorTestValue = 3.12;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(const launch.AideaApp());
      pending.completeError(StateError('isolated failure'));
      final buttonText = find.descendant(of: _retry, matching: find.text('重试'));

      for (final size in const [
        Size(402, 874),
        Size(874, 402),
        Size(320, 240),
        Size(820, 1180),
      ]) {
        for (final brightness in Brightness.values) {
          tester.view.physicalSize = size;
          tester.platformDispatcher.platformBrightnessTestValue = brightness;
          await tester.pumpAndSettle();
          expect(
            tester.renderObject<RenderParagraph>(_failure).didExceedMaxLines,
            isFalse,
          );
          expect(
            tester.renderObject<RenderParagraph>(buttonText).didExceedMaxLines,
            isFalse,
          );
          expect(tester.getSemantics(_retry).label, '重试');
          final bounds = tester.getRect(_retry);
          expect(bounds.height, greaterThanOrEqualTo(44));
          expect(bounds.bottom, lessThanOrEqualTo(size.height));
          expect(_retry.hitTestable(), findsOneWidget);
        }
      }
      expect(tester.takeException(), isNull);
    } finally {
      semantics.dispose();
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
