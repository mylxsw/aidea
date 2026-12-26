import 'dart:async';
import 'dart:io';

import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/app/bootstrap.dart' as product;
import 'package:askaide/v3/app/services.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:askaide/v3/scheduling/local_schedule_service.dart';
import 'package:askaide/v3/account/controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fixture.dart' show Memory;
import 'review_r2_test.dart' show io, press;
import 'review_regression_test.dart' show flush;
import 'schedules_page_test.dart' show count, openSchedulePage;

class _IdentityHost extends ChangeNotifier implements LocalScheduleHost {
  _IdentityHost(this.account, this.workspace, this.model) {
    account.addListener(notifyListeners);
  }

  final AccountController account;
  final String workspace;
  final ModelDescriptor model;

  @override
  ScheduleAuthority? get authority {
    final id = account.user?.user.id;
    return id == null
        ? null
        : (ownerId: '$id', deviceId: 'isolated', epoch: account.sessionEpoch);
  }

  @override
  Future<ScheduleTarget?> resolveTarget(String conversationId) async => (
    workspace: workspace,
    providerId: model.provider,
    modelId: model.id,
    reasoningId: 'default',
  );

  @override
  Future<ScheduleReadiness> check(LocalSchedulePlan plan) async =>
      ScheduleReadiness.ready;

  @override
  Future<ScheduleResult> execute(ScheduleInvocation invocation) async =>
      throw StateError('This test does not advance to a due date');

  @override
  Future<ScheduleResult?> recover(ScheduleInvocation invocation) async =>
      throw StateError('This test does not advance to a due date');

  @override
  void dispose() {
    account.removeListener(notifyListeners);
    super.dispose();
  }
}

void main() {
  testWidgets(
    'schedule sidebar distinguishes unconfirmed identity and a verified empty list',
    (tester) async {
      final root = Directory.systemTemp.createTempSync(
        'aidea-schedule-identity-',
      );
      final work = Directory('${root.path}/work')..createSync();
      final support = Directory('${root.path}/app');
      late V3AppServices app;
      late _IdentityHost host;
      var identity = Completer<http.Response>();
      var identities = 0;
      var signIns = 0;
      const model = ModelDescriptor('fixture-provider', 'fixture-model');

      http.Response profile(int id) =>
          http.Response('{"user":{"id":$id},"control":{}}', 200);
      await io(tester, () async {
        final secrets = Memory();
        await secrets.write(AccountController.sessionKey, 'isolated-A');
        app = await V3AppServices.bootstrap(
          directory: support,
          home: root,
          secrets: secrets,
          apiBaseUrl: 'http://127.0.0.1:9',
          client: MockClient((request) async {
            switch (request.url.path) {
              case '/v1/users/current':
                identities++;
                return identity.future;
              case '/v1/users/quota':
                return http.Response('{"total":42,"details":[]}', 200);
              case '/v1/auth/2in1/check':
                return http.Response(
                  '{"exist":true,"sign_in_method":"password"}',
                  200,
                );
              case '/v1/auth/sign-in':
                signIns++;
                return http.Response(
                  '{"id":8,"name":"B","token":"isolated-B-$signIns"}',
                  200,
                );
              default:
                return http.Response('{}', 200);
            }
          }),
          localScheduleHost: (_, account) => host = _IdentityHost(
            account,
            work.resolveSymbolicLinksSync(),
            model,
          ),
          localScheduleClock: () => DateTime.utc(2027, 1, 3, 23),
        );
      });
      addTearDown(() async {
        if (!identity.isCompleted) identity.complete(profile(8));
        product.services = null;
        tester.view.reset();
        await app.dispose();
        host.dispose();
        await root.delete(recursive: true);
      });
      product.services = Future.value(app);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      await tester.pumpWidget(const product.AideaApp());
      await flush(
        tester,
        () =>
            identities == 1 && find.byType(AideaComposer).evaluate().isNotEmpty,
      );
      await openSchedulePage(tester);
      final empty = find.text('还没有定时任务');
      final checking = find.text('正在确认账户身份…');
      final unconfirmed = find.text('账户身份尚未确认');
      final retry = find.widgetWithText(AideaButton, '重试');
      final login = find.widgetWithText(AideaButton, '登录');
      expect(empty, findsNothing);
      expect(checking, findsOneWidget);
      expect(retry, findsNothing);
      expect(count(tester), isNull);
      expect(
        tester
            .widget<AideaButton>(find.widgetWithText(AideaButton, '新建'))
            .onPressed,
        isNull,
      );

      await io(tester, () async {
        identity.complete(http.Response('offline', 503));
      });
      await flush(tester, () => app.account.error != null);
      expect(empty, findsNothing);
      expect(unconfirmed, findsOneWidget);
      expect(retry, findsOneWidget);

      identity = Completer<http.Response>();
      final onRetry = tester.widget<AideaButton>(retry).onPressed!;
      final beforeRetry = identities;
      await io(tester, () async {
        await tester.tap(retry);
        // A repeat may arrive before the widget rebuild removes the button.
        onRetry();
        onRetry();
      });
      await flush(tester, () => checking.evaluate().isNotEmpty);
      expect(identities, beforeRetry + 1);
      expect(retry, findsNothing);
      expect(empty, findsNothing);
      await io(tester, () async => identity.complete(profile(7)));
      await flush(tester, () => empty.evaluate().isNotEmpty);
      expect(app.account.user?.user.id, 7);
      expect(
        tester
            .widget<AideaButton>(find.widgetWithText(AideaButton, '新建'))
            .onPressed,
        isNotNull,
      );

      await io(tester, () async {
        final id = await app.agent.create(
          '账号 A 定时对话',
          workspace: work,
          model: model,
        );
        await app.localSchedules!.create(
          ScheduleDraft(
            title: '账号 A 专用计划',
            conversationId: id,
            instruction: '汇总待办',
            rule: ScheduleRule.recurring(
              frequency: ScheduleFrequency.weekdays,
              timeZone: 'Asia/Singapore',
              hour: 9,
              minute: 0,
            ),
          ),
          creationKey: 'identity-test',
        );
      });
      final aPlan = find.text('账号 A 专用计划');
      await flush(tester, () => aPlan.evaluate().isNotEmpty);
      expect(count(tester), '1');

      identity = Completer<http.Response>();
      late Future<void> switchAccount;
      await io(tester, () async {
        switchAccount = app.account.login('B', 'isolated-password');
      });
      await flush(
        tester,
        () => identities >= 3 && checking.evaluate().isNotEmpty,
      );
      expect(aPlan, findsNothing);
      expect(empty, findsNothing);
      expect(count(tester), isNull);
      await io(tester, () async {
        identity.complete(profile(8));
        await switchAccount;
      });
      await flush(tester, () => empty.evaluate().isNotEmpty);
      expect(app.account.user?.user.id, 8);
      expect(aPlan, findsNothing);

      identity = Completer<http.Response>()
        ..complete(http.Response('unauthorized', 401));
      await io(tester, app.account.refresh);
      await flush(tester, () => find.text('登录已失效，请重新登录').evaluate().isNotEmpty);
      expect(retry, findsNothing);
      expect(empty, findsNothing);
      expect(login, findsOneWidget);
      expect(count(tester), isNull);

      identity = Completer<http.Response>()..complete(profile(8));
      await tester.tap(login);
      await flush(
        tester,
        () => find.byType(AideaAuthCard).evaluate().isNotEmpty,
      );
      await tester.enterText(
        find
            .descendant(
              of: find.byType(AideaAuthCard),
              matching: find.byType(TextField),
            )
            .first,
        'schedule-fixture@example.test',
      );
      await tester.tap(find.byType(AideaCheckbox));
      await tester.pumpAndSettle();
      await press(tester, '继续');
      await flush(tester, () => find.text('密码登录').evaluate().isNotEmpty);
      await tester.tap(find.text('密码登录'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('password')),
        'test-only',
      );
      await press(tester, '登录');
      await flush(tester, () => find.byType(AideaAuthCard).evaluate().isEmpty);
      expect(signIns, 2);
      expect(empty, findsOneWidget);

      await io(tester, app.account.logout);
      await flush(tester, () => find.text('登录后查看定时任务').evaluate().isNotEmpty);
      expect(empty, findsNothing);
      expect(count(tester), isNull);
      await tester.tap(login);
      await flush(
        tester,
        () => find.byType(AideaAuthCard).evaluate().isNotEmpty,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );
}
