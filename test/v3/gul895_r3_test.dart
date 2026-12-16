// Place in test/v3/ and run flutter test --no-pub test/v3/gul895_r3_test.dart.
import 'dart:async';
import 'dart:io';

import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/agent/session.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';
import 'review_r2_test.dart' show io;
import 'review_regression_test.dart' as ui;
import 'session_test.dart' show reply;

Widget host(Widget child) => MaterialApp(
  theme: const AideaThemeData(
    density: AideaDensity.pointer,
    reducedMotion: true,
  ).toMaterialTheme(),
  home: Scaffold(body: child),
);

void main() {
  testWidgets(
    'the 18 pt selection separator is centered inside the 40 pt toolbar',
    (t) async {
      await t.pumpWidget(
        host(
          Center(
            child: AideaMarkdownBody('first second third', onQuote: (_) {}),
          ),
        ),
      );
      final text = find
          .descendant(
            of: find.byType(AideaMarkdownBody),
            matching: find.byType(RichText),
          )
          .first;
      final rect = t.getRect(text);
      final start = rect.centerLeft + const Offset(1, 0);
      final drag = await t.startGesture(start, kind: PointerDeviceKind.mouse);
      await drag.moveTo(start + Offset(rect.width * 5 / 18, 0));
      await t.pump();
      await drag.up();
      await t.pumpAndSettle();
      final bar = find.descendant(
        of: find.byType(TextSelectionToolbar),
        matching: find.byType(AideaGlassSurface),
      );
      expect(bar, findsOneWidget);
      final divider = find.descendant(
        of: bar,
        matching: find.byWidgetPredicate(
          (w) =>
              w is Container &&
              w.constraints?.maxWidth == .5 &&
              w.constraints?.maxHeight == 18,
        ),
      );
      expect(divider, findsOneWidget);
      final glass = t.getRect(bar);
      final line = t.getRect(divider);
      final gaps = [line.top - glass.top, glass.bottom - line.bottom];
      await t.tap(find.text('引用追问'));
      await t.pumpAndSettle();
      expect(glass.height, 40);
      expect(line.height, 18);
      expect(gaps, [
        11.0,
        11.0,
      ], reason: 'HTML .selbar uses align-items: center');
    },
  );

  testWidgets('badge stays in the window with one or three buttons', (t) async {
    await t.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => t.binding.setSurfaceSize(null));
    for (final multi in [false, true]) {
      for (final n in [1, 99, 100]) {
        int taps = 0;
        await t.pumpWidget(
          host(
            AideaAppShell(
              taskCount: n,
              onTasks: () => taps++,
              inspector: multi ? const Text('详情') : null,
              onMore: multi ? () {} : null,
              child: const Text('任务页'),
            ),
          ),
        );
        await t.pumpAndSettle();
        final badge = find.text(n > 99 ? '99+' : '$n');
        expect(badge, findsOneWidget);
        expect(
          find.ancestor(of: badge, matching: find.byType(AideaGlassSurface)),
          findsNothing,
        );
        final pill = t.getRect(
          find.ancestor(of: badge, matching: find.byType(Container)).first,
        );
        final bounds = t.getRect(find.byType(AideaAppShell));
        expect(pill.right, lessThanOrEqualTo(bounds.right));
        expect(pill.top, greaterThanOrEqualTo(bounds.top));
        final intersection = pill.intersect(t.getRect(find.byTooltip('任务')));
        expect(intersection.isEmpty, isFalse);
        await t.tapAt(intersection.center);
        await t.pumpAndSettle();
        expect(taps, 1);
      }
    }
  });

  testWidgets(
    'quick confirm, full row and full confirm keep one pending write until manual rejection',
    (t) async {
      final f = Fixture(disposeTimeout: const Duration(seconds: 5));
      late AgentSession session;
      late String id;
      final done = Completer<void>();
      await io(t, () async {
        await ui.start(f);
        id = await f.app.agent.create('审批会话');
        session = await f.app.agent.open(id);
        var count = 0;
        f.server.listen((r) async {
          await r.drain<void>();
          await reply(
            r.response,
            tool: ++count == 1 ? 'write_file' : null,
            args: {'path': 'probe.txt', 'content': 'check'},
          );
        });
      });
      await ui.mount(t, f, size: const Size(1280, 800));
      await io(t, () async {
        f.app.agent.send(id, '请写入文件').then((_) => done.complete());
      });
      try {
        await ui.flush(t, () => session.approvals.isNotEmpty);
        final pending = session.approvals.single;
        final file = File('${f.work.path}/probe.txt');
        for (final route in ['popup', 'row', 'button']) {
          await t.tap(find.text('新对话'));
          await t.pumpAndSettle();
          expect(find.byType(AideaConfirmCard), findsNothing);
          await t.tap(
            route == 'popup'
                ? find.byTooltip('任务')
                : find.widgetWithText(AideaNavItem, '任务'),
          );
          await t.pumpAndSettle();
          final confirm = find.widgetWithText(AideaButton, '去确认');
          expect(confirm, findsOneWidget);
          final target = route == 'row'
              ? find.byWidgetPredicate(
                  (w) => w is AideaButtonListItem && w.title == '写入文件',
                )
              : confirm;
          expect(target.hitTestable(), findsOneWidget, reason: route);
          await io(t, () => t.tap(target));
          await ui.flush(
            t,
            () => find.byType(AideaConfirmCard).evaluate().isNotEmpty,
          );
          expect(session.approvals.single, same(pending));
          expect(done.isCompleted, isFalse);
          expect(file.existsSync(), isFalse);
        }
        await t.tap(find.text('拒绝'));
        await ui.flush(t, () => done.isCompleted);
        expect(session.approvals, isEmpty);
        expect(file.existsSync(), isFalse);
      } finally {
        await t.pumpWidget(const SizedBox());
        if (session.busy) await io(t, session.cancelAsync);
      }
    },
  );
}
