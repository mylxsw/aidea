import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:aidea_design/aidea_design.dart';
import 'package:aidea_design/src/foundation/action.dart' show AideaAction;
import 'package:askaide/v3/agent/session.dart';
import 'package:askaide/v3/app/bootstrap.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';
import 'gul943_recovery_test.dart' show nextPrompt;
import 'review_r2_test.dart' show io;
import 'session_test.dart' show reply;

void main() {
  for (final fromTasks in [false, true]) {
    testWidgets('reopen unanswered approval from tasks=$fromTasks', (t) async {
      final scenario = _Scenario(t);
      await scenario.start(away: fromTasks);
      final (f, journal, output) = (
        scenario.fixture,
        scenario.journal,
        scenario.output,
      );
      final original = scenario.original;
      final agent = f.app.agent;
      final draft = find.descendant(
        of: find.byType(AideaComposer),
        matching: find.byType(EditableText),
      );
      const followUp = '保留下一条消息的草稿';

      if (fromTasks) {
        expect(agent.loaded(scenario.id), isNull);
        await scenario.tap(find.widgetWithText(AideaNavItem, '任务'));
        await scenario.waitFor(
          () => _button('继续任务').hitTestable().evaluate().isNotEmpty,
        );
        expect(agent.loaded(scenario.id), isNull);
        expect(journal.readAsBytesSync(), original);
        await scenario.tap(_button('继续任务'));
      } else {
        await scenario.waitFor(
          () => _button('继续任务').hitTestable().evaluate().isNotEmpty,
        );
        await t.enterText(draft, followUp);
        await t.pump();
        expect(t.widget<EditableText>(draft).controller.text, followUp);
        expect(_sendAction(t).onPressed, isNull);
        expect(scenario.requests, 1);
        await scenario.tap(_button('继续任务'));
      }

      final decision = _button(fromTasks ? '拒绝' : '批准');
      await scenario.waitFor(
        () => decision.hitTestable().evaluate().isNotEmpty,
      );
      expect(agent.loaded(scenario.id)!.taskRunId, scenario.runId);
      expect(scenario.requests, 1);
      expect(output.existsSync(), isFalse);
      if (fromTasks) await t.enterText(draft, followUp);
      await scenario.tap(decision);
      await scenario.waitFor(() => agent.loaded(scenario.id)?.busy == false);

      expect(t.widget<EditableText>(draft).controller.text, followUp);
      expect(output.existsSync(), !fromTasks);
      expect(scenario.events('toolStarted'), hasLength(fromTasks ? 0 : 1));
      expect(scenario.events('approvalDecided').single['approved'], !fromTasks);
      expect(scenario.events('runStarted').single['runId'], scenario.runId);
      expect(scenario.events('toolFinished'), hasLength(1));
      if (!fromTasks) expect(output.readAsStringSync(), 'synthetic approval');
      final requests = scenario.requests;
      final committed = journal.readAsBytesSync();

      await scenario.reopen();
      expect(journal.readAsBytesSync(), committed);
      expect(_button('继续任务'), findsNothing);
      expect(scenario.events('toolStarted'), hasLength(fromTasks ? 0 : 1));
      expect(scenario.requests, requests);
      await scenario.close();
    });
  }

  for (final (device, size, keyboard) in [
    ('iPad Air 11', const Size(820, 1180), 337.0),
    ('iPhone SE', const Size(375, 667), 260.0),
  ]) {
    for (final scale in [1.0, 3.12]) {
      testWidgets(
        '$device at ${scale}x keeps the draft while an approval is pending',
        (t) async {
          t.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
          final scenario = _Scenario(t, mobile: true, size: size);
          await scenario.start();
          final draft = find.descendant(
            of: find.byType(AideaComposer),
            matching: find.byType(EditableText),
          );
          await scenario.waitFor(() => _button('继续任务').evaluate().isNotEmpty);
          t.view.viewInsets = FakeViewPadding(bottom: keyboard);
          await t.enterText(draft, '保留的草稿');
          await t.pumpAndSettle();
          expect(t.widget<EditableText>(draft).controller.text, '保留的草稿');
          final send = find.byWidgetPredicate(
            (w) => w is AideaAction && w.label == '发送',
          );
          expect(t.widget<AideaAction>(send).onPressed, isNull);
          expect(scenario.requests, 1);

          Future<void> press(String label) async {
            await scenario.waitFor(() => _button(label).evaluate().isNotEmpty);
            await t.ensureVisible(_button(label).last);
            await t.pumpAndSettle();
            await scenario.tap(_button(label));
          }

          t.testTextInput.hide();
          FocusManager.instance.primaryFocus?.unfocus();
          t.view.viewInsets = const FakeViewPadding();
          await t.pumpAndSettle();
          await press('继续任务');
          await press('批准');
          final agent = scenario.fixture.app.agent;
          await scenario.waitFor(
            () => agent.loaded(scenario.id)?.busy == false,
          );
          expect(t.widget<EditableText>(draft).controller.text, '保留的草稿');
          expect(scenario.output.existsSync(), isTrue);
          expect(t.takeException(), isNull);
          await scenario.close();
        },
        variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      );
    }
  }

  testWidgets('an unknown effect stays visible and cannot be continued', (
    t,
  ) async {
    final scenario = _Scenario(t);
    await scenario.start(unknown: true);
    final agent = scenario.fixture.app.agent;
    await scenario.waitFor(
      () => find.textContaining('结果无法确认').evaluate().isNotEmpty,
    );
    expect(_button('继续任务'), findsNothing);
    final draft = find.descendant(
      of: find.byType(AideaComposer),
      matching: find.byType(EditableText),
    );
    await t.enterText(draft, '等待核对的草稿');
    await t.pump();
    expect(t.widget<EditableText>(draft).controller.text, '等待核对的草稿');
    expect(_sendAction(t).onPressed, isNull);
    Object? rejected;
    final attempt = Completer<void>();
    await io(t, () async {
      unawaited(() async {
        try {
          await agent.send(scenario.id, '意外发送');
        } catch (error) {
          rejected = error;
        } finally {
          attempt.complete();
        }
      }());
    });
    await scenario.waitFor(() => attempt.isCompleted);
    expect(rejected, isA<StateError>());
    expect(scenario.requests, scenario.requestsAtReopen);
    expect(scenario.journal.readAsBytesSync(), scenario.original);
    expect(scenario.events('toolStarted'), hasLength(1));
    expect(scenario.events('toolFinished'), isEmpty);
    await scenario.close();
  });
}

AideaAction _sendAction(WidgetTester t) => t.widget<AideaAction>(
  find
      .byWidgetPredicate((w) => w is AideaAction && w.label == '发送')
      .hitTestable(),
);

Finder _button(String label) => find.widgetWithText(AideaButton, label);

class _Scenario {
  _Scenario(this.t, {this.mobile = false, this.size = const Size(1400, 1150)});
  final WidgetTester t;
  final bool mobile;
  final Size size;
  late final fixture = Fixture(
    mobile: mobile,
    disposeTimeout: const Duration(seconds: 8),
  );
  late String id;
  late String runId;
  late File journal;
  late File output;
  late List<int> original;
  late int requestsAtReopen;
  int requests = 0;

  Future<void> start({bool away = false, bool unknown = false}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = size;
    addTearDown(() {
      services = null;
      t.view.reset();
    });
    await io(t, () async {
      await fixture.start();
      final app = fixture.app;
      await app.settings.save(
        workspace: mobile ? null : fixture.work.path,
        model: const ModelDescriptor('aidea', 'demo'),
      );
      fixture.server.listen((request) async {
        await request.drain<void>();
        await reply(
          request.response,
          tool: ++requests == 1 ? 'write_file' : null,
          args: {'path': 'note.txt', 'content': 'synthetic approval'},
        );
      });
      id = await app.agent.create('恢复文件审批');
      final session = await app.agent.select(id);
      journal = File('${fixture.support.path}/sessions/$id/events.jsonl');
      output = File('${session.workspace.path}/note.txt');
      final prompt = nextPrompt(session);
      final sending = app.agent.send(id, '写隔离文件');
      final approval = await prompt;
      runId = session.taskRunId!;
      if (unknown) {
        session.decide(approval, Decision.once);
        await sending;
        // Preserve the real journal prefix at the point where the effect
        // could have occurred but no outcome was durably recorded.
        final lines = journal.readAsLinesSync();
        final start = lines.indexWhere(
          (line) => jsonDecode(line)['type'] == 'toolStarted',
        );
        expect(start, greaterThanOrEqualTo(0));
        original = utf8.encode('${lines.take(start + 1).join('\n')}\n');
      } else {
        original = journal.readAsBytesSync();
        await session.cancelAsync();
        await sending;
      }
      if (away) {
        final other = await app.agent.create('另一会话');
        await app.agent.select(other);
      }
      await app.dispose();
      journal.writeAsBytesSync(original);
      requestsAtReopen = requests;
      await fixture.boot();
    });
    await mount();
  }

  Future<void> mount() async {
    services = Future.value(fixture.app);
    await io(t, () => t.pumpWidget(const AideaApp()));
    await waitFor(() => find.byType(AideaComposer).evaluate().isNotEmpty);
  }

  Future<void> reopen() async {
    await close(reboot: true);
    await mount();
  }

  Future<void> close({bool reboot = false}) async {
    await t.pumpWidget(const SizedBox());
    final closed = Completer<void>();
    Object? failure;
    await io(t, () async {
      unawaited(() async {
        try {
          await fixture.app.dispose();
          if (reboot) await fixture.boot();
        } catch (error) {
          failure = error;
        } finally {
          closed.complete();
        }
      }());
    });
    await waitFor(() => closed.isCompleted);
    expect(failure, isNull);
  }

  Iterable<Map<String, dynamic>> events(String type) => journal
      .readAsLinesSync()
      .map((line) => jsonDecode(line) as Map<String, dynamic>)
      .where((event) => event['type'] == type);

  Future<void> waitFor(bool Function() ready) async {
    for (var frame = 0; frame < 160 && !ready(); frame++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await t.pump(const Duration(milliseconds: 40));
    }
    expect(ready(), isTrue);
  }

  Future<void> tap(Finder finder) async {
    await io(t, () async {
      await t.tap(finder.hitTestable().last);
      await t.pump();
    });
  }
}
