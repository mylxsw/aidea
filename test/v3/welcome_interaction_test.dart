import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/agent/service.dart' show SessionInfo;
import 'package:askaide/v3/app/bootstrap.dart';
import 'package:askaide/v3/capabilities/config.dart';
import 'package:askaide/v3/capabilities/service.dart' show ProbeState;
import 'package:askaide/v3/models/config.dart';
import 'package:askaide/v3/security/secret_store.dart';
import 'package:askaide/v3/settings/store.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_agent_harness/harness.dart' show Workspace;
import 'package:flutter_agent_harness/policy_host.dart' show createPolicy;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'fixture.dart';
import 'mobile_settings_test.dart' as touch_settings show tap;
import 'review_r2_test.dart' show press;
import 'session_test.dart' show reply;

class _LoopbackHttp extends HttpOverrides {}

void main() {
  final input = find.descendant(
    of: find.byType(AideaComposer),
    matching: find.byType(EditableText),
  );
  final model = find.byType(AideaModelPickerPill);
  final composer = find.byType(AideaComposer);
  final newChat = find.widgetWithText(AideaNavItem, '新对话');

  Future<void> boot(
    WidgetTester tester,
    Fixture fixture,
    Size size, {
    bool login = false,
    bool configureWorkspace = true,
  }) async {
    addTearDown(() {
      services = null;
      tester.view.reset();
    });
    await tester.runAsync(() async {
      fixture.modelResponse = [
        for (final (id, name) in [
          ('qa-chat', 'QA Chat'),
          ('qa-work', 'QA Work'),
        ])
          {'id': id, 'name': name, 'category': 'chat', 'is_chat': true},
      ];
      await fixture.start(login: login);
      if (login) await fixture.app.models.refreshCatalog();
      const chat = ModelDescriptor('aidea', 'qa-chat', name: 'QA Chat');
      const work = ModelDescriptor('aidea', 'qa-work', name: 'QA Work');
      await fixture.app.settings.save(
        workspace: fixture.mobile || !configureWorkspace
            ? null
            : fixture.work.path,
        model: chat,
        catalog: [chat, work],
      );
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    services = Future.value(fixture.app);
    await tester.pumpWidget(const AideaApp());
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> serve(Fixture fixture) async {
    fixture.server.listen((request) async {
      await request.drain<void>();
      await reply(request.response);
    });
  }

  Future<void> waitFor(WidgetTester tester, bool Function() ready) async {
    for (var attempt = 0; attempt < 200; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 25));
      if (ready()) return;
    }
    fail('The interaction did not settle');
  }

  Future<void> send(WidgetTester tester, Fixture fixture, int count) async {
    await tester.runAsync(
      () => HttpOverrides.runWithHttpOverrides(
        () => tester.tap(find.bySemanticsLabel('发送')),
        _LoopbackHttp(),
      ),
    );
    await waitFor(tester, () {
      final selected = fixture.app.agent.selected;
      return selected != null &&
          fixture.app.agent.loaded(selected)?.busy == false &&
          fixture.app.agent.sessions.length == count &&
          find
              .byWidgetPredicate(
                (widget) =>
                    widget is AideaMarkdownBody && widget.source == 'hello',
              )
              .evaluate()
              .isNotEmpty;
    });
  }

  for (final mode in ['Chat', 'Work', 'Chat without a default']) {
    testWidgets(
      '$mode prepares and persists the filesystem MCP for the selected project folder',
      (tester) async {
        final fixture = Fixture(
          managedChat: true,
          disposeTimeout: const Duration(seconds: 8),
        );
        final hasDefault = mode != 'Chat without a default';
        await boot(
          tester,
          fixture,
          const Size(1200, 820),
          login: true,
          configureWorkspace: hasDefault,
        );
        final project = fixture.work.resolveSymbolicLinksSync();
        await tester.runAsync(() => serve(fixture));
        if (hasDefault) {
          if (mode == 'Work') await tap(tester, find.text('Work'));
          await tester.enterText(input, 'MCP $mode');
          await tester.pumpAndSettle();
          await send(tester, fixture, 1);
          if (mode == 'Work') {
            // The running Work keeps its project when the global default moves.
            final other = Directory(p.join(fixture.root.path, 'other'))
              ..createSync();
            await tester.runAsync(
              () => fixture.app.useWorkspace(null, other.path),
            );
            await tester.pumpAndSettle();
          }
        }

        await tap(tester, find.byTooltip('设置'));
        await tap(tester, find.widgetWithText(AideaNavItem, 'MCP 服务器'));
        await tap(tester, find.widgetWithText(AideaButton, '添加 MCP 服务器'));
        await tap(
          tester,
          find.byKey(const ValueKey('service-choice-filesystem')),
        );
        final folder = find.widgetWithText(AideaButtonListItem, '文件夹');
        expect(
          tester.widget<AideaButtonListItem>(folder).subtitle,
          hasDefault ? project : '选择文件夹',
        );
        if (!hasDefault) {
          await press(tester, '连接');
          await waitFor(
            tester,
            () => find.text('请选择文件夹').evaluate().isNotEmpty,
          );
          expect(find.text('运行本地服务？'), findsNothing);
          expect(fixture.app.settings.servers, isEmpty);
          final messenger =
              TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
          messenger.setMockMethodCallHandler(
            MacSecretStore.channel,
            (call) async => call.method == 'directory' ? project : null,
          );
          addTearDown(
            () => messenger.setMockMethodCallHandler(
              MacSecretStore.channel,
              null,
            ),
          );
          await tester.runAsync(() => tester.tap(folder));
          await waitFor(
            tester,
            () =>
                tester.widget<AideaButtonListItem>(folder).subtitle == project,
          );
        }
        await tap(tester, find.widgetWithText(AideaButtonListItem, 'JSON 配置'));
        final config = tester.widget<AideaTextField>(
          find.byKey(const ValueKey('JSON')),
        );
        final server = McpServer.importJson(
          jsonDecode(config.controller!.text),
        );
        expect(server.command, 'npx');
        // Exercise app persistence with a controlled successful probe. The
        // bundled Harness rejects absolute stdio arguments before launch.
        await tester.runAsync(
          () => fixture.app.capabilities.saveDraft(
            server,
            const {},
            verified: (
              workspace: Directory(project),
              result: (state: ProbeState.online, tools: const []),
            ),
          ),
        );
        final cold = V3SettingsStore(
          File(p.join(fixture.support.path, 'settings.json')),
        );
        try {
          expect(cold.servers.single.args, [
            '-y',
            '@modelcontextprotocol/server-filesystem',
            project,
          ]);
        } finally {
          await cold.close();
        }
        await tester.pumpWidget(const SizedBox());
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  }

  for (final mobile in [false, true]) {
    testWidgets(
      'Chat settings share editable Skills between conversations on ${mobile ? 'phone' : 'desktop'}',
      (tester) async {
        final fixture = Fixture(
          mobile: mobile,
          managedChat: true,
          disposeTimeout: const Duration(seconds: 8),
        );
        await boot(
          tester,
          fixture,
          mobile ? const Size(393, 852) : const Size(1200, 820),
          login: true,
        );
        final project = mobile ? fixture.app.capabilities.home : fixture.work;
        await tester.runAsync(() async {
          await serve(fixture);
          await fixture.app.capabilities.createSkill(
            project,
            SkillDraft('legacy-skill', ['旧 Skill'], ['检查清单'], {}),
          );
        });
        final projectFile = File(p.join(project.path, 'project.txt'))
          ..writeAsStringSync('outside the Chat workspace');

        Future<void> openSkills() async {
          if (mobile) await tap(tester, find.byTooltip('打开侧栏'));
          await tap(tester, find.byTooltip('设置'));
          if (mobile) {
            await touch_settings.tap(tester, 'Skills');
          } else {
            await tap(tester, find.text('Skills'));
          }
        }

        Future<void> openSkill(String name) async {
          final row = find.widgetWithText(AideaButtonListItem, name);
          await waitFor(tester, () => row.evaluate().isNotEmpty);
          await tester.ensureVisible(row);
          await tester.pumpAndSettle();
          await tester.runAsync(() => tester.tap(row));
          await waitFor(
            tester,
            () =>
                find.text('编辑 Skill').evaluate().isNotEmpty ||
                find.text('复制并修改').evaluate().isNotEmpty,
          );
          expect(find.text('编辑 Skill'), findsOneWidget);
        }

        await tester.enterText(input, '第一个 Chat');
        await tester.pumpAndSettle();
        await send(tester, fixture, 1);
        final first = fixture.app.agent.sessions.single;
        await openSkills();
        expect(find.textContaining(p.basename(first.workspace)), findsNothing);
        await openSkill('legacy-skill');
        await tap(tester, find.widgetWithText(AideaButton, '取消'));
        await tap(tester, find.widgetWithText(AideaButton, '新建 Skill'));
        await press(tester, '保存');
        final weekly = find.widgetWithText(
          AideaButtonListItem,
          'weekly-report',
        );
        await waitFor(tester, () => weekly.evaluate().isNotEmpty);
        final settingsContent = find.byKey(const ValueKey('preference-detail'));
        Navigator.of(tester.element(settingsContent)).pop();
        await waitFor(tester, () => settingsContent.evaluate().isEmpty);

        await tap(tester, mobile ? find.byTooltip('新对话') : newChat);
        await tester.enterText(input, '第二个 Chat');
        await tester.pumpAndSettle();
        await send(tester, fixture, 2);
        final second = fixture.app.agent.sessions.singleWhere(
          (s) => s.id != first.id,
        );
        await openSkills();
        await openSkill('weekly-report');
        await tap(tester, find.widgetWithText(AideaButton, '添加步骤'));
        await tester.enterText(find.byType(EditableText).last, '跨对话编辑');
        await press(tester, '保存');
        await waitFor(tester, () => weekly.evaluate().isNotEmpty);

        final chat = Directory(second.workspace);
        final capabilities = fixture.app.capabilities;
        await tester.runAsync(() async {
          final local = await capabilities.open(chat);
          try {
            final gate = createPolicy(
              capabilities.policy(local, (_) async => 'deny', {}),
              Workspace(chat),
              null,
              fixture.support,
              [],
              (_) {},
            );
            expect(
              (await local.catalog(gate)).map((row) => row['name']),
              containsAll(['legacy-skill', 'weekly-report']),
            );
            expect(
              utf8.decode(
                (await local.skillSource!.load('skills:weekly-report')).bytes,
              ),
              contains('跨对话编辑'),
            );
            expect(
              utf8.decode(
                (await local.skillSource!.load('skills:legacy-skill')).bytes,
              ),
              contains('检查清单'),
            );
            final read = gate.tools['read_file']!;
            expect(read.workspaceRoot, chat.path);
            File(
              p.join(chat.path, 'project.txt'),
            ).writeAsStringSync('inside Chat');
            expect(
              read.execute({'path': 'project.txt'}).toString(),
              contains('inside Chat'),
            );
            await expectLater(
              Future.sync(() => read.execute({'path': projectFile.path})),
              throwsArgumentError,
            );
            await expectLater(
              Future.sync(
                () => read.execute({
                  'path': p.relative(projectFile.path, from: chat.path),
                }),
              ),
              throwsArgumentError,
            );
          } finally {
            await capabilities.release(local);
          }
        });
        await tester.pumpWidget(const SizedBox());
      },
      variant: TargetPlatformVariant.only(
        mobile ? TargetPlatform.iOS : TargetPlatform.macOS,
      ),
    );
  }

  for (final (remove, bounce) in [(false, true), (true, true), (true, false)]) {
    testWidgets('Chat import removed before send = $remove bounce=$bounce', (
      tester,
    ) async {
      final f = Fixture(
        managedChat: true,
        disposeTimeout: const Duration(seconds: 8),
      );
      await boot(tester, f, const Size(1200, 820), login: true);
      await tester.runAsync(() => serve(f));
      final source = File('${f.work.path}/example.txt')
        ..writeAsStringSync('fixture only');
      final channel =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      channel.setMockMethodCallHandler(
        MacSecretStore.channel,
        (call) async => call.method == 'file' ? source.path : null,
      );
      addTearDown(
        () => channel.setMockMethodCallHandler(MacSecretStore.channel, null),
      );
      await tester.enterText(input, 'ordinary chat');
      await tap(tester, find.byTooltip('添加附件'));
      await tester.runAsync(() => tester.tap(find.text('添加文件')));
      await waitFor(
        tester,
        () => tester.widget<AideaComposer>(composer).attachments.isNotEmpty,
      );
      final path = tester.widget<AideaComposer>(composer).attachments.single;
      if (remove) {
        await tap(tester, find.byTooltip('移除 example.txt'));
        expect(tester.widget<AideaComposer>(composer).attachments, isEmpty);
      }
      if (bounce) {
        await tap(tester, find.text('Work'));
        expect(tester.widget<AideaComposer>(composer).attachments, isEmpty);
        await tap(tester, find.text('Chat'));
      }
      await tester.pumpAndSettle();
      expect(
        tester.widget<AideaComposer>(composer).attachments.length,
        remove ? 0 : 1,
      );
      await send(tester, f, 1);
      final session = f.app.agent.sessions.single;
      final real = f.app.agent.loaded(session.id)!;
      final message = real.conversation.messages
          .where((m) => m.role == 'user')
          .single
          .text;
      final copied = File(p.join(real.workspace.path, path));
      final present =
          copied.existsSync() && copied.readAsStringSync() == 'fixture only';
      expect(session.work, isFalse);
      expect(message.contains(path), !remove);
      expect(source.readAsStringSync(), 'fixture only');
      await tester.pumpWidget(const SizedBox());
      expect(
        present,
        !remove,
        reason: 'removed import still readable in the newly sent session',
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  }
  testWidgets('existing Work cannot switch into another conversation’s Chat', (
    tester,
  ) async {
    final f = Fixture(
      managedChat: true,
      disposeTimeout: const Duration(seconds: 8),
    );
    await boot(tester, f, const Size(1200, 820), login: true);
    await tester.runAsync(() => serve(f));
    await tester.enterText(input, 'first chat');
    await tester.pumpAndSettle();
    await send(tester, f, 1);
    final chat = f.app.agent.sessions.single;
    await tap(tester, newChat);
    await tap(tester, find.text('Work'));
    await tester.enterText(input, 'ordinary work');
    await tester.pumpAndSettle();
    await send(tester, f, 2);
    final work = f.app.agent.sessions.singleWhere((s) => s.work == true);
    final channel =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    channel.setMockMethodCallHandler(
      MacSecretStore.channel,
      (call) async => call.method == 'directory' ? chat.workspace : null,
    );
    addTearDown(
      () => channel.setMockMethodCallHandler(MacSecretStore.channel, null),
    );
    await tap(tester, find.byType(AideaWorkspacePill));
    await tester.runAsync(() => tester.tap(find.text('选择其他文件夹…')));
    await waitFor(
      tester,
      () =>
          find.text('Chat 空间已由其他会话使用').evaluate().isNotEmpty ||
          f.app.agent.info(work.id).workspace == chat.workspace,
    );
    final reused = f.app.agent.info(work.id).workspace == chat.workspace;
    await tester.pumpWidget(const SizedBox());
    expect(reused, isFalse);
    expect(f.app.agent.info(work.id).workspace, work.workspace);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets(
    'phone Chat publishes only the imported files kept in the draft',
    (tester) async {
      final fixture = Fixture(mobile: true, managedChat: true);
      await boot(tester, fixture, const Size(393, 852), login: true);
      await tester.runAsync(() => serve(fixture));
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var imports = 0;
      messenger.setMockMethodCallHandler(MacSecretStore.channel, (call) async {
        if (call.method != 'importFile') return null;
        final root = (call.arguments as Map)['root'] as String;
        final directory = Directory(p.join(root, 'Attachments'))..createSync();
        final name = imports++ == 0 ? 'remove.txt' : 'keep.txt';
        return (File(
          p.join(directory.path, name),
        )..writeAsStringSync(name)).path;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(MacSecretStore.channel, null),
      );
      await tester.enterText(input, '移动 Chat');
      for (final count in [1, 2]) {
        tester.widget<AideaComposer>(composer).onAttach!();
        await waitFor(
          tester,
          () =>
              tester.widget<AideaComposer>(composer).attachments.length ==
              count,
        );
      }
      final paths = tester.widget<AideaComposer>(composer).attachments;
      await tap(tester, find.byTooltip('移除 remove.txt'));
      await tap(tester, find.text('Work'));
      await tap(tester, find.text('Chat'));
      expect(tester.widget<AideaComposer>(composer).attachments, [paths.last]);
      expect(fixture.chat.listSync(), isEmpty);
      await send(tester, fixture, 1);
      final info = fixture.app.agent.sessions.single;
      final session = fixture.app.agent.loaded(info.id)!;
      final message = session.conversation.messages
          .singleWhere((entry) => entry.role == 'user')
          .text;
      expect(message, contains(paths.last));
      expect(message, isNot(contains(paths.first)));
      expect(File(p.join(info.workspace, paths.first)).existsSync(), isFalse);
      expect(
        File(p.join(info.workspace, paths.last)).readAsStringSync(),
        'keep.txt',
      );
      await tester.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  test(
    'an inactive Chat journal retains exclusive ownership of its root',
    () async {
      final fixture = Fixture(managedChat: true);
      await fixture.start();
      final agent = fixture.app.agent;
      final root = Directory(p.join(fixture.chat.path, 'chat-owned'))
        ..createSync();
      const model = ModelDescriptor('aidea', 'qa-chat');
      final chat = await agent.create('Chat', workspace: root, model: model);
      final work = await agent.create(
        'Work',
        workspace: fixture.work,
        model: model,
      );
      await agent.changeWorkspace(chat, fixture.work);
      final alias = Link(p.join(fixture.root.path, 'alias'))
        ..createSync(root.path);
      final nested = Directory(p.join(root.path, 'nested'))..createSync();
      for (final target in [fixture.chat, nested]) {
        await expectLater(
          agent.changeWorkspace(work, target),
          throwsStateError,
        );
      }
      await expectLater(
        agent.changeWorkspace(work, Directory(alias.path)),
        throwsStateError,
      );
      expect(
        agent.info(work).workspace,
        fixture.work.resolveSymbolicLinksSync(),
      );
      await agent.changeWorkspace(chat, root);
      expect(agent.info(chat).workspace, root.resolveSymbolicLinksSync());
    },
  );

  for (final viaSettings in [false, true]) {
    testWidgets(
      '${viaSettings ? 'Settings' : 'New Work'} keeps the default and draft when a Chat owns the chosen folder',
      (tester) async {
        final fixture = Fixture(
          managedChat: true,
          disposeTimeout: const Duration(seconds: 8),
        );
        await boot(tester, fixture, const Size(1200, 820), login: true);
        await tester.runAsync(() => serve(fixture));
        await tester.enterText(input, '占用这个 Chat');
        await tester.pump();
        await send(tester, fixture, 1);
        final root = fixture.app.agent.sessions.single.workspace;
        final alias = Link(p.join(fixture.root.path, 'chat-alias'))
          ..createSync(root);
        final project = Directory(p.join(fixture.root.path, 'other-project'))
          ..createSync();
        final canonical = project.resolveSymbolicLinksSync();
        final projectPill = find.byType(AideaWorkspacePill);
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        String? selection;
        messenger.setMockMethodCallHandler(
          MacSecretStore.channel,
          (call) async => call.method == 'directory' ? selection : null,
        );
        addTearDown(
          () =>
              messenger.setMockMethodCallHandler(MacSecretStore.channel, null),
        );

        Future<void> click(Finder target) async {
          await tester.ensureVisible(target);
          await waitFor(
            tester,
            () => target.hitTestable().evaluate().isNotEmpty,
          );
          await tester.runAsync(() => tester.tap(target));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 350));
        }

        await click(newChat);
        await click(find.text('Work'));
        await tester.enterText(input, '先保留这条 Work 草稿');
        await tester.pump();
        final settingsFile = File(
          p.join(fixture.support.path, 'settings.json'),
        );
        final before = jsonDecode(settingsFile.readAsStringSync()) as Map;
        final occupied = find.text('Chat 空间已由其他会话使用');
        final settingsContent = find.byKey(const ValueKey('preference-detail'));

        Future<void> chooseProject(String path) async {
          selection = path;
          if (viaSettings) {
            await click(find.byTooltip('设置'));
          } else {
            await click(projectPill);
          }
          final row = viaSettings
              ? find.widgetWithText(AideaButtonListItem, '默认工作区')
              : find.text('选择其他文件夹…');
          await waitFor(tester, () => row.evaluate().isNotEmpty);
          await tester.ensureVisible(row);
          await waitFor(tester, () => row.hitTestable().evaluate().isNotEmpty);
          await tester.runAsync(() => tester.tap(row));
        }

        Future<void> closeSettings() async {
          if (!viaSettings) return;
          Navigator.of(tester.element(settingsContent)).pop();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 350));
          await waitFor(tester, () => settingsContent.evaluate().isEmpty);
        }

        for (final path in [root, alias.path]) {
          final previousNotices = occupied.evaluate().toSet();
          await chooseProject(path);
          await waitFor(
            tester,
            () =>
                occupied.evaluate().any(
                  (notice) => !previousNotices.contains(notice),
                ) ||
                fixture.app.settings.workspace == root ||
                fixture.app.settings.workspace == path,
          );
          expect(
            occupied.evaluate().any(
              (notice) => !previousNotices.contains(notice),
            ),
            isTrue,
          );
          await closeSettings();
          expect(fixture.app.settings.workspace, before['workspace']);
          expect(
            fixture.app.settings.recentWorkspaces,
            before['recentWorkspaces'],
          );
          expect(jsonDecode(settingsFile.readAsStringSync()), before);
          expect(
            tester.widget<AideaWorkspacePill>(projectPill).label,
            'workspace',
          );
          expect(
            tester.widget<EditableText>(input).controller.text,
            '先保留这条 Work 草稿',
          );
          expect(fixture.app.agent.sessions, hasLength(1));
        }

        await chooseProject(project.path);
        await waitFor(
          tester,
          () => fixture.app.settings.workspace == canonical,
        );
        await closeSettings();
        final saved = jsonDecode(settingsFile.readAsStringSync()) as Map;
        expect(saved['workspace'], canonical);
        expect((saved['recentWorkspaces'] as List).first, canonical);
        expect(
          tester.widget<AideaWorkspacePill>(projectPill).label,
          'other-project',
        );
        await tester.pumpWidget(const SizedBox());
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  }

  test(
    'default workspace is rechecked when the settings write was queued',
    () async {
      final fixture = Fixture(managedChat: true);
      await fixture.start();
      final app = fixture.app;
      await app.useWorkspace(null, fixture.work.path);
      final root = Directory(p.join(fixture.chat.path, 'chat-unclaimed'))
        ..createSync();
      final file = File(p.join(fixture.support.path, 'settings.json'));
      final original = file.readAsStringSync();
      final settings = AtomicJson(file);
      final acquired = Completer<void>(), release = Completer<void>();
      final writer = settings.update((_) async {
        acquired.complete();
        await release.future;
      });
      try {
        await acquired.future;
        final pending = expectLater(
          app.useWorkspace(null, root.path),
          throwsA(
            isA<StateError>().having(
              (error) => error.message,
              'message',
              'Chat 空间已由其他会话使用',
            ),
          ),
        );
        try {
          await app.agent.create(
            '占用这个 Chat',
            workspace: root,
            model: const ModelDescriptor('aidea', 'qa-chat'),
            work: false,
          );
        } finally {
          release.complete();
        }
        await pending;
        expect(file.readAsStringSync(), original);
        expect(app.settings.workspace, fixture.work.resolveSymbolicLinksSync());
        expect(app.settings.recentWorkspaces, [
          fixture.work.resolveSymbolicLinksSync(),
        ]);
      } finally {
        await writer;
        await settings.close();
      }
    },
  );

  testWidgets('Chat and Work retain their own model, context and editor', (
    tester,
  ) async {
    final fixture = Fixture(managedChat: true);
    final project = find.byType(AideaWorkspacePill);
    await boot(tester, fixture, const Size(1200, 820), login: true);
    await tester.runAsync(() => serve(fixture));
    String text() => tester.widget<EditableText>(input).controller.text;
    expect(find.text('想聊点什么？'), findsOneWidget);
    expect(tester.widget<AideaModelPickerPill>(model).model, 'QA Chat');
    expect(project, findsNothing);
    for (final (title, prompt) in const [
      ('整理本周周报', '根据这周的日历和提交记录，帮我写周报'),
      ('生成图片', '生成一张暮色山湖海报'),
      ('查最新资讯', '看看今天有哪些值得关注的 AI 资讯'),
      ('读文件并总结', '总结这份合同里的付款和违约条款'),
    ]) {
      await tap(tester, find.text(title));
      expect(text(), prompt);
      expect(
        tester.widget<EditableText>(input).focusNode.hasPrimaryFocus,
        isTrue,
      );
      expect(
        tester.widget<AideaComposer>(find.byType(AideaComposer)).attachments,
        isEmpty,
      );
    }

    await tap(tester, find.text('Work'));
    expect(find.text('交给我做什么？'), findsOneWidget);
    expect(tester.widget<AideaWorkspacePill>(project).label, 'workspace');
    expect(text(), isEmpty);
    await tap(tester, model);
    await tester.runAsync(() async {
      await tester.tap(find.text('QA Work'));
      for (var attempt = 0; attempt < 100; attempt++) {
        if (fixture.app.settings.workModel?.id == 'qa-work') return;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pumpAndSettle();
    expect(fixture.app.settings.workModel?.id, 'qa-work');
    expect(fixture.app.settings.model?.id, 'qa-chat');
    expect(tester.widget<AideaModelPickerPill>(model).model, 'QA Work');
    await tap(tester, find.text('整理文件'));
    expect(text(), '把文件按月份整理，保留原件');

    await tap(tester, find.text('Chat'));
    expect(text(), '总结这份合同里的付款和违约条款');
    expect(tester.widget<AideaModelPickerPill>(model).model, 'QA Chat');
    expect(project, findsNothing);
    await tap(tester, find.text('Work'));
    expect(text(), '把文件按月份整理，保留原件');
    expect(tester.widget<AideaModelPickerPill>(model).model, 'QA Work');
    expect(tester.widget<AideaWorkspacePill>(project).label, 'workspace');

    await send(tester, fixture, 1);
    final workSession = fixture.app.agent.sessions.single;
    expect(workSession.work, isTrue);
    expect(workSession.workspace, fixture.work.resolveSymbolicLinksSync());
    expect(workSession.model.id, 'qa-work');
    await tap(tester, find.widgetWithText(AideaNavItem, '新对话'));
    expect(find.text('想聊点什么？'), findsOneWidget);
    expect(tester.widget<AideaModelPickerPill>(model).model, 'QA Chat');
    await tap(tester, find.text('读文件并总结'));
    final file = File('${fixture.work.path}/sample.txt')
      ..writeAsStringSync('isolated');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      MacSecretStore.channel,
      (call) async => call.method == 'file' ? file.path : null,
    );
    addTearDown(
      () => messenger.setMockMethodCallHandler(MacSecretStore.channel, null),
    );
    await tap(tester, find.byTooltip('添加附件'));
    expect(find.text('选择工作区'), findsNothing);
    await tester.runAsync(() => tester.tap(find.text('添加文件')));
    for (var attempt = 0; attempt < 100; attempt++) {
      await tester.pump(const Duration(milliseconds: 25));
      if (tester
          .widget<AideaComposer>(find.byType(AideaComposer))
          .attachments
          .isNotEmpty) {
        break;
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    final attachment = tester
        .widget<AideaComposer>(find.byType(AideaComposer))
        .attachments
        .single;
    expect(find.text('sample.txt'), findsOneWidget);
    expect(find.byTooltip('移除 sample.txt'), findsOneWidget);
    expect(find.text(attachment), findsNothing);
    await tap(tester, find.text('Work'));
    await tap(tester, find.text('Chat'));
    expect(
      tester.widget<AideaComposer>(find.byType(AideaComposer)).attachments,
      [attachment],
    );
    await send(tester, fixture, 2);
    expect(
      find.widgetWithText(AideaAttachmentChip, 'sample.txt'),
      findsOneWidget,
    );
    expect(find.text(attachment), findsNothing);
    final firstChat = fixture.app.agent.sessions.firstWhere(
      (s) => s.work == false,
    );
    expect(firstChat.model.id, 'qa-chat');
    expect(
      Directory(firstChat.workspace).parent.path,
      fixture.chat.resolveSymbolicLinksSync(),
    );
    expect(
      File('${firstChat.workspace}/$attachment').readAsStringSync(),
      'isolated',
    );

    await tap(tester, find.widgetWithText(AideaNavItem, '新对话'));
    await tap(tester, find.text('生成图片'));
    await send(tester, fixture, 3);
    final secondChat = fixture.app.agent.sessions.firstWhere(
      (s) => s.work == false && s.id != firstChat.id,
    );
    expect(secondChat.workspace, isNot(firstChat.workspace));
    expect(
      Directory(secondChat.workspace).parent.path,
      fixture.chat.resolveSymbolicLinksSync(),
    );
    expect(File('${secondChat.workspace}/$attachment').existsSync(), isFalse);

    Future<void> selectConversation(SessionInfo target) async {
      final row = find.widgetWithText(AideaConversationRow, target.title);
      await tester.ensureVisible(row);
      await tester.runAsync(() => tester.tap(row));
      await waitFor(tester, () => fixture.app.agent.selected == target.id);
      await tester.pumpAndSettle();
    }

    await selectConversation(firstChat);
    expect(
      find.widgetWithText(AideaAttachmentChip, 'sample.txt'),
      findsOneWidget,
    );
    await tester.enterText(input, 'Chat follow-up draft');
    await selectConversation(workSession);
    expect(tester.widget<AideaModelPickerPill>(model).model, 'QA Work');
    await tester.enterText(input, 'Work follow-up draft');
    await selectConversation(firstChat);
    expect(text(), 'Chat follow-up draft');
    expect(tester.widget<AideaModelPickerPill>(model).model, 'QA Chat');
    await selectConversation(workSession);
    expect(text(), 'Work follow-up draft');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  for (final (message, title) in const [('', '合同.txt'), ('请看', '请看')]) {
    testWidgets(
      'an attachment Chat is titled $title in the sidebar and tasks',
      (tester) async {
        final fixture = Fixture(managedChat: true);
        await boot(tester, fixture, const Size(1200, 820), login: true);
        await tester.runAsync(() async {
          fixture.server.listen((request) async {
            await request.drain<void>();
            request.response.statusCode = HttpStatus.badRequest;
            await request.response.close();
          });
        });
        final file = File(p.join(fixture.work.path, '合同.txt'))
          ..writeAsStringSync('attachment used by the title test');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(
          MacSecretStore.channel,
          (call) async => call.method == 'file' ? file.path : null,
        );
        addTearDown(
          () =>
              messenger.setMockMethodCallHandler(MacSecretStore.channel, null),
        );
        await tester.enterText(input, message);
        await tester.runAsync(() async {
          tester.widget<AideaComposer>(composer).onAttach!();
        });
        await waitFor(
          tester,
          () => tester.widget<AideaComposer>(composer).attachments.isNotEmpty,
        );
        final storedAttachment = tester
            .widget<AideaComposer>(composer)
            .attachments
            .single;
        await tester.pump();
        await tester.runAsync(
          () => HttpOverrides.runWithHttpOverrides(
            () => tester.tap(find.bySemanticsLabel('发送')),
            _LoopbackHttp(),
          ),
        );
        await waitFor(tester, () {
          final id = fixture.app.agent.selected;
          return id != null &&
              fixture.app.agent.loaded(id)?.failedRequestId != null;
        });
        final chat = fixture.app.agent.sessions.single;
        expect(chat.title, title);
        expect(
          find.widgetWithText(AideaConversationRow, title),
          findsOneWidget,
        );
        expect(
          fixture.app.agent.loaded(chat.id)!.conversation.messages.first.text,
          contains(storedAttachment),
        );
        await tester.tap(find.widgetWithText(AideaNavItem, '任务'));
        final failed = find.widgetWithText(AideaButtonListItem, title);
        await waitFor(tester, () => failed.evaluate().isNotEmpty);
        expect(failed, findsWidgets);
        expect(find.textContaining(p.basename(chat.workspace)), findsNothing);
        expect(find.textContaining('工作区附件：'), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  }

  for (final (label, leave, failFirst) in const [
    ('leaving a pending create', true, false),
    ('a failed create and retry', false, true),
    ('staying until the original Chat opens', false, false),
  ]) {
    testWidgets('Chat type-ahead follows the editor after $label', (
      tester,
    ) async {
      final fixture = Fixture(managedChat: true);
      await boot(tester, fixture, const Size(1200, 820), login: true);
      await tester.runAsync(() => serve(fixture));
      final editor = tester.widget<EditableText>(input).controller;
      final file = File('${fixture.work.path}/private.txt')
        ..writeAsStringSync('first draft');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        MacSecretStore.channel,
        (call) async => call.method == 'file' ? file.path : null,
      );
      addTearDown(
        () => messenger.setMockMethodCallHandler(MacSecretStore.channel, null),
      );
      await tester.enterText(input, 'First Chat');
      await tester.runAsync(() async {
        tester.widget<AideaComposer>(composer).onAttach!();
      });
      await waitFor(
        tester,
        () => tester.widget<AideaComposer>(composer).attachments.isNotEmpty,
      );
      final attachment = tester
          .widget<AideaComposer>(composer)
          .attachments
          .single;
      final indexFile = File('${fixture.support.path}/index.json');
      late AtomicJson index;
      late Completer<void> release;
      late Future<void> writer;
      await tester.runAsync(() async {
        index = AtomicJson(indexFile);
        final acquired = Completer<void>();
        release = Completer<void>();
        writer = index.update((_) async {
          acquired.complete();
          await release.future;
        });
        await acquired.future;
      });
      try {
        await tester.runAsync(
          () => HttpOverrides.runWithHttpOverrides(
            () => tester.tap(find.bySemanticsLabel('发送')),
            _LoopbackHttp(),
          ),
        );
        expect(editor.text, isEmpty);
        editor.value = const TextEditingValue(
          text: 'Second Chat',
          selection: TextSelection.collapsed(offset: 3),
        );
        await tester.pump();
        expect(tester.widget<AideaComposer>(composer).busy, isTrue);
        if (failFirst) {
          // Move the index's write target away after this writer has entered
          // its transaction, so the pending create fails at commit.
          if (indexFile.existsSync()) indexFile.deleteSync();
          Directory(indexFile.path).createSync();
        } else if (leave) {
          await tester.tap(newChat);
          await tester.pump();
        }
      } finally {
        release.complete();
        await tester.runAsync(() async {
          try {
            await writer;
          } on FileSystemException {
            if (!failFirst) rethrow;
          } finally {
            await index.close();
          }
        });
      }
      await waitFor(tester, () => !tester.widget<AideaComposer>(composer).busy);
      if (!leave && !failFirst) {
        final first = fixture.app.agent.sessions.single;
        final live = fixture.app.agent.loaded(first.id)!;
        expect(
          editor.value,
          const TextEditingValue(
            text: 'Second Chat',
            selection: TextSelection.collapsed(offset: 3),
          ),
        );
        expect(find.text('切换草稿'), findsNothing);
        expect(
          File(p.join(first.workspace, attachment)).readAsStringSync(),
          'first draft',
        );
        await send(tester, fixture, 1);
        expect(
          live.conversation.messages
              .where((entry) => entry.role == 'user')
              .last
              .text,
          'Second Chat',
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        return;
      }
      if (failFirst) {
        expect(editor.text, 'First Chat');
        expect(tester.widget<AideaComposer>(composer).attachments, [
          attachment,
        ]);
        expect(fixture.app.agent.sessions, isEmpty);
        Directory(indexFile.path).deleteSync();
        await send(tester, fixture, 1);
        await tap(tester, newChat);
      }
      final first = fixture.app.agent.sessions.single;
      await tap(tester, find.text('切换草稿'));
      expect(editor.text, 'Second Chat');
      expect(tester.widget<AideaComposer>(composer).attachments, isEmpty);
      await send(tester, fixture, 2);
      final second = fixture.app.agent.sessions.firstWhere(
        (s) => s.id != first.id,
      );
      expect(first.workspace, isNot(second.workspace));
      expect(
        File(p.join(first.workspace, attachment)).readAsStringSync(),
        'first draft',
      );
      expect(File(p.join(second.workspace, attachment)).existsSync(), isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  }

  testWidgets('phone Work follows computer settings and cannot send locally', (
    tester,
  ) async {
    final fixture = Fixture(mobile: true, managedChat: true);
    await boot(tester, fixture, const Size(393, 852));
    await tester.enterText(input, 'Chat draft');
    await tap(tester, find.text('Work'));
    expect(find.text('交给我做什么？'), findsOneWidget);
    await tap(tester, find.text('修复测试'));
    final editor = tester.widget<EditableText>(input);
    expect(editor.controller.text, '查看失败的测试，修复后复测');
    expect(
      tester.widget<AideaComposer>(find.byType(AideaComposer)).sendEnabled,
      isFalse,
    );
    expect(
      tester.widget<AideaComposer>(find.byType(AideaComposer)).onToolsMenu,
      isNull,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(fixture.app.agent.sessions, isEmpty);
    await tap(tester, find.text('选择电脑'));
    expect(find.text('电脑'), findsWidgets);
    expect(find.text('当前环境暂不可用'), findsOneWidget);

    await tap(tester, find.byTooltip('返回'));
    await tap(tester, find.byTooltip('返回对话'));
    expect(find.text('选择电脑'), findsOneWidget);
    expect(tester.widget<EditableText>(input).controller.text, '查看失败的测试，修复后复测');
    await tap(tester, find.text('Chat'));
    expect(tester.widget<EditableText>(input).controller.text, 'Chat draft');
    expect(
      tester.widget<AideaComposer>(find.byType(AideaComposer)).sendEnabled,
      isTrue,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets(
    'maximum Dynamic Type can open computer settings from short Work views',
    (tester) async {
      final fixture = Fixture(mobile: true, managedChat: true);
      await boot(tester, fixture, const Size(852, 393));
      await tap(tester, find.text('Work'));
      await tap(tester, find.text('修复测试'));
      final chooser = find.widgetWithText(AideaButton, '选择电脑');
      tester.platformDispatcher.textScaleFactorTestValue = 3.1;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      for (final size in [
        const Size(852, 393),
        const Size(667, 375),
        const Size(640, 360),
        const Size(932, 430),
      ]) {
        tester.view.physicalSize = size;
        for (final keyboard in [0.0, 208.0]) {
          tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
          await tester.pumpAndSettle();
          await tester.tap(chooser.hitTestable());
          tester.view.viewInsets = const FakeViewPadding();
          await tester.pumpAndSettle();
          final unavailable = find.text('当前环境暂不可用');
          expect(unavailable, findsOneWidget);
          Navigator.of(tester.element(unavailable)).pop();
          await tester.pumpAndSettle();
          expect(
            tester.widget<EditableText>(input).controller.text,
            '查看失败的测试，修复后复测',
          );
          expect(tester.takeException(), isNull);
        }
      }
      tester.view.viewInsets = FakeViewPadding();
      tester.view.physicalSize = const Size(852, 393);
      await tester.pumpAndSettle();
      await tap(tester, find.text('检查拉取请求'));
      expect(
        tester.widget<EditableText>(input).controller.text,
        '用 GitHub MCP 汇总待审 PR',
      );
      expect(
        tester.widget<EditableText>(input).focusNode.hasPrimaryFocus,
        isTrue,
      );
      await tap(tester, chooser);
      expect(find.text('当前环境暂不可用'), findsOneWidget);
      expect(fixture.app.agent.sessions, isEmpty);
      await tester.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  for (final scale in [1.0, 2.35, 3.1]) {
    testWidgets(
      'phone Work keeps the same editing connection on rotation at $scale',
      (tester) async {
        final fixture = Fixture(mobile: true, managedChat: true);
        await boot(tester, fixture, const Size(393, 852));
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpAndSettle();
        await tap(tester, find.text('Work'));
        await tester.showKeyboard(input);
        final editable = tester.state<EditableTextState>(input);
        tester.testTextInput.updateEditingValue(
          const TextEditingValue(
            text: '继续输入',
            selection: TextSelection.collapsed(offset: 2),
          ),
        );
        await tester.pump();
        for (final (size, keyboard, text) in const [
          (Size(852, 393), 208.0, '继续横屏输入'),
          (Size(393, 852), 328.0, '继续横屏输入后回竖屏'),
        ]) {
          final value = tester.widget<EditableText>(input).controller.value;
          tester.testTextInput.log.clear();
          tester.view.physicalSize = size;
          tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
          await tester.pumpAndSettle();
          expect(tester.state<EditableTextState>(input), same(editable));
          expect(tester.widget<EditableText>(input).controller.value, value);
          expect(
            tester.widget<EditableText>(input).focusNode.hasPrimaryFocus,
            isTrue,
          );
          expect(tester.testTextInput.hasAnyClients, isTrue);
          expect(tester.testTextInput.isVisible, isTrue);
          expect(
            tester.testTextInput.log.map((call) => call.method),
            isNot(contains('TextInput.clearClient')),
          );
          tester.testTextInput.updateEditingValue(
            TextEditingValue(
              text: text,
              selection: TextSelection.collapsed(offset: text.length),
            ),
          );
          await tester.pump();
          expect(tester.widget<EditableText>(input).controller.text, text);
          expect(tester.takeException(), isNull);
        }
        await tester.pumpWidget(const SizedBox());
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }

  testWidgets('phone Chat provisions an independent sandbox per conversation', (
    tester,
  ) async {
    final fixture = Fixture(mobile: true, managedChat: true);
    await boot(tester, fixture, const Size(393, 852), login: true);
    await tester.runAsync(() => serve(fixture));
    await tap(tester, find.text('查最新资讯'));
    await send(tester, fixture, 1);
    final first = fixture.app.agent.sessions.single;
    expect(first.work, isFalse);
    expect(
      Directory(first.workspace).parent.path,
      fixture.chat.resolveSymbolicLinksSync(),
    );
    final file = File('${first.workspace}/sample.txt')
      ..writeAsStringSync('first');
    expect(file.existsSync(), isTrue);
    final legacyRoot = fixture.app.capabilities.home.resolveSymbolicLinksSync();
    expect(p.isWithin(legacyRoot, file.path), isFalse);
    expect(
      p.dirname(fixture.chat.resolveSymbolicLinksSync()),
      p.dirname(legacyRoot),
    );
    final agent = fixture.app.agent;
    await tester.runAsync(() async {
      final legacyId = await agent.create(
        '旧会话',
        workspace: Directory(legacyRoot),
      );
      expect((await agent.open(legacyId)).workspace.path, legacyRoot);
      await expectLater(
        agent.create(
          '重复 Chat',
          workspace: Directory(first.workspace),
          work: false,
        ),
        throwsStateError,
      );
    });
    await tester.pumpAndSettle();

    await tap(tester, find.byTooltip('新对话'));
    await tap(tester, find.text('整理本周周报'));
    await send(tester, fixture, 3);
    final second = fixture.app.agent.sessions.firstWhere(
      (s) => s.id != first.id && s.work == false,
    );
    expect(second.workspace, isNot(first.workspace));
    expect(
      Directory(second.workspace).parent.path,
      fixture.chat.resolveSymbolicLinksSync(),
    );
    expect(File('${second.workspace}/sample.txt').existsSync(), isFalse);
    final unrelated = Directory('${fixture.root.path}/unrelated')..createSync();
    expect(
      () => fixture.app.agent.validateWorkspace(unrelated),
      throwsStateError,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
