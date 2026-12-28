import 'dart:async';
import 'dart:io';

import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/app/bootstrap.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:askaide/v3/security/secret_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_agent_harness/harness.dart' show FileSessionRepository;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'fixture.dart';

void main() {
  final input = find.descendant(
    of: find.byType(AideaComposer),
    matching: find.byType(EditableText),
  );
  final model = find.byType(AideaModelPickerPill);
  final composer = find.byType(AideaComposer);

  Future<void> boot(
    WidgetTester tester,
    Fixture fixture,
    Size size, {
    Future<void> Function()? seed,
  }) async {
    addTearDown(() {
      services = null;
      tester.view.reset();
    });
    await tester.runAsync(() async {
      fixture.modelResponse = [
        for (final (id, name) in [
          ('qa-chat', 'QA Chat'),
          ('qa-work', 'QA Work'),
        ])
          {'id': id, 'name': name, 'category': 'chat', 'is_chat': true},
      ];
      await fixture.start(login: false);
      const chat = ModelDescriptor('aidea', 'qa-chat', name: 'QA Chat');
      const work = ModelDescriptor('aidea', 'qa-work', name: 'QA Work');
      await fixture.app.settings.save(
        workspace: fixture.mobile ? null : fixture.work.path,
        model: chat,
        catalog: [chat, work],
      );
      await seed?.call();
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    services = Future.value(fixture.app);
    await tester.pumpWidget(const AideaApp());
    await tester.pumpAndSettle();
  }

  Future<void> waitFor(WidgetTester tester, bool Function() ready) async {
    for (var attempt = 0; attempt < 200; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 25));
      if (ready()) return;
    }
    fail('The interaction did not settle');
  }

  Future<void> bootSavedThread(
    WidgetTester tester,
    Fixture fixture,
    Size size, {
    String answer = 'hello',
  }) async {
    await boot(
      tester,
      fixture,
      size,
      seed: () async {
        final id = await fixture.app.agent.create(
          'Earlier thread',
          workspace: fixture.work,
        );
        final journal = await FileSessionRepository(
          Directory('${fixture.support.path}/sessions/$id'),
        ).open();
        try {
          journal.record({
            'type': 'runStarted',
            'runId': 'earlier',
            'message': 'Earlier question',
          });
          journal.record({
            'type': 'runFinished',
            'runId': 'earlier',
            'status': 'completed',
            'answer': answer,
          });
        } finally {
          journal.close();
        }
      },
    );

    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      var disposed = false;
      await tester.runAsync(() async {
        unawaited(fixture.app.dispose().then((_) => disposed = true));
      });
      // Drain writes started when the saved conversation was opened.
      await waitFor(tester, () => disposed);
    });
  }

  for (final (device, portrait, landscape, keyboard, scale) in [
    for (final scale in [1.0, 1.94, 2.0, 2.01, 3.1]) ...[
      ('iPad Air', const Size(820, 1180), const Size(1180, 820), 422.0, scale),
      ('iPhone 16', const Size(393, 852), const Size(852, 393), 0.0, scale),
      ('iPhone SE', const Size(375, 667), const Size(667, 375), 0.0, scale),
    ],
  ]) {
    testWidgets(
      '$device existing chat keeps a reply line above a large draft at ${scale}x',
      (tester) async {
        final fixture = Fixture(
          mobile: true,
          disposeTimeout: const Duration(seconds: 3),
        );
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        await bootSavedThread(tester, fixture, portrait);
        final renderer = find.byWidgetPredicate(
          (widget) => widget is AideaMarkdownBody && widget.source == 'hello',
        );
        await waitFor(tester, () => renderer.evaluate().isNotEmpty);
        final line = find
            .descendant(of: renderer, matching: find.byType(RichText))
            .first;
        final viewport = find
            .ancestor(of: renderer, matching: find.byType(ListView))
            .first;
        final threadScroll = tester.widget<ListView>(viewport).controller;
        const draft = 'First\nSecond\nThird';
        await tester.enterText(input, scale == 1.94 ? 'First' : draft);
        await tester.pumpAndSettle();
        final editor = tester.state<EditableTextState>(input);
        final controller = editor.widget.controller;

        tester.view.physicalSize = landscape;
        tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
        await tester.pumpAndSettle();
        if (scale == 1.94) {
          expect(editor.widget.maxLines, 6);
          // Draft growth can change the measured dock without a viewport resize.
          tester.testTextInput.enterText(draft);
          await tester.pumpAndSettle();
        }
        expect(
          tester.widget<ListView>(viewport).controller,
          same(threadScroll),
        );
        if (scale == 1) {
          expect(editor.widget.maxLines, 6);
        } else {
          final top = tester.getRect(model).bottom;
          final bottom = tester.getRect(composer).top;
          final messageArea = tester.getRect(viewport);
          final fullLine = tester.getRect(line).height;
          expect(messageArea.height, greaterThanOrEqualTo(fullLine));
          expect(messageArea.top, greaterThanOrEqualTo(top));
          expect(messageArea.bottom, lessThanOrEqualTo(bottom));
          // A message behind the toolbar or dock cannot count as a full line.
          await tester.dragFrom(
            Offset(messageArea.right - 24, messageArea.center.dy),
            const Offset(0, 80),
          );
          await tester.pumpAndSettle();
          final position = threadScroll!.position;
          position.jumpTo(
            (position.pixels + tester.getRect(line).top - messageArea.top)
                .clamp(0.0, position.maxScrollExtent),
          );
          await tester.pumpAndSettle();
          expect(
            tester.getRect(line).top,
            greaterThanOrEqualTo(messageArea.top - 1),
          );
          expect(
            tester.getRect(line).bottom,
            lessThanOrEqualTo(messageArea.bottom + 1),
          );
        }
        expect(
          tester.getRect(composer).bottom,
          lessThanOrEqualTo(landscape.height - keyboard),
        );
        expect(tester.state<EditableTextState>(input), same(editor));

        final render = editor.renderEditable;
        Rect firstCaret() =>
            render.getLocalRectForCaret(const TextPosition(offset: 0));
        for (var move = 0; move < 5 && firstCaret().top < -1; move++) {
          await tester.dragFrom(
            tester.getRect(input).center,
            const Offset(0, 120),
          );
          await tester.pumpAndSettle();
        }
        final first = firstCaret();
        expect(first.top, greaterThanOrEqualTo(-1));
        expect(first.bottom, lessThanOrEqualTo(render.size.height + 1));
        controller.selection = const TextSelection.collapsed(offset: 0);
        await tester.pumpAndSettle();
        tester.testTextInput.enterText('More: $draft');
        await tester.pumpAndSettle();

        if ((scale == 1.94 || scale == 3.1) && device != 'iPhone SE') {
          const longDraft = 'First\nSecond\nThird\nFourth';
          tester.testTextInput.enterText(longDraft);
          final keyboardHeight = keyboard == 0 ? 208.0 : keyboard;
          tester.view.viewInsets = const FakeViewPadding();
          await tester.pumpAndSettle();

          for (final opening in [true, false]) {
            if (!opening) editor.widget.focusNode.unfocus();
            final heights = <int>[];
            void recordHeight() {
              final height = tester.getSize(composer).height.round();
              if (heights.isEmpty || heights.last != height) {
                heights.add(height);
              }
            }

            for (var step = 0; step <= 24; step++) {
              final progress = (opening ? step : 24 - step) / 24;
              tester.view.viewInsets = FakeViewPadding(
                bottom: keyboardHeight * progress,
              );
              await tester.pump(const Duration(milliseconds: 16));
              recordHeight();
              expect(
                tester.getRect(composer).top,
                greaterThanOrEqualTo(tester.getRect(model).bottom - 1),
                reason: 'composer must clear the toolbar at $progress',
              );
              expect(tester.state<EditableTextState>(input), same(editor));
            }
            await tester.pumpAndSettle();
            recordHeight();
            expect(
              heights.length,
              lessThanOrEqualTo(2),
              reason: '$opening: $heights',
            );
            final last = render.getLocalRectForCaret(
              const TextPosition(offset: longDraft.length),
            );
            expect(last.top, greaterThanOrEqualTo(-1));
            expect(last.bottom, lessThanOrEqualTo(render.size.height + 1));
          }

          editor.widget.focusNode.requestFocus();
          await tester.pumpAndSettle();
          tester.testTextInput.enterText('More: $draft');
          await tester.pumpAndSettle();
        }

        for (final (size, inset) in [
          (landscape, keyboard == 0 ? 208.0 : 0.0),
          (landscape, keyboard),
          (portrait, 320.0),
          (portrait, 0.0),
        ]) {
          tester.view.physicalSize = size;
          tester.view.viewInsets = FakeViewPadding(bottom: inset);
          await tester.pumpAndSettle();
          expect(tester.state<EditableTextState>(input), same(editor));
          expect(editor.widget.focusNode.hasPrimaryFocus, isTrue);
          expect(controller.text, 'More: $draft');
        }
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }

  for (final (device, size, keyboard) in [
    ('iPhone 16', const Size(852, 393), 208.0),
    ('iPhone SE', const Size(667, 375), 208.0),
    ('iPad Air', const Size(1180, 820), 422.0),
  ]) {
    for (final scale in [1.24, 1.35, 1.65, 1.94, 2.35, 3.1]) {
      testWidgets(
        '$device at ${scale}x keeps the keyboard transition stable after editing',
        (tester) async {
          final fixture = Fixture(
            mobile: true,
            disposeTimeout: const Duration(seconds: 3),
          );
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await bootSavedThread(tester, fixture, size);
          final reply = find.byWidgetPredicate(
            (widget) => widget is AideaMarkdownBody && widget.source == 'hello',
          );
          await waitFor(tester, () => reply.evaluate().isNotEmpty);
          final state = tester.state<EditableTextState>(input);
          double height() => tester.getSize(composer).height;

          const shortDraft = 'First';
          const longDraft = 'First\nSecond\nThird\nFourth';
          await tester.enterText(input, shortDraft);
          await tester.pumpAndSettle();
          final oneLineHeight = height();

          Future<void> animateKeyboard({
            required bool opening,
            required String content,
          }) async {
            if (opening) {
              state.widget.focusNode.requestFocus();
            } else {
              state.widget.focusNode.unfocus();
            }
            final heights = <int>[height().round()];
            void record() {
              final next = height().round();
              if (heights.last != next) heights.add(next);
            }

            for (var frame = 1; frame <= 24; frame++) {
              final fraction = (opening ? frame : 24 - frame) / 24;
              tester.view.viewInsets = FakeViewPadding(
                bottom: keyboard * fraction,
              );
              await tester.pump(const Duration(milliseconds: 16));
              record();
              expect(tester.state<EditableTextState>(input), same(state));
            }
            await tester.pumpAndSettle();
            record();
            expect(
              heights.length,
              lessThanOrEqualTo(2),
              reason: '$content, opening=$opening: $heights',
            );
          }

          await animateKeyboard(opening: true, content: 'before typing');
          tester.testTextInput.enterText(longDraft);
          await tester.pumpAndSettle();
          await animateKeyboard(
            opening: false,
            content: 'four lines typed with keyboard open',
          );
          expect(state.widget.controller.text, longDraft);

          await animateKeyboard(opening: true, content: 'with four lines');
          tester.testTextInput.enterText(shortDraft);
          await tester.pumpAndSettle();
          await animateKeyboard(
            opening: false,
            content: 'shortened while keyboard open',
          );
          expect(height(), oneLineHeight);
          expect(state.widget.controller.text, shortDraft);

          await animateKeyboard(opening: true, content: 'before importing');
          final messenger =
              TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
          messenger.setMockMethodCallHandler(MacSecretStore.channel, (
            call,
          ) async {
            if (call.method != 'importFile') return null;
            final root = (call.arguments as Map)['root'] as String;
            final file = File(p.join(root, 'sample.txt'));
            file.writeAsStringSync('local attachment');
            return file.path;
          });
          addTearDown(
            () => messenger.setMockMethodCallHandler(
              MacSecretStore.channel,
              null,
            ),
          );
          tester.widget<AideaComposer>(composer).onAttach!();
          await waitFor(
            tester,
            () => tester.widget<AideaComposer>(composer).attachments.isNotEmpty,
          );
          await tester.pumpAndSettle();
          await animateKeyboard(
            opening: false,
            content: 'file imported with keyboard open',
          );
          expect(
            find.text('sample.txt').evaluate().isNotEmpty ||
                find.byTooltip('附件 · 1').evaluate().isNotEmpty,
            isTrue,
          );
          await animateKeyboard(opening: true, content: 'with attachment');
          final dock = tester.widget<AideaComposer>(composer);
          dock.onRemove!(dock.attachments.single);
          tester.testTextInput.enterText('');
          await tester.pumpAndSettle();
          await animateKeyboard(
            opening: false,
            content: 'file removed and draft cleared',
          );
          expect(tester.widget<AideaComposer>(composer).attachments, isEmpty);
          expect(height(), oneLineHeight);
          expect(tester.takeException(), isNull);
        },
        variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      );
    }
  }

  for (final (device, size, keyboard) in [
    ('iPhone 16', const Size(852, 393), 208.0),
    ('iPhone SE', const Size(667, 375), 200.0),
  ]) {
    for (final scale in [1.0, 3.12]) {
      testWidgets('$device welcome at ${scale}x can add a file while typing', (
        tester,
      ) async {
        final fixture = Fixture(mobile: true);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        await boot(tester, fixture, size);
        expect(find.byType(AideaEmptyState), findsOneWidget);
        await tester.enterText(input, 'Welcome draft');
        final editor = tester.state<EditableTextState>(input);
        tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
        await tester.pumpAndSettle();
        expect(find.byTooltip('添加附件').hitTestable(), findsOneWidget);
        expect(
          editor.renderEditable.size.height,
          greaterThanOrEqualTo(editor.renderEditable.preferredLineHeight),
        );
        expect(
          tester.getRect(composer).top,
          greaterThanOrEqualTo(tester.getRect(model).bottom),
        );
        expect(tester.state<EditableTextState>(input), same(editor));
        expect(editor.widget.controller.text, 'Welcome draft');
        expect(tester.takeException(), isNull);
      }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
    }
  }

  for (final (device, size, keyboard) in [
    ('iPhone 16', const Size(852, 393), 208.0),
    ('iPhone SE', const Size(667, 375), 208.0),
    ('iPhone Pro Max', const Size(956, 440), 218.0),
  ]) {
    for (final scale in [1.0, 1.65, 1.94, 2.35, 3.12]) {
      testWidgets(
        '$device at ${scale}x manages attachments without covering the thread',
        (tester) async {
          final fixture = Fixture(
            mobile: true,
            disposeTimeout: const Duration(seconds: 3),
          );
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          final answer = List.generate(
            12,
            (i) => 'Answer line ${i + 1}',
          ).join('\n\n');
          await bootSavedThread(tester, fixture, size, answer: answer);
          final reply = find.byWidgetPredicate(
            (widget) => widget is AideaMarkdownBody && widget.source == answer,
          );
          await waitFor(tester, () => reply.evaluate().isNotEmpty);
          final thread = find
              .ancestor(of: reply, matching: find.byType(ListView))
              .first;
          final scroll = tester.widget<ListView>(thread).controller!;
          const draft = 'First line\nSecond line\nThird line\nFourth line';
          await tester.enterText(input, draft);
          final editor = tester.state<EditableTextState>(input);
          tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
          await tester.pumpAndSettle();

          final messenger =
              TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
          const displayName = '季度报告-2.pdf';
          final longestName = '${List.filled(251, 'A').join()}.pdf';
          final keys = [
            p.join('Attachments', displayName),
            p.join('Attachments', '另一份', displayName),
            p.join('Attachments', longestName),
          ];
          var imported = 0;
          messenger.setMockMethodCallHandler(MacSecretStore.channel, (
            call,
          ) async {
            if (call.method != 'importFile') return null;
            final root = (call.arguments as Map)['root'] as String;
            final file = File(p.join(root, keys[imported++]));
            file.parent.createSync(recursive: true);
            file.writeAsStringSync('test');
            return file.path;
          });
          addTearDown(
            () => messenger.setMockMethodCallHandler(
              MacSecretStore.channel,
              null,
            ),
          );

          Future<void> addFile(int count) async {
            await tester.tap(find.byTooltip('添加附件'));
            await tester.pump();
            tester.view.viewInsets = const FakeViewPadding();
            await tester.pumpAndSettle();
            await tester.tap(find.text('文件'));
            tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
            await waitFor(
              tester,
              () =>
                  tester.widget<AideaComposer>(composer).attachments.length ==
                  count,
            );
            await tester.pumpAndSettle();
          }

          Future<void> expectUsable(int count) async {
            expect(find.byTooltip('附件 · $count').hitTestable(), findsOneWidget);
            expect(model.hitTestable(), findsOneWidget);
            final bounds = tester.getRect(thread);
            expect(
              tester.getRect(composer).top,
              greaterThanOrEqualTo(tester.getRect(model).bottom),
            );
            expect(
              tester.getRect(composer).bottom,
              lessThanOrEqualTo(size.height - keyboard),
            );
            expect(bounds.height, greaterThan(24));
            expect(
              bounds.top,
              greaterThanOrEqualTo(tester.getRect(model).bottom),
            );
            expect(
              bounds.bottom,
              lessThanOrEqualTo(tester.getRect(composer).top),
            );
            final startOffset = scroll.offset;
            await tester.dragFrom(
              Offset(bounds.right - 24, bounds.center.dy),
              const Offset(0, 140),
            );
            await tester.pumpAndSettle();
            expect(scroll.offset, lessThan(startOffset));
            final render = editor.renderEditable;
            expect(
              render.size.height,
              greaterThanOrEqualTo(render.preferredLineHeight),
            );
            expect(tester.state<EditableTextState>(input), same(editor));
            expect(editor.widget.controller.text, draft);
          }

          await addFile(1);
          await expectUsable(1);
          await addFile(2);
          await addFile(3);
          scroll.jumpTo(scroll.position.maxScrollExtent);
          await tester.pumpAndSettle();
          await expectUsable(3);

          tester.view.viewInsets = const FakeViewPadding();
          await tester.pumpAndSettle();
          expect(tester.getRect(thread).height, greaterThan(24));
          expect(
            tester.getRect(composer).top,
            greaterThanOrEqualTo(tester.getRect(model).bottom),
          );
          tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
          await tester.pumpAndSettle();

          await tester.tap(find.byTooltip('附件 · 3'));
          await tester.pump();
          // Modal focus dismisses the system keyboard on the device.
          tester.view.viewInsets = const FakeViewPadding();
          await tester.pumpAndSettle();
          final sheet = find.byType(AideaSheet);
          Finder named(String text) =>
              find.descendant(of: sheet, matching: find.text(text));
          expect(named(displayName), findsNWidgets(2));
          expect(named(longestName), findsOneWidget);
          for (final key in keys) {
            expect(named(key), findsNothing);
          }
          expect(tester.widget<AideaComposer>(composer).attachments, keys);

          Future<void> remove(String key, String name) async {
            final row = find.descendant(
              of: sheet,
              matching: find.byKey(ValueKey(key)),
            );
            final control = find.descendant(
              of: row,
              matching: find.byTooltip('移除 $name'),
            );
            await tester.ensureVisible(control);
            expect(control.hitTestable(), findsOneWidget);
            await tester.tap(control);
            await tester.pumpAndSettle();
            expect(row, findsNothing);
          }

          await remove(keys[0], displayName);
          expect(named(displayName), findsOneWidget);
          expect(
            tester.widget<AideaComposer>(composer).attachments,
            keys.skip(1),
          );
          await remove(keys[2], longestName);
          expect(tester.widget<AideaComposer>(composer).attachments, [keys[1]]);
          await tester.tap(find.byTooltip('关闭'));
          tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
          await tester.pumpAndSettle();
          expect(find.byTooltip('附件 · 1'), findsOneWidget);

          // Cards return in portrait once there is room for them, unless
          // enlarged text would cut the name off inside a card.
          tester.view.viewInsets = const FakeViewPadding();
          tester.view.physicalSize = size.flipped;
          await tester.pumpAndSettle();
          if (scale == 1) {
            expect(find.byTooltip('附件 · 1'), findsNothing);
            expect(find.text(displayName), findsOneWidget);
          } else {
            expect(find.byTooltip('附件 · 1').hitTestable(), findsOneWidget);
          }
          expect(tester.state<EditableTextState>(input), same(editor));
          tester.view.physicalSize = size;
          tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
          await tester.pumpAndSettle();
          expect(find.byTooltip('附件 · 1'), findsOneWidget);
          expect(tester.state<EditableTextState>(input), same(editor));
          await tester.tap(find.byTooltip('附件 · 1'));
          await tester.pump();
          tester.view.viewInsets = const FakeViewPadding();
          await tester.pumpAndSettle();
          await remove(keys[1], displayName);
          expect(named('没有附件'), findsOneWidget);
          expect(tester.widget<AideaComposer>(composer).attachments, isEmpty);
          expect(editor.widget.controller.text, draft);
          expect(tester.takeException(), isNull);
        },
        variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      );
    }
  }

  for (final (device, size, safe, keyboard, count, saved) in [
    (
      'SE landscape welcome',
      const Size(667, 375),
      EdgeInsets.zero,
      200.0,
      1,
      false,
    ),
    (
      'SE landscape welcome',
      const Size(667, 375),
      EdgeInsets.zero,
      200.0,
      2,
      false,
    ),
    (
      '16 portrait welcome',
      const Size(393, 852),
      const EdgeInsets.only(top: 59, bottom: 34),
      336.0,
      6,
      false,
    ),
    (
      '16 portrait chat',
      const Size(393, 852),
      const EdgeInsets.only(top: 59, bottom: 34),
      336.0,
      6,
      true,
    ),
    (
      'SE portrait welcome',
      const Size(375, 667),
      const EdgeInsets.only(top: 20),
      260.0,
      6,
      false,
    ),
    (
      'SE portrait chat',
      const Size(375, 667),
      const EdgeInsets.only(top: 20),
      260.0,
      6,
      true,
    ),
  ]) {
    for (final scale in [1.0, 3.12]) {
      testWidgets(
        'iPhone $device at ${scale}x manages $count files behind a count',
        (tester) async {
          final fixture = Fixture(
            mobile: true,
            disposeTimeout: const Duration(seconds: 3),
          );
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          if (saved) {
            await bootSavedThread(tester, fixture, size);
            final reply = find.byWidgetPredicate(
              (widget) =>
                  widget is AideaMarkdownBody && widget.source == 'hello',
            );
            await waitFor(tester, () => reply.evaluate().isNotEmpty);
          } else {
            await boot(tester, fixture, size);
            expect(find.byType(AideaEmptyState), findsOneWidget);
          }

          void showKeyboard(bool open) {
            tester.view.viewInsets = FakeViewPadding(
              bottom: open ? keyboard : 0,
            );
            tester.view.padding = FakeViewPadding(
              top: safe.top,
              bottom: open ? 0 : safe.bottom,
            );
            tester.view.viewPadding = FakeViewPadding(
              top: safe.top,
              bottom: safe.bottom,
            );
          }

          var imported = 0;
          var cancelPick = false;
          final messenger =
              TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
          messenger.setMockMethodCallHandler(MacSecretStore.channel, (call) {
            if (call.method != 'importFile' || cancelPick) {
              return Future.value(null);
            }
            final root = (call.arguments as Map)['root'] as String;
            final file = File(
              p.join(root, 'Attachments', '季度报告-${++imported}.pdf'),
            );
            file.parent.createSync(recursive: true);
            file.writeAsStringSync('local fixture');
            return Future.value(file.path);
          });
          addTearDown(
            () => messenger.setMockMethodCallHandler(
              MacSecretStore.channel,
              null,
            ),
          );

          showKeyboard(false);
          await tester.pumpAndSettle();
          await tester.enterText(input, 'Draft');
          final editor = tester.state<EditableTextState>(input);
          showKeyboard(true);
          await tester.pumpAndSettle();
          List<String> files() =>
              tester.widget<AideaComposer>(composer).attachments;

          void expectEditing(String draft) {
            expect(tester.state<EditableTextState>(input), same(editor));
            expect(editor.widget.focusNode.hasPrimaryFocus, isTrue);
            expect(tester.testTextInput.hasAnyClients, isTrue);
            expect(editor.widget.controller.text, draft);
          }

          void expectClearChrome() {
            // The phone toolbar normally sits 3 pt into the top inset.
            expect(
              tester.getRect(model).top,
              greaterThanOrEqualTo(safe.top == 0 ? 0 : safe.top - 3),
            );
            expect(
              tester.getRect(composer).top,
              greaterThanOrEqualTo(tester.getRect(model).bottom),
            );
          }

          Future<void> openAddMenu() async {
            await tester.tap(find.byTooltip('添加附件').hitTestable());
            await tester.pump();
            showKeyboard(false);
            await tester.pumpAndSettle();
          }

          Future<void> pick(int expected) async {
            await openAddMenu();
            await tester.tap(find.text('文件').hitTestable());
            await waitFor(tester, () => files().length == expected);
            await tester.pumpAndSettle();
            showKeyboard(true);
            await tester.pumpAndSettle();
          }

          for (var next = 1; next <= count; next++) {
            await pick(next);
          }
          const draft = 'First\nSecond\nThird\nFourth';
          tester.testTextInput.enterText(draft);
          await tester.pumpAndSettle();

          void expectFolded(int expected) {
            expectClearChrome();
            expect(
              tester.getRect(composer).bottom,
              lessThanOrEqualTo(size.height - keyboard),
            );
            expect(find.byTooltip('添加附件').hitTestable(), findsOneWidget);
            expect(
              find.byTooltip('附件 · $expected').hitTestable(),
              findsOneWidget,
            );
            for (final key in files()) {
              expect(
                find.descendant(
                  of: composer,
                  matching: find.byKey(ValueKey(key)),
                ),
                findsNothing,
              );
            }
            expect(
              editor.renderEditable.size.height,
              greaterThanOrEqualTo(editor.renderEditable.preferredLineHeight),
            );
          }

          expectFolded(count);
          expectEditing(draft);

          Future<void> openFiles(int expected) async {
            await tester.tap(find.byTooltip('附件 · $expected').hitTestable());
            await tester.pump();
            showKeyboard(false);
            await tester.pumpAndSettle();
          }

          Future<void> closeSheet() async {
            await tester.tap(find.byTooltip('关闭').hitTestable());
            await tester.pump();
            showKeyboard(true);
            await tester.pumpAndSettle();
          }

          // Every file is listed by its full name and can be removed.
          await openFiles(count);
          final sheet = find.byType(AideaSheet);
          Finder inSheet(Finder matching) =>
              find.descendant(of: sheet, matching: matching);
          for (var next = 1; next <= count; next++) {
            expect(inSheet(find.text('季度报告-$next.pdf')), findsOneWidget);
            expect(
              tester.getSize(inSheet(find.byTooltip('移除 季度报告-$next.pdf'))),
              const Size(44, 44),
            );
          }
          final removed = inSheet(find.byTooltip('移除 季度报告-1.pdf'));
          await tester.ensureVisible(removed);
          await tester.tap(removed);
          await tester.pumpAndSettle();
          expect(files(), hasLength(count - 1));
          await closeSheet();
          expectEditing(draft);
          expectClearChrome();
          if (count > 1) expectFolded(count - 1);
          await pick(count);
          expectFolded(count);
          expectEditing(draft);

          // Dismissing the menu or cancelling the picker returns to the draft.
          // A short dock presents it as a sheet, a regular one as a popover.
          await openAddMenu();
          if (find.byTooltip('关闭').hitTestable().evaluate().isNotEmpty) {
            await closeSheet();
          } else {
            await tester.tapAt(const Offset(4, 4));
            await tester.pump();
            showKeyboard(true);
            await tester.pumpAndSettle();
          }
          expect(find.text('文件'), findsNothing);
          expectEditing(draft);
          cancelPick = true;
          await openAddMenu();
          await tester.tap(find.text('文件').hitTestable());
          await tester.pumpAndSettle();
          showKeyboard(true);
          await tester.pumpAndSettle();
          expectEditing(draft);
          expect(files(), hasLength(count));

          tester.testTextInput.enterText('$draft\nContinued');
          await tester.pumpAndSettle();
          expectFolded(count);
          expectEditing('$draft\nContinued');

          editor.widget.focusNode.unfocus();
          showKeyboard(false);
          await tester.pumpAndSettle();
          expectClearChrome();
          expect(files(), hasLength(count));
          expect(tester.takeException(), isNull);
        },
        variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      );
    }
  }

  testWidgets('portrait iPhone keeps the file cards while they fit', (
    tester,
  ) async {
    final fixture = Fixture(mobile: true);
    await boot(tester, fixture, const Size(393, 852));
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var imported = 0;
    messenger.setMockMethodCallHandler(MacSecretStore.channel, (call) {
      if (call.method != 'importFile') return Future.value(null);
      final root = (call.arguments as Map)['root'] as String;
      final file = File(
        p.join(root, 'Attachments', 'Report ${++imported}.pdf'),
      );
      file.parent.createSync(recursive: true);
      file.writeAsStringSync('local fixture');
      return Future.value(file.path);
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(MacSecretStore.channel, null),
    );
    tester.view.padding = const FakeViewPadding(top: 59);
    tester.view.viewInsets = const FakeViewPadding(bottom: 336);
    await tester.pumpAndSettle();
    for (var next = 1; next <= 2; next++) {
      tester.widget<AideaComposer>(composer).onAttach!();
      await waitFor(
        tester,
        () => tester.widget<AideaComposer>(composer).attachments.length == next,
      );
      await tester.pumpAndSettle();
    }
    expect(find.byTooltip('附件 · 2'), findsNothing);
    for (var next = 1; next <= 2; next++) {
      expect(
        tester.getSize(find.byTooltip('移除 Report $next.pdf')),
        const Size(44, 44),
      );
    }
    expect(tester.getRect(model).top, greaterThanOrEqualTo(56));
    expect(
      tester.getRect(composer).top,
      greaterThanOrEqualTo(tester.getRect(model).bottom),
    );
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  for (final (device, size, keyboard) in [
    ('iPad Air 11', const Size(1180, 820), 422.0),
    ('iPad mini', const Size(1133, 744), 406.0),
  ]) {
    for (final scale in [1.0, 1.35, 1.94, 3.12]) {
      testWidgets(
        '$device welcome at ${scale}x keeps the editor and attachments usable',
        (tester) async {
          final fixture = Fixture(mobile: true);
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await boot(tester, fixture, size);
          expect(find.byType(AideaEmptyState), findsOneWidget);
          final messenger =
              TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
          var imported = 0;
          messenger.setMockMethodCallHandler(MacSecretStore.channel, (call) {
            if (call.method != 'importFile') return Future.value(null);
            final root = (call.arguments as Map)['root'] as String;
            final file = File(
              p.join(root, 'Attachments', 'Report ${++imported}.pdf'),
            );
            file.parent.createSync(recursive: true);
            file.writeAsStringSync('local fixture');
            return Future.value(file.path);
          });
          addTearDown(
            () => messenger.setMockMethodCallHandler(
              MacSecretStore.channel,
              null,
            ),
          );

          await tester.enterText(input, 'Draft');
          final editor = tester.state<EditableTextState>(input);
          tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
          await tester.pumpAndSettle();

          void expectUsable() {
            expect(find.byTooltip('添加附件').hitTestable(), findsOneWidget);
            expect(model.hitTestable(), findsOneWidget);
            expect(tester.state<EditableTextState>(input), same(editor));
            expect(editor.widget.focusNode.hasPrimaryFocus, isTrue);
            expect(tester.testTextInput.hasAnyClients, isTrue);
            expect(
              editor.renderEditable.size.height,
              greaterThanOrEqualTo(editor.renderEditable.preferredLineHeight),
            );
            expect(
              tester.getTopLeft(composer).dy,
              greaterThanOrEqualTo(tester.getBottomLeft(model).dy),
            );
            expect(
              tester.getBottomLeft(composer).dy,
              lessThanOrEqualTo(size.height - keyboard),
            );
          }

          expectUsable();
          const draft = 'Draft one\nDraft two\nDraft three\nDraft four';
          tester.testTextInput.enterText(draft);
          await tester.pumpAndSettle();
          for (var count = 1; count <= 3; count++) {
            await tester.tap(find.byTooltip('添加附件').hitTestable());
            await tester.pump();
            tester.view.viewInsets = const FakeViewPadding();
            await tester.pumpAndSettle();
            await tester.tap(find.text('文件').hitTestable());
            await waitFor(
              tester,
              () =>
                  tester.widget<AideaComposer>(composer).attachments.length ==
                  count,
            );
            tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
            await tester.pumpAndSettle();
            expectUsable();
            expect(editor.widget.controller.text, draft);
          }

          // With the keyboard dismissed the full names are on the cards, or
          // behind the count when enlarged text would cut them off.
          tester.view.viewInsets = const FakeViewPadding();
          await tester.pumpAndSettle();
          if (scale > 1) {
            await tester.tap(find.byTooltip('附件 · 3').hitTestable());
            await tester.pumpAndSettle();
          }
          expect(find.text('Report 1.pdf'), findsOneWidget);
          expect(find.text('Attachments/Report 1.pdf'), findsNothing);
          if (scale > 1) {
            await tester.tap(find.byTooltip('关闭').hitTestable());
            await tester.pumpAndSettle();
          }

          tester.view.physicalSize = size.flipped;
          await tester.pumpAndSettle();
          tester.view.physicalSize = size;
          tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
          await tester.pumpAndSettle();
          expectUsable();
          await tester.tap(find.byTooltip('附件 · 3').hitTestable());
          await tester.pump();
          tester.view.viewInsets = const FakeViewPadding();
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('移除 Report 2.pdf').hitTestable());
          await tester.pumpAndSettle();
          expect(tester.widget<AideaComposer>(composer).attachments, [
            'Attachments/Report 1.pdf',
            'Attachments/Report 3.pdf',
          ]);
          await tester.tap(find.byTooltip('关闭').hitTestable());
          await tester.pumpAndSettle();
          tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
          await tester.pumpAndSettle();
          expectUsable();
          tester.testTextInput.enterText('$draft\nContinued');
          await tester.pumpAndSettle();
          expect(editor.widget.controller.text, endsWith('Continued'));
          expect(tester.takeException(), isNull);
        },
        variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      );
    }
  }

  for (final (device, size, keyboard) in [
    ('iPad Air 11', const Size(1180, 820), 422.0),
    ('iPad mini', const Size(1133, 744), 406.0),
    ('iPad Air 13', const Size(1366, 1024), 422.0),
  ]) {
    for (final scale in [1.0, 3.12]) {
      testWidgets(
        '$device at ${scale}x keeps a complete reply line and returns to editing after the picker',
        (tester) async {
          final fixture = Fixture(
            mobile: true,
            disposeTimeout: const Duration(seconds: 3),
          );
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          final answer = List.generate(
            18,
            (i) => '回复第 ${i + 1} 行',
          ).join('\n\n');
          await bootSavedThread(tester, fixture, size, answer: answer);
          final reply = find.byWidgetPredicate(
            (widget) => widget is AideaMarkdownBody && widget.source == answer,
          );
          await waitFor(tester, () => reply.evaluate().isNotEmpty);
          final thread = find
              .ancestor(of: reply, matching: find.byType(ListView))
              .first;
          final scroll = tester.widget<ListView>(thread).controller!;
          const draft = 'First\nSecond\nThird\nFourth';
          await tester.enterText(input, draft);
          final editor = tester.state<EditableTextState>(input);
          tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
          await tester.pumpAndSettle();

          var pickerCalls = 0;
          String? root;
          late Completer<String?> picker;
          final messenger =
              TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
          messenger.setMockMethodCallHandler(MacSecretStore.channel, (call) {
            if (call.method != 'importFile') return Future.value(null);
            root = (call.arguments as Map)['root'] as String;
            pickerCalls++;
            return picker.future;
          });
          addTearDown(
            () => messenger.setMockMethodCallHandler(
              MacSecretStore.channel,
              null,
            ),
          );

          Future<void> pick({String? name, bool editing = true}) async {
            final before = pickerCalls;
            picker = Completer<String?>();
            expect(find.byTooltip('添加附件').hitTestable(), findsOneWidget);
            await tester.tap(find.byTooltip('添加附件'));
            await tester.pump();
            tester.view.viewInsets = const FakeViewPadding();
            await tester.pumpAndSettle();
            await tester.tap(find.text('文件').hitTestable());
            await waitFor(tester, () => pickerCalls == before + 1);
            expect(editor.widget.focusNode.hasFocus, isFalse);
            expect(tester.testTextInput.hasAnyClients, isFalse);
            String? path;
            if (name != null) {
              final file = File(p.join(root!, 'Attachments', name));
              file.parent.createSync(recursive: true);
              file.writeAsStringSync('local fixture');
              path = file.path;
            }
            picker.complete(path);
            await tester.pumpAndSettle();
            expect(tester.state<EditableTextState>(input), same(editor));
            expect(editor.widget.focusNode.hasPrimaryFocus, editing);
            expect(tester.testTextInput.hasAnyClients, editing);
            if (editing) {
              tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
              await tester.pumpAndSettle();
            }
          }

          Future<void> expectReadingSpace(int count) async {
            expect(
              tester.widget<AideaComposer>(composer).attachments.length,
              count,
            );
            expect(find.byTooltip('添加附件').hitTestable(), findsOneWidget);
            expect(model.hitTestable(), findsOneWidget);
            final viewport = tester.getRect(thread);
            final lineHeight = AideaMarkdownBody.lineHeightOf(
              tester.element(reply),
            );
            expect(viewport.height, greaterThanOrEqualTo(lineHeight));
            expect(
              viewport.top,
              greaterThanOrEqualTo(tester.getRect(model).bottom),
            );
            expect(
              viewport.bottom,
              lessThanOrEqualTo(tester.getRect(composer).top),
            );
            scroll.jumpTo(scroll.position.maxScrollExtent);
            await tester.pumpAndSettle();
            final before = scroll.offset;
            await tester.dragFrom(
              Offset(viewport.right - 30, viewport.center.dy),
              const Offset(0, 125),
            );
            await tester.pumpAndSettle();
            expect(scroll.offset, lessThan(before));
          }

          await pick();
          await expectReadingSpace(0);
          final count = size.width > 1300 && scale > 1 ? 6 : 3;
          for (var i = 1; i <= count; i++) {
            await pick(name: '季度报告-$i.pdf');
            expect(editor.widget.controller.text, draft);
            await expectReadingSpace(i);
          }

          tester.testTextInput.enterText('$draft\nContinued');
          await tester.pumpAndSettle();
          expect(editor.widget.controller.text, endsWith('Continued'));
          editor.widget.focusNode.unfocus();
          tester.view.viewInsets = const FakeViewPadding();
          await tester.pumpAndSettle();
          await pick(editing: false);
          expect(editor.widget.controller.text, endsWith('Continued'));

          // Wider portrait displays keep the regular, independently removable
          // cards. Enlarged text lists the full names behind the count instead.
          tester.view.physicalSize = size.flipped;
          await tester.pumpAndSettle();
          const filename = '季度报告-1.pdf';
          final key = p.join('Attachments', filename);
          if (scale > 1) {
            await tester.tap(find.byTooltip('附件 · $count').hitTestable());
            await tester.pumpAndSettle();
          }
          final card = find.descendant(
            of: scale > 1 ? find.byType(AideaSheet) : composer,
            matching: find.byKey(ValueKey(key)),
          );
          expect(
            find.descendant(of: card, matching: find.text(filename)),
            findsOneWidget,
          );
          expect(find.text(key), findsNothing);
          final remove = find.descendant(
            of: card,
            matching: find.byTooltip('移除 $filename'),
          );
          expect(tester.getSize(remove), const Size(44, 44));
          await tester.tap(remove);
          await tester.pumpAndSettle();
          expect(
            tester.widget<AideaComposer>(composer).attachments,
            isNot(contains(key)),
          );
          expect(
            tester.widget<AideaComposer>(composer).attachments.length,
            count - 1,
          );
          expect(tester.takeException(), isNull);
        },
        variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      );
    }
  }

  for (final (device, size, portraitKeyboard, landscapeKeyboard) in [
    ('iPad Air 11', const Size(820, 1180), 337.0, 422.0),
    ('iPad mini', const Size(744, 1133), 330.0, 406.0),
  ]) {
    for (final (saved, scale) in [
      for (final saved in [false, true])
        for (final scale in [1.0, 3.12]) (saved, scale),
    ]) {
      testWidgets(
        '$device ${saved ? 'chat' : 'welcome'} at ${scale}x names every '
        'attachment and keeps the model name readable',
        (tester) async {
          final fixture = Fixture(
            mobile: true,
            disposeTimeout: const Duration(seconds: 3),
          );
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          if (saved) {
            await bootSavedThread(tester, fixture, size);
          } else {
            await boot(tester, fixture, size);
            expect(find.byType(AideaEmptyState), findsOneWidget);
          }
          var imported = 0;
          final messenger =
              TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
          messenger.setMockMethodCallHandler(MacSecretStore.channel, (call) {
            if (call.method != 'importFile') return Future.value(null);
            final root = (call.arguments as Map)['root'] as String;
            final file = File(
              p.join(root, 'Attachments', 'IMG_000${++imported}.jpeg'),
            );
            file.parent.createSync(recursive: true);
            file.writeAsStringSync('local fixture');
            return Future.value(file.path);
          });
          addTearDown(
            () => messenger.setMockMethodCallHandler(
              MacSecretStore.channel,
              null,
            ),
          );
          var keyboard = portraitKeyboard;
          void showKeyboard(bool open) {
            tester.view.viewInsets = FakeViewPadding(
              bottom: open ? keyboard : 0,
            );
          }

          tester.view.padding = const FakeViewPadding(top: 24, bottom: 20);
          await tester.enterText(input, 'Draft');
          final editor = tester.state<EditableTextState>(input);
          showKeyboard(true);
          await tester.pumpAndSettle();
          List<String> files() =>
              tester.widget<AideaComposer>(composer).attachments;

          Future<void> pick(int expected) async {
            await tester.tap(find.byTooltip('添加附件').hitTestable());
            await tester.pump();
            showKeyboard(false);
            await tester.pumpAndSettle();
            await tester.tap(find.text('文件').hitTestable());
            await waitFor(tester, () => files().length == expected);
            await tester.pumpAndSettle();
            showKeyboard(true);
            await tester.pumpAndSettle();
          }

          for (var next = 1; next <= 6; next++) {
            await pick(next);
          }

          void expectModelName() {
            final label = tester.renderObject<RenderParagraph>(
              find.descendant(
                of: find.descendant(of: model, matching: find.text('QA Chat')),
                matching: find.byType(RichText),
              ),
            );
            expect(
              label.size.height,
              greaterThanOrEqualTo(
                label.getMaxIntrinsicHeight(double.infinity),
              ),
            );
            expect(model.hitTestable(), findsOneWidget);
          }

          Future<void> expectNamedAndRemovable(int count) async {
            final named = files().map(p.basename).toList();
            expect(named, hasLength(count));
            if (scale == 1 && keyboard == portraitKeyboard) {
              // Ordinary text keeps the cards, each with its full name.
              expect(find.byTooltip('附件 · $count'), findsNothing);
              for (final name in named) {
                expect(
                  find.descendant(of: composer, matching: find.text(name)),
                  findsOneWidget,
                );
              }
              return;
            }
            final entry = find.byTooltip('附件 · $count').hitTestable();
            if (scale > 1) expect(entry, findsOneWidget);
            if (entry.evaluate().isEmpty) return;
            await tester.tap(entry);
            await tester.pump();
            showKeyboard(false);
            await tester.pumpAndSettle();
            final sheet = find.byType(AideaSheet);
            for (final name in named) {
              expect(
                find.descendant(of: sheet, matching: find.text(name)),
                findsOneWidget,
              );
            }
            await tester.tap(find.byTooltip('关闭').hitTestable());
            await tester.pump();
            showKeyboard(true);
            await tester.pumpAndSettle();
          }

          Future<void> removeFirst() async {
            final name = p.basename(files().first);
            final count = files().length;
            final counted = find.byTooltip('附件 · $count').hitTestable();
            final opened = counted.evaluate().isNotEmpty;
            if (opened) {
              await tester.tap(counted);
              await tester.pump();
              showKeyboard(false);
              await tester.pumpAndSettle();
            }
            final remove = find.byTooltip('移除 $name');
            expect(tester.getSize(remove), const Size(44, 44));
            await tester.ensureVisible(remove);
            await tester.tap(remove);
            await tester.pumpAndSettle();
            expect(files(), hasLength(count - 1));
            if (opened) {
              await tester.tap(find.byTooltip('关闭').hitTestable());
              await tester.pump();
              showKeyboard(true);
              await tester.pumpAndSettle();
            }
          }

          Future<void> expectUsable(int count) async {
            await expectNamedAndRemovable(count);
            expectModelName();
            expect(find.byTooltip('添加附件').hitTestable(), findsOneWidget);
            expect(tester.state<EditableTextState>(input), same(editor));
            expect(editor.widget.controller.text, 'Draft');
            expect(editor.widget.focusNode.hasPrimaryFocus, isTrue);
            expect(tester.takeException(), isNull);
          }

          await expectUsable(6);
          await removeFirst();
          await expectUsable(5);

          keyboard = landscapeKeyboard;
          tester.view.physicalSize = size.flipped;
          showKeyboard(true);
          await tester.pumpAndSettle();
          await expectUsable(5);

          keyboard = portraitKeyboard;
          tester.view.physicalSize = size;
          showKeyboard(true);
          await tester.pumpAndSettle();
          await expectUsable(5);

          await tester.tap(model);
          await tester.pumpAndSettle();
          expect(find.text('QA Work'), findsOneWidget);
        },
        variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      );
    }
  }
}
