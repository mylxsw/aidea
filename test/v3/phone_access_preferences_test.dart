import 'dart:async';

import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/ui/desktop.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';
import 'fixtures/phone_access_fixture.dart';

Future<void> _open(
  WidgetTester tester, {
  required bool mobile,
  ControlledPhoneAccess? access,
  Size? size,
  Brightness brightness = Brightness.light,
  double scale = 1,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize =
      size ?? (mobile ? const Size(393, 852) : const Size(1240, 820));
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final fixture = Fixture(mobile: mobile);
  await tester.runAsync(() => fixture.start(login: false));
  final app = MaterialApp(
    theme: AideaThemeData(
      brightness: brightness,
      density: mobile ? AideaDensity.touch : AideaDensity.pointer,
    ).toMaterialTheme(),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(scale)),
      child: child!,
    ),
    home: Desktop(fixture.app),
  );
  await tester.pumpWidget(
    access == null ? app : PhoneAccessScope(access: access, child: app),
  );
  await tester.pumpAndSettle();
  if (find.byTooltip('设置').hitTestable().evaluate().isEmpty) {
    await tester.tap(find.byTooltip('打开侧栏').hitTestable().first);
    await tester.pumpAndSettle();
  }
  await tester.tap(find.byTooltip('设置').hitTestable().first);
  await tester.pumpAndSettle();
  await _tap(tester, mobile ? '电脑' : '手机访问');
}

Future<void> _tap(WidgetTester tester, String text) async {
  final label = find.text(text);
  final overview = find.byKey(const ValueKey('phone-preferences-overview'));
  if (label.evaluate().isEmpty && overview.evaluate().isNotEmpty) {
    await tester.scrollUntilVisible(
      label,
      180,
      scrollable: find.descendant(
        of: overview,
        matching: find.byType(Scrollable),
      ),
    );
  }
  if (label.hitTestable().evaluate().isEmpty) {
    await Scrollable.ensureVisible(tester.element(label.last), alignment: 0.5);
    await tester.pumpAndSettle();
  }
  expect(label.hitTestable(), findsWidgets, reason: text);
  await tester.tap(label.hitTestable().last);
  await tester.pumpAndSettle();
}

Finder _peerButton(String name) => find.descendant(
  of: find.widgetWithText(AideaButtonListItem, name),
  matching: find.widgetWithText(AideaButton, '移除'),
);

Finder _sharing() => find.byWidgetPredicate(
  (widget) => widget is AideaSwitch && widget.label == '允许手机访问',
);

void main() {
  for (final mode in ['empty', 'retryEmpty', 'scopeBounce', 'offlineBounce']) {
    testWidgets('review: selection must clear on $mode', (tester) async {
      final access = ControlledPhoneAccess(mobile: true);
      await _open(tester, mobile: true, access: access);
      await _tap(tester, qaComputer.name);
      await _tap(tester, qaProject.name);
      final selected = find.text('在线 · 局域网 · QA 晨报');
      expect(selected, findsOneWidget);
      if (mode == 'scopeBounce') {
        access.scope = 2;
        access.publish(devices: []);
        access.scope = 1;
        access.publish();
      } else if (mode == 'offlineBounce') {
        access.publish(devices: [qaOffline]);
        access.publish();
      } else {
        access.projectEmpty = true;
        access.projectError = mode == 'retryEmpty';
        await _tap(tester, qaComputer.name);
        if (access.projectError) {
          expect(find.text('无法读取已授权项目'), findsOneWidget);
          access.projectError = false;
          await _tap(tester, '重试');
        }
        expect(find.text('没有已授权的项目'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      }
      await tester.pumpAndSettle();
      final count = selected.evaluate().length;
      await tester.pumpWidget(const SizedBox());
      expect(
        count,
        0,
        reason: 'QA 晨报 should no longer be selected after $mode',
      );
    });
  }
  testWidgets('project re-read reconciles the selection by ID', (tester) async {
    final access = ControlledPhoneAccess(mobile: true);
    await _open(tester, mobile: true, access: access);
    await _tap(tester, qaComputer.name);
    await _tap(tester, qaProject.name);

    const changedName = 'QA 早间报告';
    access.projectGate = Completer<List<PhoneAccessProject>>()
      ..complete([(id: qaProject.id, name: changedName)]);
    await _tap(tester, qaComputer.name);
    expect(find.text(changedName), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('在线 · 局域网 · $changedName'), findsOneWidget);

    access.projectGate = Completer<List<PhoneAccessProject>>()
      ..complete([(id: 'different-project', name: changedName)]);
    await _tap(tester, qaComputer.name);
    expect(find.text(changedName), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('在线 · 局域网 · $changedName'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('review: escape cancels a delayed mobile accept', (tester) async {
    final access = ControlledPhoneAccess(mobile: true)
      ..acceptGate = Completer<void>();
    await _open(tester, mobile: true, access: access);
    await _tap(tester, '添加电脑');
    await _tap(tester, qaComputer.name);
    await tester.enterText(
      find.descendant(
        of: find.byType(AideaSheet),
        matching: find.byType(EditableText),
      ),
      '123456',
    );
    await _tap(tester, '配对');
    expect(find.text('正在连接电脑…'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(access.lastAttempt!.cancellations, 1);
    access.acceptGate!.complete();
    await tester.pumpAndSettle();
    expect(access.loads, 0);
    expect(find.byType(AideaSheet), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('normal entry has no pairing adapter', (tester) async {
    await _open(tester, mobile: false);
    expect(find.text('当前环境暂不可用'), findsOneWidget);
    expect(tester.widget<AideaSwitch>(_sharing()).onChanged, isNull);
    expect(find.text('已配对'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'RM-07/09 sharing, invite, desktop confirmation and per-device removal',
    (tester) async {
      final access = ControlledPhoneAccess()..desktopPrompt = true;
      access.publish();
      await _open(tester, mobile: false, access: access);
      expect(tester.widget<AideaSwitch>(_sharing()).value, isFalse);
      await tester.tap(_sharing());
      await tester.pumpAndSettle();
      expect(find.text('配对码 123456'), findsOneWidget);
      expect(find.text('二维码 5 分钟内有效'), findsOneWidget);
      expect(find.text(qaProject.name), findsOneWidget);
      final confirm = find.widgetWithText(AideaButton, '确认配对');
      expect(tester.widget<AideaButton>(confirm).onPressed, isNull);
      await tester.tap(find.byType(AideaCheckbox));
      await tester.pumpAndSettle();
      await _tap(tester, '确认配对');
      expect(access.confirmed, ['request']);
      expect(access.approvedProjects, {qaProject.id});
      await _tap(tester, '取消配对');
      expect(access.invite, isNull);
      await _tap(tester, '生成配对码');
      expect(access.invite, isNotNull);
      await tester.tap(_sharing());
      await tester.pumpAndSettle();
      expect(access.invite, isNull);
      expect(access.overview.value.devices.single.id, qaPhone.id);
      await tester.tap(_sharing());
      await tester.pumpAndSettle();
      await tester.ensureVisible(_peerButton(qaPhone.name));
      await tester.tap(_peerButton(qaPhone.name));
      await tester.pumpAndSettle();
      await _tap(tester, '取消');
      expect(access.revoked, isEmpty);
      await tester.tap(_peerButton(qaPhone.name));
      await tester.pumpAndSettle();
      await _tap(tester, '移除');
      expect(access.revoked, [qaPhone.id]);
      expect(find.text('还没有配对的手机'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(access.sharing, isTrue);
      expect(access.invite, isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'RM-01/02/03 touch pairing recovers from camera, address and code errors',
    (tester) async {
      final access = ControlledPhoneAccess(mobile: true)..denyCamera = true;
      await _open(tester, mobile: true, access: access);
      expect(find.text('手机访问'), findsNothing);
      await _tap(tester, '添加电脑');
      await _tap(tester, '扫码添加电脑');
      expect(find.text('无法使用相机，可输入地址和配对码'), findsOneWidget);
      await _tap(tester, '输入地址');
      final sheetInputs = find.descendant(
        of: find.byType(AideaSheet),
        matching: find.byType(EditableText),
      );
      await tester.enterText(sheetInputs.first, 'other');
      await tester.enterText(sheetInputs.last, '000000');
      await _tap(tester, '配对');
      expect(find.text('找不到设备，请检查地址和连接后重试'), findsOneWidget);
      await tester.enterText(sheetInputs.first, 'qa-mac');
      await _tap(tester, '配对');
      expect(find.text('配对码不正确，请重试'), findsOneWidget);
      expect(
        tester.widget<EditableText>(sheetInputs.first).controller.text,
        'qa-mac',
      );
      expect(
        tester.widget<EditableText>(sheetInputs.last).controller.text,
        '000000',
      );
      await tester.enterText(sheetInputs.last, '123456');
      await _tap(tester, '配对');
      expect(find.text('等待电脑确认…'), findsOneWidget);
      expect(access.loads, 0);
      access.lastAttempt!.show(PhonePairPhase.readyToConfirm);
      await tester.pumpAndSettle();
      await _tap(tester, '确认配对');
      expect(find.text('已配对'), findsOneWidget);
      access.projectError = true;
      await _tap(tester, '查看已授权项目');
      expect(find.text('无法读取已授权项目'), findsOneWidget);
      access.projectError = false;
      access.projectEmpty = true;
      await _tap(tester, '重试');
      expect(find.text('没有已授权的项目'), findsOneWidget);
      expect(access.lastAttempt!.cancellations, 0);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('RM-01 Escape cancels an open scan on the wide touch layout', (
    tester,
  ) async {
    final access = ControlledPhoneAccess(mobile: true);
    await _open(
      tester,
      mobile: true,
      access: access,
      size: const Size(1180, 820),
      brightness: Brightness.dark,
      scale: 1.6,
    );
    await _tap(tester, '添加电脑');
    await _tap(tester, '扫码添加电脑');
    expect(find.text('对准电脑上的二维码'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(access.lastAttempt!.cancellations, 1);
    expect(find.byType(AideaSheet), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'RM-08 offline removal and invalidation ignore late project data',
    (tester) async {
      final access = ControlledPhoneAccess(mobile: true);
      await _open(tester, mobile: true, access: access);
      await _tap(tester, qaComputer.name);
      await _tap(tester, qaProject.name);
      expect(find.text('在线 · 局域网 · QA 晨报'), findsOneWidget);
      const other = (
        id: 'second',
        name: 'QA 第二台电脑',
        status: '在线 · 局域网',
        online: true,
      );
      access.publish(devices: [qaComputer, qaOffline, other]);
      await tester.pumpAndSettle();
      await _tap(tester, other.name);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('在线 · 局域网 · QA 晨报'), findsNothing);

      await tester.tap(_peerButton(qaOffline.name));
      await tester.pumpAndSettle();
      await _tap(tester, '移除');
      expect(access.revoked, [qaOffline.id]);
      expect(find.text(qaOffline.name), findsNothing);
      expect(find.text('撤销待同步'), findsOneWidget);
      expect(find.text(qaComputer.name), findsOneWidget);
      access.projectGate = Completer<List<PhoneAccessProject>>();
      await tester.tap(find.text(qaComputer.name));
      await tester.pump(const Duration(milliseconds: 350));
      access.scope = 2;
      access.publish();
      access.projectGate!.complete([qaProject]);
      await tester.pumpAndSettle();
      expect(find.text('电脑已断开或访问已失效，请重新连接'), findsOneWidget);
      expect(find.text(qaProject.name), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
