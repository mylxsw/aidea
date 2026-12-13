import 'package:aidea_design/aidea_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host(AideaDensity density, Widget child, {double scale = 1}) => MaterialApp(
  home: Scaffold(
    body: Center(
      child: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(scale)),
        child: AideaTheme(
          data: AideaThemeData(density: density, brightness: Brightness.dark),
          child: SizedBox(width: 360, child: child),
        ),
      ),
    ),
  ),
);

// Check what actually paints. InputDecorator can center the TextField box
// while moving both its hint and RenderEditable away from the center.
void _expectCentered(WidgetTester tester, Rect bounds, {String? hint}) {
  final editor = tester.state<EditableTextState>(find.byType(EditableText));
  final render = editor.renderEditable;
  final origin = render.localToGlobal(Offset.zero);
  final position = TextPosition(offset: editor.widget.controller.text.length);
  final caret = render.getLocalRectForCaret(position).shift(origin);
  final line = origin & render.size;
  expect(line.center.dy, closeTo(bounds.center.dy, .5));
  expect(caret.center.dy, closeTo(bounds.center.dy, .5));
  expect(caret.top, greaterThanOrEqualTo(bounds.top));
  expect(caret.bottom, lessThanOrEqualTo(bounds.bottom));
  if (hint != null) {
    final placeholder = tester.getRect(find.text(hint));
    expect(placeholder.center.dy, closeTo(line.center.dy, .5));
    expect(placeholder.height, line.height);
  }
}

void main() {
  final macOS = TargetPlatformVariant.only(TargetPlatform.macOS);
  for (final density in [AideaDensity.auto, AideaDensity.touch]) {
    final touch = density == AideaDensity.touch;
    testWidgets('search hint, input, caret and accessories stay centered in $density', (tester) async {
      const hint = '搜索对话';
      await tester.pumpWidget(
        _host(
          density,
          const AideaTextField(
            placeholder: hint,
            leading: Icon(Icons.search_rounded),
            trailing: AideaKeycap('⌘K'),
            clearable: true,
          ),
        ),
      );
      final capsule = tester.getRect(find.byType(AideaTextField));
      expect(capsule.height, touch ? 44 : 30);
      expect(tester.getCenter(find.byIcon(Icons.search_rounded)).dy, capsule.center.dy);
      expect(tester.getCenter(find.byType(AideaKeycap)).dy, capsule.center.dy);
      _expectCentered(tester, capsule, hint: hint);
      for (final text in ['中文', 'Search', '搜 AIdea']) {
        await tester.enterText(find.byType(TextField), text);
        await tester.pump();
        expect(tester.getCenter(find.byTooltip('清除')).dy, capsule.center.dy);
        _expectCentered(tester, capsule);
      }
      await tester.tap(find.byTooltip('清除'));
      await tester.pumpAndSettle();
      _expectCentered(tester, capsule, hint: hint);
    }, variant: macOS);

    testWidgets('scaled password keeps the caret inside and truncates the hint in $density', (tester) async {
      final hint = '请输入很长的密码提示' * 6;
      await tester.pumpWidget(
        _host(density, AideaTextField(placeholder: hint, obscureText: true, revealable: true), scale: 2),
      );
      final capsule = tester.getRect(find.byType(AideaTextField));
      final paragraph = tester.renderObject<RenderParagraph>(find.text(hint));
      expect(paragraph.didExceedMaxLines, isTrue);
      expect(paragraph.overflow, TextOverflow.ellipsis);
      _expectCentered(tester, capsule, hint: hint);
      await tester.enterText(find.byType(TextField), 'abc123');
      await tester.pump();
      _expectCentered(tester, capsule);
      await tester.tap(find.byTooltip('显示密码'));
      await tester.pumpAndSettle();
      _expectCentered(tester, capsule);
    }, variant: macOS);

    testWidgets('composer aligns the first line and still grows for messages in $density', (tester) async {
      await tester.pumpWidget(_host(density, AideaComposer(onSend: (_) {})));
      final field = find.byType(TextField);
      final initial = tester.getRect(field);
      expect(initial.height, touch ? 46 : 42);
      _expectCentered(tester, initial, hint: '给 AIdea 发送消息');
      await tester.enterText(field, '给 AIdea 发送消息');
      await tester.pump();
      _expectCentered(tester, initial);
      await tester.enterText(field, '第一行\nSecond line');
      await tester.pump();
      expect(tester.getSize(field).height, greaterThan(initial.height));
    }, variant: macOS);

    testWidgets('a long composer hint takes one scaled line in $density', (tester) async {
      final hint = '给 AIdea 发送消息' * 10;
      await tester.pumpWidget(_host(density, AideaComposer(placeholder: hint, onSend: (_) {}), scale: 2));
      final field = find.byType(TextField);
      final initial = tester.getRect(field);
      _expectCentered(tester, initial, hint: hint);
      final paragraph = tester.renderObject<RenderParagraph>(find.text(hint));
      expect(paragraph.didExceedMaxLines, isTrue);
      expect(paragraph.overflow, TextOverflow.ellipsis);
      await tester.enterText(field, '发送 AI');
      await tester.pump();
      expect(tester.getRect(field), initial);
      _expectCentered(tester, initial);
    }, variant: macOS);
  }
}
