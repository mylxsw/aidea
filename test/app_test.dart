import 'dart:async';
import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/app/bootstrap.dart';
import 'package:askaide/v3/app/services.dart';
import 'package:askaide/v3/settings/store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'v3/fixture.dart';
import 'v3/review_r2_test.dart' show press;
import 'v3/review_regression_test.dart' show flush;

void main() {
  tearDown(() => services = null);
  testWidgets('bootstrap shows loading then a recoverable error', (
    tester,
  ) async {
    final pending = Completer<V3AppServices>();
    services = pending.future;
    await tester.pumpWidget(const AideaApp());
    expect(find.byType(AideaProgressRing), findsOneWidget);
    pending.completeError(StateError('test'));
    await tester.pumpAndSettle();
    expect(find.text('AIdea 初始化失败，请重试。'), findsOneWidget);
    expect(find.widgetWithText(AideaButton, '重试'), findsOneWidget);
  });
  testWidgets(
    'desktop welcome, guest account and settings use live app state',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1240, 820));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final f = Fixture();
      await tester.runAsync(() => f.start(login: false));
      services = Future.value(f.app);
      await tester.pumpWidget(const AideaApp());
      await tester.pumpAndSettle();
      for (final type in [AideaSidebar, AideaComposer, AideaEmptyState]) {
        expect(find.byType(type), findsOneWidget);
      }
      expect(find.byType(AideaSplitPane), findsNothing);
      expect(
        tester.getTopLeft(find.byType(AideaModelPickerPill)).dx,
        closeTo(252, 1),
      );
      await tester.tap(find.text('整理本周周报'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<AideaComposer>(find.byType(AideaComposer))
            .controller!
            .text,
        contains('提交记录'),
      );
      await tester.tap(find.text('游客模式'));
      await tester.pumpAndSettle();
      expect(find.byType(AideaAuthCard), findsOneWidget);
      await tester.tap(find.text('使用自配模型'));
      await tester.pumpAndSettle();
      expect(find.text('添加服务商'), findsOneWidget);
      await tester.tap(find.text('添加服务商'));
      await tester.pumpAndSettle();
      Future<void> fill(String label, String value) async {
        final field = find.byKey(ValueKey(label));
        await tester.ensureVisible(field);
        await tester.enterText(field, value);
        await tester.pump(const Duration(milliseconds: 50));
      }

      Future<void> tap(String name) async {
        final target = find.text(name).last;
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      final field = find.byKey(const ValueKey('API Key'));
      EditableText keyInput() => tester.widget(
        find.descendant(of: field, matching: find.byType(EditableText)),
      );
      Future<void> toggleKey(bool reveal) async {
        final button = find.byTooltip(reveal ? '显示密码' : '隐藏密码');
        await tester.ensureVisible(button);
        await tester.pumpAndSettle();
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(keyInput().obscureText, !reveal);
      }

      await tap('Anthropic');
      await fill('API Key', 'isolated-example');
      expect(keyInput().obscureText, isTrue);
      await toggleKey(true);
      await toggleKey(false);
      await toggleKey(true);
      await tap('更换');
      await tap('OpenAI');
      expect(keyInput().obscureText, isTrue);
      expect(keyInput().controller.text, isEmpty);
      await tap('没找到？手动补充模型 ID');
      for (final id in ['local-one', 'local-two']) {
        await fill('模型 ID', id);
        await tap('添加模型');
      }
      await tap('高级选项');
      await tester.runAsync(() async {
        f.server.listen((request) async {
          expect(request.headers.value('X-Private'), 'test-header-secret');
          request.response.write('{"data":[]}');
          await request.response.close();
        });
      });
      await fill('Base URL', f.url);
      await fill('API Key', 'test-provider-secret');
      await fill('Extra Headers', '{"X-Private":"test-header-secret"}');
      final apiKey = tester.widget<AideaTextField>(
        find.byKey(const ValueKey('API Key')),
      );
      expect(apiKey.obscureText, isTrue);
      expect(apiKey.revealable, isTrue);
      expect(
        tester
            .widget<AideaButton>(find.widgetWithText(AideaButton, '保存'))
            .onPressed,
        isNull,
      );
      await press(tester, '连接并获取模型');
      await flush(
        tester,
        () => find.textContaining('连接成功').evaluate().isNotEmpty,
      );
      await tester.ensureVisible(find.text('保存'));
      await tester.pumpAndSettle();
      // Keep the file transaction in the real I/O zone, outside FakeAsync.
      final save = tester.widget<AideaButton>(
        find.widgetWithText(AideaButton, '保存'),
      );
      await tester.runAsync(() async {
        save.onPressed!();
      });
      for (var i = 0; i < 200 && find.text('保存').evaluate().isNotEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pumpAndSettle();
      expect(f.app.settings.customModels.map((m) => m.id), [
        'local-one',
        'local-two',
      ]);
      expect(f.memory.data.values.single, contains('test-provider-secret'));
      expect(f.contents, isNot(contains('test-provider-secret')));
      expect(f.contents, isNot(contains('test-header-secret')));
      for (final pair in {
        'Skills': '添加目录',
        'MCP 服务器': '添加 MCP 服务器',
        '工具与审批': '审批策略',
        '通用': '降低透明度',
      }.entries) {
        await tester.tap(find.text(pair.key).first);
        await tester.pumpAndSettle();
        expect(find.text(pair.value), findsOneWidget);
      }
      await tester.runAsync(
        () => f.app.settings.save(
          appearance: Appearance.dark,
          reducedTransparency: true,
        ),
      );
      await tester.pumpAndSettle();
      final theme = tester.element(find.byType(AideaComposer)).aidea;
      expect(theme.reducedTransparency, isTrue);
      expect(theme.brightness, Brightness.dark);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
