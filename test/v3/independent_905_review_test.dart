import 'dart:convert';
import 'dart:io';
import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/capabilities/config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart';
import 'review_r2_test.dart' show io, press;
import 'review_regression_test.dart' as ui;

Future<void> tap(WidgetTester t, String label) async {
  final target = find.text(label).first;
  await t.ensureVisible(target);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pumpAndSettle();
}

Future<void> open(WidgetTester t, Fixture f, String tab) async {
  await ui.mount(t, f);
  await t.tap(find.byTooltip('设置'));
  await t.pumpAndSettle();
  await tap(t, tab);
}

Future<void> addProvider(WidgetTester t, Fixture f) async {
  await open(t, f, '模型与服务商');
  await tap(t, '添加服务商');
  await tap(t, '自定义兼容服务');
  await t.enterText(find.byKey(const ValueKey('显示名称')), 'Local');
  await t.enterText(find.byKey(const ValueKey('Base URL')), '${f.url}/v1');
  await t.enterText(find.byKey(const ValueKey('API Key')), 'example');
}

void main() {
  testWidgets('check save after an explicit 401 with unchanged draft', (
    t,
  ) async {
    final f = Fixture();
    await io(t, () async {
      await f.start(login: false);
      f.server.listen((r) async {
        r.response.statusCode = 401;
        await r.response.close();
      });
    });
    await addProvider(t, f);
    await tap(t, '没找到？手动补充模型 ID');
    await t.enterText(find.byKey(const ValueKey('模型 ID')), 'm1');
    await tap(t, '添加模型');
    await press(t, '连接并获取模型');
    await ui.flush(
      t,
      () => find.textContaining('HTTP 401').evaluate().isNotEmpty,
    );
    expect(f.memory.data, isEmpty);
    final save = find.widgetWithText(AideaButton, '保存');
    if (save.evaluate().isNotEmpty &&
        t.widget<AideaButton>(save.last).onPressed != null) {
      await press(t, '保存');
      await t.pump();
      await ui.flush(
        t,
        () =>
            save.evaluate().isEmpty ||
            find.textContaining('HTTP 401').evaluate().isNotEmpty,
      );
    }
    await t.pumpWidget(const SizedBox());
    await io(t, () async {
      await f.app.dispose();
      await f.boot();
    });
    expect(
      [
        f.app.settings.providers.length,
        f.app.settings.customModels.length,
        f.memory.data.length,
      ],
      [0, 0, 0],
      reason: 'expected no provider, model or credential stored',
    );
  });
  testWidgets('check design mcpServers JSON import', (t) async {
    final f = Fixture();
    await io(t, () => ui.start(f, signedIn: false));
    await open(t, f, 'MCP 服务器');
    await tap(t, '添加 MCP 服务器');
    await tap(t, '自定义');
    await tap(t, 'JSON 配置');
    await t.enterText(
      find.byKey(const ValueKey('JSON')),
      jsonEncode({
        'mcpServers': {
          'notes': {
            'command': 'npx',
            'args': ['-y', 'example'],
          },
        },
      }),
    );
    await tap(t, '按 JSON 填写上面的表单');
    final id = t
        .widget<AideaTextField>(find.byKey(const ValueKey('ID')))
        .controller!
        .text;
    final invalid = find.text('JSON 配置无效').evaluate().isNotEmpty;
    await t.pumpWidget(const SizedBox());
    expect([id, invalid], ['notes', false]);
  });
  testWidgets('check server status with saved credentials on settings open', (
    t,
  ) async {
    final f = Fixture();
    await io(t, () async {
      await ui.start(f, signedIn: false);
      await f.app.capabilities.saveDraft(
        McpServer(
          'notes',
          McpType.streamableHttp,
          url: '${f.url}/mcp',
          secretEnv: ['NOTE_TOKEN'],
          headers: {'Authorization': r'Bearer ${NOTE_TOKEN}'},
        ),
        {'NOTE_TOKEN': 'example'},
      );
    });
    await open(t, f, 'MCP 服务器');
    expect(f.memory.data.length, 1);
    final needsLogin = find.text('需要登录').evaluate().isNotEmpty;
    await t.pumpWidget(const SizedBox());
    expect(
      needsLogin,
      isFalse,
      reason: 'no failed auth, credentials already supplied',
    );
  });
  testWidgets(
    'check model list on switching discovery address in a new draft',
    (t) async {
      final f = Fixture();
      await io(t, () async {
        await f.start(login: false);
        f.server.listen((r) async {
          final m = r.uri.path == '/v1/models' ? 'alpha' : 'beta';
          r.response.write(
            jsonEncode({
              'data': [
                {'id': m},
              ],
            }),
          );
          await r.response.close();
        });
      });
      await addProvider(t, f);
      await press(t, '连接并获取模型');
      await ui.flush(t, () => find.text('alpha').evaluate().isNotEmpty);
      await tap(t, '设为默认');
      await t.enterText(
        find.byKey(const ValueKey('Base URL')),
        '${f.url}/other',
      );
      await press(t, '连接并获取模型');
      await ui.flush(t, () => find.text('beta').evaluate().isNotEmpty);
      final stale = find.text('alpha').evaluate().isNotEmpty;
      final oldDefault = find.text('默认').evaluate().isNotEmpty;
      await t.pumpWidget(const SizedBox());
      expect([stale, oldDefault], [false, false]);
    },
  );
  testWidgets('check switching to blank Skill template', (t) async {
    final f = Fixture();
    await io(t, () => ui.start(f, signedIn: false));
    await open(t, f, 'Skills');
    await tap(t, '新建 Skill');
    await tap(t, '空白模板');
    expect(find.text('写周报'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });
  test(
    'a trigger containing a colon should survive saving and scanning',
    () async {
      final f = Fixture();
      await f.start(login: false);
      final c = f.app.capabilities;
      const trigger = '周报: 总结本周';
      await c.createSkill(
        f.work,
        SkillDraft('report', [trigger], ['汇总工作'], {}),
      );
      expect(
        File('${f.work.path}/.agents/skills/report/SKILL.md').existsSync(),
        isTrue,
      );
      expect((await c.scan(f.work)).map((s) => s.description).toList(), [
        trigger,
      ]);
    },
  );
  test('invalid Skill name should fail before creating a file', () async {
    final f = Fixture();
    await f.start(login: false);
    final c = f.app.capabilities;
    var rejected = false;
    try {
      await c.createSkill(
        f.work,
        SkillDraft('daily--report', ['总结本周'], ['汇总工作'], {}),
      );
    } on StateError {
      rejected = true;
    }
    final saved = File(
      '${f.work.path}/.agents/skills/daily--report/SKILL.md',
    ).existsSync();
    final scanned = (await c.scan(
      f.work,
    )).any((s) => s.name == 'daily--report');
    expect([rejected, saved, scanned], [true, false, false]);
  });
  testWidgets('check usage first loaded after sign in on the quota tab', (
    t,
  ) async {
    final f = Fixture();
    await io(t, () => ui.start(f, signedIn: false));
    await open(t, f, '智慧果与邀请');
    expect(find.text('登录 AIdea'), findsWidgets);
    await io(t, () => f.app.account.login('sample', 'demo'));
    await t.pumpAndSettle();
    expect(find.text('使用统计'), findsOneWidget);
    final before = find.text('today').evaluate().length;
    await tap(t, '使用明细');
    await t.pumpAndSettle();
    final after = find.text('today').evaluate().length;
    await t.pumpWidget(const SizedBox());
    expect(
      [before, after],
      [1, 1],
      reason: 'should load usage immediately on sign-in',
    );
  });
  testWidgets('check opening account and security entry', (t) async {
    final f = Fixture();
    await io(t, () => ui.start(f));
    await open(t, f, '账户与安全');
    await tap(t, '系统通知与账户管理');
    final quotaTitle = find.text('智慧果').evaluate().length;
    final password = find.text('修改密码').evaluate().length;
    await t.pumpWidget(const SizedBox());
    expect([quotaTitle, password], [0, 1]);
  });
}
