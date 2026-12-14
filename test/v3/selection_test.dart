import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:aidea_design/aidea_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';
import 'review_r2_test.dart' show io;
import 'review_regression_test.dart' as ui;

// Fail just the atomic replacement file, after the selection has been requested.
class _DelayedFailure implements File {
  _DelayedFailure(this.started, this.release);
  final Completer<void> started, release;

  @override
  Future<File> writeAsString(
    String contents, {
    FileMode mode = FileMode.write,
    Encoding encoding = utf8,
    bool flush = false,
  }) async {
    started.complete();
    await release.future;
    throw const FileSystemException('index write failed');
  }

  @override
  Future<bool> exists() async => false; // No file was created.

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  for (final origin in ['conversation', 'welcome', 'superseded']) {
    testWidgets('index failure from $origin preserves the active editor', (
      t,
    ) async {
      final f = Fixture();
      late String a, c;
      await io(t, () async {
        await ui.start(f);
        c = await f.app.agent.create('C');
        await f.app.agent.create('B');
        a = await f.app.agent.create('A');
      });
      await ui.mount(t, f);
      Finder row(String title) =>
          find.widgetWithText(AideaButtonListItem, title);
      bool selected(String title) =>
          t.widget<AideaButtonListItem>(row(title)).selected;
      await ui.flush(t, () => selected('A') && f.app.agent.selected == a);
      if (origin == 'welcome') {
        await t.tap(find.text('新对话'));
        await t.pumpAndSettle();
      }
      final field = find.descendant(
        of: find.byType(AideaComposer),
        matching: find.byType(TextField),
      );
      expect(find.text('给 AIdea 发消息'), findsOneWidget);
      await t.enterText(field, 'original');
      await t.pumpAndSettle();
      late Completer<void> started, release;

      await io(t, () async {
        started = Completer<void>();
        release = Completer<void>();
        final parent = Zone.current;
        await IOOverrides.runZoned(
          () => t.tap(row('B')),
          createFile: (path) =>
              path.contains('/index.json.') && path.endsWith('.tmp')
              ? _DelayedFailure(started, release)
              : parent.run(() => File(path)),
        );
        await started.future.timeout(const Duration(seconds: 5));
      });
      await t.pump();
      final newer = origin == 'superseded';
      await io(t, () async {
        if (newer) await t.tap(row('C'));
        release.complete();
      });
      if (newer) {
        await ui.flush(t, () => selected('C') && f.app.agent.selected == c);
        expect(t.widget<TextField>(field).controller!.text, isEmpty);
        expect(find.text('操作失败，请检查配置与权限'), findsNothing);
      } else {
        await ui.flush(
          t,
          () => find.text('操作失败，请检查配置与权限').evaluate().isNotEmpty,
        );
        expect(find.text('操作失败，请检查配置与权限'), findsOneWidget);
        expect(selected('A'), origin == 'conversation');
        expect(
          find.byType(AideaEmptyState),
          origin == 'welcome' ? findsOneWidget : findsNothing,
        );
        expect(t.widget<TextField>(field).controller!.text, 'original');
        expect(find.text('切换草稿'), findsNothing);
      }
      expect(selected('B'), isFalse);
      expect(f.app.agent.selected, newer ? c : a);
      expect(
        jsonDecode(
          File('${f.support.path}/index.json').readAsStringSync(),
        )['selected'],
        newer ? c : a,
      );
      await t.pumpWidget(const SizedBox());
      await io(t, () async {
        await f.app.dispose();
        await f.boot();
      });
      expect(f.app.agent.selected, newer ? c : a);
    });
  }
}
