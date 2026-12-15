import 'dart:io';
import 'dart:convert';
import 'package:askaide/v3/capabilities/service.dart';
import 'package:askaide/v3/capabilities/config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart';
import 'review_r2_test.dart' show io;
import 'review_regression_test.dart' as ui;

void main() {
  testWidgets('settings: daily usage, detail and diagnostic report', (t) async {
    final f = Fixture();
    await io(t, () => ui.start(f));
    await ui.mount(t, f);
    await t.tap(find.byTooltip('设置'));
    await t.pumpAndSettle();
    await t.tap(find.text('智慧果与邀请'));
    await t.pumpAndSettle();
    await t.tap(find.text('today'));
    await t.pumpAndSettle();
    expect(find.text('返回统计'), findsOneWidget);
    expect(find.text('now'), findsNWidgets(2));
    await t.tap(find.text('系统与诊断'));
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
      await service.saveDraft(next, {'NOTE_TOKEN': 'demo'});
      final server = f.app.settings.servers.single;
      expect(server.modeFor('list'), ApprovalMode.auto);
      expect(server.modeFor('delete'), ApprovalMode.deny);
      expect(server.modeFor('email'), ApprovalMode.ask);
      expect(server.modeFor('write'), ApprovalMode.ask);
      expect(jsonEncode(server.toJson()), isNot(contains('demo')));
    },
  );
}
