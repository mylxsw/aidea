import 'dart:async';
import 'dart:convert';

import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/account/controller.dart';
import 'package:askaide/v3/app/services.dart';
import 'package:askaide/v3/ui/desktop.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fixture.dart';
import 'review_r2_test.dart' show io, press;
import 'review_regression_test.dart' show flush;

class _DelayedLogin extends Fixture {
  final response = Completer<void>();
  bool submitted = false;
  bool returned = false;

  @override
  Future<void> boot() async {
    app = await V3AppServices.bootstrap(
      directory: support,
      home: root,
      secrets: memory,
      apiBaseUrl: url,
      client: MockClient((request) async {
        final path = request.url.path;
        if (path == '/v1/auth/sign-in') {
          submitted = true;
          await response.future;
          returned = true;
        }
        return http.Response(
          jsonEncode(switch (path) {
            '/v1/auth/2in1/check' => {
              'exist': true,
              'sign_in_method': 'password',
            },
            '/v1/auth/sign-in' => {
              'id': 8,
              'name': 'Late',
              'token': 'late-token',
            },
            '/v1/users/current' => {
              'user': {'id': 7, 'name': 'Sam'},
              'control': {},
            },
            '/v1/users/quota' => {'total': 42, 'details': []},
            '/v2/models' => [],
            _ => throw StateError(path),
          }),
          200,
        );
      }),
    );
    await app.credentialsReady;
  }
}

void main() {
  for (final exit in ['关闭', '自配', '重新认证关闭', '重新认证返回']) {
    testWidgets(
      'late password response after $exit cannot change the session',
      (t) async {
        final reauth = exit.startsWith('重新认证');
        final f = _DelayedLogin();
        await io(t, () => f.start(login: reauth));
        final before = f.memory.data[AccountController.sessionKey];
        expect(before != null, reauth);
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(390, 844);
        addTearDown(t.view.reset);
        var switched = false;
        await t.pumpWidget(
          MaterialApp(
            theme: AideaThemeData(
              density: AideaDensity.touch,
              brightness: exit.endsWith('返回')
                  ? Brightness.dark
                  : Brightness.light,
            ).toMaterialTheme(),
            home: Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: AideaButton(
                    '登录入口',
                    onPressed: () => showAccount(
                      context,
                      f.app,
                      () => switched = true,
                      reauth: reauth,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await t.tap(find.text('登录入口'));
        await t.pumpAndSettle();
        expect(
          find.ancestor(
            of: find.byType(AideaAuthCard),
            matching: find.byType(AideaAuthBackground),
          ),
          findsOneWidget,
        );
        await t.enterText(find.byType(EditableText).first, 'user@example.com');
        await t.ensureVisible(find.byType(AideaCheckbox));
        await t.tap(find.byType(AideaCheckbox));
        await t.pumpAndSettle();
        await press(t, '继续');
        await flush(t, () => find.text('密码登录').evaluate().isNotEmpty);
        await t.tap(find.text('密码登录'));
        await t.pumpAndSettle();
        await t.enterText(find.byKey(const ValueKey('password')), 'test-only');
        await press(t, '登录');
        await t.pump();
        for (var i = 0; i < 50 && !f.submitted; i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await t.pump();
        }
        expect(f.submitted, isTrue);
        if (reauth) {
          t.view.physicalSize = const Size(844, 390);
          t.view.viewInsets = const FakeViewPadding(bottom: 170);
          await t.pump(const Duration(milliseconds: 350));
          expect(find.byType(AideaAuthBackground), findsOneWidget);
        }
        if (exit == '自配') {
          await t.ensureVisible(find.text('使用自配模型'));
          await t.tap(find.text('使用自配模型'));
        } else if (exit.endsWith('返回')) {
          await t.binding.handlePopRoute();
        } else {
          await t.tap(find.byTooltip('关闭'));
        }
        // Complete once during the route transition, once after disposal.
        if (exit.endsWith('返回')) await t.pumpAndSettle();
        f.response.complete();
        await flush(t, () => f.returned);
        expect(find.byType(AideaAuthCard), findsNothing);
        expect(switched, exit == '自配');
        expect(f.app.account.api.sessionToken(), before);
        expect(f.memory.data[AccountController.sessionKey], before);
        await t.pumpWidget(const SizedBox());
        await io(t, () async {
          await f.app.dispose();
          await f.boot();
          expect(f.app.account.api.sessionToken(), before);
        });
      },
    );
  }
}
