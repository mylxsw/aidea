import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:askaide/v3/agent/local_acp/client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

Matcher failsWith(LocalAcpFailure failure) => throwsA(
  isA<LocalAcpException>().having((error) => error.failure, 'failure', failure),
);

void main() {
  const python = '/usr/bin/python3';
  final peer = p.absolute('test/v3/fixtures/local_acp_peer.py');

  group('desktop ACP stdio', skip: !File(python).existsSync(), () {
    late Directory scratch;
    late Directory workspace;
    late Directory other;
    late bool authorized;

    setUp(() async {
      scratch = await Directory.systemTemp.createTemp('aidea-local-acp-');
      workspace = await Directory(p.join(scratch.path, 'Work Folder')).create();
      other = await Directory(p.join(scratch.path, 'Other')).create();
      authorized = true;
    });
    tearDown(() => scratch.delete(recursive: true));

    String validate(Directory dir) {
      final path = dir.resolveSymbolicLinksSync();
      if (!authorized || path != workspace.resolveSymbolicLinksSync()) {
        throw StateError('workspace not granted');
      }
      return path;
    }

    Future<LocalAcpClient> connect(
      String scenario, {
      LocalAcpAgent agent = LocalAcpAgent.claudeCode,
      LocalAcpApproval? approve,
      LocalAcpAuthorization? authorization,
      Duration timeout = const Duration(seconds: 3),
    }) async {
      final client = await LocalAcpClient.connect(
        agent,
        validateWorkspace: validate,
        executable: python,
        arguments: [peer, scenario, p.join(scratch.path, scenario)],
        approve: approve,
        authorization: authorization ?? LocalAcpAuthorization(agent),
        timeout: timeout,
      );
      addTearDown(client.close);
      return client;
    }

    List<Map<String, dynamic>> trace(String scenario) =>
        File(p.join(scratch.path, scenario))
            .readAsLinesSync()
            .map((line) => jsonDecode(line) as Map<String, dynamic>)
            .toList();

    test(
      'models and effort follow the Agent within the same Work session',
      () async {
        final client = await connect('modern');
        expect(client.version, 'test-peer');
        expect(await client.refreshAccount(), (
          state: LocalAcpAuthState.authenticated,
          label: 'Local account',
        ));
        final preview = await client.preview(workspace);
        expect(preview!.model!.choices.last.group, 'Available');
        expect(preview.model!.current, 'studio');
        final session = await client.open(workspace);
        expect(session.cwd, workspace.resolveSymbolicLinksSync());

        expect(
          (await client.selectThoughtLevel('deliberate')).thoughtLevel!.current,
          'deliberate',
        );
        final changed = await client.selectModel('workbench');
        expect(changed.model!.current, 'workbench');
        expect(changed.thoughtLevel!.choices.single.id, 'extensive');
        await expectLater(
          client.selectThoughtLevel('deliberate'),
          failsWith(LocalAcpFailure.invalidSelection),
        );
        expect(client.session, session);

        final messages = <LocalAcpUpdate>[];
        final sub = client.updates.listen(messages.add);
        addTearDown(sub.cancel);
        expect(await client.prompt('first turn'), 'end_turn');
        expect(await client.prompt('second turn'), 'end_turn');
        expect(messages.map((event) => event.data['content']['text']), [
          'Work response',
          'Work response',
        ]);
        final requests = trace('modern');
        expect(requests.first['receivedAppEnvironment'], isFalse);
        expect(requests.map((row) => row['method']).whereType<String>(), [
          'initialize',
          'auth/status',
          'session/options',
          'session/new',
          'session/set_config_option',
          'session/set_config_option',
          'session/set_config_option',
          'session/prompt',
          'session/prompt',
        ]);
        final setup = requests.singleWhere(
          (row) => row['method'] == 'session/new',
        );
        expect(setup['params'], {'cwd': session.cwd, 'mcpServers': []});
        final permissionMode = requests.singleWhere(
          (row) => row['params']?['configId'] == 'peer_mode',
        );
        expect(permissionMode['params']['value'], 'default');
        for (final request in requests.where(
          (row) => row['method'] == 'session/prompt',
        )) {
          expect(request['params']['sessionId'], session.sessionId);
        }
      },
    );

    test('legacy Codex status and cross-Agent Work isolation', () async {
      final codex = await connect('legacy', agent: LocalAcpAgent.codex);
      final claude = await connect('modern');
      expect((await codex.refreshAccount()).label, 'local@example.test');
      expect(await codex.preview(workspace), isNull);
      final first = await codex.open(workspace);
      await expectLater(
        claude.open(workspace, restore: first),
        failsWith(LocalAcpFailure.sessionUnavailable),
      );
      final second = await claude.open(workspace);
      expect(first.sessionId, second.sessionId); // Provider IDs may collide.
      expect(first, isNot(second));
      expect(
        (await codex.selectModel('workbench')).model!.current,
        'workbench',
      );
      expect(claude.options.model!.current, 'studio');
      expect(await codex.prompt('run in the approval preset'), 'end_turn');
      final mode = trace(
        'legacy',
      ).singleWhere((row) => row['params']?['configId'] == 'peer_mode');
      expect(mode['params']['value'], 'read-only');
      expect(
        trace('legacy').map((row) => row['method']),
        isNot(contains('session/options')),
      );
    });

    test(
      'the Agent must confirm the advertised approval preset before a turn',
      () async {
        final client = await connect('mode_refused');
        await client.open(workspace);
        await expectLater(
          client.prompt('do not send'),
          failsWith(LocalAcpFailure.rejected),
        );
        expect(
          trace('mode_refused').map((row) => row['method']),
          isNot(contains('session/prompt')),
        );
      },
    );

    test('restores Work on a fresh process and marks history replay', () async {
      final authorization = LocalAcpAuthorization(LocalAcpAgent.claudeCode);
      final original = await connect('stable', authorization: authorization);
      final saved = await original.open(workspace);
      await original.close();
      final reopened = await connect('reopen', authorization: authorization);
      final replayed = reopened.updates.first;
      expect(await reopened.open(workspace, restore: saved), saved);
      expect((await replayed).replay, isTrue);
      expect(
        trace('reopen').map((row) => row['method']),
        isNot(contains('session/prompt')),
      );

      final missing = await connect(
        'missing_history',
        authorization: authorization,
      );
      await expectLater(
        missing.open(
          workspace,
          restore: (
            agent: saved.agent,
            cwd: saved.cwd,
            sessionId: 'missing',
            authorizationGeneration: saved.authorizationGeneration,
          ),
        ),
        failsWith(LocalAcpFailure.sessionUnavailable),
      );
      expect(missing.session, isNull);
      expect(await missing.open(workspace), saved);

      final unsupported = await connect('no_load');
      await expectLater(
        unsupported.open(workspace, restore: saved),
        failsWith(LocalAcpFailure.unsupported),
      );
      expect(
        trace('no_load').map((row) => row['method']),
        isNot(contains('session/load')),
      );
    });

    test(
      'validates working directory and honors an Agent without a model catalog',
      () async {
        final client = await connect('default_model');
        await expectLater(
          client.open(other),
          failsWith(LocalAcpFailure.workspaceUnavailable),
        );
        expect(client.session, isNull);
        await client.open(workspace);
        expect(client.options.model, isNull);
        expect(client.options.thoughtLevel, isNull);
        await expectLater(
          client.selectModel('invented'),
          failsWith(LocalAcpFailure.invalidSelection),
        );
        authorized = false;
        await expectLater(
          client.prompt('denied'),
          failsWith(LocalAcpFailure.workspaceUnavailable),
        );
        authorized = true;
        expect(await client.prompt('use native default'), 'end_turn');
      },
    );

    test('auth state hides the catalog and blocks signed-out work', () async {
      final signedOut = await connect('signed_out');
      expect(
        (await signedOut.refreshAccount()).state,
        LocalAcpAuthState.unauthenticated,
      );
      await expectLater(
        signedOut.preview(workspace),
        failsWith(LocalAcpFailure.authenticationRequired),
      );
      await expectLater(
        signedOut.open(workspace),
        failsWith(LocalAcpFailure.authenticationRequired),
      );
      await expectLater(
        signedOut.authenticate('unknown'),
        failsWith(LocalAcpFailure.unsupported),
      );
      await signedOut.authenticate('native');
      expect(
        trace('signed_out').map((row) => row['method']).whereType<String>(),
        ['initialize', 'auth/status', 'authenticate', 'auth/status'],
      );

      final client = await connect('sign_out');
      await client.refreshAccount();
      await client.open(workspace);
      expect(client.options.model, isNotNull);
      await expectLater(
        client.prompt('simulate an external sign-out'),
        failsWith(LocalAcpFailure.authorizationChanged),
      );
      expect(client.session, isNull);
      expect(client.options.model, isNull);
      await expectLater(
        client.prompt('blocked'),
        failsWith(LocalAcpFailure.authorizationChanged),
      );
    });

    test(
      'a label-only account change in Settings invalidates Work and its reference',
      () async {
        final authorization = LocalAcpAuthorization(LocalAcpAgent.claudeCode);
        final work = await connect('identity_a', authorization: authorization);
        final saved = await work.open(workspace);
        expect(work.account.label, 'Account A');
        final settings = await connect(
          'identity_b',
          authorization: authorization,
        );
        expect((await settings.refreshAccount()).label, 'Account B');
        expect(work.session, isNull);
        expect(work.options.model, isNull);
        await expectLater(
          work.prompt('a new turn'),
          failsWith(LocalAcpFailure.authorizationChanged),
        );
        final reconnect = await connect(
          'identity_b',
          authorization: authorization,
        );
        await expectLater(
          reconnect.open(workspace, restore: saved),
          failsWith(LocalAcpFailure.authorizationChanged),
        );
        expect(
          (await reconnect.open(workspace)).authorizationGeneration,
          isNot(saved.authorizationGeneration),
        );
        expect(
          trace('identity_b').map((row) => row['method']),
          isNot(contains('session/load')),
        );
        expect(
          trace('identity_a').map((row) => row['method']),
          isNot(contains('session/prompt')),
        );
      },
    );

    test(
      'an old Settings response cannot undo a pushed account change',
      () async {
        final firstStatus = await connect('late_account');
        expect((await firstStatus.refreshAccount()).label, 'Account B');
        await firstStatus.close();

        final authorization = LocalAcpAuthorization(LocalAcpAgent.claudeCode);
        final work = await connect('identity_a', authorization: authorization);
        await work.open(workspace);
        final settings = await connect(
          'late_account',
          authorization: authorization,
        );
        expect((await settings.refreshAccount()).label, 'Account B');
        expect(work.session, isNull);
      },
    );

    test(
      'account change drops a late turn response and revokes a pending approval',
      () async {
        final asked = Completer<void>();
        final dismissed = Completer<void>();
        final decision = Completer<bool>();
        final client = await connect(
          'identity_push',
          approve: (_, _, ended) {
            asked.complete();
            unawaited(ended.then((_) => dismissed.complete()));
            return decision.future;
          },
        );
        await client.open(workspace);
        final updates = <LocalAcpUpdate>[];
        final subscription = client.updates.listen(updates.add);
        addTearDown(subscription.cancel);
        final failed = expectLater(
          client.prompt('old turn'),
          failsWith(LocalAcpFailure.authorizationChanged),
        );
        await asked.future;
        await dismissed.future;
        decision.complete(true);
        await failed;
        await client.close();
        expect(updates, isEmpty);
        expect(
          trace('identity_push').where((row) => row['id'] == 'permission'),
          isEmpty,
        );
      },
    );

    test(
      'settings logout rechecks native state and stops model discovery',
      () async {
        final client = await connect('settings');
        expect(
          (await client.refreshAccount()).state,
          LocalAcpAuthState.authenticated,
        );
        expect((await client.preview(workspace))!.model, isNotNull);
        expect(
          (await client.logout()).state,
          LocalAcpAuthState.unauthenticated,
        );
        await expectLater(
          client.preview(workspace),
          failsWith(LocalAcpFailure.authenticationRequired),
        );
        expect(
          trace('settings').map((row) => row['method']).whereType<String>(),
          [
            'initialize',
            'auth/status',
            'session/options',
            'logout',
            'auth/status',
          ],
        );
      },
    );

    for (final grant in [true, false, null]) {
      test(
        'approval stays scoped to the turn (host decision: $grant)',
        () async {
          final client = await connect(
            'permission',
            approve: grant == null
                ? null
                : (session, request, _) {
                    expect(session.agent, LocalAcpAgent.claudeCode);
                    expect(request['toolCall']['title'], 'Edit file');
                    return grant;
                  },
          );
          await client.open(workspace);
          expect(await client.prompt('request an edit'), 'end_turn');
          final reply = trace(
            'permission',
          ).singleWhere((row) => row['id'] == 'permission');
          expect(
            reply['result']['outcome'],
            grant == null
                ? {'outcome': 'cancelled'}
                : {'outcome': 'selected', 'optionId': grant ? 'once' : 'deny'},
          );
        },
      );
    }

    test('a cancelled approval cannot later grant a tool', () async {
      final asked = Completer<void>();
      final answer = Completer<bool>();
      final dismissed = Completer<void>();
      final client = await connect(
        'permission',
        approve: (_, _, ended) {
          asked.complete();
          ended.then((_) => dismissed.complete()).ignore();
          return answer.future;
        },
      );
      await client.open(workspace);
      final pending = client.prompt('wait for approval');
      await asked.future;
      await expectLater(
        client.selectModel('workbench'),
        failsWith(LocalAcpFailure.busy),
      );
      client.cancelPrompt();
      await dismissed.future;
      await pending;
      answer.complete(true);
      final messages = trace('permission');
      expect(
        messages.where((row) => row['method'] == 'session/cancel'),
        hasLength(1),
      );
      final permission = messages.singleWhere(
        (row) => row['id'] == 'permission',
      );
      expect(permission['result']['outcome'], {'outcome': 'cancelled'});
    });

    test(
      'missing executable and incompatible handshake are recoverable',
      () async {
        await expectLater(
          LocalAcpClient.connect(
            LocalAcpAgent.codex,
            authorization: LocalAcpAuthorization(LocalAcpAgent.codex),
            executable: p.join(scratch.path, 'missing'),
            validateWorkspace: validate,
          ),
          failsWith(LocalAcpFailure.notInstalled),
        );
        await expectLater(
          connect('bad_version'),
          failsWith(LocalAcpFailure.protocol),
        );
        final client = await connect('modern');
        expect(client.connected, isTrue);
      },
    );

    test('exit and malformed output fail the turn without replay', () async {
      for (final (scenario, failure) in [
        ('exit', LocalAcpFailure.disconnected),
        ('malformed', LocalAcpFailure.protocol),
      ]) {
        final client = await connect(scenario);
        await client.open(workspace);
        await expectLater(client.prompt('send once'), failsWith(failure));
        expect(client.connected, isFalse);
        expect(client.options.model, isNull);
        expect(
          trace(scenario).where((row) => row['method'] == 'session/prompt'),
          hasLength(1),
        );
      }
      final retry = await connect('modern');
      await retry.open(workspace);
      expect(await retry.prompt('explicit retry'), 'end_turn');
    });

    test('unresponsive cancellation releases the connection', () async {
      final client = await connect(
        'no_cancel',
        timeout: const Duration(milliseconds: 500),
      );
      await client.open(workspace);
      final failed = expectLater(
        client.prompt('stalled'),
        failsWith(LocalAcpFailure.timedOut),
      );
      client.cancelPrompt();
      await failed;
      expect(client.connected, isFalse);
    });
  });
}
