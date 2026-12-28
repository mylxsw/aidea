import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/app/bootstrap.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';

void main() {
  for (final scale in [1.0, 1.94]) {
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
      tester.view.physicalSize = const Size(852, 393);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      await tester.runAsync(() => fixture.start(login: false));
      services = Future.value(fixture.app);
      await tester.pumpWidget(const AideaApp());
      await tester.pumpAndSettle();

      final welcome = find.byType(AideaEmptyState);
      final logo = find.descendant(
        of: welcome,
        matching: find.byType(AideaAppIcon),
      );
      final viewport = find
          .ancestor(of: welcome, matching: find.byType(SingleChildScrollView))
          .first;
      final welcomeScroll = find
          .descendant(of: viewport, matching: find.byType(Scrollable))
          .first;
      final composer = find.byType(AideaComposer);
      final input = find.descendant(
        of: composer,
        matching: find.byType(EditableText),
      );
      final toolbar = find.byType(AideaModelPickerPill);

      void expectUncovered() {
        final body = tester.getRect(viewport);
        expect(body.top, greaterThanOrEqualTo(tester.getRect(toolbar).bottom));
        expect(body.bottom, lessThanOrEqualTo(tester.getRect(composer).top));
      }

      void expectFullLogo() {
        final image = tester.getRect(logo);
        final body = tester.getRect(viewport);
        expect(image.top, greaterThanOrEqualTo(body.top));
        expect(image.bottom, lessThanOrEqualTo(body.bottom));
      }

      expectUncovered();
      expectFullLogo();
      final lastStarter = find.text('比较后给建议');
      await tester.scrollUntilVisible(
        lastStarter,
        70,
        scrollable: welcomeScroll,
      );
      expect(lastStarter.hitTestable(), findsOneWidget);
      await tester.tap(lastStarter);
      expect(
        tester.widget<EditableText>(input).controller.text,
        '经常出差，预算 8000，笔记本怎么选？',
      );

      await tester.enterText(input, 'Draft survives rotation');
      await tester.pumpAndSettle();
      final focus = tester.widget<EditableText>(input).focusNode;
      for (final (size, keyboard) in [
        (const Size(852, 393), 200.0),
        (const Size(393, 852), 320.0),
        (const Size(393, 852), 0.0),
        (const Size(852, 393), 0.0),
      ]) {
        tester.view.physicalSize = size;
        tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
        await tester.pumpAndSettle();
        expectUncovered();
        expect(tester.getSize(viewport).height, greaterThan(0));
        expect(
          tester.getRect(composer).bottom,
          lessThanOrEqualTo(size.height - keyboard),
        );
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
