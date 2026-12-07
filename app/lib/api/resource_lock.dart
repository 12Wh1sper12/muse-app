import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;

/// Returns the per-root OS lock file path stored under the system temp dir so
/// resource writes never leave lock dotfiles inside the managed asset root.
String resourceWriteLockPath(String rootDir) {
  var normalized = Directory(rootDir)
      .absolute
      .uri
      .normalizePath()
      .toFilePath()
      .replaceAll('\\', '/');
  while (normalized.length > 1 && normalized.endsWith('/')) {
    normalized = normalized.substring(0, normalized.length - 1);
  }
  if (Platform.isWindows) normalized = normalized.toLowerCase();
  final hash = sha256.convert(utf8.encode(normalized)).toString();
  return '${Directory.systemTemp.path}${Platform.pathSeparator}'
      'muse-resource-write-$hash.lock';
}

class ResourceWriteLock {
  // POSIX locks are process-scoped. Serialize all instances in this isolate
  // before opening the shared lock file. The lock file must retain its inode.
  static Future<void>? _queue;

  Future<T> run<T>(String? rootDir, Future<T> Function() action) {
    Future<T> lockedAction() async {
      if (rootDir == null) return action();
      final lock = await File(resourceWriteLockPath(rootDir))
          .open(mode: FileMode.append);
      try {
        await lock.lock(FileLock.blockingExclusive);
        return await action();
      } finally {
        await lock.close(); // Closing the handle releases the OS lock.
      }
    }

    final previous = _queue;
    final result =
        previous == null ? lockedAction() : previous.then((_) => lockedAction());
    final settled = result.then<void>((_) {}, onError: (Object _) {});
    _queue = settled;
    return result.whenComplete(() {
      if (identical(_queue, settled)) _queue = null;
    });
  }
}

final resourceWriteLock = ResourceWriteLock();
