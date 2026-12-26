import 'package:aidea_design/aidea_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'batch6b_r2_test.dart' as r2;
import 'batch6b_r7_test.dart' as r7;

void main() {
  testWidgets('reply menu copies Markdown and leaves the quoted draft intact', (
    t,
  ) async {
    await r7.start(t, ['# 文档\n\n内容']);
    final actions = find.byType(AideaMessageActions);
    final more = find.descendant(of: actions, matching: find.byTooltip('更多'));
    final reply = find.descendant(
      of: actions,
      matching: find.byType(AideaMarkdownBody),
    );
    final source = t.widget<AideaMarkdownBody>(reply).source;
    await r2.tap(t, more);
    await r2.tap(t, find.text('引用回复'));
    await t.pumpAndSettle();
    final composer = t.widget<AideaComposer>(find.byType(AideaComposer));
    final quote = composer.quote;
    expect(quote, source);
    final copies = <String>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copies.add(call.arguments['text'] as String);
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final anchor = t.getRect(more);
    await r2.tap(t, more);
    final menu = t.getRect(find.byType(AideaMenu<String>));
    expect(menu.left, closeTo(anchor.left, 1));
    expect(menu.width, inInclusiveRange(236, 340));
    expect(menu.top - anchor.bottom, closeTo(4, .001));
    await r2.tap(t, find.text('复制为 Markdown'));
    expect(copies, [source]);
    expect(t.widget<AideaComposer>(find.byType(AideaComposer)).quote, quote);
    await t.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
