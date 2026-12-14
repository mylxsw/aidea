import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/security/secret_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';
import 'review_r2_test.dart' show io;
import 'review_regression_test.dart' as ui;

// Delay B's real temporary write and fail only C's write.
class _IndexFile implements File {
  _IndexFile(this.file, this.started, this.release, this.fail);

  final File file;
  final Completer<void> started, release;
  final bool fail;

  @override
  Future<File> writeAsString(
    String contents, {
    FileMode mode = FileMode.write,
    Encoding encoding = utf8,
    bool flush = false,
  }) async {
    if (fail) throw const FileSystemException('second index write failed');
    started.complete();
    await release.future;
    return file.writeAsString(
      contents,
      mode: mode,
      encoding: encoding,
      flush: flush,
    );
  }

  @override
  Future<File> rename(String path) => file.rename(path);
  @override
  File renameSync(String path) => file.renameSync(path);
  @override
  Future<bool> exists() => file.exists();
  @override
  Future<FileSystemEntity> delete({bool recursive = false}) =>
      file.delete(recursive: recursive);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  for (final committed in [false, true]) {
    testWidgets(
      'C fails after B ${committed ? "committed" : "was superseded"} during navigation',
      (t) async {
        final f = Fixture();
        late String a, b;
        late Completer<void> started, release;
        await io(t, () async {
          await ui.start(f);
          await f.app.agent.create('C');
          b = await f.app.agent.create(
            'B',
            workspace: Directory('${f.root.path}/second')..createSync(),
          );
          a = await f.app.agent.create('A');
          started = Completer<void>();
          release = Completer<void>();
        });
        await ui.mount(t, f);
        Finder row(String name) =>
            find.widgetWithText(AideaButtonListItem, name);
        bool selected(String name) =>
            t.widget<AideaButtonListItem>(row(name)).selected;
        final field = find.descendant(
          of: find.byType(AideaComposer),
          matching: find.byType(TextField),
        );
        await ui.flush(t, () => selected('A') && f.app.agent.selected == a);
        await t.enterText(field, 'draft A');
        await t.pumpAndSettle();
        Future<void> tap(String title) async {
          final parent = Zone.current;
          await IOOverrides.runZoned(
            () => t.tap(row(title)),
            createFile: (path) {
              final file = parent.run(() => File(path));
              return path.contains('/index.json.') && path.endsWith('.tmp')
                  ? _IndexFile(file, started, release, title == 'C')
                  : file;
            },
          );
        }

        await io(t, () async {
          await tap('B');
          await started.future.timeout(const Duration(seconds: 5));
          t.widget<TextField>(field).controller!.text = 'draft A edited';
          if (!committed) await tap('C');
          release.complete();
        });
        if (committed) {
          await ui.flush(t, () => selected('B'));
          await t.enterText(field, 'draft B');
          await t.pumpAndSettle();
          await io(t, () => tap('C'));
        }
        await ui.flush(
          t,
          () => find.text('操作失败，请检查配置与权限').evaluate().isNotEmpty,
        );
        expect(selected('A'), !committed);
        expect(selected('B'), committed);
        expect(selected('C'), isFalse);
        expect(
          t.widget<TextField>(field).controller!.text,
          committed ? 'draft B' : 'draft A edited',
        );
        List<String>? synced;
        final messenger = t.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(MacSecretStore.channel, (
          call,
        ) async {
          if (call.method == 'directories') {
            synced = List<String>.from(call.arguments);
          }
          return <String>[];
        });
        addTearDown(
          () =>
              messenger.setMockMethodCallHandler(MacSecretStore.channel, null),
        );
        await f.app.syncDirectories();
        expect(synced, contains(f.app.agent.info(committed ? b : a).workspace));
        if (!committed) {
          expect(synced, isNot(contains(f.app.agent.info(b).workspace)));
        }
        expect(
          f.support.listSync().where((e) => e.path.endsWith('.tmp')),
          isEmpty,
        );
        String label(String? id) => id == a
            ? 'A'
            : id == b
            ? 'B'
            : 'other';
        final memory = label(f.app.agent.selected);
        final disk = label(
          jsonDecode(
            File('${f.support.path}/index.json').readAsStringSync(),
          )['selected'],
        );
        await t.pumpWidget(const SizedBox());
        await io(t, () async {
          await f.app.dispose();
          await f.boot();
        });
        final restart = label(f.app.agent.selected);
        await ui.mount(t, f);
        final restored = ['A', 'B', 'C'].where(selected).single;
        await t.pumpWidget(const SizedBox());
        final target = committed ? 'B' : 'A';
        expect([memory, disk, restart, restored], everyElement(target));
      },
    );
  }
}
