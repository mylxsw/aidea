// GUL-909 R2 review cases and the recommendation layout regression.
import 'dart:convert';
import 'dart:io';

import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/agent/projection.dart';
import 'package:askaide/v3/agent/session.dart';
import 'package:askaide/v3/security/secret_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'artifact_review_test.dart' as review;
import 'fixture.dart';
import 'review_r2_test.dart' show io;
import 'review_regression_test.dart' as ui;
import 'session_test.dart' show reply;

String data(String prefix, int n) => [
  '| 型号 | 续航 | 参考价 (¥) |',
  '| --- | ---: | ---: |',
  for (var i = 1; i <= n; ++i) '| $prefix-$i | $i | ${5000 + i} |',
].join('\n');

Future<void> tap(WidgetTester t, Finder finder) async {
  await t.ensureVisible(finder);
  await t.pumpAndSettle();
  expect(finder.hitTestable(), findsOneWidget);
  await t.tap(finder);
  await t.pumpAndSettle();
}

Future<void> pageTwo(WidgetTester t) async {
  await tap(t, find.byTooltip('下一页'));
  expect(find.text('2 / 2'), findsOneWidget);
  expect(find.text('A-31'), findsOneWidget);
  expect(t.widget<AideaDataTable>(find.byType(AideaDataTable)).startRow, 30);
  await tap(t, find.text('图表'));
  expect(find.text('A-1'), findsOneWidget);
  await tap(t, find.text('参考价 (¥)'));
  expect(find.text('A-31'), findsOneWidget);
  expect(find.text('2 / 2'), findsOneWidget);
}

Future<void> mountFiles(
  WidgetTester t, {
  Map<String, List<int>>? inputs,
}) async {
  final files =
      inputs ??
      {
        for (final name in ['A', 'B']) name: utf8.encode(data(name, 31)),
      };

  final f = Fixture();
  late Conversation c;
  await io(t, () async {
    await ui.start(f, signedIn: false);
    final id = await f.app.agent.create('表格');
    c = (await f.app.agent.open(id)).conversation;
    for (final name in files.keys) {
      File('${f.work.path}/$name.md').writeAsBytesSync(files[name]!);
    }
  });
  await ui.mount(t, f, size: const Size(1280, 800));
  c.accept({
    'type': 'runStarted',
    'runId': 'r',
    'message':
        '对比\n工作区附件：${jsonEncode([for (final name in files.keys) "$name.md"])}',
  }, official: false);
  c.accept({
    'type': 'runFinished',
    'runId': 'r',
    'status': 'completed',
    'answer': '已完成',
  }, official: false);
  await t.pumpAndSettle();
}

Future<void> openFile(WidgetTester t, String name) async {
  final chip = find.widgetWithText(AideaAttachmentChip, '$name.md');
  await t.ensureVisible(chip);
  await t.pumpAndSettle();
  await io(t, () async {
    await t.tap(chip);
    await t.pump();
  });
  await ui.flush(
    t,
    () => find
        .byWidgetPredicate(
          (w) =>
              w is AideaArtifactHeader &&
              (w.title == '$name.md' || (name == 'A' && w.title == 'exact')),
        )
        .evaluate()
        .isNotEmpty,
  );
}

void main() {
  testWidgets('view, metric and page survive hiding the same inspector', (
    t,
  ) async {
    final body = data('A', 31);
    await review.setup(t, [body], body);
    await review.openCard(t);
    await pageTwo(t);
    final header = find.byType(AideaArtifactHeader);
    final original = t.widget<AideaArtifactHeader>(header);
    final toggle = find.byTooltip('检视面板');
    await tap(t, toggle);
    expect(header, findsNothing);
    await io(t, () async {
      await t.tap(toggle);
      await t.pump();
    });
    await ui.flush(t, () => header.evaluate().isNotEmpty);
    final next = t.widget<AideaArtifactHeader>(header);
    expect([next.title, next.version], [original.title, original.version]);
    final restored = [
      find.text('2 / 2').evaluate().isNotEmpty,
      find.textContaining('· 越低越好').evaluate().isNotEmpty,
      find.text('A-31').evaluate().isNotEmpty,
    ];
    if (find.byType(AideaDataTable).evaluate().isNotEmpty) {
      await tap(t, find.text('图表'));
    }
    final selected = t
        .widgetList<AideaArtifactMetricChip>(
          find.byType(AideaArtifactMetricChip),
        )
        .where((w) => w.selected && ['续航', '参考价 (¥)'].contains(w.label))
        .map((w) => w.label)
        .toList();
    await t.pumpWidget(const SizedBox());
    expect(restored, [
      true,
      true,
      true,
    ], reason: 'same page, price chart and last item');
    expect(selected, ['参考价 (¥)']);
  });

  testWidgets('switching files clears the prior chart, metric and page', (
    t,
  ) async {
    await mountFiles(t);
    await openFile(t, 'A');
    await pageTwo(t);
    await openFile(t, 'B');
    expect(t.widget<AideaDataTable>(find.byType(AideaDataTable)).startRow, 0);
    expect(find.text('B-1'), findsOneWidget);
    await tap(t, find.text('图表'));
    expect(find.textContaining('· 越高越好'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets(
    'metric survives table round trip, export is unpaged, v1 resets',
    (t) async {
      final body = data('A', 31);
      await review.setup(t, [data('old', 31), body], body);
      await review.openCard(t);
      await pageTwo(t);
      await tap(t, find.text('表格'));
      expect(find.text('2 / 2'), findsOneWidget);
      await tap(t, find.text('图表'));
      expect(find.textContaining('· 越低越好'), findsOneWidget);
      expect(find.text('A-31'), findsOneWidget);
      final m =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final exports = <Object?>[];
      m.setMockMethodCallHandler(MacSecretStore.channel, (call) async {
        if (call.method == 'exportMarkdown') exports.add(call.arguments);
        return true;
      });
      addTearDown(
        () => m.setMockMethodCallHandler(MacSecretStore.channel, null),
      );
      for (final type in ['CSV', 'Markdown']) {
        await tap(t, find.byTooltip('导出'));
        await tap(t, find.text('导出 $type'));
      }
      final csv = [
        '型号,续航,参考价 (¥)',
        for (var i = 1; i <= 31; i++) 'A-$i,$i,${5000 + i}',
        '',
      ].join('\r\n');
      expect(exports, [
        {'name': 'report.csv', 'body': csv},
        {'name': 'report.md', 'body': body},
      ]);
      await review.selectVersion(t, 'v1');
      expect(t.widget<AideaDataTable>(find.byType(AideaDataTable)).startRow, 0);
      expect(find.text('old-1'), findsOneWidget);
      await tap(t, find.text('图表'));
      expect(find.textContaining('· 越高越好'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'thumbnail ranks the whole price column before limiting to five bars',
    (t) async {
      const prices = [7999, 7599, 7799, 6999, 6299, 5299];
      final body = [
        '| 型号 | 参考价 (¥) |',
        '| --- | ---: |',
        for (final p in prices) '| device-$p | $p |',
      ].join('\n');
      await review.setup(t, [body], body);
      final bars = find.descendant(
        of: find.byType(AideaArtifactCard),
        matching: find.byType(FractionallySizedBox),
      );
      final series = t
          .widgetList<FractionallySizedBox>(bars)
          .where((b) => b.widthFactor != null)
          .toList();
      // The HTML prototype scales the mini bars by the full column maximum.
      final seen = series.map((b) => (b.widthFactor! * 7999).round()).toList();
      final accent = t.element(find.byType(AideaArtifactCard)).colors.accent;
      final highlighted = <int>[];
      for (final (i, b) in series.indexed) {
        final decoration = (b.child as Container).decoration as BoxDecoration;
        if (decoration.color == accent) highlighted.add(seen[i]);
      }
      await review.openCard(t);
      await tap(t, find.text('图表'));
      final names = [...prices]
        ..sort(
          (a, b) => t
              .getTopLeft(find.text('device-$a'))
              .dy
              .compareTo(t.getTopLeft(find.text('device-$b')).dy),
        );
      await t.pumpWidget(const SizedBox());
      expect(names.first, 5299);
      expect(
        [highlighted, seen],
        [
          [5299],
          names.take(5).toList(),
        ],
      );
    },
  );

  testWidgets(
    'scope and command expand separately and refusal stays a refusal',
    (t) async {
      final f = Fixture();
      late AgentSession s;
      late String id;
      final command = "printf '%s' '${'sample ' * 190}END_R2'";
      var sent = false;
      await io(t, () async {
        await ui.start(f);
        await f.app.models.refreshCatalog();
        id = await f.app.agent.create('检查命令');
        s = await f.app.agent.open(id);
        f.server.listen((r) async {
          await r.drain<void>();
          final first = !sent;
          sent = true;
          await reply(
            r.response,
            tool: first ? 'run_shell' : null,
            args: {'command': command},
          );
        });
      });
      await ui.mount(t, f, size: const Size(1280, 800));
      var done = false;
      await io(t, () async {
        HttpOverrides.runWithHttpOverrides(() {
          f.app.agent.send(id, '检查命令').then((_) => done = true);
        }, ui.LocalHttp());
      });
      final card = find.byType(AideaConfirmCard);
      await ui.flush(
        t,
        () => s.approvals.isNotEmpty && card.evaluate().isNotEmpty,
      );
      final item = s.approvals.single;
      final scope = item.proposal['offeredScope'];
      final widget = t.widget<AideaConfirmCard>(card);
      expect(scope['command'], command);
      expect(jsonDecode(widget.sessionScopeDetails!), scope);
      expect(widget.details.values.join(), isNot(contains('END_R2')));
      final height = t.getSize(card).height;
      expect(height, lessThan(600));
      Finder selectable(String value) => find.descendant(
        of: card,
        matching: find.byWidgetPredicate(
          (w) => w is SelectableText && w.data == value,
        ),
      );
      expect(selectable(command), findsNothing);
      expect(selectable(widget.sessionScopeDetails!), findsNothing);
      await tap(t, find.text('展开完整命令'));
      expect(selectable(command), findsOneWidget);
      expect(selectable(widget.sessionScopeDetails!), findsNothing);
      await tap(t, find.text('展开完整放行范围'));
      expect(selectable(command), findsOneWidget);
      expect(selectable(widget.sessionScopeDetails!), findsOneWidget);
      await tap(t, find.text('收起命令'));
      expect(selectable(command), findsNothing);
      expect(selectable(widget.sessionScopeDetails!), findsOneWidget);
      expect(item.proposal['offeredScope'], same(scope));
      await tap(t, find.text('这个对话里，同类操作不再询问'));
      final deny = find.descendant(of: card, matching: find.text('拒绝'));
      await t.ensureVisible(deny);
      await t.pumpAndSettle();
      await t.tap(deny);
      await ui.flush(t, () => done);
      final result = s.conversation.timeline.singleWhere(
        (e) => e.kind == TimelineKind.approvalDecided,
      );
      expect(result.data['approved'], isFalse);
      expect(result.data['grant'], isNot('session'));
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets('ordinary Markdown preserves an indented code block after H1', (
    t,
  ) async {
    const body = '# 示例\n\n    print("A")\n    print("B")\n';
    await review.setup(t, [body], body);
    await review.openCard(t);
    final panel = find.byWidget(
      t.widget<AideaSplitPane>(find.byType(AideaSplitPane)).panel,
    );
    final markdown = find.descendant(
      of: panel,
      matching: find.byType(AideaMarkdownBody),
    );
    final rendered = t.widget<AideaMarkdownBody>(markdown).source;
    final code = find.descendant(of: markdown, matching: find.text('text'));
    final copy = find.descendant(of: markdown, matching: find.text('复制'));
    final controls = [code.evaluate().length, copy.evaluate().length];
    expect(rendered, body);
    await t.pumpWidget(const SizedBox());
    expect(controls, [
      1,
      1,
    ], reason: 'Indented code must retain its code block and copy button');
  });
  testWidgets(
    'disk byte limit and full export remain independent of the rendered heading',
    (t) async {
      final body = '# exact\n\n'.padRight(256 * 1024);
      await mountFiles(
        t,
        inputs: {
          'A': utf8.encode(body),
          'B': utf8.encode('${body}x'),
          'C': [0xff, 0xfe],
          'D': [65, 0, 66],
        },
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      String? exported;
      messenger.setMockMethodCallHandler(MacSecretStore.channel, (call) async {
        if (call.method == 'exportMarkdown') exported = call.arguments['body'];
        return true;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(MacSecretStore.channel, null),
      );
      await openFile(t, 'A');
      final panel = find.byWidget(
        t.widget<AideaSplitPane>(find.byType(AideaSplitPane)).panel,
      );
      final markdown = find.descendant(
        of: panel,
        matching: find.byType(AideaMarkdownBody),
      );
      final rendered = t.widget<AideaMarkdownBody>(markdown).source;
      await tap(t, find.byTooltip('导出'));
      expect(rendered, body);
      expect(exported == body, isTrue);
      for (final name in ['B', 'C', 'D']) {
        await openFile(t, name);
        expect(find.text('仅预览 256 KB 以内的 UTF-8 文本'), findsOneWidget);
        final header = t.widget<AideaArtifactHeader>(
          find.byType(AideaArtifactHeader),
        );
        expect(header.onCopyMarkdown, isNull);
        expect(header.onExport, isNull);
        expect(header.exportFormats, isEmpty);
      }
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'the recommendation stays on the model name line in a narrow table',
    (t) async {
      const model = '高性能便携设备 · 长名称型号 Pro Max';
      final body =
          '| 型号 | 参考价 (¥) | 接口 |\n'
          '| --- | ---: | --- |\n'
          '| $model | 5299 | 雷电 4 + HDMI + USB-C |\n'
          '| 普通型号 | 7999 | USB-A |';
      await t.pumpWidget(
        MaterialApp(
          theme: const AideaThemeData(
            density: AideaDensity.pointer,
          ).toMaterialTheme(),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 220,
                child: AideaDataTable(
                  data: AideaTableData.fromMarkdown(body)!,
                  highlightedRows: const {0},
                  highlightLabel: '推荐',
                ),
              ),
            ),
          ),
        ),
      );
      final name = t.getRect(find.text(model));
      final badge = t.getRect(find.text('推荐'));
      expect(badge.left, greaterThan(name.right));
      expect(badge.center.dy, closeTo(name.center.dy, 1));
      final scroller = t.state<ScrollableState>(
        find.descendant(
          of: find.byType(AideaDataTable),
          matching: find.byType(Scrollable),
        ),
      );
      expect(scroller.position.maxScrollExtent, greaterThan(0));
      expect(t.takeException(), isNull);
    },
  );
}
