import 'dart:async';
import 'dart:io';

import 'package:askaide/v3/agent/session.dart';
import 'package:askaide/v3/app/mobile_sample.dart';
import 'package:askaide/v3/ui/desktop.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';

Future<Fixture> sampleFixture() async {
  final f = Fixture(mobile: true);
  await f.start(login: false);
  if (!mobileSample) {
    final server = await startSample(f.app);
    addTearDown(() => server.close(force: true));
  }
  return f;
}

void main() {
  test('sample refuses non-mobile services', () async {
    final f = Fixture();
    await f.start(login: false);
    await expectLater(startSample(f.app), throwsStateError);
  });

  for (final action in ['approve', 'deny', 'stop']) {
    test('mobile sample approval and journal: $action', () async {
      final f = await sampleFixture();
      final agent = f.app.agent;
      final id = await agent.create(
        '样例',
        model: f.app.settings.customModels.last,
      );
      final session = await agent.open(id);
      final workspace = session.workspace;
      final pending = Completer<Approval>();
      session.addListener(() {
        if (session.approvals.isNotEmpty) {
          pending.complete(session.approvals.single);
        }
      });
      expect(
        (await agent.send(id, '/sample-code ../other'))?.status,
        'completed',
      );
      expect(pending.isCompleted, isFalse);
      final file = File('${workspace.path}/sample.py');
      final sending = agent.send(id, '/sample-code');
      final item = await pending.future.timeout(const Duration(seconds: 8));
      expect(file.existsSync(), isFalse);
      if (action == 'stop') {
        await session.cancelAsync();
      } else {
        session.decide(
          item,
          action == 'approve' ? Decision.once : Decision.deny,
        );
      }
      final result = await sending;
      expect(
        taskSucceeded(session.conversation, result!.turnId),
        action == 'approve',
      );
      expect(session.approvals, isEmpty);
      expect(file.existsSync(), action == 'approve');
      if (action == 'approve') {
        expect(file.readAsLinesSync(), hasLength(8));
        await f.app.dispose();
        await f.boot();
        final restored = await f.app.agent.open(id);
        expect(
          restored.conversation.versions('sample.py').single.body,
          file.readAsStringSync(),
        );
      } else {
        expect(session.conversation.versions('sample.py'), isEmpty);
      }
    });
  }

  test('sample cannot overwrite a conflicting workspace file', () async {
    final f = await sampleFixture();
    final agent = f.app.agent;
    final id = await agent.create(
      '冲突',
      model: f.app.settings.customModels.last,
    );
    final session = await agent.open(id);
    final file = File('${session.workspace.path}/sample.py')
      ..writeAsStringSync('original');
    session.addListener(() {
      if (session.approvals.isNotEmpty) {
        session.decide(session.approvals.single, Decision.once);
      }
    });
    final receipt = await agent.send(id, '/sample-code');
    expect(taskSucceeded(session.conversation, receipt!.turnId), isFalse);
    expect(file.readAsStringSync(), 'original');
    expect(session.conversation.versions('sample.py'), isEmpty);
    final result = session.conversation.timeline.singleWhere(
      (e) => e.type == 'toolFinished',
    );
    expect(result.data['result']['status'], 'conflict');
    expect(taskSteps([result], 'completed').single.detail, '文件冲突，未覆盖');
  });

  test('table sample produces a chartable Markdown artifact once', () async {
    final f = await sampleFixture();
    final agent = f.app.agent;
    final id = await agent.create(
      '表格',
      model: f.app.settings.customModels.last,
    );
    final session = await agent.open(id);
    final file = File('${session.workspace.path}/sample.md');
    var count = 0;
    session.addListener(() {
      if (session.approvals.isEmpty) return;
      count++;
      expect(file.existsSync(), isFalse);
      session.decide(session.approvals.single, Decision.once);
    });
    expect((await agent.send(id, '/sample-table'))?.status, 'completed');
    expect(count, 1);
    final body = session.conversation.versions('sample.md').single.body;
    expect(file.readAsStringSync(), body);
    expect(parseArtifactTable('sample.md', body)!.metrics, {
      1: [18, 24, 21],
      2: [360, 336, 420],
    });
  });
}
