import 'dart:io';

import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/ui/desktop.dart';
import 'package:askaide/v3/app/mobile_sample.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';

class _Loopback extends HttpOverrides {}

void main() {
  testWidgets(
    'landscape failure actions stay tappable and slow drag leaves the tail',
    (tester) async {
      final f = Fixture(
        mobile: true,
        disposeTimeout: const Duration(seconds: 8),
      );
      addTearDown(() {
        tester.view.reset();
      });
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(844, 390);
      tester.view.viewInsets = const FakeViewPadding(bottom: 208);
      await tester.runAsync(
        () => HttpOverrides.runWithHttpOverrides(() async {
          await f.start(login: false);
          final server = await startSample(f.app);
          addTearDown(() => server.close(force: true));
          final agent = f.app.agent;
          final id = await agent.create(
            'history',
            model: f.app.settings.customModels.last,
          );
          await agent.send(id, 'hello');
          await agent.send(id, 'fail');
          expect((await agent.open(id)).failedRequestId, isNotNull);
        }, _Loopback()),
      );

      await tester.runAsync(
        () => tester.pumpWidget(
          MaterialApp(
            theme: const AideaThemeData(
              density: AideaDensity.touch,
            ).toMaterialTheme(),
            home: Desktop(f.app),
          ),
        ),
      );
      for (var i = 0; i < 100 && find.text('重试').evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pumpAndSettle();
      final reason = find.textContaining('请求失败');
      final scroll = Scrollable.of(tester.element(reason));
      final viewport = tester.getRect(find.byWidget(scroll.widget));
      expect(viewport.contains(tester.getTopLeft(reason)), isTrue);
      expect(viewport.contains(tester.getBottomRight(reason)), isTrue);
      for (final label in ['重试', '切换模型']) {
        final button = find.widgetWithText(AideaButton, label);
        final rect = tester.getRect(button);
        expect(rect.intersect(viewport).height, greaterThanOrEqualTo(44));
        for (var y = 0; y < 44; y++) {
          expect(
            button.hitTestable(at: Alignment(0, (y - 21.5) * 2 / rect.height)),
            findsOneWidget,
          );
        }
      }
      final gesture = await tester.startGesture(tester.getCenter(reason));
      for (var i = 0; i < 16; i++) {
        await gesture.moveBy(const Offset(0, 6));
        await tester.pump(const Duration(milliseconds: 80));
      }
      await gesture.up();
      await tester.pumpAndSettle();
      expect(scroll.position.extentAfter, greaterThan(48));
      // Return to the tail, then simulate the picker dismissing and restoring
      // the keyboard. Layout corrections must not opt out of following.
      await tester.dragFrom(viewport.center, const Offset(0, -240));
      await tester.pumpAndSettle();
      expect(scroll.position.extentAfter, lessThan(1));
      for (final inset in [0.0, 120.0, 208.0]) {
        tester.view.viewInsets = FakeViewPadding(bottom: inset);
        await tester.pumpAndSettle();
        expect(scroll.position.extentAfter, lessThan(1));
        expect(find.text('切换模型').hitTestable(), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(
        () => f.app.dispose().timeout(const Duration(seconds: 8)),
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
}
