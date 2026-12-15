import 'package:aidea_design/aidea_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final trailing in [false, true]) {
    testWidgets('macOS backdrop placement trailing=$trailing', (t) async {
      final anchor = GlobalKey();
      await t.pumpWidget(
        MaterialApp(
          theme: const AideaThemeData().toMaterialTheme().copyWith(platform: TargetPlatform.macOS),
          home: Center(child: SizedBox.square(key: anchor, dimension: 30)),
        ),
      );
      final ctx = anchor.currentContext!;
      const items = [AideaMenuEntry('预览回复', value: 1)];
      if (trailing) {
        showAideaTrailingMenu<int>(ctx, items: items);
      } else {
        showAideaMenu<int>(ctx, items: items, width: 196);
      }
      final bad = <int>[];
      Future<void> check() async {
        await t.pump();
        await t.pump(const Duration(milliseconds: 40));
        final filter = find.byType(BackdropFilter);
        expect(filter, findsOneWidget);
        final fades = find.ancestor(of: filter, matching: find.byType(FadeTransition));
        final opacity = t.widgetList<FadeTransition>(fades).map((f) => f.opacity.value).toList();
        bad.add(opacity.where((a) => a > 0 && a < 1).length);
        if (trailing) {
          final scale = t.widget<ScaleTransition>(
            find.ancestor(of: filter, matching: find.byType(ScaleTransition)),
          );
          expect(scale.scale.value, inExclusiveRange(.96, 1));
        }
        await t.pumpAndSettle();
      }

      await check();
      Navigator.pop(ctx);
      await check();
      expect(bad, [0, 0], reason: 'macOS glass must sample outside the foreground fade on entry and exit');
    });
  }

  for (final light in [true, false]) {
    testWidgets('Python write preview keeps source and colors in both states, light=$light', (t) async {
      const preview = "def parse(value: int):\n    print(value)\n    return 12\n# Preview";
      const source = "$preview\n# Full content\n";
      await t.pumpWidget(
        MaterialApp(
          theme: AideaThemeData(brightness: light ? Brightness.light : Brightness.dark).toMaterialTheme(),
          home: Scaffold(
            body: AideaConfirmCard(
              title: '写入 sample.py',
              details: const {},
              longContent: const {'内容': source},
              highlightPythonContent: true,
              onDecision: (_) {},
            ),
          ),
        ),
      );
      void expectPalette(TextSpan span, String raw) {
        expect(span.toPlainText(), raw);
        Color? colorAt(String token) {
          final offset = raw.indexOf(token);
          var end = 0;
          for (final child in span.children!.cast<TextSpan>()) {
            end += child.toPlainText().length;
            if (offset < end) return child.style?.color;
          }
          throw StateError('Missing $token');
        }

        expect(colorAt('def'), light ? const Color(0xffad3da4) : const Color(0xffff7ab2));
        expect(colorAt('int'), isNull);
        expect(colorAt('print'), light ? const Color(0xff2f7d86) : const Color(0xff6bd1c6));
        expect(colorAt('12'), light ? const Color(0xff1c5fcf) : const Color(0xffd9c97c));
      }

      final collapsed = t.widget<Text>(
        find.byWidgetPredicate((w) => w is Text && w.textSpan?.toPlainText() == preview),
      );
      expect(collapsed.maxLines, 4);
      expectPalette(collapsed.textSpan! as TextSpan, preview);
      await t.tap(find.text('展开全部 6 行'));
      await t.pumpAndSettle();
      final expanded = t.widget<SelectableText>(
        find.byWidgetPredicate((w) => w is SelectableText && w.textSpan?.toPlainText() == source),
      );
      expectPalette(expanded.textSpan!, source);
    });
  }
}
