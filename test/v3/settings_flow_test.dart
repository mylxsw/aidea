import 'dart:convert';
import 'dart:io';
import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/capabilities/service.dart';
import 'package:askaide/v3/capabilities/config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart';
import 'package:askaide/v3/settings/store.dart';
import 'review_r2_test.dart' show io, press;
import 'review_regression_test.dart' as ui;

void main() {
  testWidgets('MCP editor rejects inline secrets and retains saved arguments', (
    t,
  ) async {
    final f = Fixture();
    const saved = McpServer(
      'notes',
      McpType.stdio,
      command: 'notes',
      args: ['--readonly'],
    );
    await io(t, () async {
      await ui.start(f, signedIn: false);
      await f.app.capabilities.put(saved);
    });
    await ui.mount(t, f);
    await t.tap(find.byTooltip('设置'));
    await t.pumpAndSettle();

    Future<void> tap(String label) async {
      final target = find.text(label).first;
      await t.ensureVisible(target);
      await t.pumpAndSettle();
      await t.tap(target);
      await t.pumpAndSettle();
    }

    await tap('MCP 服务器');
    await tap('编辑');
    final file = File('${f.support.path}/settings.json');
    final before = file.readAsBytesSync();
    final argument = find.byKey(const ValueKey('参数 1'));
    await t.enterText(argument, '--token=private');
    await tap('保存');
    expect(find.text('保存失败，请检查地址、JSON 格式和钥匙串'), findsOneWidget);
    expect(file.readAsBytesSync(), orderedEquals(before));
    expect(f.app.settings.servers.single.toJson(), saved.toJson());
    await tap('取消');
    await tap('编辑');
    expect(
      t.widget<AideaTextField>(argument).controller!.text,
      saved.args.single,
    );
    await t.pumpWidget(const SizedBox());
  });

  testWidgets(
    'account destruction needs verification, confirmation and successful response',
    (t) async {
      final f = Fixture();
      await io(t, () => ui.start(f));
      await ui.mount(t, f);
      Future<void> tap(String title) async {
        final button = find.text(title).last;
        await t.ensureVisible(button);
        await t.pump();
        await t.pump(const Duration(milliseconds: 450));
        await t.pump();
        await t.tap(button);
        await t.pump();
        await t.pump(const Duration(milliseconds: 450));
        await t.pump();
      }

      await t.tap(find.byTooltip('设置'));
      await t.pumpAndSettle();
      for (final title in ['账户与安全', '系统通知与账户管理', '注销账号', '发送验证码']) {
        await tap(title);
      }
      await t.enterText(find.byType(EditableText).last, '123456');
      await tap('确认');
      await tap('取消');
      expect(f.destroyAttempts, 0);
      f.offline = true;
      await tap('确认');
      await tap('永久注销');
      expect(f.app.account.signedIn, isTrue);
      expect(find.text('操作失败，请检查输入和网络'), findsOneWidget);
      f.offline = false;
      await tap('确认');
      await tap('永久注销');
      expect(f.destroyAttempts, 2);
      expect(f.app.account.signedIn, isFalse);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets('deferred key deletion allows undo, then commits only once', (
    t,
  ) async {
    final f = Fixture();
    await io(t, () => ui.start(f));
    await ui.mount(t, f);
    await t.tap(find.byTooltip('设置'));
    await t.pumpAndSettle();
    await t.tap(find.text('AIdea API Key'));
    await t.pumpAndSettle();
    for (final undo in [true, false]) {
      await t.tap(find.byTooltip('删除').last);
      await t.pumpAndSettle();
      await t.tap(find.text('删除').last);
      await t.pumpAndSettle();
      expect(find.text('撤销'), findsOneWidget);
      expect(f.deletedKeys, 0);
      if (undo) await t.tap(find.text('撤销'));
      for (var i = 0; i < 9; i++) {
        await t.pump(const Duration(seconds: 1));
      }
      await t.pumpAndSettle();
      expect(f.deletedKeys, undo ? 0 : 1);
    }
    await t.pumpWidget(const SizedBox());
  });
  test(
    'diagnostics use public releases, bounded errors and non-destructive reset',
    () async {
      final f = Fixture();
      await f.start();
      expect(await f.app.latestRelease(), 'v3.1.0');
      f.offline = true;
      await f.app.account.refresh();
      expect(
        f.app.account.errors,
        unorderedEquals([contains('账户身份刷新失败'), contains('额度刷新失败')]),
      );
      final s = f.app.settings;
      await s.save(
        modifierSend: true,
        workspace: f.work.path,
        panels: {'test': true},
        disabledTools: {'read_file'},
      );
      await s.save(language: LanguagePreference.english);
      await f.app.dispose();
      await f.boot();
      expect(f.app.settings.language, LanguagePreference.english);
      await f.app.settings.resetPreferences();
      await f.app.dispose();
      await f.boot();
      expect(f.app.settings.language, LanguagePreference.system);
      expect(f.app.settings.modifierSend, isFalse);
      expect(f.app.settings.panels, isEmpty);
      expect(f.app.settings.disabledTools, contains('read_file'));
      expect(f.app.account.signedIn, isTrue);
    },
  );
  testWidgets('settings: daily usage, detail and diagnostic report', (t) async {
    final f = Fixture();
    await io(t, () => ui.start(f));
    await ui.mount(t, f);
    await t.tap(find.byTooltip('设置'));
    await t.pumpAndSettle();
    await t.tap(find.text('智慧果与邀请'));
    await t.pumpAndSettle();
    expect(find.text('剩余 2 / 5'), findsOneWidget);
    await t.tap(find.text('today'));
    await t.pumpAndSettle();
    expect(find.text('返回统计'), findsOneWidget);
    expect(find.text('now'), findsNWidgets(2));
    await t.tap(find.text('AIdea API Key'));
    await t.pumpAndSettle();
    expect(find.textContaining('2026-12-14'), findsOneWidget);
    expect(find.textContaining('最近使用时间未提供'), findsOneWidget);
    expect(find.textContaining('sample-0000'), findsNothing);
    expect(find.text('创建 API Key'), findsNothing);
    await t.tap(find.text('新建 API Key'));
    await t.pumpAndSettle();
    expect(find.text('创建 API Key'), findsOneWidget);
    await t.tap(find.text('系统与诊断'));
    await t.pumpAndSettle();
    expect(find.text('复制诊断信息'), findsNothing);
    await t.tap(find.text('服务状态'));
    await t.pumpAndSettle();
    await t.tap(find.text('重新检查'));
    await t.pumpAndSettle();
    expect(find.textContaining(' ms'), findsNWidgets(5));
    await t.tap(find.text('返回'));
    await t.pumpAndSettle();
    await t.tap(find.text('故障诊断'));
    await t.pumpAndSettle();
    expect(find.text('复制诊断信息'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
  test('tool modes persist, respecting locks and read-only mode', () async {
    final f = Fixture();
    await f.start();
    final service = f.app.capabilities;
    expect(service.modeFor('read_file'), ApprovalMode.auto);
    await service.changeMode('read_file', ApprovalMode.ask);
    await service.changeMode('write_file', ApprovalMode.auto);
    await service.changeMode('delete_file', ApprovalMode.deny);
    await f.app.dispose();
    await f.boot();
    final c = f.app.capabilities;
    expect(c.modeFor('read_file'), ApprovalMode.ask);
    expect(c.modeFor('write_file'), ApprovalMode.auto);
    expect(c.modeFor('delete_file'), ApprovalMode.deny);
    await f.app.settings.save(approval: ApprovalMode.deny);
    expect(c.modeFor('write_file'), ApprovalMode.deny);
    expect(c.modeFor('mail'), ApprovalMode.ask);
    expect(c.modeFor('calendar'), ApprovalMode.ask);
  });

  test(
    'template writes discoverable SKILL.md without replacing existing skills',
    () async {
      final f = Fixture();
      await f.start();
      final service = f.app.capabilities;
      final draft = SkillDraft('weekly', ['写周报', '总结本周工作'], ['收集资料', '输出摘要'], {
        'read_file',
      });
      await service.createSkill(f.work, draft);
      final item = (await service.scan(f.work)).single;
      expect(item.name, 'weekly');
      expect(item.description, contains('写周报'));
      await expectLater(service.createSkill(f.work, draft), throwsStateError);
      await expectLater(
        service.createSkill(f.work, SkillDraft('../x', ['x'], ['y'], {})),
        throwsStateError,
      );
    },
  );
  test(
    'MCP probes use draft secrets, modes survive reload and external actions stay locked',
    () async {
      final f = Fixture();
      await f.start(login: false);
      final service = f.app.capabilities;
      final next = McpServer(
        'notes',
        McpType.streamableHttp,
        url: '${f.url}/mcp',
        headers: {'Authorization': r'Bearer ${NOTE_TOKEN}'},
        secretEnv: ['NOTE_TOKEN'],
        modes: {
          'list': ApprovalMode.auto,
          'delete': ApprovalMode.deny,
          'email': ApprovalMode.auto,
        },
      );
      f.server.listen((req) async {
        final r = req.response;
        expect(req.headers.value('Authorization'), 'Bearer demo');
        if (req.method == 'GET') {
          r.statusCode = 405;
          await r.close();
          return;
        }
        final msg = jsonDecode(await utf8.decoder.bind(req).join());
        if (msg['id'] == null) {
          r.statusCode = 202;
          await r.close();
          return;
        }
        r.headers.contentType = ContentType.json;
        r.write(
          jsonEncode({
            'jsonrpc': '2.0',
            'id': msg['id'],
            'result': msg['method'] == 'initialize'
                ? {
                    'protocolVersion': '2025-06-18',
                    'capabilities': {'tools': {}},
                  }
                : {
                    'tools': [
                      {
                        'name': 'list',
                        'description': 'list notes',
                        'inputSchema': {'type': 'object'},
                      },
                    ],
                  },
          }),
        );
        await r.close();
      });
      final result = await HttpOverrides.runWithHttpOverrides(
        () => service.probe(f.work, next, draft: {'NOTE_TOKEN': 'demo'}),
        ui.LocalHttp(),
      );
      expect(result.state, ProbeState.online);
      expect(result.tools.single.name, 'list');
      expect(f.memory.data, isEmpty);
      expect(f.app.settings.servers, isEmpty);
      expect(await service.needsLogin(next), isTrue);
      final imported = McpServer.importJson({
        'mcpServers': {
          'notes': Map.of(next.toJson())
            ..remove('type')
            ..remove('id'),
        },
      });
      expect(imported.toJson(), next.toJson());
      await service.saveDraft(imported, {'NOTE_TOKEN': 'demo'});
      await f.app.dispose();
      await f.boot();
      expect(
        await f.app.capabilities.needsLogin(f.app.settings.servers.single),
        isFalse,
      );
      final server = f.app.settings.servers.single;
      expect(server.modeFor('list'), ApprovalMode.auto);
      expect(server.modeFor('delete'), ApprovalMode.deny);
      expect(server.modeFor('email'), ApprovalMode.ask);
      expect(server.modeFor('write'), ApprovalMode.ask);
      expect(jsonEncode(server.toJson()), isNot(contains('demo')));
    },
  );

  testWidgets(
    'inline settings keep the sidebar, cancel JSON drafts and save a template',
    (t) async {
      final f = Fixture();
      await io(t, () => ui.start(f, signedIn: false));
      await ui.mount(t, f);
      await t.tap(find.byTooltip('设置'));
      await t.pumpAndSettle();
      Future<void> tap(String label) async {
        final target = find.text(label).first;
        await t.ensureVisible(target);
        await t.pumpAndSettle();
        await t.tap(target);
        await t.pumpAndSettle();
      }

      await tap('MCP 服务器');
      await tap('添加 MCP 服务器');
      await tap('自定义');
      await tap('JSON 配置');
      await t.enterText(
        find.byKey(const ValueKey('JSON')),
        jsonEncode({
          'id': 'notes',
          'type': 'streamable-http',
          'url': '${f.url}/mcp',
        }),
      );
      await tap('按 JSON 填写上面的表单');
      expect(
        t
            .widget<AideaTextField>(find.byKey(const ValueKey('URL')))
            .controller!
            .text,
        '${f.url}/mcp',
      );
      await tap('取消');
      expect(f.app.settings.servers, isEmpty);
      expect(f.memory.data, isEmpty);
      await tap('Skills');
      await tap('新建 Skill');
      expect(find.byType(Dialog), findsOneWidget);
      await tap('SKILL.md');
      expect(find.byType(SelectableText), findsWidgets);
      await press(t, '保存');
      await ui.flush(t, () => find.text('保存').evaluate().isEmpty);
      expect(
        File(
          '${f.work.path}/.agents/skills/weekly-report/SKILL.md',
        ).existsSync(),
        isTrue,
      );
      await ui.flush(t, () => find.text('weekly-report').evaluate().isNotEmpty);
      await io(
        t,
        () => f.app.capabilities.changeMode('read_file', ApprovalMode.deny),
      );
      await tap('weekly-report');
      await ui.flush(t, () => find.text('编辑 Skill').evaluate().isNotEmpty);
      expect(find.text('编辑 Skill'), findsOneWidget);
      expect(find.text('读取文件 · 已停用'), findsOneWidget);
      await tap('添加步骤');
      await t.enterText(find.byType(EditableText).last, '复核');
      await press(t, '保存');
      await ui.flush(t, () => find.text('保存').evaluate().isEmpty);
      expect(
        File(
          '${f.work.path}/.agents/skills/weekly-report/SKILL.md',
        ).readAsStringSync(),
        contains('4. 复核'),
      );
      expect(
        File(
          '${f.work.path}/.agents/skills/weekly-report/SKILL.md',
        ).readAsStringSync(),
        contains('read_file'),
      );
      await io(
        t,
        () => f.app.capabilities.changeMode('read_file', ApprovalMode.auto),
      );
      await tap('工具与审批');
      final read = find.widgetWithText(AideaButtonListItem, '读取文件');
      final button = find.descendant(
        of: read,
        matching: find.byType(AideaButton),
      );
      await t.tap(button);
      await t.pumpAndSettle();
      expect(find.byType(AideaMenu<ApprovalMode>), findsOneWidget);
      await t.tapAt(const Offset(4, 4));
      await t.pumpAndSettle();
      expect(find.text('设置'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );
}
