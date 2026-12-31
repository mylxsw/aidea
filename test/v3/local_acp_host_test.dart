import 'dart:io';

import 'package:askaide/v3/agent/local_acp/client.dart';
import 'package:askaide/v3/app/local_acp_host.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const storage = MethodChannel('aidea-test/host');
  const agent = LocalAcpAgent.claudeCode;
  final peer = p.absolute('test/v3/fixtures/local_acp_peer.py');

  group('bundled desktop host', skip: !File('/usr/bin/python3').existsSync(), () {
    late Directory root;
    late Directory project;
    late File identity;
    late LocalAcpHost host;
    late bool granted;
    late int accessChecks;
    int? revokeAtCheck;
    late Directory config;
    late String? remembered;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('aidea-acp-host-');
      final profile = Directory(p.join(root.path, 'profile'));
      project = await Directory(p.join(root.path, 'project')).create();
      granted = true;
      accessChecks = 0;
      revokeAtCheck = null;
      remembered = null;
      final helpers = await Directory(
        p.join(root.path, 'Contents', 'Helpers', 'LocalACP', 'claude'),
      ).create(recursive: true);
      config = await Directory(
        p.join(profile.path, 'LocalACP', agent.name),
      ).create(recursive: true);
      identity = await File(
        p.join(config.path, 'identity'),
      ).writeAsString('Stable');
      final adapter = await File(p.join(helpers.path, 'claude-agent-acp'))
          .writeAsString(
            '#!/bin/sh\nexec /usr/bin/python3 "$peer" host "\$HOME/trace-\$\$"\n',
          );
      await File(p.join(helpers.path, 'claude')).create();
      expect(
        (await Process.run('/bin/chmod', ['+x', adapter.path])).exitCode,
        0,
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(storage, (call) async {
            expect(call.arguments, project.path);
            switch (call.method) {
              case 'workspaceAccess':
                if (++accessChecks == revokeAtCheck) granted = false;
                return granted;
              case 'rememberAcpDirectory':
                remembered = granted ? project.path : null;
                return granted;
              case 'revokeDirectory':
                granted = false;
                remembered = null;
                return true;
            }
            throw StateError('unexpected storage call');
          });
      host = LocalAcpHost(
        profile,
        (dir) => dir.resolveSymbolicLinksSync(),
        () async {},
        helpers: helpers.parent,
        storage: storage,
      );
      addTearDown(() async {
        await host.close();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(storage, null);
        await root.delete(recursive: true);
      });
    });

    test(
      'shares status with Work and drops work and references on label changes',
      () async {
        await identity.writeAsString('Account A');
        expect((await host.refresh(agent)).account?.label, 'Account A');
        await host.selectWorkspace(project.path);
        final work = await host.openWork(agent);
        expect(work.account, host.status(agent).account);
        await identity.writeAsString('Account B');
        expect((await host.refresh(agent)).account?.label, 'Account B');
        expect(work.session, isNull);
        expect(host.canResume(agent), isFalse);
        await expectLater(
          host.prompt(agent, 'old turn'),
          throwsA(isA<LocalAcpException>()),
        );
        expect(host.status(agent).account?.label, 'Account B');
      },
    );

    test(
      'restores a verified reference in-process and revoke closes Work before access is removed',
      () async {
        await host.selectWorkspace(project.path);
        expect(remembered, project.path);
        final work = await host.openWork(agent);
        final reference = work.session;
        await host.closeWork(agent);
        expect(host.canResume(agent), isTrue);
        final resumed = await host.openWork(agent, resume: true);
        expect(resumed.session, reference);
        await host.revokeWorkspace();
        expect(granted, isFalse);
        expect(remembered, isNull);
        expect(host.workspace, isNull);
        expect(host.work(agent), isNull);
        expect(host.canResume(agent), isFalse);
        await expectLater(
          host.openWork(agent),
          throwsA(
            isA<LocalAcpException>().having(
              (error) => error.failure,
              'failure',
              LocalAcpFailure.workspaceUnavailable,
            ),
          ),
        );
      },
    );

    test(
      'reports missing bundled engine without falling back to PATH',
      () async {
        expect(
          (await host.refresh(LocalAcpAgent.codex)).failure,
          LocalAcpFailure.notInstalled,
        );
      },
    );

    test(
      'revoking access after connecting prevents session creation',
      () async {
        await host.selectWorkspace(project.path);
        revokeAtCheck = 3;
        await expectLater(
          host.openWork(agent),
          throwsA(
            isA<LocalAcpException>().having(
              (error) => error.failure,
              'failure',
              LocalAcpFailure.workspaceUnavailable,
            ),
          ),
        );
        expect(accessChecks, 3);
        expect(host.work(agent), isNull);
        expect(host.canResume(agent), isFalse);
        final traces = config.listSync().whereType<File>().where(
          (file) => p.basename(file.path).startsWith('trace-'),
        );
        expect(traces, hasLength(2));
        for (final trace in traces) {
          expect(await trace.readAsString(), isNot(contains('session/new')));
        }
      },
    );

    test('shutdown is idempotent with an open Work session', () async {
      await host.selectWorkspace(project.path);
      final work = await host.openWork(agent);
      final closing = host.close();
      expect(host.close(), same(closing));
      await closing;
      expect(host.close(), same(closing));
      expect(host.work(agent), isNull);
      expect(work.connected, isFalse);
      expect(host.canResume(agent), isFalse);
      await expectLater(host.refresh(agent), throwsA(isA<LocalAcpException>()));
    });
  });
}
