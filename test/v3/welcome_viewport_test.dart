import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/app/bootstrap.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';

void main() {
  for (final scale in [1.0, 1.94, 3.1]) {
    testWidgets('welcome can scroll above the composer at scale $scale', (
      tester,
    ) async {
      final fixture = Fixture(mobile: true);
      addTearDown(() {
        services = null;
        tester.view.reset();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = scale > 3
          ? const Size(667, 375)
          : const Size(852, 393);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      await tester.runAsync(() => fixture.start(login: false));
      services = Future.value(fixture.app);
      await tester.pumpWidget(const AideaApp());
      await tester.pumpAndSettle();

      final welcome = find.byType(AideaEmptyState);
      final viewport = find
          .ancestor(of: welcome, matching: find.byType(SingleChildScrollView))
          .first;
      final welcomeScroll = find
          .descendant(of: viewport, matching: find.byType(Scrollable))
          .first;
      final input = find.descendant(
        of: find.byType(AideaComposer),
        matching: find.byType(EditableText),
      );

      final lastStarter = find.text('读文件并总结');
      await tester.scrollUntilVisible(
        lastStarter,
        70,
        scrollable: welcomeScroll,
      );
      await tester.pumpAndSettle();
      expect(lastStarter.hitTestable(), findsOneWidget);
      await tester.tap(lastStarter);
      expect(
        tester.widget<EditableText>(input).controller.text,
        '总结这份合同里的付款和违约条款',
      );

      await tester.enterText(input, 'Draft survives rotation');
      await tester.pumpAndSettle();
      final focus = tester.widget<EditableText>(input).focusNode;
      for (final (size, keyboard) in [
        (const Size(852, 393), 224.0),
        (const Size(393, 852), 320.0),
        (const Size(393, 852), 0.0),
        (const Size(852, 393), 0.0),
      ]) {
        tester.view.physicalSize = size;
        tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
        await tester.pumpAndSettle();
        expect(
          tester.widget<EditableText>(input).controller.text,
          'Draft survives rotation',
        );
        expect(focus.hasPrimaryFocus, isTrue);
        if (keyboard > 0 && size.width > size.height) {
          final position = tester
              .state<ScrollableState>(welcomeScroll)
              .position;
          position.jumpTo(0);
          await tester.pumpAndSettle();
          await tester.drag(viewport, const Offset(0, -72));
          await tester.pumpAndSettle();
          expect(position.pixels, greaterThan(0));
          expect(focus.hasPrimaryFocus, isTrue);
        }
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  }
}
