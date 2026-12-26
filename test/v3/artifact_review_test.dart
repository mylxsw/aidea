import 'dart:convert';
import 'dart:io';

import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/agent/projection.dart';
import 'package:askaide/v3/security/secret_store.dart';
import 'package:askaide/v3/ui/desktop.dart' show taskSteps;
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';
import 'review_r2_test.dart' show io;
import 'review_regression_test.dart' as ui;

void write(Conversation c, int i, String body) => c.accept({
  'type': 'toolFinished',
  'runId': 'r',
  'name': 'write_file',
  'toolCallId': 'w$i',
  'arguments': {'path': 'report.md', 'content': body},
  'result': {
    'status': 'ok',
    'version': sha256.convert(utf8.encode(body)).toString(),
  },
}, official: true);

Future<File> setup(WidgetTester t, List<String> versions, String disk) async {
  final f = Fixture();
  late Conversation c;
  late File file;
  await io(t, () async {
    await ui.start(f, signedIn: false);
    final id = await f.app.agent.create('历史记录');
    c = (await f.app.agent.open(id)).conversation;
    file = File('${f.work.path}/report.md')..writeAsStringSync(disk);
  });
  await ui.mount(t, f, size: const Size(1280, 800));
  c.accept({
    'type': 'runStarted',
    'runId': 'r',
    'message': '生成报告',
  }, official: true);
  for (final (i, body) in versions.indexed) {
    c.accept({
      'type': 'modelResponded',
      'runId': 'r',
      'attemptId': 'attempt$i',
    }, official: true);
    write(c, i, body);
  }
  c.accept({
    'type': 'runFinished',
    'status': 'completed',
    'runId': 'r',
    'answer': '第一句。\n第二句。',
  }, official: true);
  await t.pumpAndSettle();
  expect(c.versions('report.md').map((v) => v.body), versions);
  return file;
}

Future<void> openCard(WidgetTester t) async {
  final card = find.byType(AideaArtifactCard).last;
  await t.ensureVisible(card);
  await t.pumpAndSettle();
  await io(t, () async {
    await t.tap(card);
    await t.pump();
  });
  await ui.flush(
    t,
    () => find.byType(AideaArtifactHeader).evaluate().isNotEmpty,
  );
}

Future<void> selectVersion(WidgetTester t, String label) async {
  final header = find.byType(AideaArtifactHeader);
  final segment = find.descendant(of: header, matching: find.text(label));
  await t.ensureVisible(segment);
  await t.pumpAndSettle();
  await io(t, () async {
    await t.tap(segment);
    await t.pump();
  });
  await ui.flush(t, () => header.evaluate().isNotEmpty);
}

void main() {
  test('parallel approval decisions belong to their own steps', () {
    TimelineEntry event(
      String id,
      String kind, {
      bool? approved,
      String? status,
    }) => TimelineEntry({
      'type': kind,
      'runId': 'run',
      'toolCallId': id,
      'name': 'write_file',
      'arguments': {'path': '$id.md'},
      'approved': ?approved,
      if (status != null) 'result': {'status': status},
    });
    final events = [
      event('a', 'approvalRequested'),
      event('b', 'approvalRequested'),
      event('b', 'approvalDecided', approved: false),
      event('b', 'toolFinished', status: 'denied'),
    ];
    final pending = taskSteps(events, 'running');
    expect(pending.map((s) => s.title), ['写入文件 a.md', '写入文件 b.md']);
    expect(pending.map((s) => s.status), [
      AideaTaskStatus.waitingConfirm,
      AideaTaskStatus.denied,
    ]);
    events.addAll([
      event('a', 'approvalDecided', approved: true),
      event('a', 'toolStarted'),
      event('a', 'toolFinished', status: 'ok'),
    ]);
    final done = taskSteps(events, 'completed');
    expect(done.map((s) => s.status), [
      AideaTaskStatus.done,
      AideaTaskStatus.denied,
    ]);
    expect(AideaTaskStep.overallProgress(done), 1);
  });
  test('UTF-8 limit counted in bytes, hash mismatch rejected', () {
    final c = Conversation();
    addTearDown(c.dispose);
    final exact = '汉' * (previewLimit ~/ 3) + 'a';
    write(c, 1, exact);
    write(c, 2, '${exact}b');
    write(c, 3, 'a\x00b');
    expect(c.versions('report.md').single.body, exact);
    c.accept({
      'type': 'toolFinished',
      'runId': 'r',
      'name': 'read_file',
      'toolCallId': 'read',
      'arguments': {'path': 'report.md'},
      'result': {'status': 'ok', 'version': '0' * 64, 'content': 'wrong'},
    }, official: true);
    expect(c.versions('report.md').length, 1);
  });
  testWidgets('same run A to B to A can select v3', (t) async {
    await setup(t, ['A', 'B', 'A'], 'A');
    await openCard(t);
    AideaArtifactHeader header() =>
        t.widget<AideaArtifactHeader>(find.byType(AideaArtifactHeader));
    final opened = header().version;
    expect(header().versions, ['v1', 'v2', 'v3']);
    await selectVersion(t, 'v2');
    expect(header().version, 'v2');
    await selectVersion(t, 'v3');
    final clicked = header().version;

    await t.pumpWidget(const SizedBox());
    expect([opened, clicked], ['v3', 'v3']);
  });
  testWidgets('switching back to current after an external save', (t) async {
    final file = await setup(t, ['A'], 'B');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    String? exported, copied;
    messenger.setMockMethodCallHandler(MacSecretStore.channel, (call) async {
      if (call.method == 'exportMarkdown') exported = call.arguments['body'];
      return true;
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(MacSecretStore.channel, null);
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });
    await openCard(t);
    Future<void> copyExport() async {
      await t.tap(find.byTooltip('复制为 Markdown'));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('导出'));
      await t.pumpAndSettle();
    }

    await copyExport();
    expect([copied, exported], ['A', 'A']);
    file.writeAsStringSync('C');
    await io(t, () async {
      await t.tap(find.text('当前'));
      await t.pump();
      expect(find.byTooltip('复制为 Markdown'), findsNothing);
      expect(find.byTooltip('导出'), findsNothing);
    });
    await ui.flush(
      t,
      () => find.byType(AideaArtifactHeader).evaluate().isNotEmpty,
    );
    expect(
      t.widget<AideaArtifactHeader>(find.byType(AideaArtifactHeader)).version,
      '当前',
    );
    expect(find.textContaining('文件已在磁盘上更改'), findsOneWidget);
    expect(
      t
          .widgetList<AideaMarkdownBody>(find.byType(AideaMarkdownBody))
          .map((w) => w.source),
      contains('C'),
    );
    await copyExport();

    await t.pumpWidget(const SizedBox());
    expect([copied, exported], ['C', 'C']);
  });
  testWidgets('quote preserves draft and has independent removal', (t) async {
    await setup(t, [], 'A');
    AideaComposer composer() =>
        t.widget<AideaComposer>(find.byType(AideaComposer));
    composer().controller!.text = '草稿';
    await t.pump();
    final more = find.descendant(
      of: find.byType(AideaMessageActions),
      matching: find.byTooltip('更多'),
    );
    final button = t.getRect(more);
    await t.tap(more);
    await t.pumpAndSettle();
    final menu = t.getRect(
      find.byWidgetPredicate((w) => w is AideaMenu<String>),
    );
    expect(menu.left, closeTo(button.left, 1));
    expect(menu.top, closeTo(button.bottom + 4, 1));
    expect(menu.width, inInclusiveRange(236, 340));
    await t.tap(find.text('引用回复'));
    await t.pumpAndSettle();
    expect(composer().quote, '第一句。 第二句。');
    await t.tap(find.text('新对话'));
    await t.pumpAndSettle();
    expect(composer().quote, isNull);
    expect(composer().controller!.text, isEmpty);
    await io(t, () => t.tap(find.text('历史记录')));
    await ui.flush(t, () => composer().quote != null);
    expect(composer().quote, '第一句。 第二句。');
    final editor = composer().controller!.text;
    final removable =
        composer().onClearQuote != null && composer().quote != null;

    await t.tap(find.byTooltip('取消引用'));
    await t.pumpAndSettle();
    expect(composer().quote, isNull);
    expect(composer().controller!.text, '草稿');
    await t.pumpWidget(const SizedBox());
    expect([editor, removable], ['草稿', true]);
  });
}
