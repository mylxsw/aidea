import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:aidea_design/aidea_design.dart';
import 'package:aidea_design/src/foundation/action.dart' show AideaAction;
import 'package:askaide/v3/agent/projection.dart';
import 'package:askaide/v3/agent/retry.dart';
import 'package:askaide/v3/app/bootstrap.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_agent_harness/harness.dart' show ThinkingLevel;
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';
import 'review_r2_test.dart' show io;

void _delta(HttpResponse response, Map<String, Object> delta, [String? end]) {
  final event = jsonEncode({
    'choices': [
      {'index': 0, 'delta': delta, 'finish_reason': end},
    ],
  });
  response.add(utf8.encode('data: $event\n\n'));
}

Future<void> _end(HttpResponse response, String end) async {
  _delta(response, {}, end);
  response.writeln('data: [DONE]\n');
  await response.close();
}

Future<void> _tool(
  HttpResponse response,
  int index,
  String name,
  Map<String, Object> args,
) async {
  _delta(response, {
    'tool_calls': [
      {
        'index': 0,
        'id': 'tool-$index',
        'type': 'function',
        'function': {'name': name, 'arguments': jsonEncode(args)},
      },
    ],
  });
  await _end(response, 'tool_calls');
}

void main() {
  test('task projection keeps input and journal run identities distinct', () {
    const root = '00000000000000000000000000000001';
    const retry = '00000000000000000000000000000002';
    final runs = projectTaskRuns([
      TimelineEntry({'type': 'runStarted', 'runId': root, 'message': '检查'}),
      for (final id in ['a', 'b']) ...[
        TimelineEntry({
          'type': 'modelResponded',
          'runId': root,
          'calls': [id],
        }),
        TimelineEntry({
          'type': 'toolFinished',
          'runId': root,
          'toolCallId': id,
        }),
      ],
      TimelineEntry({'type': 'runFinished', 'runId': root, 'status': 'failed'}),
      TimelineEntry({
        'type': 'runStarted',
        'runId': retry,
        'requestId': retryRequestId(root),
      }),
      TimelineEntry({'type': 'runPaused', 'runId': retry}),
      TimelineEntry({'type': 'runResumed', 'runId': retry}),
    ]);
    expect(runs.map((run) => run.runId), [root, retry]);
    expect(runs.map((run) => run.inputId), [root, root]);
    expect(runs.map((run) => run.phase), ['failed', 'running']);
    expect(
      runs.first.tools.where(
        (event) => event.kind == TimelineKind.toolFinished,
      ),
      hasLength(2),
    );
    expect(runs.last.tools, isEmpty);
  });

  test(
    'holding pauses the live thought clock and leaves settled thoughts unchanged',
    () async {
      final conversation = Conversation();
      addTearDown(conversation.dispose);
      void thought(String id) => conversation.accept({
        'type': 'thinkingDelta',
        'attemptId': id,
        'text': 'safe thought',
      }, official: false);
      thought('old');
      conversation.accept({
        'type': 'modelResponded',
        'runId': 'old-run',
        'attemptId': 'old',
      }, official: false);
      final settled = conversation.timeline.single;
      final original = conversation.thought(settled);
      thought('live');
      conversation.pauseThinking(true);
      final elapsed = conversation.elapsed('live');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(conversation.elapsed('live'), elapsed);
      expect(conversation.thought(settled), original);
      conversation.pauseThinking(false);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(conversation.elapsed('live'), greaterThan(elapsed));
      expect(conversation.thought(settled), original);
    },
  );

  testWidgets(
    'task surfaces share the live run and freeze its thinking clock',
    (t) async {
      final f = Fixture(disposeTimeout: const Duration(seconds: 6));
      final finishHistory = Completer<void>();
      final allowEdit = Completer<void>();
      final finishActive = Completer<void>();
      addTearDown(() {
        for (final gate in [finishHistory, allowEdit, finishActive]) {
          if (!gate.isCompleted) gate.complete();
        }
        services = null;
        t.view.reset();
      });
      var requests = 0;
      await io(t, () async {
        await f.start();
        await f.app.settings.save(
          workspace: f.work.path,
          model: const ModelDescriptor('aidea', 'demo', supportReasoning: true),
          thinking: ThinkingLevel.high,
        );
        f.server.listen((request) async {
          await request.drain<void>();
          final call = ++requests;
          final response = request.response
            ..bufferOutput = false
            ..headers.contentType = ContentType('text', 'event-stream');
          switch (call) {
            case 1:
              await _tool(response, call, 'list_dir', {'path': '.'});
            case 2:
              await finishHistory.future;
              _delta(response, {'content': '历史任务完成。'});
              await _end(response, 'stop');
            case 3:
              await _tool(response, call, 'write_file', {
                'path': 'report.txt',
                'content': 'first version',
              });
            case 4:
              _delta(response, {'reasoning_content': '正在核对已批准的文件内容。'});
              await response.flush();
              await allowEdit.future;
              await _tool(response, call, 'read_file', {'path': 'report.txt'});
            case 5:
              await _tool(response, call, 'edit_file', {
                'path': 'report.txt',
                'oldText': 'first version',
                'newText': 'second version',
              });
            case 6:
              await finishActive.future;
              _delta(response, {'content': '周报已更新到第二版。'});
              await _end(response, 'stop');
            default:
              response.statusCode = 500;
              await response.close();
          }
        });
      });

      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1400, 1240);
      final composer = find.byType(AideaComposer);
      Future<void> waitFor(bool Function() ready) async {
        for (var frame = 0; frame < 160 && !ready(); frame++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await t.pump(const Duration(milliseconds: 40));
        }
        expect(ready(), isTrue);
      }

      Future<void> tap(Finder finder) => io(t, () async {
        await t.tap(finder.hitTestable().last);
        await t.pump();
      });

      Finder button(String label) => find.widgetWithText(AideaButton, label);
      Finder card(String title) =>
          find.byWidgetPredicate((w) => w is AideaTaskCard && w.title == title);
      AideaTaskCard cardView(String title) =>
          t.widget<AideaTaskCard>(card(title));
      bool exists(Finder finder) => finder.evaluate().isNotEmpty;
      Future<void> send(String text) async {
        final field = find.descendant(
          of: composer,
          matching: find.byType(EditableText),
        );
        await t.enterText(field, text);
        await t.pump();
        await tap(
          find.byWidgetPredicate((w) => w is AideaAction && w.label == '发送'),
        );
      }

      Future<void> mount() async {
        services = Future.value(f.app);
        await t.runAsync(() => t.pumpWidget(const AideaApp()));
        await waitFor(() => exists(composer));
      }

      Future<void> close({bool reopen = false}) async {
        await t.pumpWidget(const SizedBox());
        final reopened = Completer<void>();
        Object? reopenFailure;
        await io(t, () async {
          unawaited(() async {
            try {
              await f.app.dispose();
              if (reopen) await f.boot();
            } catch (error) {
              reopenFailure = error;
            } finally {
              reopened.complete();
            }
          }());
        });
        await waitFor(() => reopened.isCompleted);
        expect(reopenFailure, isNull);
      }

      const oldTitle = '检查已有资料';
      const activeTitle = '核对并更新周报';
      await mount();
      await send(oldTitle);
      await waitFor(() => requests == 2 && exists(card(oldTitle)));
      final stalePause = cardView(oldTitle).onPause!;
      expect(cardView(oldTitle).status, AideaTaskStatus.running);
      await io(t, () async => finishHistory.complete());
      await waitFor(() => cardView(oldTitle).status == AideaTaskStatus.done);
      final agent = f.app.agent;
      final id = agent.selected!;
      final session = agent.loaded(id)!;
      final oldRun = projectTaskRuns(
        session.conversation.timeline,
      ).single.runId!;
      await waitFor(
        () => !session.busy && agent.info(id).measurements.containsKey(oldRun),
      );
      final previousMeasurement = agent.info(id).measurements[oldRun];

      await send(activeTitle);
      await waitFor(() => button('批准').hitTestable().evaluate().isNotEmpty);
      expect(File('${f.work.path}/report.txt').existsSync(), isFalse);
      await tap(button('批准'));
      await waitFor(() => requests == 4 && exists(card(activeTitle)));
      final liveRun = session.taskRunId!;
      final liveRequest = session.requestId;
      expect(liveRun, isNot(oldRun));
      expect(card(activeTitle), findsOneWidget);
      expect(cardView(activeTitle).status, AideaTaskStatus.running);
      expect(cardView(activeTitle).progress, lessThan(1));
      expect(cardView(oldTitle).status, AideaTaskStatus.done);
      expect(cardView(oldTitle).onResume, isNull);
      stalePause();
      expect(session.held, isFalse);
      final sidebar = find.byWidgetPredicate(
        (w) => w is AideaConversationRow && w.selected,
      );
      expect(
        t.widget<AideaConversationRow>(sidebar).status,
        AideaTaskStatus.running,
      );

      await tap(find.byTooltip('任务'));
      await waitFor(() => button('暂停').hitTestable().evaluate().isNotEmpty);
      await tap(button('暂停'));
      await waitFor(
        () => session.held && button('继续').hitTestable().evaluate().isNotEmpty,
      );
      expect(session.taskRunId, liveRun);
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is AideaTaskStatusGlyph && w.status == AideaTaskStatus.paused,
        ),
        findsWidgets,
      );
      await tap(button('查看全部'));
      await waitFor(() => !exists(composer) && exists(find.text('步骤明细')));
      final detail = find.text('步骤明细').hitTestable().first;
      await tap(detail);
      await waitFor(
        () => t
            .widgetList<AideaTaskCard>(card('步骤明细'))
            .any((view) => view.status == AideaTaskStatus.paused),
      );
      final row = find.byWidgetPredicate(
        (w) => w is AideaConversationRow && w.title == agent.info(id).title,
      );
      await tap(row);
      await waitFor(() => exists(composer) && exists(card(activeTitle)));
      expect(
        t.widget<AideaConversationRow>(sidebar).status,
        AideaTaskStatus.paused,
      );
      expect(cardView(activeTitle).status, AideaTaskStatus.paused);
      expect(cardView(oldTitle).status, AideaTaskStatus.done);
      expect(cardView(oldTitle).onResume, isNull);
      final clock = find.descendant(
        of: card(activeTitle),
        matching: find.textContaining('已用时'),
      );
      final frozen = session.taskElapsed;
      final visibleTime = t.widget<Text>(clock).data;
      expect(frozen, greaterThan(Duration.zero));
      await io(t, () async {
        allowEdit.complete();
        await Future<void>.delayed(const Duration(milliseconds: 1200));
      });
      await t.pump(const Duration(seconds: 2));
      expect(session.taskElapsed, frozen);
      expect(t.widget<Text>(clock).data, visibleTime);
      expect(session.approvals, isEmpty);
      expect(requests, 4);

      final staleContinue = cardView(activeTitle).onResume!;
      await tap(find.descendant(of: card(activeTitle), matching: button('继续')));
      await waitFor(() => !session.held);
      await waitFor(() => session.approvals.isNotEmpty || requests > 5);
      expect(
        session.approvals,
        hasLength(1),
        reason: 'second edit calls=$requests',
      );
      await waitFor(() => exists(button('批准')));
      final messages = find
          .ancestor(of: button('批准').last, matching: find.byType(Scrollable))
          .first;
      final position = t.state<ScrollableState>(messages).position;
      for (
        var attempt = 0;
        attempt < 4 && !exists(button('批准').hitTestable());
        attempt++
      ) {
        position.jumpTo(position.maxScrollExtent);
        await t.pump(const Duration(milliseconds: 200));
      }
      await waitFor(() => button('批准').hitTestable().evaluate().isNotEmpty);
      expect(session.taskRunId, liveRun);
      expect(session.requestId, liveRequest);
      expect(session.taskElapsed, greaterThan(frozen));
      expect(
        File('${f.work.path}/report.txt').readAsStringSync(),
        'first version',
      );
      await tap(button('批准'));
      await waitFor(
        () =>
            requests == 6 &&
            cardView(activeTitle).status == AideaTaskStatus.running,
      );
      expect(card(activeTitle), findsOneWidget);
      expect(
        cardView(
          activeTitle,
        ).steps.where((step) => step.status == AideaTaskStatus.done),
        hasLength(3),
      );
      expect(cardView(activeTitle).progress, lessThan(1));
      expect(
        File('${f.work.path}/report.txt').readAsStringSync(),
        'second version',
      );
      await io(t, () async => finishActive.complete());
      await waitFor(
        () =>
            !session.busy &&
            cardView(activeTitle).status == AideaTaskStatus.done &&
            agent.info(id).measurements.containsKey(liveRun),
      );
      staleContinue();
      expect(requests, 6);
      expect(agent.info(id).measurements[oldRun], previousMeasurement);
      expect(t.widget<AideaConversationRow>(sidebar).status, isNull);

      await close(reopen: true);
      await mount();
      await waitFor(() => exists(card(oldTitle)) && exists(card(activeTitle)));
      expect(card(oldTitle), findsOneWidget);
      expect(card(activeTitle), findsOneWidget);
      expect(cardView(oldTitle).status, AideaTaskStatus.done);
      expect(cardView(activeTitle).status, AideaTaskStatus.done);
      expect(cardView(activeTitle).onResume, isNull);
      expect(f.app.agent.info(id).measurements[oldRun], previousMeasurement);
      expect(requests, 6);
      expect(t.takeException(), isNull);
      await close();
    },
    variant: const TargetPlatformVariant({TargetPlatform.macOS}),
  );
}
