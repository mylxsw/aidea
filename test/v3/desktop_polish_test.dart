import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:askaide/v3/security/secret_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:askaide/v3/capabilities/config.dart';
import 'package:flutter_agent_harness/harness.dart' show ThinkingLevel;
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';
import 'review_r2_test.dart' show io;
import 'review_regression_test.dart' as ui;

void main() {
  testWidgets('macOS toolbar sends window coordinates only from empty space', (
    t,
  ) async {
    final f = Fixture();
    await io(t, () => ui.start(f, signedIn: false));
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final starts = <Object?>[];
    messenger.setMockMethodCallHandler(MacSecretStore.channel, (call) async {
      if (call.method == 'dragWindow') starts.add(call.arguments);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(MacSecretStore.channel, null),
    );
    await ui.mount(t, f);
    await t.tapAt(const Offset(840, 28));
    await t.tap(find.byTooltip('任务'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 80));
    final filter = find.descendant(
      of: find.byType(AideaPopover),
      matching: find.byType(BackdropFilter),
    );
    expect(filter, findsOneWidget);
    expect(
      find.ancestor(of: filter, matching: find.byType(FadeTransition)),
      findsNothing,
    );
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('关闭'));
    await t.pumpAndSettle();
    expect(starts, [
      [840.0, 28.0],
    ]);
    await t.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets(
    'desktop geometry and reasoning stay in sync across both pickers',
    (t) async {
      final f = Fixture();
      const model = ModelDescriptor(
        'aidea',
        'deepseek-v3',
        name: 'DeepSeek V3',
        supportReasoning: true,
      );
      const alternate = ModelDescriptor(
        'local',
        'alternate',
        name: 'Alternate',
        supportReasoning: true,
      );
      await io(t, () async {
        await f.start(login: false);
        await f.app.settings.save(
          workspace: f.work.path,
          model: model,
          catalog: [model],
          customModels: [alternate],
          providers: [ModelProviderConfig('local', f.url)],
          thinking: ThinkingLevel.medium,
        );
      });
      await ui.mount(t, f);
      expect(
        t.getRect(find.byType(AideaSidebar)),
        const Rect.fromLTWH(8, 8, 236, 804),
      );
      expect(t.getCenter(find.byTooltip('收起侧栏')).dy, 28);
      for (final pill in [
        find.byType(AideaModelPickerPill),
        find.byType(AideaWorkspacePill),
        find.ancestor(
          of: find.byTooltip('任务'),
          matching: find.byType(AideaFloatingToolbar),
        ),
      ]) {
        expect(t.getCenter(pill).dy, 28);
        expect(t.getSize(pill).height, 36);
        expect(
          find.descendant(of: pill, matching: find.byType(AideaGlassSurface)),
          findsOneWidget,
        );
      }
      expect(
        t.getRect(find.byType(AideaTextField)),
        const Rect.fromLTWH(20, 96, 212, 30),
      );
      expect(
        t.getSize(
          find.descendant(
            of: find.byType(AideaEmptyState),
            matching: find.byType(Image),
          ),
        ),
        const Size.square(56),
      );
      expect(t.getSize(find.byType(AideaComposer)).height, 88);
      expect(
        t
            .widget<AideaModelPickerPill>(find.byType(AideaModelPickerPill))
            .provider,
        AideaProvider.deepSeek,
      );
      expect(find.text('思考 中'), findsNothing);
      final trigger = find.text('思考 · 中');
      await t.tap(trigger);
      await t.pumpAndSettle();
      final menu = t.getRect(find.byType(AideaMenu<ThinkingLevel>));
      expect(menu.bottom, lessThan(t.getTopLeft(trigger).dy));
      expect(menu.width, inInclusiveRange(200, 340));
      for (final label in ['关闭', '低', '中', '高']) {
        expect(
          t
              .widget<AideaButtonListItem>(
                find.widgetWithText(AideaButtonListItem, label),
              )
              .checked,
          label == '中',
        );
      }
      await io(t, () => t.tap(find.text('高')));
      await ui.flush(t, () => f.app.settings.thinking == ThinkingLevel.high);
      expect(find.text('思考 高'), findsNothing);
      expect(find.text('思考 · 高'), findsOneWidget);
      await t.tap(find.byType(AideaModelPickerPill));
      await t.pumpAndSettle();
      expect(find.text('关闭'), findsNothing);
      expect(find.text('智慧果'), findsOneWidget);
      expect(find.text('自有 Key'), findsOneWidget);
      expect(find.text('DeepSeek V3 · 支持 4 档 · 在输入栏调整思考级别'), findsOneWidget);
      await io(t, () => t.tap(find.text('Alternate')));
      await ui.flush(t, () => f.app.settings.model?.id == alternate.id);
      await t.pumpAndSettle();
      expect(find.byType(AideaPopover), findsNothing);
      expect(
        t.widget<AideaModelPickerPill>(find.byType(AideaModelPickerPill)).model,
        'Alternate',
      );
      expect(f.app.settings.thinking, ThinkingLevel.high);
      expect(find.text('思考 · 高'), findsOneWidget);
      await t.tap(find.byType(AideaModelPickerPill));
      await t.pumpAndSettle();
      expect(find.text('Alternate · 支持 4 档 · 在输入栏调整思考级别'), findsOneWidget);
      await io(t, () => t.tap(find.text('DeepSeek V3')));
      await ui.flush(t, () => f.app.settings.model?.id == model.id);
      await t.pumpAndSettle();
      expect(
        t.widget<AideaModelPickerPill>(find.byType(AideaModelPickerPill)).model,
        'DeepSeek V3',
      );
      expect(f.app.settings.thinking, ThinkingLevel.high);
      await io(t, () => t.tap(find.text('思考 · 高')));
      await t.pumpAndSettle();
      await io(t, () => t.tap(find.text('关闭')));
      await ui.flush(t, () => f.app.settings.thinking == ThinkingLevel.off);
      expect(
        t
            .widget<AideaModelPickerPill>(find.byType(AideaModelPickerPill))
            .thinking,
        isNull,
      );
      expect(find.text('思考'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'settings sheet aligns its title, close button and category column',
    (t) async {
      final f = Fixture();
      await io(t, () => ui.start(f, signedIn: false));
      await ui.mount(t, f);
      await t.tap(find.byTooltip('设置'));
      await t.pumpAndSettle();
      final sheet = t.getRect(
        find
            .descendant(
              of: find.byType(Dialog),
              matching: find.byType(AideaGlassSurface),
            )
            .first,
      );
      expect(sheet, const Rect.fromLTWH(220, 130, 800, 560));
      expect(
        t.getCenter(find.text('设置')),
        Offset(sheet.center.dx, sheet.top + 27),
      );
      expect(
        t.getTopLeft(find.byTooltip('关闭')),
        sheet.topLeft + const Offset(12, 12),
      );
      expect(t.getTopLeft(find.text('通用').last).dx, sheet.left + 200 + 24);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'sidebar hover, archive, task list, collapsed new chat and enabled tool counts',
    (t) async {
      final f = Fixture();
      await io(t, () async {
        await ui.start(f, signedIn: false);
        await f.app.agent.create('Updated');
      });
      await ui.mount(t, f);
      expect(find.text('今天'), findsOneWidget);
      expect(find.text('已归档'), findsOneWidget);
      final more = find.byTooltip('对话操作');
      expect(more.hitTestable(), findsNothing);
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer();
      await mouse.moveTo(t.getCenter(find.text('Updated')));
      await t.pumpAndSettle();
      expect(more.hitTestable(), findsOneWidget);
      await mouse.removePointer();
      await t.tap(find.byTooltip('任务'));
      await t.pumpAndSettle();
      expect(find.text('查看全部'), findsOneWidget);
      expect(find.text('暂无进行中的任务'), findsOneWidget);
      await t.tap(find.byTooltip('关闭'));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('收起侧栏'));
      await t.pumpAndSettle();
      final create = find.byTooltip('新对话');
      expect(t.getCenter(create).dy, 28);
      expect(t.getCenter(find.byTooltip('打开侧栏')).dy, 28);
      await t.tap(create);
      await t.pumpAndSettle();
      expect(find.byType(AideaEmptyState), findsOneWidget);
      int? count() =>
          t.widget<AideaComposer>(find.byType(AideaComposer)).toolCount;
      expect(count(), 10);
      await io(
        t,
        () => f.app.settings.save(disabledTools: {'read_file', 'run_shell'}),
      );
      await t.pumpAndSettle();
      expect(count(), 8);
      await io(t, () => f.app.settings.save(approval: ApprovalMode.deny));
      await t.pumpAndSettle();
      expect(count(), 4);
      await t.pumpWidget(const SizedBox());
    },
  );
}
