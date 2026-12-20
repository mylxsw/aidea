import 'dart:io';

import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/agent/session.dart';
import 'package:askaide/v3/capabilities/config.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:askaide/v3/security/secret_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_agent_harness/harness.dart' show Workspace;
import 'package:flutter_agent_harness/policy_host.dart' show createPolicy;
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart';
import 'session_test.dart' show reply;
import 'independent_905_review_test.dart' show open, tap;
import 'review_r2_test.dart' show io;
import 'review_regression_test.dart' as ui;

void main() {
  test('turning off session approval stops reuse on the next turn', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      final f = Fixture();
      await f.start();
      final agent = f.app.agent;
      final id = await agent.create(
        '审批',
        workspace: f.work,
        model: const ModelDescriptor('aidea', 'demo'),
      );
      final session = await agent.open(id);
      var calls = 0, asks = 0;
      f.server.listen((r) async {
        await r.drain<void>();
        await reply(
          r.response,
          tool: (++calls).isOdd ? 'write_file' : null,
          args: {'path': 'report.md', 'content': 'sample'},
        );
      });
      session.addListener(() {
        if (session.approvals.isEmpty) return;
        session.decide(
          session.approvals.single,
          ++asks == 1 ? Decision.session : Decision.deny,
        );
      });
      await agent.send(id, 'first');
      final report = File('${f.work.path}/report.md');
      expect(await report.readAsString(), 'sample');
      await report.delete();
      await f.app.settings.save(offerSessionApproval: false);
      await agent.send(id, 'second');
      expect(asks, 2);
      expect(report.existsSync(), isFalse);
    }, ui.LocalHttp());
  });
  testWidgets(
    'preset help sends only the vendor and visibility resets on change',
    (t) async {
      final f = Fixture();
      await io(t, () => ui.start(f, signedIn: false));
      final messenger = t.binding.defaultBinaryMessenger;
      final calls = <Object?>[];
      messenger.setMockMethodCallHandler(MacSecretStore.channel, (call) async {
        if (call.method == 'providerKeyHelp') calls.add(call.arguments);
        return true;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(MacSecretStore.channel, null),
      );
      await open(t, f, '模型与服务商');
      await tap(t, '添加服务商');
      const key = ValueKey('API Key');
      EditableText input() => t.widget(
        find.descendant(
          of: find.byKey(key),
          matching: find.byType(EditableText),
        ),
      );
      for (final name in ['Anthropic', 'Google', '自定义兼容服务']) {
        await tap(t, name);
        expect(input().controller.text, isEmpty);
        await t.enterText(find.byKey(key), 'EXAMPLE');
        final custom = name == '自定义兼容服务';
        expect(find.text('在哪里获取？'), custom ? findsNothing : findsOneWidget);
        if (!custom) await tap(t, '在哪里获取？');
        expect(input().obscureText, isTrue);
        await t.tap(find.byTooltip('显示密码'));
        await t.pumpAndSettle();
        expect(input().obscureText, isFalse);
        await tap(t, '更换');
      }
      expect(calls, ['anthropic', 'gemini']);
      await tap(t, '取消');
      expect(f.memory.data, isEmpty);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'approval switches are independent and survive reopening the store',
    (t) async {
      final f = Fixture();
      await io(t, () => ui.start(f, signedIn: false));
      await open(t, f, '工具与审批');
      for (int i = 0; i < 6; i++) {
        await t.drag(find.byType(ListView).last, const Offset(0, -285));
        await t.pumpAndSettle();
      }
      final s = f.app.settings;
      expect(s.offerSessionApproval && s.foldApprovalContent, isTrue);
      for (final label in ['同类操作不再询问', '长内容默认折叠']) {
        final row = find.ancestor(
          of: find.textContaining(label),
          matching: find.byType(AideaButtonListItem),
        );
        final toggle = find.descendant(
          of: row,
          matching: find.byType(AideaSwitch),
        );
        await io(t, () async {
          t.widget<AideaSwitch>(toggle).onChanged!(false);
        });
        await ui.flush(t, () => !t.widget<AideaSwitch>(toggle).value);
        expect(s.offerSessionApproval, isFalse);
        expect(s.foldApprovalContent, label != '长内容默认折叠');
      }
      await t.pumpWidget(const SizedBox());
      await io(t, () async {
        await f.app.dispose();
        await f.boot();
      });
      expect(f.app.settings.offerSessionApproval, isFalse);
      expect(f.app.settings.foldApprovalContent, isFalse);
      for (final id in ['mail', 'calendar']) {
        expect(f.app.capabilities.modeFor(id), ApprovalMode.ask);
      }
    },
  );
  test(
    'independent trigger metadata survives scan and discovery after restart',
    () async {
      final f = Fixture();
      await f.start(login: false);
      const tags = ['甲、乙', '复核: 付款'];
      const summary = '合同 "摘要"';
      final draft = SkillDraft(
        'contract',
        tags,
        ['整理'],
        {'read_file'},
        summary: summary,
      );
      await f.app.capabilities.createSkill(f.work, draft);
      await f.app.dispose();
      await f.boot();
      final c = f.app.capabilities;
      final skill = (await c.scan(f.work)).single;
      expect(skill.description, summary);
      final text = await File(skill.path).readAsString();
      expect(SkillDraft.readTriggers(text, skill.name, summary), tags);
      final local = await c.open(f.work);
      addTearDown(() => c.release(local));
      final gate = createPolicy(
        c.policy(local, (_) async => 'deny', {}),
        Workspace(f.work),
        null,
        f.support,
        [],
        (_) {},
      );
      final row = (await local.catalog(
        gate,
      )).firstWhere((r) => r['name'] == 'contract');
      expect(row['description'], contains('复核: 付款'));
      expect(row['description'], contains(summary));
      expect(
        () => SkillDraft('invalid', tags, ['a'], {}, summary: '').validate(),
        throwsStateError,
      );
    },
  );
  testWidgets(
    'template buttons start matching drafts, old files remain editable',
    (t) async {
      final f = Fixture();
      await io(t, () async {
        await ui.start(f, signedIn: false);
        await f.app.capabilities.createSkill(
          f.work,
          SkillDraft('legacy', ['原触发词'], ['复核'], {}),
        );
      });
      await open(t, f, 'Skills');
      String value(String label) => t
          .widgetList<AideaTextField>(find.byType(AideaTextField))
          .singleWhere((w) => w.label == label)
          .controller!
          .text;
      for (final item in {
        '读论文': 'read-paper',
        '整理合同': 'review-contract',
        '每日简报': 'daily-brief',
        '空白 Skill': '',
        '周报': 'weekly-report',
        '旅行规划模板': 'travel-plan',
      }.entries) {
        await ui.flush(t, () => find.text('legacy').evaluate().isNotEmpty);
        final template = find.widgetWithText(AideaButtonListItem, item.key);
        await t.scrollUntilVisible(
          template,
          200,
          scrollable: find.descendant(
            of: find.byType(ListView).last,
            matching: find.byType(Scrollable),
          ),
        );
        await t.pumpAndSettle();
        await tap(t, item.key);
        expect(value('名称'), item.value);
        expect(value('一句话说明').isEmpty, item.value.isEmpty);
        await tap(t, '取消');
      }
      await ui.flush(t, () => find.text('legacy').evaluate().isNotEmpty);
      await tap(t, 'legacy');
      await ui.flush(t, () => find.text('编辑 Skill').evaluate().isNotEmpty);
      expect(value('一句话说明'), '原触发词');
      expect(find.text('原触发词'), findsWidgets);
      await tap(t, '取消');
      await io(t, () async {
        expect((await f.app.capabilities.scan(f.work)).single.name, 'legacy');
      });
      await t.pumpWidget(const SizedBox());
    },
  );
}
