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
  final settings = find.byTooltip('设置');
  if (settings.hitTestable().evaluate().isEmpty) {
    await tester.tap(find.byTooltip('打开侧栏').hitTestable().first);
    await tester.pumpAndSettle();
  }
  if (settings.hitTestable().evaluate().isEmpty) {
    await Scrollable.ensureVisible(tester.element(settings.first));
    await tester.pumpAndSettle();
  }
  await tester.tap(settings.hitTestable().first);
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
  for (final leaveSettings in [false, true]) {
    testWidgets(
      'device removal closes on ${leaveSettings ? 'leaving settings' : 'account change'} without revoking',
      (tester) async {
        final access = ControlledPhoneAccess(mobile: true);
        await _open(tester, mobile: true, access: access);
        final row = find.widgetWithText(AideaButtonListItem, qaComputer.name);
        final settings = ModalRoute.of(tester.element(row))!;
        await tester.tap(_peerButton(qaComputer.name));
        await tester.pumpAndSettle();
        final confirmation = find.text('移除这台设备？');
        expect(confirmation, findsOneWidget);
        if (leaveSettings) {
          settings.navigator!.removeRoute(settings);
        } else {
          access.scope = 2;
          access.publish();
        }
        await tester.pumpAndSettle();
        expect(confirmation, findsNothing);
        expect(access.revoked, isEmpty);
        expect(access.overview.value.devices, contains(qaComputer));
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  for (final scale in [1.6, 1.94]) {
    testWidgets(
      'landscape keyboard keeps each focused pairing field editable at $scale',
      (tester) async {
        final access = ControlledPhoneAccess(mobile: true);
        addTearDown(tester.view.resetViewInsets);
        await _open(
          tester,
          mobile: true,
          access: access,
          size: const Size(393, 852),
          scale: scale,
        );
        await _tap(tester, '添加电脑');
        await _tap(tester, '输入地址');
        tester.view.physicalSize = const Size(852, 393);
        await tester.pumpAndSettle();
        final fields = find.descendant(
          of: find.byType(AideaSheet),
          matching: find.byType(EditableText),
        );
        await tester.showKeyboard(fields.first);
        tester.view.viewInsets = const FakeViewPadding(bottom: 208);
        await tester.pumpAndSettle();
        for (final (field, value) in [
          (fields.first, '127.0.0.1'),
          (fields.last, '123456'),
        ]) {
          await tester.showKeyboard(field);
          await tester.pumpAndSettle();
          final editor = tester.widget<EditableText>(field);
          expect(editor.focusNode.hasPrimaryFocus, isTrue);
          await tester.tap(field.hitTestable(at: const Alignment(0, .8)));
          tester.testTextInput.enterText(value);
          await tester.pump();
          expect(editor.controller.text, value);
        }
        await tester.pumpWidget(const SizedBox());
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }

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
      expect(find.text('等待手机确认…'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is AideaStatusBadge && widget.status == AideaStatus.ok,
        ),
        findsOneWidget,
      );
      await _tap(tester, '取消配对');
      expect(access.invite, isNull);
      expect(find.text('等待手机确认…'), findsNothing);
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

  testWidgets('phone computers have their own settings group and count', (
    tester,
  ) async {
    final access = ControlledPhoneAccess(mobile: true);
    await _open(tester, mobile: true, access: access);
    await tester.tap(find.byTooltip('返回').hitTestable());
    await tester.pumpAndSettle();
    final row = find.widgetWithText(AideaButtonListItem, '电脑');
    await tester.scrollUntilVisible(
      row,
      180,
      scrollable: find.descendant(
        of: find.byKey(const ValueKey('phone-preferences-overview')),
        matching: find.byType(Scrollable),
      ),
    );
    final group = find.ancestor(
      of: row,
      matching: find.byType(AideaGroupedSurface),
    );
    expect(
      tester.widget<AideaGroupedSurface>(group.first).children,
      hasLength(1),
    );
    expect(tester.widget<AideaButtonListItem>(row).value, '2 台');
    access.publish(devices: [qaComputer]);
    await tester.pumpAndSettle();
    expect(tester.widget<AideaButtonListItem>(row).value, '1 台');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an expired invite cannot confirm a pending phone', (
    tester,
  ) async {
    final access = ControlledPhoneAccess()
      ..desktopPrompt = true
      ..inviteExpiry = DateTime.now().add(const Duration(seconds: 30));
    await _open(tester, mobile: false, access: access);
    await tester.tap(_sharing());
    await tester.pumpAndSettle();
    await tester.tap(find.byType(AideaCheckbox));
    await tester.pumpAndSettle();
    expect(find.text('确认配对'), findsOneWidget);

    await tester.pump(const Duration(seconds: 31));
    expect(find.text('确认配对'), findsNothing);
    expect(find.text('配对二维码已过期'), findsOneWidget);
    expect(access.confirmed, isEmpty);
    access.inviteExpiry = null;
    await _tap(tester, '重新生成');
    expect(find.text('配对二维码已过期'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  for (final (viewport, scale) in [
    (const Size(393, 852), 1.0),
    (const Size(320, 568), 1.0),
    (const Size(820, 1180), 1.6),
  ]) {
    testWidgets('a pending scan can switch to address entry at $viewport', (
      tester,
    ) async {
      final access = ControlledPhoneAccess(mobile: true)
        ..scanGate = Completer<void>();
      await _open(
        tester,
        mobile: true,
        access: access,
        size: viewport,
        scale: scale,
        brightness: Brightness.dark,
      );
      await _tap(tester, '添加电脑');
      await _tap(tester, '扫码添加电脑');
      expect(find.text('对准电脑上的二维码'), findsOneWidget);
      await _tap(tester, '输入地址');
      expect(access.lastAttempt!.scanStops, 1);
      expect(find.text('电脑端 · 设置 › 手机访问'), findsOneWidget);
      expect(find.text('设备地址'), findsOneWidget);
      access.scanGate!.complete();
      await tester.pumpAndSettle();
      expect(find.text('设备地址'), findsOneWidget);
      expect(find.text('等待电脑确认…'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final brightness in Brightness.values) {
    for (final (action, message, result) in [
      ('扫码添加电脑', '无法启动扫码，请重试', '对准电脑上的二维码'),
      ('配对', '无法提交配对，请重试', '等待电脑确认…'),
      ('确认配对', '无法确认配对，请重试', '查看已授权项目'),
    ]) {
      testWidgets('unexpected $action error stays in the sheet, $brightness', (
        tester,
      ) async {
        final access = ControlledPhoneAccess(mobile: true);
        await _open(
          tester,
          mobile: true,
          access: access,
          size: const Size(320, 568),
          brightness: brightness,
          scale: 1.6,
        );
        await _tap(tester, '添加电脑');
        final attempt = access.lastAttempt!;
        final sheet = find.byType(AideaSheet);
        final field = find.descendant(
          of: sheet,
          matching: find.byType(TextField),
        );
        if (action == '配对') {
          await _tap(tester, qaComputer.name);
          await tester.enterText(field, '123456');
          access.acceptError = true;
        } else if (action == '确认配对') {
          attempt.show(PhonePairPhase.readyToConfirm);
          access.confirmError = true;
          await tester.pumpAndSettle();
        } else {
          access.scanError = true;
        }
        await _tap(tester, action);
        final error = find.descendant(of: sheet, matching: find.text(message));
        expect(error.hitTestable(), findsOneWidget);
        expect(find.text('Unexpected fixture failure'), findsNothing);
        if (action == '配对') {
          expect(tester.widget<TextField>(field).controller!.text, '123456');
        }
        access.scanError = access.acceptError = access.confirmError = false;
        final gate = Completer<void>();
        if (action == '配对') access.acceptGate = gate;
        if (action == '确认配对') access.confirmGate = gate;
        await _tap(tester, '重试');
        if (action != '扫码添加电脑') {
          expect(
            find.text(action == '配对' ? '正在连接电脑…' : '正在确认配对…'),
            findsOneWidget,
          );
          expect(find.text('重试'), findsNothing);
          gate.complete();
          await tester.pumpAndSettle();
        }
        expect(error, findsNothing);
        expect(find.text(result), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(attempt.cancellations, action == '确认配对' ? 0 : 1);
        await tester.pumpWidget(const SizedBox());
      });
    }
  }

  testWidgets(
    'pairing rejects stale retry and keyboard callbacks before rebuild',
    (tester) async {
      final access = ControlledPhoneAccess(mobile: true)..acceptError = true;
      await _open(tester, mobile: true, access: access);
      await _tap(tester, '添加电脑');
      await _tap(tester, qaComputer.name);
      final attempt = access.lastAttempt!;
      final field = find.descendant(
        of: find.byType(AideaSheet),
        matching: find.byType(TextField),
      );
      await tester.enterText(field, '123456');
      await _tap(tester, '配对');
      final retry = tester
          .widget<AideaButton>(find.widgetWithText(AideaButton, '重试'))
          .onPressed!;
      final submit = tester.widget<TextField>(field).onSubmitted!;

      attempt.show(PhonePairPhase.awaitingComputer);
      retry();
      submit('123456');
      // Even a return to the original display in the same frame invalidates it.
      attempt.show(PhonePairPhase.connecting);
      retry();
      submit('123456');
      await tester.pumpAndSettle();
      expect(attempt.acceptCalls, 1);
      expect(find.text('重试'), findsNothing);

      attempt.show(PhonePairPhase.entry, problem: PhonePairProblem.limited);
      await tester.pumpAndSettle();
      expect(find.text('尝试次数已达上限，请在电脑上生成新配对码'), findsOneWidget);
      expect(tester.widget<TextField>(field).controller!.text, '123456');
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('late confirmation failure yields to invitation expiry', (
    tester,
  ) async {
    final access = ControlledPhoneAccess(mobile: true)
      ..confirmError = true
      ..confirmGate = Completer<void>();
    await _open(tester, mobile: true, access: access);
    await _tap(tester, '添加电脑');
    final attempt = access.lastAttempt!;
    attempt.show(PhonePairPhase.readyToConfirm);
    await tester.pumpAndSettle();
    await _tap(tester, '确认配对');
    expect(find.text('正在确认配对…'), findsOneWidget);

    attempt.show(PhonePairPhase.entry, problem: PhonePairProblem.expired);
    access.confirmGate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('配对码已过期，请在电脑上生成新配对码'), findsOneWidget);
    expect(find.text('重试'), findsNothing);
    expect(find.text('确认配对'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('old confirmation failure leaves a new confirmation pending', (
    tester,
  ) async {
    final oldReply = Completer<void>();
    final access = ControlledPhoneAccess(mobile: true)..confirmGate = oldReply;
    await _open(tester, mobile: true, access: access);
    await _tap(tester, '添加电脑');
    final attempt = access.lastAttempt!;
    attempt.show(PhonePairPhase.readyToConfirm, deviceId: 'A');
    await tester.pumpAndSettle();
    await _tap(tester, '确认配对');

    final currentReply = Completer<void>();
    access.confirmGate = currentReply;
    attempt.show(PhonePairPhase.readyToConfirm, deviceId: 'B');
    await tester.pumpAndSettle();
    await _tap(tester, '确认配对');
    oldReply.completeError(StateError('The old confirmation failed'));
    await tester.pumpAndSettle();
    expect(find.text('正在确认配对…'), findsOneWidget);
    expect(find.text('重试'), findsNothing);

    currentReply.complete();
    await tester.pumpAndSettle();
    expect(find.text('已配对'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a rebuilt confirmation button cancels the old gesture', (
    tester,
  ) async {
    final access = ControlledPhoneAccess(mobile: true)..confirmError = true;
    await _open(tester, mobile: true, access: access);
    await _tap(tester, '添加电脑');
    final attempt = access.lastAttempt!;
    final confirm = find.text('确认配对');
    attempt.show(PhonePairPhase.readyToConfirm, deviceId: 'A');
    await tester.pumpAndSettle();
    final oldGesture = await tester.startGesture(tester.getCenter(confirm));
    attempt.show(PhonePairPhase.readyToConfirm, deviceId: 'B');
    await tester.pumpAndSettle();
    await oldGesture.up();
    await tester.pumpAndSettle();
    expect(confirm, findsOneWidget);
    expect(find.text('重试'), findsNothing);
    await _tap(tester, '确认配对');
    expect(find.text('重试'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('reconnected status keeps an in-flight confirmation tap', (
    tester,
  ) async {
    final access = ControlledPhoneAccess(mobile: true);
    await _open(tester, mobile: true, access: access);
    await _tap(tester, '添加电脑');
    final attempt = access.lastAttempt!;
    attempt.show(
      PhonePairPhase.readyToConfirm,
      deviceId: 'mac',
      problem: PhonePairProblem.unreachable,
    );
    await tester.pumpAndSettle();
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('确认配对')),
    );
    attempt.show(PhonePairPhase.readyToConfirm, deviceId: 'mac');
    await tester.pumpAndSettle();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.text('已配对'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an unreachable computer leaves confirmation retryable', (
    tester,
  ) async {
    final access = ControlledPhoneAccess(mobile: true);
    await _open(tester, mobile: true, access: access);
    await _tap(tester, '添加电脑');
    final attempt = access.lastAttempt!;
    final confirm = find.widgetWithText(AideaButton, '确认配对');
    for (final problem in [
      PhonePairProblem.expired,
      PhonePairProblem.cancelled,
      PhonePairProblem.unauthorized,
    ]) {
      attempt.show(PhonePairPhase.readyToConfirm, problem: problem);
      await tester.pumpAndSettle();
      expect(tester.widget<AideaButton>(confirm).onPressed, isNull);
    }
    attempt.show(
      PhonePairPhase.readyToConfirm,
      problem: PhonePairProblem.unreachable,
    );
    await tester.pumpAndSettle();
    expect(find.text('找不到设备，请检查地址和连接后重试'), findsOneWidget);
    await _tap(tester, '确认配对');
    expect(find.text('查看已授权项目'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an early failure replaces the previous code error', (
    tester,
  ) async {
    final access = _EarlyFailureAccess();
    await _open(tester, mobile: true, access: access);
    await _tap(tester, '添加电脑');
    await _tap(tester, qaComputer.name);
    final field = find.descendant(
      of: find.byType(AideaSheet),
      matching: find.byType(TextField),
    );
    await tester.enterText(field, '654321');
    await _tap(tester, '配对');
    expect(find.text('配对码不正确，请重试'), findsOneWidget);
    access.failEarly = true;
    await tester.enterText(field, '123456');
    await _tap(tester, '配对');
    expect(find.text('无法提交配对，请重试'), findsOneWidget);
    expect(find.text('配对码不正确，请重试'), findsNothing);
    expect(tester.widget<TextField>(field).controller!.text, '123456');
    access.failEarly = false;
    await _tap(tester, '重试');
    expect(find.text('等待电脑确认…'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an early failure replaces the previous connection error', (
    tester,
  ) async {
    final access = _EarlyFailureAccess();
    await _open(tester, mobile: true, access: access);
    await _tap(tester, '添加电脑');
    await _tap(tester, '输入地址');
    final fields = find.descendant(
      of: find.byType(AideaSheet),
      matching: find.byType(TextField),
    );
    await tester.enterText(fields.first, 'unknown-computer');
    await tester.enterText(fields.last, '123456');
    await _tap(tester, '配对');
    expect(find.text('找不到设备，请检查地址和连接后重试'), findsOneWidget);

    access.failEarly = true;
    await tester.enterText(fields.first, 'qa-mac');
    await _tap(tester, '配对');
    expect(find.text('无法提交配对，请重试'), findsOneWidget);
    expect(find.text('找不到设备，请检查地址和连接后重试'), findsNothing);
    expect(tester.widget<TextField>(fields.first).controller!.text, 'qa-mac');
    access.failEarly = false;
    await _tap(tester, '重试');
    expect(find.text('等待电脑确认…'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a stopped scan cannot cover the form with a late error', (
    tester,
  ) async {
    final access = ControlledPhoneAccess(mobile: true)
      ..scanGate = Completer<void>();
    await _open(tester, mobile: true, access: access);
    await _tap(tester, '添加电脑');
    await _tap(tester, '扫码添加电脑');
    await _tap(tester, '输入地址');
    access.scanGate!.completeError(StateError('Unexpected fixture failure'));
    await tester.pumpAndSettle();
    expect(find.text('设备地址'), findsOneWidget);
    expect(find.text('无法启动扫码，请重试'), findsNothing);
    expect(find.text('Unexpected fixture failure'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final brightness in Brightness.values) {
    testWidgets('scan stop failure stays in the sheet at 320 pt, $brightness', (
      tester,
    ) async {
      final access = ControlledPhoneAccess(mobile: true)
        ..scanGate = Completer<void>()
        ..stopScanError = true;
      await _open(
        tester,
        mobile: true,
        access: access,
        size: const Size(320, 568),
        brightness: brightness,
        scale: 1.6,
      );
      await _tap(tester, '添加电脑');
      await _tap(tester, '扫码添加电脑');
      await _tap(tester, '输入地址');
      final attempt = access.lastAttempt!;
      final failure = find.descendant(
        of: find.byType(AideaSheet),
        matching: find.text('无法停止扫码，请重试'),
      );
      final retry = find.descendant(
        of: find.byType(AideaSheet),
        matching: find.text('重试'),
      );

      expect(failure.hitTestable(), findsOneWidget);
      expect(retry.hitTestable(), findsOneWidget);
      expect(find.text('Fixture camera stop failed'), findsNothing);
      expect(attempt.scanStops, 1);

      access.stopScanGate = Completer<void>();
      await _tap(tester, '重试');
      expect(find.text('正在停止扫码…'), findsOneWidget);
      expect(retry, findsNothing);
      expect(attempt.scanStops, 2);
      access.stopScanError = false;
      access.stopScanGate!.complete();
      await tester.pumpAndSettle();
      expect(failure, findsNothing);
      expect(find.text('设备地址'), findsOneWidget);
      access.scanGate!.complete();
      await tester.pumpAndSettle();
      expect(find.text('设备地址'), findsOneWidget);
      expect(find.text('等待电脑确认…'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('closing the sheet during a scan stop retry cancels once', (
    tester,
  ) async {
    final access = ControlledPhoneAccess(mobile: true)
      ..scanGate = Completer<void>()
      ..stopScanError = true;
    await _open(tester, mobile: true, access: access);
    await _tap(tester, '添加电脑');
    await _tap(tester, '扫码添加电脑');
    await _tap(tester, '输入地址');

    access.stopScanGate = Completer<void>();
    await _tap(tester, '重试');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(AideaSheet), findsNothing);
    final attempt = access.lastAttempt!;
    expect(attempt.cancellations, 1);
    access.stopScanGate!.complete();
    access.scanGate!.complete();
    await tester.pumpAndSettle();
    expect(attempt.cancellations, 1);
    expect(find.text('无法停止扫码，请重试'), findsNothing);
    expect(find.text('Fixture camera stop failed'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'six-digit numeric input shows only the current validation error',
    (tester) async {
      final access = ControlledPhoneAccess(mobile: true);
      await _open(tester, mobile: true, access: access);
      await _tap(tester, '添加电脑');
      await _tap(tester, qaComputer.name);
      final field = find.descendant(
        of: find.byType(AideaSheet),
        matching: find.byType(TextField),
      );
      expect(
        tester.widget<TextField>(field).keyboardType,
        TextInputType.number,
      );
      await tester.enterText(field, '12a345678');
      expect(tester.widget<TextField>(field).controller!.text, '123456');
      await tester.enterText(field, '000000');
      await _tap(tester, '配对');
      expect(find.text('配对码不正确，请重试'), findsOneWidget);
      await tester.enterText(field, '12345');
      await tester.pumpAndSettle();
      expect(find.text('配对码不正确，请重试'), findsNothing);
      await _tap(tester, '配对');
      expect(find.text('请输入六位配对码'), findsOneWidget);
      expect(find.text('配对码不正确，请重试'), findsNothing);
      await tester.enterText(field, '123456');
      await tester.pumpAndSettle();
      expect(find.text('请输入六位配对码'), findsNothing);
      await _tap(tester, '配对');
      expect(find.text('等待电脑确认…'), findsOneWidget);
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
    'account change invalidates pairing until the sheet is reopened',
    (tester) async {
      final access = ControlledPhoneAccess(mobile: true);
      await _open(tester, mobile: true, access: access);
      await _tap(tester, '添加电脑');
      await _tap(tester, qaComputer.name);
      final code = find.descendant(
        of: find.byType(AideaSheet),
        matching: find.byType(EditableText),
      );
      await tester.enterText(code, '123456');
      final previous = access.lastAttempt!;

      // Report both identity changes before the route has a chance to rebuild.
      access.scope = 2;
      access.publish(devices: []);
      access.scope = 1;
      access.publish();
      await tester.pumpAndSettle();

      expect(find.text('账户或设备访问已变更，请关闭后重试'), findsOneWidget);
      expect(find.text('配对').hitTestable(), findsNothing);
      expect(previous.cancellations, 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(previous.cancellations, 1);

      await _tap(tester, '添加电脑');
      expect(access.lastAttempt, isNot(same(previous)));
      await _tap(tester, qaComputer.name);
      await tester.enterText(code, '123456');
      await _tap(tester, '配对');
      expect(find.text('等待电脑确认…'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(access.lastAttempt!.cancellations, 1);
      await tester.pumpWidget(const SizedBox());
    },
  );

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

class _EarlyFailureAccess extends ControlledPhoneAccess {
  _EarlyFailureAccess() : super(mobile: true);

  bool failEarly = false;

  @override
  ControlledPhonePairing startPairing() =>
      lastAttempt = _EarlyFailurePairing(this);
}

class _EarlyFailurePairing extends ControlledPhonePairing {
  _EarlyFailurePairing(_EarlyFailureAccess super.owner);

  @override
  Future<void> accept({
    String? deviceId,
    required String address,
    required String code,
  }) async {
    if ((owner as _EarlyFailureAccess).failEarly) {
      throw StateError('Unexpected fixture failure');
    }
    await super.accept(deviceId: deviceId, address: address, code: code);
  }
}
