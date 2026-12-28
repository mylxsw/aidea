import 'dart:async';
import 'dart:io';

import 'package:flutter_agent_harness/harness.dart';

final class SessionLockBusy extends StateError {
  SessionLockBusy() : super('会话正被占用，请稍后重试');
}

/// POSIX record locks do not exclude another owner in the same process.
/// Only the head of each directory's queue may open the stable lock file.
class SessionLock {
  static final _queues = <String, List<Completer<void>>>{};

  static Future<T> run<T>(
    String directory,
    Future<T> Function() action, {
    Cancellation? waiting,
  }) async {
    final queue = _queues.putIfAbsent(directory, () => []);
    if (queue.isNotEmpty && waiting == null) {
      throw SessionLockBusy();
    }
    final ready = Completer<void>();
    void wake() {
      if (!ready.isCompleted) ready.complete();
    }

    queue.add(ready);
    final unregister = waiting?.onCancel(wake);
    try {
      if (queue.first != ready) await ready.future;
      if (waiting?.cancelled == true) throw StateError('操作已取消');
      final file = await File(
        '$directory/retry.lock',
      ).open(mode: FileMode.append);
      try {
        try {
          await file.lock(FileLock.exclusive);
        } on FileSystemException {
          throw SessionLockBusy();
        }
        if (waiting?.cancelled == true) throw StateError('操作已取消');
        return await action();
      } finally {
        await file.close();
      }
    } finally {
      unregister?.call();
      // Removing a cancelled waiter must never release the current owner.
      final wasHead = queue.first == ready;
      queue.remove(ready);
      if (queue.isEmpty) {
        _queues.remove(directory);
      } else if (wasHead && !queue.first.isCompleted) {
        queue.first.complete();
      }
    }
  }
}
