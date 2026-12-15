import 'dart:convert';
import 'dart:io';

import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/agent/projection.dart';
import 'package:askaide/v3/capabilities/config.dart';
import 'package:askaide/v3/security/secret_store.dart';
import 'package:askaide/v3/ui/desktop.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'artifact_review_test.dart' as review;
import 'batch6b_r1_test.dart' as r1;
import 'batch6b_r2_test.dart' as r2;
import 'fixture.dart';
import 'review_r2_test.dart' show io;
import 'review_regression_test.dart' as host;

// Send Chinese tool arguments over the local event stream as UTF-8.
Future<void> reply(
  HttpResponse r, {
  String? tool,
  Map<String, dynamic> args = const {},
}) async {
  r.headers.contentType = ContentType('text', 'event-stream', charset: 'utf-8');
  void frame(Map<String, dynamic> j) => r.write('data: ${jsonEncode(j)}\n\n');
  void delta(Map<String, dynamic> d, [String? finish]) => frame({
    'choices': [
      {'index': 0, 'delta': d, 'finish_reason': finish},
    ],
  });
  delta({'role': 'assistant', 'reasoning_content': 'thought'});
  if (tool == null) {
    delta({'content': 'hello'});
  } else {
    delta({
      'tool_calls': [
        {
          'index': 0,
          'id': 'call1',
          'type': 'function',
          'function': {'name': tool, 'arguments': jsonEncode(args)},
        },
      ],
    });
  }
  delta({}, tool == null ? 'stop' : 'tool_calls');
  frame({
    'choices': [],
    'usage': {'prompt_tokens': 11, 'completion_tokens': 3, 'total_tokens': 14},
  });
  r.write('data: [DONE]\n\n');
  await r.close();
}

final platform = TargetPlatformVariant.only(TargetPlatform.macOS);
final header = find.byType(AideaArtifactHeader);
AideaArtifactHeader current(WidgetTester t) =>
    t.widget<AideaArtifactHeader>(header);

void main() {
  for (final hide in [true, false]) {
    testWidgets(
      'explicitly re-open a live attachment after disk edit, hide=$hide',
      (t) async {
        final a = r2.data('A', 31), b = r2.data('B', 31);
        final f = Fixture();
        late File file;
        late Conversation c;
        await io(t, () async {
          await host.start(f, signedIn: false);
          final id = await f.app.agent.create('报告');
          c = (await f.app.agent.open(id)).conversation;
          file = File('${f.work.path}/report.md')..writeAsStringSync(a);
        });
        await host.mount(t, f, size: const Size(1280, 800));
        c.accept({
          'type': 'runStarted',
          'runId': 'r',
          'message': '查看设备表\n工作区附件：["report.md"]',
        }, official: true);
        review.write(c, 1, a);
        c.accept({
          'type': 'runFinished',
          'runId': 'r',
          'status': 'completed',
          'answer': '已完成',
        }, official: true);
        await t.pumpAndSettle();
        final header = find.byType(AideaArtifactHeader);
        AideaArtifactHeader current() => t.widget<AideaArtifactHeader>(header);
        final chip = find.widgetWithText(AideaAttachmentChip, 'report.md');
        Future<void> tap(Finder finder) async {
          await t.ensureVisible(finder);
          await t.pumpAndSettle();
          expect(finder.hitTestable(), findsOneWidget);
          await t.tap(finder);
          await t.pumpAndSettle();
        }

        Future<void> open() async {
          await t.ensureVisible(chip);
          await t.pumpAndSettle();
          expect(chip.hitTestable(), findsOneWidget);
          await io(t, () async {
            await t.tap(chip);
            await t.pump();
          });
          await host.flush(t, () => header.evaluate().isNotEmpty);
        }

        await open();
        expect(current().subtitle, 'v1 · 磁盘内容与记录版本一致');
        expect(find.byTooltip('下一页'), findsOneWidget);
        await tap(find.byTooltip('下一页'));
        await tap(find.text('图表'));
        await tap(find.text('参考价 (¥)'));
        expect(find.text('A-31'), findsOneWidget);
        if (!hide) {
          await open();
          expect(current().subtitle, 'v1 · 磁盘内容与记录版本一致');
          expect(find.text('A-31'), findsOneWidget);
          expect(find.text('2 / 2'), findsOneWidget);
          expect(find.textContaining('· 越低越好'), findsOneWidget);
        }
        if (hide) {
          await tap(find.byTooltip('检视面板'));
          expect(header, findsNothing);
        }

        // Simulate a save by another editor. No new tool receipt is generated.
        file.writeAsStringSync(b, flush: true);
        expect(file.readAsStringSync(), b);
        expect(c.versions('report.md').single.body, a);
        await open();
        for (var n = 0; n < 10 && current().version == 'v1'; n++) {
          await io(
            t,
            () async => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await t.pumpAndSettle();
        }
        final status = current().subtitle;
        final page = find.text('2 / 2').evaluate().isNotEmpty;
        final first = find.text('B-1').evaluate().isNotEmpty;
        String? copied, exported;
        final m =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        m.setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = call.arguments['text'];
          }
          return null;
        });
        m.setMockMethodCallHandler(MacSecretStore.channel, (call) async {
          if (call.method == 'exportMarkdown') {
            exported = call.arguments['body'];
          }
          return true;
        });
        addTearDown(() {
          m.setMockMethodCallHandler(SystemChannels.platform, null);
          m.setMockMethodCallHandler(MacSecretStore.channel, null);
        });
        await tap(find.byTooltip('复制为 Markdown'));
        await tap(find.byTooltip('导出'));
        if (find.text('导出 Markdown').evaluate().isNotEmpty) {
          await tap(find.text('导出 Markdown'));
        }
        String identify(String? value) => value == a
            ? 'A'
            : value == b
            ? 'B'
            : 'unknown';
        final observed = [
          status,
          identify(copied),
          identify(exported),
          first,
          page,
        ];
        await t.pumpWidget(const SizedBox());
        expect(observed, ['当前 · 文件已在磁盘上更改，以下为当前内容', 'B', 'B', true, false]);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  }
  testWidgets(
    'real second write with expectedVersion while page 2 price is pinned',
    (t) async {
      final f = Fixture();
      late String id;
      var requests = 0;
      final a = r2.data('A', 31), b = r2.data('B', 31);
      await io(t, () async {
        await host.start(f);
        await f.app.settings.save(approval: ApprovalMode.auto);
        id = await f.app.agent.create('设备报告');
        final s = await f.app.agent.open(id);
        f.server.listen((req) async {
          await req.drain<void>();
          final i = ++requests;
          await reply(
            req.response,
            tool: i.isOdd ? 'write_file' : null,
            args: {
              'path': 'report.md',
              'content': i == 1 ? a : b,
              if (i == 3)
                'expectedVersion': s.conversation
                    .versions('report.md')
                    .single
                    .hash,
            },
          );
        });
        expect((await f.app.agent.send(id, '生成设备报告'))?.status, 'completed');
      });
      await host.mount(t, f);
      await review.openCard(t);
      await r2.pageTwo(t);
      await io(t, () async {
        expect((await f.app.agent.send(id, '更新设备报告'))?.status, 'completed');
        await t.pump();
      });
      await host.flush(
        t,
        () =>
            header.evaluate().isNotEmpty && current(t).versions.contains('v2'),
      );
      expect(File('${f.work.path}/report.md').readAsStringSync(), b);
      expect(current(t).subtitle, 'v1 · 历史版本 · 与当前磁盘内容不同');
      expect(find.text('A-31'), findsOneWidget);
      expect(find.text('2 / 2'), findsOneWidget);
      expect(find.textContaining('· 越低越好'), findsOneWidget);

      await review.selectVersion(t, 'v2');
      expect(current(t).subtitle, 'v2 · 磁盘内容与记录版本一致');
      expect(find.text('B-1'), findsOneWidget);
      expect(t.widget<AideaDataTable>(find.byType(AideaDataTable)).startRow, 0);

      await r2.tap(t, find.text('图表'));
      expect(find.textContaining('· 越高越好'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
    variant: platform,
  );
  for (final reopen in [true, false]) {
    testWidgets(
      'disk-only change, tap attachment again, hide first = $reopen',
      (t) async {
        final a = r2.data('A', 31), b = r2.data('B', 31);
        await r2.mountFiles(t, inputs: {'A': utf8.encode(a)});
        await r2.openFile(t, 'A');
        await r2.pageTwo(t);
        final f = t.widget<Desktop>(find.byType(Desktop)).app;
        final file = File('${f.settings.workspace!}/A.md');
        expect(file.readAsStringSync(), a);
        if (reopen) await r2.tap(t, find.byTooltip('检视面板'));
        file.writeAsStringSync(b);
        await r2.openFile(t, 'A');
        await t.pumpAndSettle();
        final state = [
          t
              .widgetList<AideaDataTable>(find.byType(AideaDataTable))
              .firstOrNull
              ?.startRow,
          find.text('B-1').evaluate().length,
          find.text('A-31').evaluate().length,
          find.text('2 / 2').evaluate().length,
        ];
        String? copied;
        final m =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        m.setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = call.arguments['text'];
          }
          return null;
        });
        addTearDown(
          () => m.setMockMethodCallHandler(SystemChannels.platform, null),
        );
        await r2.tap(t, find.byTooltip('复制为 Markdown'));
        await t.pumpWidget(const SizedBox());
        expect(
          [state, copied == b],
          [
            [0, 1, 0, 0],
            true,
          ],
        );
      },
    );
  }
  testWidgets('disk-only: compare current panel to a fresh mount', (t) async {
    final f = Fixture();
    late Conversation c;
    late File file;
    final a = r2.data('A', 31), b = r2.data('B', 31);
    await io(t, () async {
      await host.start(f, signedIn: false);
      final id = await f.app.agent.create('设备报告');
      c = (await f.app.agent.open(id)).conversation;
      file = File('${f.work.path}/report.md')..writeAsStringSync(a);
    });
    await host.mount(t, f);
    c.accept({
      'type': 'runStarted',
      'runId': 'r',
      'message': '查看设备表\n工作区附件：["report.md"]',
    }, official: true);
    review.write(c, 1, a);
    c.accept({
      'type': 'runFinished',
      'runId': 'r',
      'status': 'completed',
      'answer': '已完成。',
    }, official: true);
    await t.pumpAndSettle();
    final chip = find.widgetWithText(AideaAttachmentChip, 'report.md');
    Future<void> reopen() async {
      await t.ensureVisible(chip);
      await t.pumpAndSettle();
      expect(chip.hitTestable(), findsOneWidget);
      await io(t, () async {
        await t.tap(chip);
        await t.pump();
      });
      await host.flush(t, () => header.evaluate().isNotEmpty);
    }

    await reopen();
    await r2.pageTwo(t);
    file.writeAsStringSync(b, flush: true);
    await reopen();
    await io(
      t,
      () async => Future<void>.delayed(const Duration(milliseconds: 500)),
    );
    await t.pumpAndSettle();
    expect(file.readAsStringSync(), b);

    final first = current(t).subtitle;
    await r2.tap(t, find.byTooltip('检视面板'));
    await reopen();

    final second = current(t).subtitle;
    expect(find.text('B-1'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    expect(first, second);
  }, variant: platform);
  testWidgets(
    'reselecting a pinned artifact refreshes disk status and retains its chart',
    (t) async {
      final a = r2.data('A', 31);
      final file = await review.setup(t, [a], a);
      await review.openCard(t);
      await r2.pageTwo(t);
      file.writeAsStringSync(r2.data('B', 31));
      await review.openCard(t);
      expect(current(t).subtitle, 'v1 · 历史版本 · 与当前磁盘内容不同');
      expect(find.text('A-31'), findsOneWidget);
      expect(find.text('2 / 2'), findsOneWidget);
      expect(find.textContaining('· 越低越好'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );

  for (final file in ['compare.md', 'zero.md', 'rename_photos.py']) {
    testWidgets('reference render $file', (t) async {
      const zero =
          '| 型号 | 参考价 (¥) |\n| --- | ---: |\n| A | 7999 |\n| B | 5299 |\n| C | 0 |';
      final html = File('design/AIdea-V3-LiquidGlass.html').readAsStringSync();
      final src = switch (file) {
        'compare.md' => '# 出差笔记本对比\n\n${r1.laptops}',
        'zero.md' => zero,
        _ => html.split('const RENAME_PY=`')[1].split('`;').first,
      };
      final f = Fixture();
      late Conversation c;
      await io(t, () async {
        await host.start(f, signedIn: false);
        final id = await f.app.agent.create('预览');
        c = (await f.app.agent.open(id)).conversation;
        File('${f.work.path}/$file').writeAsStringSync(src);
      });
      await host.mount(t, f);
      c.accept({
        'type': 'runStarted',
        'runId': 'r',
        'message': file.endsWith('.py') ? '按拍摄日期重命名京都照片' : '对比设备',
      }, official: true);
      c.accept({
        'type': 'toolFinished',
        'runId': 'r',
        'name': 'write_file',
        'toolCallId': 'w',
        'arguments': {'path': file, 'content': src},
        'result': {
          'status': 'ok',
          'version': sha256.convert(utf8.encode(src)).toString(),
        },
      }, official: true);
      c.accept({
        'type': 'runFinished',
        'runId': 'r',
        'status': 'completed',
        'answer': '已生成。',
      }, official: true);
      await t.pumpAndSettle();
      await review.openCard(t);
      if (file.endsWith('.md')) {
        final bars = t
            .widgetList<FractionallySizedBox>(
              find.descendant(
                of: find.byType(AideaArtifactCard),
                matching: find.byType(FractionallySizedBox),
              ),
            )
            .where((w) => w.widthFactor != null)
            .toList();
        final rects = bars
            .map((w) => t.getRect(find.byWidget(w.child!)))
            .toList();
        expect(rects.every((rect) => rect.height == 8), isTrue);
        for (var i = 1; i < rects.length; i++) {
          expect(rects[i].top - rects[i - 1].bottom, 6);
        }
        final preview = t.getRect(
          find
              .ancestor(
                of: find.byWidget(bars.first),
                matching: find.byType(ClipRRect),
              )
              .first,
        );
        expect(rects.first.left - preview.left, 10);
        expect(
          preview.right -
              rects.map((r) => r.right).reduce((a, b) => a > b ? a : b),
          10,
        );
        await r2.tap(t, find.text('图表'));

        if (file == 'zero.md') {
          expect(rects.first.width / rects.last.width, closeTo(.12, .00001));
          expect(rects.first.left, rects.last.left);
          expect(find.text('¥0'), findsOneWidget);
        } else {
          expect(find.text('18 小时'), findsOneWidget);
          await r2.tap(t, find.text('重量 (kg)'));
          expect(find.text('0.98 kg'), findsOneWidget);
          await r2.tap(t, find.text('参考价 (¥)'));
          expect(find.text('¥5,299'), findsOneWidget);
          expect(
            t.getTopLeft(find.text('联想小新 Pro 14')).dy,
            lessThan(t.getTopLeft(find.text('ThinkPad X1 Carbon')).dy),
          );
        }
      } else {
        expect(
          t.widget<AideaCodeBlock>(find.byType(AideaCodeBlock)).source,
          src,
        );

        final block = find.byType(AideaCodeBlock);
        Finder within(Finder matching) =>
            find.descendant(of: block, matching: matching);
        expect(within(find.text('rename_photos.py')), findsOneWidget);
        final filename = t.widget<Text>(within(find.text('rename_photos.py')));
        expect(filename.style!.fontFamily, 'Menlo');
        expect(filename.style!.fontWeight, FontWeight.w600);
        expect(filename.style!.fontSize, 12.5);
        expect(
          find.ancestor(of: block, matching: find.byType(AideaCard)),
          findsNothing,
        );

        expect(within(find.text('Python · 52 行')), findsOneWidget);
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final copies = <String>[];
        messenger.setMockMethodCallHandler(SystemChannels.platform, (
          call,
        ) async {
          if (call.method == 'Clipboard.setData') {
            copies.add(call.arguments['text'] as String);
          }
          return null;
        });
        addTearDown(
          () =>
              messenger.setMockMethodCallHandler(SystemChannels.platform, null),
        );
        await r2.tap(t, within(find.byTooltip('复制代码')));
        await r2.tap(
          t,
          find.descendant(of: header, matching: find.byTooltip('复制')),
        );
        expect(copies, [src, src]);
      }
      await t.pumpWidget(const SizedBox());
    }, variant: platform);
  }
}
