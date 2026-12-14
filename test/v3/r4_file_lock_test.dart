import 'dart:async';
import 'dart:io';

import 'package:askaide/v3/models/config.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart';
import 'session_test.dart' show reply;

// macOS with Xcode command line tools. Use a separate POSIX process, because
// fcntl record locks held by the same process are not mutually exclusive.
Future<String> probe(String path) async {
  final result = await Process.run('/usr/bin/python3', [
    '-c',
    '''
import fcntl, sys
with open(sys.argv[1], 'r+b') as f:
    try:
        fcntl.lockf(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        print('busy')
    else:
        print('free')
''',
    path,
  ]);
  expect(result.exitCode, 0, reason: result.stderr.toString());
  return result.stdout.toString().trim();
}

void main() {
  test(
    'retry.lock excludes another process up to completion and is released after errors',
    () async {
      final f = Fixture();
      await f.start();
      final agent = f.app.agent;
      final id = await agent.create(
        'lock',
        workspace: f.work,
        model: const ModelDescriptor('aidea', 'demo'),
      );
      final session = await agent.open(id);
      final lock = '${f.support.path}/sessions/$id/retry.lock';
      expect(await probe(lock), 'free');
      final arrived = Completer<void>();
      final release = Completer<void>();
      f.server.listen((r) async {
        await r.drain<void>();
        arrived.complete();
        await release.future;
        await reply(r.response);
      });
      final send = agent.send(id, 'one');
      await arrived.future.timeout(const Duration(seconds: 10));
      String during;
      try {
        during = await probe(lock);
      } finally {
        release.complete();
      }
      expect((await send)?.status, 'completed');
      expect(during, 'busy');
      expect(await probe(lock), 'free');
      await expectLater(
        agent.retry(id, expectedRequestId: 'wrong'),
        throwsStateError,
      );
      expect(await probe(lock), 'free');
      await session.restore(true);
      expect(session.busy, isFalse);
    },
  );
}
