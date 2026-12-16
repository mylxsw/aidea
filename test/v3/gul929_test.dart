import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:askaide/v3/app/services.dart';
import 'package:http/testing.dart';
import 'package:http/http.dart' as http;
import 'fixture.dart';
import 'independent_905_review_test.dart' show open, tap;
import 'review_r2_test.dart' show io;
import 'review_regression_test.dart' as ui;

// Local sample matching server/controllers/users.go:477-500 on cf32d690.
class QuotaFixture extends Fixture {
  @override
  Future<void> boot() async {
    app = await V3AppServices.bootstrap(
      directory: support,
      home: root,
      secrets: memory,
      apiBaseUrl: url,
      client: MockClient(
        (r) async => http.Response(
          jsonEncode(switch (r.url.path) {
            '/v1/users/current' => {
              'user': {'id': 7, 'name': 'Alex', 'invite_code': 'sample'},
              'control': {},
              'quota': {'rest': 82, 'used': 18, 'quota': 100},
            },
            '/v1/users/quota' => {'total': 3260, 'details': []},
            '/v1/users/quota/usage-stat' => {
              'usages': [
                {'date': '2026-12-16', 'used': -1},
                for (final d in [15, 14, 13, 12, 11, 10])
                  {'date': '2026-12-$d', 'used': d},
              ],
            },
            '/v1/users/quota/usage-stat/2026-12-16' => {
              'data': [
                {'type': 'chat', 'used': 12, 'created_at': '02:42'},
              ],
            },
            '/v1/payment/products' => {'consume': []},
            '/v2/models' => [],
            _ => {'data': []},
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        ),
      ),
    );
  }
}

void main() {
  for (final entry in ['settings', 'sidebar']) {
    testWidgets('quota sentinel should not be shown / $entry', (t) async {
      final f = QuotaFixture();
      await io(t, () => ui.start(f));
      if (entry == 'settings') {
        await open(t, f, '智慧果与邀请');
      } else {
        await ui.mount(t, f);
        await tap(t, 'Alex');
        await tap(t, '使用明细');
      }
      await ui.flush(t, () => find.text('2026-12-16').evaluate().isNotEmpty);
      expect(find.text('待统计'), findsNWidgets(2));
      final order = ['近 7 天消耗', '每日免费额度', '使用统计', '2026-12-16', '邀请码'];
      final positions = order
          .map((label) => t.getTopLeft(find.text(label)).dy)
          .toList();
      expect(positions, orderedEquals([...positions]..sort()));
      final negative = find.text('-1').evaluate().length;
      await tap(t, '2026-12-16');
      await ui.flush(t, () => find.text('02:42').evaluate().isNotEmpty);
      expect(find.text('-12'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      expect(
        negative,
        0,
        reason: 'today is pending settlement, detail available',
      );
    });
  }
  testWidgets('sidebar avatar should open account settings (HTML 1843)', (
    t,
  ) async {
    final f = QuotaFixture();
    await io(t, () => ui.start(f));
    await ui.mount(t, f);
    await tap(t, 'Alex');
    final titles = [
      for (final word in ['账户与安全', '智慧果'])
        if (find.text(word).evaluate().isNotEmpty) word,
    ];
    await tap(t, '退出登录');
    await tap(t, '取消');
    expect(f.app.account.signedIn, isTrue);
    await tap(t, '智慧果与邀请');
    await tap(t, '购买智慧果');
    expect(find.text('选择套餐'), findsOneWidget);
    expect(find.text('暂无套餐'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    expect(titles, ['账户与安全']);
  });
}
