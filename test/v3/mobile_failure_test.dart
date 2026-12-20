import 'dart:io';

import 'package:aidea_design/aidea_design.dart';
import 'package:aidea_design/src/foundation/action.dart' show AideaAction;
import 'package:askaide/v3/app/bootstrap.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:askaide/v3/ui/desktop.dart';
import 'package:askaide/v3/app/mobile_sample.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';

class _Loopback extends HttpOverrides {}

void checkButtons(WidgetTester tester, Rect viewport, List<String> labels) {
  for (final label in labels) {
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
}

void main() {
  for (final (code, action) in [(400, '新对话'), (401, '登录'), (402, '去充值')]) {
    testWidgets('HTTP $code keeps wrapped actions usable after resize', (
      t,
    ) async {
      final f = Fixture(
        mobile: true,
        disposeTimeout: const Duration(seconds: 14),
      );
      addTearDown(() {
        services = null;
        t.view.reset();
      });
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 640);
      t.view.padding = const FakeViewPadding(top: 20);

      late String id;
      var requests = 0;
      await t.runAsync(() async {
        await f.start();
        await f.app.settings.save(
          model: const ModelDescriptor('aidea', 'chat'),
        );
        await f.app.models.refreshCatalog();
        id = await f.app.agent.create('probe');
        await f.app.agent.open(id);
        f.server.listen((r) async {
          await r.drain<void>();
          requests++;
          r.response.statusCode = code;
          await r.response.close();
        });
      });
      services = Future.value(f.app);
      await t.runAsync(() => t.pumpWidget(const AideaApp()));
      Future<void> wait(bool Function() ready) async {
        for (int i = 0; i < 180 && !ready(); i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 45)),
          );
          await t.pump(const Duration(milliseconds: 50));
        }
        expect(ready(), isTrue);
      }

      final field = find.descendant(
        of: find.byType(AideaComposer),
        matching: find.byType(EditableText),
      );
      await wait(
        () =>
            field.evaluate().isNotEmpty &&
            find.byType(AideaEmptyState).evaluate().isEmpty,
      );
      await t.pumpAndSettle();
      await t.enterText(field, 'test');
      t.view.viewInsets = const FakeViewPadding(bottom: 252);
      await t.pumpAndSettle();
      final send = find.byWidgetPredicate(
        (w) => w is AideaAction && w.label == '发送',
      );
      final session = f.app.agent.loaded(id)!;
      await t.runAsync(
        () => HttpOverrides.runWithHttpOverrides(
          () => t.tap(send.hitTestable()),
          _Loopback(),
        ),
      );
      await wait(() => session.failedRequestId != null && !session.busy);
      await t.pumpAndSettle();

      final reason = find.text((session.error ?? session.conversation.error)!);
      final list = find
          .ancestor(of: reason, matching: find.byType(ListView))
          .first;
      void checkFailure() {
        final viewport = t.getRect(list);
        final body = t.getRect(reason);
        expect(viewport.intersect(body), body);
        checkButtons(t, viewport, ['重试', action, '切换模型']);
      }

      checkFailure();
      t.widget<EditableText>(field).focusNode.unfocus();
      t.view.resetViewInsets();
      await t.pumpAndSettle();
      checkFailure();
      await t.tap(field);
      for (final width in [375.0, 360.0, 320.0]) {
        t.view.physicalSize = Size(width, 640);
        for (final inset in [240.0, 252.0, 253.0]) {
          t.view.viewInsets = FakeViewPadding(bottom: inset);
          await t.pumpAndSettle();
          checkFailure();
          expect(t.widget<EditableText>(field).focusNode.hasFocus, isTrue);
        }
      }
      // Extreme landscape leaves less than one control row without
      // reclaiming the vertical margins around the toolbar.
      for (final (size, side, inset) in [
        (const Size(844, 390), 47.0, 208.0),
        (const Size(667, 375), 47.0, 197.0),
        (const Size(568, 320), 0.0, 162.0),
        (const Size(568, 320), 0.0, 167.0),
        (const Size(320, 640), 0.0, 260.0),
        (const Size(320, 640), 0.0, 270.0),
        (const Size(320, 640), 0.0, 280.0),
        (const Size(320, 640), 0.0, 281.0),
        (const Size(320, 640), 0.0, 252.0),
      ]) {
        t.view.physicalSize = size;
        t.view.padding = FakeViewPadding(
          left: side,
          right: side,
          top: size.width == 320 ? 20 : 0,
        );
        t.view.resetViewInsets();
        await t.pumpAndSettle();
        t.view.viewInsets = FakeViewPadding(bottom: inset);
        await t.pumpAndSettle();
        checkFailure();
        expect(t.widget<EditableText>(field).focusNode.hasFocus, isTrue);
      }
      void checkCaret() {
        final state = t.state<EditableTextState>(field);
        final render = state.renderEditable;
        final caret = render.getLocalRectForCaret(
          state.widget.controller.selection.extent,
        );
        // The iOS cursor extends a logical pixel past the line box.
        expect(caret.top, greaterThanOrEqualTo(-1));
        expect(caret.bottom, lessThanOrEqualTo(render.size.height + 1));
        expect(state.widget.focusNode.hasFocus, isTrue);
        expect(t.testTextInput.hasAnyClients, isTrue);
      }

      // Do not call enterText on the tester here: that would refocus a
      // detached editor and mask a lost IME connection during wrapping.
      for (final draft in [
        '请帮我整理上面的内容并按照时间顺序列出本次讨论的重点以及下一步可以实施的计划',
        // Exceed both the regular six-line editor and the compact dock;
        // a four-line draft may now fit after reclaiming the chrome insets.
        '''第一行
第二行
第三行
第四行
第五行
第六行
第七行
第八行''',
      ]) {
        for (var i = 1; i <= draft.length; i++) {
          t.testTextInput.enterText(draft.substring(0, i));
          await t.pumpAndSettle();
          final editor = t.widget<EditableText>(field);
          checkCaret();
          expect(editor.controller.text, draft.substring(0, i));
          expect(editor.controller.selection.extentOffset, i);
        }
        checkFailure();
      }
      final input = t.widget<EditableText>(field);
      input.focusNode.unfocus();
      t.view.resetViewInsets();
      await t.pumpAndSettle();
      await t.showKeyboard(field);
      t.view.viewInsets = const FakeViewPadding(bottom: 252);
      await t.pumpAndSettle();
      checkCaret();

      final value = input.controller.value.copyWith(
        composing: TextRange(
          start: input.controller.text.length - 2,
          end: input.controller.text.length,
        ),
      );
      t.testTextInput.updateEditingValue(value);
      await t.pumpAndSettle();
      for (final portrait in [false, true]) {
        t.view.physicalSize = portrait
            ? const Size(320, 640)
            : const Size(568, 320);
        t.view.padding = FakeViewPadding(top: portrait ? 20 : 0);
        t.view.viewInsets = FakeViewPadding(bottom: portrait ? 252 : 167);
        await t.pumpAndSettle();
        checkCaret();
        checkFailure();
        expect(input.controller.value, value);
      }

      final render = t.state<EditableTextState>(field).renderEditable;
      expect(render.offset.pixels, greaterThan(0));
      await t.drag(field, Offset(0, render.offset.pixels + 80));
      await t.pumpAndSettle();
      expect(render.offset.pixels, closeTo(0, 0.1));
      expect(input.controller.value, value);

      if (code != 400) {
        await t.tap(find.widgetWithText(AideaButton, action));
        await t.pumpAndSettle();
        expect(
          code == 401
              ? find.byType(AideaAuthCard)
              : find.byType(AideaBalanceCard),
          findsOneWidget,
        );
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
        if (code == 402) await t.binding.handlePopRoute();
        await t.pumpAndSettle();
      }
      await t.enterText(field, '继续输入');
      await t.pumpAndSettle();
      expect(t.widget<EditableText>(field).controller.text, '继续输入');
      expect(requests, 1);
      await t.pumpWidget(const SizedBox());
      var closed = false;
      await t.runAsync(() async {
        f.app.dispose().then((_) => closed = true);
      });
      await wait(() => closed);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  }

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
      checkButtons(tester, viewport, ['重试', '切换模型']);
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
