import 'dart:async';
import 'dart:io';

import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:askaide/v3/ui/desktop.dart';
import 'package:flutter/material.dart';
import 'package:flutter_agent_harness/harness.dart' show FileSessionRepository;
import 'package:flutter_test/flutter_test.dart';

import 'batch6b_reply_harness_test.dart' show openReplyPeer;
import 'fixture.dart';

const _pinnedTitle = 'Pinned conversation';
const _normalTitle = 'Travel notes';
const _artifactTitle = 'Project report';
const _failedTitle = 'Failed file';
const _currentTitle = 'Current conversation';
const _titles = [
  _pinnedTitle,
  _normalTitle,
  _artifactTitle,
  _failedTitle,
  _currentTitle,
];

class _History {
  const _History(this.fixture, this.ids, this.current);

  final Fixture fixture;
  final Map<String, String> ids;
  final String current;

  void expectUnopened({String? except}) {
    for (final entry in ids.entries) {
      if (entry.key != except) {
        expect(
          fixture.app.agent.loaded(entry.value),
          isNull,
          reason: '${entry.key} must not be opened by search',
        );
      }
    }
  }
}

Future<void> _journal(
  Fixture fixture,
  String id,
  String message,
  String answer, {
  String? fileStatus,
}) async {
  final directory = Directory('${fixture.support.path}/sessions/$id');
  expect(directory.existsSync(), isTrue);
  final writer = await FileSessionRepository(directory).open();
  try {
    writer.record({'type': 'runStarted', 'runId': id, 'message': message});
    if (fileStatus != null) {
      writer.record({
        'type': 'toolFinished',
        'runId': id,
        'toolCallId': 'file-$id',
        'name': 'write_file',
        'arguments': {'path': 'report.md', 'content': 'Release report'},
        'result': {'status': fileStatus},
      });
    }
    writer.record({
      'type': 'runFinished',
      'runId': id,
      'answer': answer,
      'status': 'completed',
    });
  } finally {
    writer.close();
  }
}

const _ioTimeout = Duration(seconds: 10);

Future<void> _settle(WidgetTester tester) async {
  await tester.pumpAndSettle(
    const Duration(milliseconds: 100),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 3),
  );
  expect(tester.takeException(), isNull);
}

Future<void> _flush(
  WidgetTester tester,
  bool Function() ready, {
  required String reason,
}) async {
  final watch = Stopwatch()..start();
  while (!ready() && watch.elapsed < _ioTimeout) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
  }
  expect(ready(), isTrue, reason: reason);
  await _settle(tester);
}

Future<_History> _mount(WidgetTester tester) async {
  final fixture = Fixture(mobile: true, disposeTimeout: _ioTimeout);
  final ids = <String, String>{};
  late String current;
  expect(
    await tester.runAsync(() async {
      await fixture.start(login: false);
      const model = ModelDescriptor('aidea', 'chat');
      await fixture.app.settings.save(model: model, catalog: [model]);
      final agent = fixture.app.agent;
      ids[_pinnedTitle] = await agent.create(_pinnedTitle);
      await agent.edit(ids[_pinnedTitle]!, pinned: true);
      await _journal(
        fixture,
        ids[_pinnedTitle]!,
        'Remember the blue umbrella',
        'Pinned reply',
      );
      ids[_normalTitle] = await agent.create(_normalTitle);
      await _journal(
        fixture,
        ids[_normalTitle]!,
        'Where is the cobalt station?',
        'The station is near the river.',
      );
      ids[_artifactTitle] = await agent.create(_artifactTitle);
      await _journal(
        fixture,
        ids[_artifactTitle]!,
        'Prepare the release report',
        'Saved the release report.',
        fileStatus: 'ok',
      );
      ids[_failedTitle] = await agent.create(_failedTitle);
      await _journal(
        fixture,
        ids[_failedTitle]!,
        'Create an unavailable file',
        'File operation failed.',
        fileStatus: 'denied',
      );
      // Desktop restores only this empty current session on mount.
      current = await agent.create(_currentTitle);
      expect(await agent.searchMessages(ids[_normalTitle]!), [
        'Where is the cobalt station?',
        'The station is near the river.',
      ]);
      return true;
    }),
    isTrue,
  );
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(393, 852);
  tester.view.viewPadding = const FakeViewPadding(top: 59, bottom: 34);
  tester.view.padding = const FakeViewPadding(top: 59, bottom: 34);
  addTearDown(() async {
    try {
      await tester.pumpWidget(const SizedBox());
      var disposed = false;
      Object? failure;
      StackTrace? failureStack;
      // Selection can commit before its fake-zone journal/lock continuations
      // finish. Start disposal on the real clock, but keep pumping that zone
      // instead of awaiting disposal inside runAsync and starving those tasks.
      await tester.runAsync(() async {
        unawaited(
          fixture.app.dispose().then<void>(
            (_) => disposed = true,
            onError: (Object error, StackTrace stack) {
              failure = error;
              failureStack = stack;
              disposed = true;
            },
          ),
        );
      });
      await _flush(
        tester,
        () => disposed,
        reason: 'App disposal must drain pending session journal/index writes',
      );
      if (failure != null) {
        Error.throwWithStackTrace(failure!, failureStack!);
      }
    } finally {
      tester.view.reset();
    }
  });
  await tester.runAsync(() async {
    await tester.pumpWidget(
      MaterialApp(
        theme: const AideaThemeData(
          density: AideaDensity.touch,
        ).toMaterialTheme(),
        home: Desktop(fixture.app),
      ),
    );
  });
  await _flush(
    tester,
    () => fixture.app.agent.loaded(current) != null,
    reason: 'The current session must restore on mount',
  );
  final history = _History(fixture, ids, current);
  history.expectUnopened();
  expect(fixture.app.agent.selected, current);
  expect(tester.element(find.byType(AideaAppShell)).aidea.touch, isTrue);
  expect(
    Theme.of(tester.element(find.byType(Desktop))).platform,
    TargetPlatform.iOS,
  );
  return history;
}

Finder get _sheet => find.byType(AideaSheet);
Finder get _field => find.descendant(
  of: _sheet,
  matching: find.byWidgetPredicate(
    (widget) => widget is AideaTextField && widget.placeholder == '搜索对话、任务和成果物',
  ),
);
Finder get _editable =>
    find.descendant(of: _field, matching: find.byType(EditableText));
Finder get _rows =>
    find.descendant(of: _sheet, matching: find.byType(AideaSearchResult));
Finder _row(String title) => find.descendant(
  of: _sheet,
  matching: find.widgetWithText(AideaSearchResult, title),
);
Finder _chip(String label) => find.descendant(
  of: _sheet,
  matching: find.widgetWithText(AideaChip, label),
);

Future<void> _openSearch(
  WidgetTester tester, {
  Future<void> Function()? onDrawerOpen,
}) async {
  await tester.tap(find.byTooltip('打开侧栏'));
  await _settle(tester);
  final shell = tester.state<AideaAppShellState>(find.byType(AideaAppShell));
  expect(shell.sidebarOpen, isTrue);
  await onDrawerOpen?.call();
  final trigger = find.byWidgetPredicate(
    (widget) => widget is Semantics && widget.properties.label == '搜索对话',
  );
  expect(trigger, findsOneWidget);
  expect(tester.widget<Semantics>(trigger).properties.button, isTrue);
  final absorbed = find.descendant(
    of: trigger,
    matching: find.byType(AbsorbPointer),
  );
  expect(tester.widget<AbsorbPointer>(absorbed).absorbing, isTrue);
  expect(
    find.descendant(of: trigger, matching: find.byType(GestureDetector)),
    findsWidgets,
  );
  // Tap the trigger's surface, not its callback or absorbed editable child.
  // Its route Future later selects a session using real journal/index IO.
  await tester.runAsync(() => tester.tap(trigger));
  await _flush(
    tester,
    () => _sheet.evaluate().isNotEmpty && find.text('正在搜索…').evaluate().isEmpty,
    reason: 'The search sheet must finish reading unopened session journals',
  );
  expect(shell.sidebarOpen, isFalse);
  expect(_field, findsOneWidget);
  expect(_editable, findsOneWidget);
  expect(tester.widget<AideaSheet>(_sheet).fullScreen, isTrue);
  expect(tester.widget<AideaSheet>(_sheet).header, isA<AideaTextField>());
  expect(tester.testTextInput.isVisible, isFalse);
}

void _expectRows(WidgetTester tester, List<String> titles) {
  expect(_rows, findsNWidgets(titles.length));
  for (final title in _titles) {
    expect(_row(title), titles.contains(title) ? findsOneWidget : findsNothing);
  }
}

Future<void> _query(WidgetTester tester, String query) async {
  await tester.enterText(_editable, query);
  await _settle(tester);
  expect(tester.widget<EditableText>(_editable).controller.text, query);
  expect(tester.takeException(), isNull);
}

Future<void> _focusWithKeyboard(WidgetTester tester, String query) async {
  await _query(tester, query);
  expect(tester.widget<EditableText>(_editable).focusNode.hasFocus, isTrue);
  expect(tester.testTextInput.isVisible, isTrue);
  tester.view.viewInsets = const FakeViewPadding(bottom: 300);
  tester.view.padding = const FakeViewPadding(top: 59);
  await _settle(tester);
  expect(tester.getRect(_editable).bottom, lessThanOrEqualTo(552));
  expect(tester.takeException(), isNull);
}

Future<void> _finishReverse(WidgetTester tester, Duration duration) async {
  // pop completes the route Future before its reverse transition removes the
  // focused header. Keep rebuilding while its controller must still be alive.
  await tester.pump();
  expect(_sheet, findsOneWidget);
  expect(tester.takeException(), isNull);
  for (var elapsed = 0; elapsed < duration.inMilliseconds + 32; elapsed += 16) {
    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.takeException(), isNull);
  }
  await _settle(tester);
  expect(_sheet, findsNothing);
  expect(tester.takeException(), isNull);
}

void main() {
  final ios = TargetPlatformVariant.only(TargetPlatform.iOS);

  testWidgets('phone search opens after a peer changes the shared index', (
    tester,
  ) async {
    final history = await _mount(tester);
    final fixture = history.fixture;
    final id = history.ids[_normalTitle]!;
    await _openSearch(
      tester,
      onDrawerOpen: () async {
        await tester.runAsync(() async {
          final peer = await openReplyPeer(fixture);
          try {
            await peer.agent.edit(id, pinned: true);
          } finally {
            await peer.dispose();
          }
        });
        expect(fixture.app.agent.info(id).pinned, isFalse);
      },
    );
    await tester.tap(_chip('置顶'));
    await _settle(tester);
    _expectRows(tester, [_pinnedTitle, _normalTitle]);
    expect(fixture.app.agent.info(id).pinned, isTrue);
    history.expectUnopened();
  }, variant: ios);

  testWidgets('phone drawer search opens an editable full-screen sheet', (
    tester,
  ) async {
    final history = await _mount(tester);
    await _openSearch(tester);
    _expectRows(tester, _titles);
    expect(find.text('最近'), findsOneWidget);
    final recent = tester.widget<AideaSearchResult>(_row(_normalTitle));
    expect(recent.subtitle, '任务 · Where is the cobalt station');
    expect(recent.icon, LucideIcons.listChecks);
    expect(
      tester.widget<AideaSearchResult>(_row(_artifactTitle)).icon,
      LucideIcons.listChecks,
    );
    expect(recent.when, matches(r'^\d{2}:\d{2}$'));
    expect(tester.widget<AideaChip>(_chip('全部')).inkSelected, isTrue);
    await _query(tester, 'Travel');
    expect(tester.widget<EditableText>(_editable).focusNode.hasFocus, isTrue);
    _expectRows(tester, [_normalTitle]);
    final match = tester.widget<AideaSearchResult>(_row(_normalTitle));
    expect(match.match?.allMatches(match.title).single.group(0), 'Travel');
    history.expectUnopened();
  }, variant: ios);

  testWidgets('phone search matches titles and journal messages, then clears', (
    tester,
  ) async {
    final history = await _mount(tester);
    await _openSearch(tester);
    for (final query in ['  tRaVeL  ', 'COBALT', 'near the river']) {
      await _query(tester, query);
      _expectRows(tester, [_normalTitle]);
      expect(find.text('1 个对话'), findsOneWidget);
      history.expectUnopened();
    }
    expect(
      tester.widget<AideaSearchResult>(_row(_normalTitle)).subtitle,
      'The station is near the river.',
    );
    await _query(tester, 'no-such-conversation');
    _expectRows(tester, []);
    expect(find.text('0 个对话'), findsNothing);
    final emptyIcon = tester.widget<Icon>(
      find
          .descendant(of: _sheet, matching: find.byIcon(LucideIcons.search))
          .last,
    );
    expect(emptyIcon.size, 36);
    expect(find.text('没有找到“no-such-conversation”'), findsOneWidget);
    history.expectUnopened();
    await tester.tap(
      find.descendant(of: _field, matching: find.byTooltip('清除')),
    );
    await _settle(tester);
    expect(tester.widget<EditableText>(_editable).controller.text, isEmpty);
    _expectRows(tester, _titles);
    history.expectUnopened();
  }, variant: ios);

  testWidgets(
    'phone search filters all, tasks, successful artifacts and pins',
    (tester) async {
      final history = await _mount(tester);
      await _openSearch(tester);
      final expected = <String, List<String>>{
        '全部': _titles,
        '任务': [_pinnedTitle, _normalTitle, _artifactTitle, _failedTitle],
        '成果物': [_artifactTitle],
        '置顶': [_pinnedTitle],
      };
      for (final entry in expected.entries) {
        await tester.tap(_chip(entry.key));
        await _settle(tester);
        expect(tester.widget<AideaChip>(_chip(entry.key)).selected, isTrue);
        _expectRows(tester, entry.value);
        history.expectUnopened();
      }
      await _query(tester, 'cobalt');
      _expectRows(tester, []);
      await tester.tap(_chip('任务'));
      await _settle(tester);
      _expectRows(tester, [_normalTitle]);
      await tester.tap(_chip('成果物'));
      await _settle(tester);
      _expectRows(tester, []);
      await _query(tester, 'release');
      _expectRows(tester, [_artifactTitle]);
      await tester.tap(_chip('全部'));
      await _query(tester, '');
      _expectRows(tester, _titles);
      history.expectUnopened();
    },
    variant: ios,
  );

  for (final back in [false, true]) {
    testWidgets(
      'phone search ${back ? 'back' : 'close'} reverses with a focused populated field',
      (tester) async {
        final history = await _mount(tester);
        await _openSearch(tester);
        await tester.tap(_chip('任务'));
        await _settle(tester);
        await _focusWithKeyboard(tester, 'cobalt');
        _expectRows(tester, [_normalTitle]);
        final duration = tester.element(_sheet).aidea.motion.sheet;
        if (back) {
          await tester.binding.handlePopRoute();
        } else {
          await tester.tap(
            find.descendant(of: _sheet, matching: find.byTooltip('关闭')),
          );
        }
        await _finishReverse(tester, duration);
        history.expectUnopened();
        expect(history.fixture.app.agent.selected, history.current);
        tester.view.resetViewInsets();
        tester.view.padding = const FakeViewPadding(top: 59, bottom: 34);
        await _settle(tester);
        await _openSearch(tester);
        expect(
          tester.widget<EditableText>(_editable).controller.text,
          'cobalt',
        );
        expect(tester.widget<AideaChip>(_chip('任务')).selected, isTrue);
        _expectRows(tester, [_normalTitle]);
        history.expectUnopened();
      },
      variant: ios,
    );
  }

  testWidgets('phone search clips summaries at whole graphemes', (
    tester,
  ) async {
    final history = await _mount(tester);
    final id = history.ids[_normalTitle]!;
    const family = '👨‍👩‍👧‍👦';
    final prefix = List.filled(17, '汉').join();
    final contextBefore = List.filled(15, '文').join();
    final suffix = List.filled(26, '文').join();
    await tester.runAsync(
      () => _journal(
        history.fixture,
        id,
        '$prefix$family${contextBefore}needle$suffix$family$suffix',
        'Reply',
      ),
    );
    await _openSearch(tester);
    await _query(tester, 'needle');
    var row = tester.widget<AideaSearchResult>(_row(_normalTitle));
    expect(row.subtitle, startsWith('…'));
    expect(row.subtitle, endsWith('…'));
    expect(row.subtitle, contains('$family${contextBefore}needle'));
    await _query(tester, '👨');
    row = tester.widget<AideaSearchResult>(_row(_normalTitle));
    expect(row.subtitle, contains(family));
    expect(row.subtitle, isNot(contains('�')));
    expect(tester.takeException(), isNull);
  }, variant: ios);

  testWidgets('phone search opens a session only after selecting its result', (
    tester,
  ) async {
    final history = await _mount(tester);
    await _openSearch(tester);
    await _focusWithKeyboard(tester, 'cobalt');
    _expectRows(tester, [_normalTitle]);
    history.expectUnopened();
    expect(history.fixture.app.agent.selected, history.current);
    final searchVersion = history.fixture.app.agent.searchContext.value;
    final duration = tester.element(_sheet).aidea.motion.sheet;
    // Selection performs real journal/index IO, outside the fake clock.
    await tester.runAsync(() => tester.tap(_row(_normalTitle)));
    await _finishReverse(tester, duration);
    final selected = history.ids[_normalTitle]!;
    await _flush(
      tester,
      () =>
          history.fixture.app.agent.selected == selected &&
          history.fixture.app.agent.loaded(selected) != null,
      reason: 'Selecting a search result must restore and select its session',
    );
    expect(
      history.fixture.app.agent
          .loaded(selected)!
          .conversation
          .messages
          .map((message) => message.text),
      containsAll([
        'Where is the cobalt station?',
        'The station is near the river.',
      ]),
    );
    expect(find.text('Where is the cobalt station?'), findsOneWidget);
    expect(find.byType(AideaComposer), findsOneWidget);
    expect(
      tester.state<AideaAppShellState>(find.byType(AideaAppShell)).sidebarOpen,
      isFalse,
    );
    history.expectUnopened(except: _normalTitle);
    expect(history.fixture.app.agent.searchContext.value, searchVersion);
    expect(tester.takeException(), isNull);
  }, variant: ios);
}
