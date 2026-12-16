import 'package:aidea_design/aidea_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:askaide/v3/settings/store.dart';
import 'package:askaide/v3/security/secret_store.dart';
import 'fixture.dart';
import 'independent_905_review_test.dart' show open, tap;
import 'review_r2_test.dart' show io;
import 'review_regression_test.dart' as ui;

void main() {
  testWidgets(
    'account actions are reachable directly and cancellation clears drafts',
    (t) async {
      final f = Fixture();
      await io(t, () => ui.start(f));
      await open(t, f, '账户与安全');
      for (final label in [
        '登录与绑定',
        '修改昵称',
        '修改密码',
        '绑定手机号',
        '注销账号',
        '系统通知与账户管理',
      ]) {
        expect(find.text(label), findsOneWidget);
      }
      await tap(t, '修改昵称');
      await t.enterText(find.byType(EditableText).last, '');
      await tap(t, '保存昵称');
      expect(find.text('昵称需要 1 到 16 个字符'), findsOneWidget);
      await tap(t, '取消');
      expect(find.text('昵称需要 1 到 16 个字符'), findsNothing);
      for (final label in ['修改密码', '绑定手机号', '注销账号']) {
        await tap(t, label);
        expect(find.text('发送验证码'), findsOneWidget);
        await tap(t, '返回账户');
      }
      expect(f.destroyAttempts, 0);
      expect(f.app.account.signedIn, isTrue);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'keys precede creation, mask values and allow cancelling deletion',
    (t) async {
      final f = Fixture();
      await io(t, () => ui.start(f));
      await open(t, f, 'AIdea API Key');
      final key = find.textContaining('最近使用时间未提供');
      expect(
        find.ancestor(of: key, matching: find.byType(AideaGroupedSurface)),
        findsOneWidget,
      );
      expect(
        t.getCenter(key).dy,
        lessThan(t.getCenter(find.text('新建 API Key')).dy),
      );
      expect(find.textContaining('sample-0000'), findsNothing);
      await t.tap(find.byTooltip('删除').last);
      await t.pumpAndSettle();
      await tap(t, '取消');
      expect(f.deletedKeys, 0);
      await tap(t, '新建 API Key');
      await tap(t, '取消');
      expect(find.text('创建 API Key'), findsNothing);
      await tap(t, '刷新');
      expect(key, findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'system pages preserve probes, confirm reset and keep providers',
    (t) async {
      final f = Fixture();
      await io(t, () async {
        await ui.start(f);
        await f.app.settings.save(appearance: Appearance.light);
      });
      final s = f.app.settings;
      await open(t, f, '系统与诊断');
      await tap(t, '故障诊断');
      expect(find.text('暂无错误'), findsOneWidget);
      expect(find.text('服务状态'), findsNothing);
      await tap(t, '上传诊断信息');
      await tap(t, '取消');
      await tap(t, '返回');
      await tap(t, '服务状态');
      expect(find.text('故障诊断'), findsNothing);
      f.offline = true;
      await tap(t, '重新检查');
      expect(find.text('检查失败'), findsNWidgets(5));
      await tap(t, '返回');
      await tap(t, '故障诊断');
      expect(find.textContaining('账户资料检查失败'), findsOneWidget);
      await tap(t, '重置系统设置');
      await tap(t, '取消');
      expect(s.appearance, Appearance.light);
      // Start the persistence callback in the real I/O zone.
      final reset = t.widget<AideaButtonListItem>(
        find.widgetWithText(AideaButtonListItem, '重置系统设置'),
      );
      await io(t, () async {
        reset.onPressed!();
      });
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(AideaButton, '重置'));
      await t.pump();
      await ui.flush(t, () => s.appearance == Appearance.system);
      expect(s.providers.single.id, 'local');
      expect(s.customModels.single.id, 'alt');
      await tap(t, '返回');
      await tap(t, '服务状态');
      f.offline = false;
      await tap(t, '重新检查');
      expect(find.textContaining(' ms'), findsNWidgets(5));
      await tap(t, '返回');
      await tap(t, '故障诊断');
      expect(find.text('暂无错误'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'about separates preview label from version and preserves legal routes',
    (t) async {
      final f = Fixture();
      await io(t, () => ui.start(f));
      final calls = <String>[];
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(MacSecretStore.channel, (call) async {
        calls.add('${call.method} ${call.arguments}');
        return true;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(MacSecretStore.channel, null),
      );
      await open(t, f, '关于');
      final version = find.text('版本 ${f.app.account.api.version}');
      expect(version, findsOneWidget);
      expect(
        t.getCenter(version).dx,
        closeTo(t.getCenter(find.text('V3 Personal Agent 预览版')).dx, 1),
      );
      await tap(t, '用户协议');
      await tap(t, '隐私政策');
      expect(calls, ['legal terms-user', 'legal privacy-policy']);
      await tap(t, '开源许可');
      expect(find.byType(LicensePage), findsOneWidget);
      await t.pageBack();
      await t.pumpAndSettle();
      expect(version, findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );
}
