import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:aidea_design/aidea_design.dart';
import 'package:aidea_design/src/foundation/action.dart' show AideaAction;
import 'package:askaide/v3/app/bootstrap.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';
import 'review_regression_test.dart' as host;
import 'session_test.dart' show reply;

const _input = '整理行程';
const _firstBody = '**第一段**先到车站。';
const _first =
    '$_firstBody\n\n[redacted] [redacted]\n'
    'Authorization: Bearer [redacted]\n\n保留正文。';
const _second = '**第二段**沿河散步。';
const _late = '停止后的尾段';
const _known = 'test-login-secret';
const _escaped = r'test-login-\u0073ecret';
const _headerValue = 'DEMO909';
const _unsaved = '部分回复未保存。请检查存储空间和写入权限，再点重试。';

Finder get _composer => find.byType(AideaComposer);
Finder _composerAction(String label) => find.descendant(
  of: _composer,
  matching: find.byWidgetPredicate((w) => w is AideaAction && w.label == label),
);
Finder get _retry => find.widgetWithText(AideaButton, '重试');
Finder _markdown(String source) =>
    find.byWidgetPredicate((w) => w is AideaMarkdownBody && w.source == source);

void _delta(HttpResponse response, String text) {
  final payload = jsonEncode({
    'choices': [
      {
        'index': 0,
        'delta': {'content': text},
      },
    ],
  });
  response.add(utf8.encode('data: $payload\n\n'));
}

void main() {
  for (final mobile in [false, true]) {
    testWidgets('stopped reply and retry in the product thread ($mobile)', (
      t,
    ) async {
      final f = Fixture(
        mobile: mobile,
        disposeTimeout: const Duration(seconds: 5),
      );
      late final Completer<void> releaseTail;
      late final Completer<void> releaseReopen;
      late final Completer<void> tailAttempted;
      addTearDown(() {
        services = null;
        t.view.reset();
      });
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = mobile
          ? const Size(393, 852)
          : const Size(1240, 820);
      if (mobile) {
        t.view.padding = const FakeViewPadding(top: 59, bottom: 34);
        t.view.viewPadding = t.view.padding;
      }
      Future<void> tap(Finder finder) => t.runAsync(
        () => HttpOverrides.runWithHttpOverrides(
          () => t.tap(finder.hitTestable()),
          host.LocalHttp(),
        ),
      );
      Future<void> send(String text) async {
        final field = find.descendant(
          of: _composer,
          matching: find.byType(EditableText),
        );
        await t.enterText(field, text);
        await t.pump();
        await tap(_composerAction('发送'));
      }

      Future<void> waitFor(bool Function() ready) async {
        for (var i = 0; i < 150 && !ready(); i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await t.pump(const Duration(milliseconds: 40));
        }
        expect(ready(), isTrue);
        // The busy composer has a repeating animation while SSE is open.
        for (var i = 0; i < 6; i++) {
          await t.pump(const Duration(milliseconds: 50));
        }
      }

      final requests = <String>[];
      await t.runAsync(() async {
        releaseTail = Completer<void>();
        releaseReopen = Completer<void>();
        tailAttempted = Completer<void>();
        await host.start(f);
        f.server.listen((request) async {
          requests.add(await utf8.decoder.bind(request).join());
          final response = request.response;
          switch (requests.length) {
            case 1:
            case 2:
            case 7:
              final first = requests.length == 1;
              final reopening = requests.length == 7;
              response
                ..bufferOutput = false
                ..headers.contentType = ContentType('text', 'event-stream');
              if (first) {
                for (final part in [
                  '$_firstBody\n\n',
                  'test-login-',
                  'secret ',
                  _escaped,
                  '\nAuthoriz',
                  'ation: Bear',
                  'er DEM',
                  'O909',
                  '\n\n保留正文。',
                ]) {
                  _delta(response, part);
                }
              } else {
                _delta(response, requests.length == 2 ? _second : '故障后退出');
              }
              await response.flush();
              await (reopening ? releaseReopen.future : releaseTail.future);
              try {
                _delta(response, _late);
                response.write('data: [DONE]\n\n');
                await response.close();
              } on IOException {
                // Closing the client can end the stream before the tail.
              } finally {
                if (first) tailAttempted.complete();
              }
            case 4:
              response.statusCode = 400;
              await response.close();
            case 6:
              await reply(
                response,
                tool: 'write_file',
                args: {'path': 'approval.txt', 'content': 'must not write'},
              );
            default:
              await reply(response);
          }
        });
      });
      addTearDown(() {
        if (!releaseTail.isCompleted) releaseTail.complete();
        if (!releaseReopen.isCompleted) releaseReopen.complete();
      });
      Future<void> mount() async {
        services = Future.value(f.app);
        await t.runAsync(() => t.pumpWidget(const AideaApp()));
        await waitFor(() => _composer.evaluate().isNotEmpty);
      }

      Future<void> close({bool reopen = false}) async {
        await t.pumpWidget(const SizedBox());
        var finished = false;
        Object? failure;
        StackTrace? trace;
        await t.runAsync(() async {
          unawaited(() async {
            try {
              await f.app.dispose();
              if (reopen) await f.boot();
            } catch (e, s) {
              failure = e;
              trace = s;
            } finally {
              finished = true;
            }
          }());
        });
        await waitFor(() => finished);
        if (failure case final error?) {
          Error.throwWithStackTrace(error, trace!);
        }
      }

      await mount();
      await send(_input);
      await waitFor(
        () => find
            .textContaining('保留正文。', findRichText: true)
            .evaluate()
            .isNotEmpty,
      );
      final id = f.app.agent.selected!;
      final session = f.app.agent.loaded(id)!;
      final stopped = find.text('已停止生成');
      final directory = f.root
          .listSync(recursive: true)
          .whereType<File>()
          .singleWhere((file) => file.path.endsWith('/events.jsonl'))
          .parent;
      final sidecar = File('${directory.path}/retry.json');
      final lock = Directory('${sidecar.path}.lock');
      void blockWrite() {
        final lockFile = File(lock.path);
        if (lockFile.existsSync()) lockFile.deleteSync();
        lock.createSync();
      }

      void assertFiltered(String text) {
        for (final fragment in [_known, _escaped, _headerValue]) {
          // Keep assertion diagnostics free of even synthetic credentials.
          expect(text.contains(fragment), isFalse);
        }
      }

      blockWrite();
      await tap(_composerAction('停止'));
      await waitFor(() => stopped.evaluate().length == 1);
      expect(requests, hasLength(1));
      expect(find.text('已取消'), findsNothing);
      expect(_markdown(_first), findsOneWidget);
      expect(find.text('第一段先到车站。', findRichText: true), findsOneWidget);
      expect(find.text(_unsaved), findsOneWidget);
      assertFiltered(session.stoppedReplies.values.single.text);
      await tap(_retry);
      await waitFor(
        () => find.text('停止正文仍未保存。请检查存储空间和写入权限后重试。').evaluate().isNotEmpty,
      );
      expect(requests, hasLength(1));
      expect(_markdown(_first), findsOneWidget);
      expect(find.text(_unsaved), findsOneWidget);
      final oldRetry = t.widget<AideaButton>(_retry).onPressed!;

      lock.deleteSync();
      await tap(_retry);
      await waitFor(() => _markdown(_second).evaluate().isNotEmpty);
      expect(_retry, findsNothing);
      expect(find.text(_unsaved), findsNothing);
      assertFiltered(sidecar.readAsStringSync());
      await tap(_composerAction('停止'));
      await waitFor(() => stopped.evaluate().length == 2);
      expect(requests, hasLength(2));
      expect(find.widgetWithText(AideaMessageBubble, _input), findsOneWidget);
      expect(
        t
            .widgetList<AideaMarkdownBody>(find.byType(AideaMarkdownBody))
            .map((body) => body.source),
        containsAllInOrder([_first, _second]),
      );
      expect(_retry, findsOneWidget);

      await t.runAsync(() async {
        oldRetry();
        releaseTail.complete();
      });
      await waitFor(() => tailAttempted.isCompleted);
      expect(requests, hasLength(2));
      expect(find.textContaining(_late, findRichText: true), findsNothing);

      await t.runAsync(
        () => HttpOverrides.runWithHttpOverrides(() async {
          await t.tap(_retry);
          await t.tap(_retry);
        }, host.LocalHttp()),
      );
      await waitFor(() => requests.length == 3 && !session.busy);
      expect(requests.last, contains(_input));
      expect(requests.last, isNot(contains('先到车站')));
      expect(requests.last, isNot(contains(_late)));
      assertFiltered(requests.last);
      expect(_markdown('hello'), findsOneWidget);
      expect(_retry, findsNothing);

      await close(reopen: true);
      await mount();
      await waitFor(() => _markdown('hello').evaluate().isNotEmpty);
      expect(f.app.agent.selected, id);
      expect(_markdown(_first), findsOneWidget);
      expect(_markdown(_second), findsOneWidget);
      expect(stopped, findsNWidgets(2));
      expect(_retry, findsNothing);
      final restored = f.app.agent.loaded(id)!;

      await send('普通失败');
      await waitFor(() => restored.failedRequestId != null && !restored.busy);
      expect(requests, hasLength(4));
      await tap(_retry);
      await waitFor(() => requests.length == 5 && !restored.busy);
      expect(restored.failedRequestId, isNull);
      expect(_retry, findsNothing);

      await send('取消文件审批');
      await waitFor(() => restored.approvals.isNotEmpty);
      expect(requests, hasLength(6));
      await tap(_composerAction('停止'));
      await waitFor(() => !restored.busy);
      expect(restored.conversation.status, 'cancelled');
      expect(find.text('已取消'), findsWidgets);
      expect(restored.stoppedReplies, hasLength(2));
      expect(_retry, findsNothing);
      expect(
        File('${restored.workspace.path}/approval.txt').existsSync(),
        isFalse,
      );
      expect(requests, hasLength(6));

      await send('存储故障后重开');
      await waitFor(() => _markdown('故障后退出').evaluate().isNotEmpty);
      blockWrite();
      await tap(_composerAction('停止'));
      await waitFor(() => find.text(_unsaved).evaluate().isNotEmpty);
      expect(requests, hasLength(7));
      expect(_markdown('故障后退出'), findsOneWidget);
      await t.runAsync(() async => releaseReopen.complete());
      await close(reopen: true);
      await mount();
      await waitFor(() => find.text('已取消').evaluate().isNotEmpty);
      expect(_markdown('故障后退出'), findsNothing);
      expect(_retry, findsNothing);
      expect(f.app.agent.loaded(id)!.stoppedReplies, hasLength(2));
      expect(requests, hasLength(7));
      lock.deleteSync();
      await send('修复存储后发送');
      await waitFor(
        () => requests.length == 8 && !f.app.agent.loaded(id)!.busy,
      );
      expect(f.app.agent.loaded(id)!.conversation.status, 'completed');

      await close();
      final rows = jsonDecode(sidecar.readAsStringSync()) as Map;
      final saved = rows['stoppedReplies'] as Map;
      final legacy = saved.values.first as Map;
      legacy.remove('version');
      legacy.remove('owner');
      legacy['text'] = '$_known $_escaped Authorization: Bearer $_headerValue';
      sidecar.writeAsStringSync(jsonEncode(rows));
      await t.runAsync(() => f.boot());
      await mount();
      await waitFor(() => f.app.agent.loaded(id)?.stoppedReplies.length == 2);
      final legacyReply = f.app.agent.loaded(id)!.stoppedReplies.values.first;
      expect(legacyReply.owner, isNull);
      expect(legacyReply.text, isEmpty);
      expect(_retry, findsNothing);
      expect(requests, hasLength(8));
      await close();
    });
  }
}
