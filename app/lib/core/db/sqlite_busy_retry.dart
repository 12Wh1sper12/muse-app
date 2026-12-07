import 'dart:async';

import 'package:drift/drift.dart';
import 'package:drift/isolate.dart' show DriftRemoteException;
import 'package:sqlite3/common.dart';

/// Default wall-clock budget matching `PRAGMA busy_timeout=3000`.
const sqliteBusyRetryTimeout = Duration(milliseconds: 3000);

const _busyBackoffMillis = <int>[5, 10, 15, 25, 40, 50];
const _inRetryZoneKey = #_museSqliteWriteRetryZone;

/// Returns true when [error] (or a Drift wrapper around it) is a transient
/// SQLite busy error (`SQLITE_BUSY`, primary result code `5`, including
/// `SQLITE_BUSY_SNAPSHOT` `517` and `SQLITE_BUSY_RECOVERY` `261`).
///
/// [CouldNotRollBackException] is intentionally excluded because a failed
/// rollback leaves the connection state uncertain and must fail closed.
bool isSqliteBusyException(Object error) {
  final visited = Set<Object>.identity();
  Object? current = error;
  while (current != null && visited.add(current)) {
    if (current is SqliteException) {
      return current.resultCode == SqlError.SQLITE_BUSY;
    }
    if (current is DriftRemoteException) {
      current = current.remoteCause;
      continue;
    }
    if (current is DriftWrappedException) {
      current = current.cause;
      continue;
    }
    return false;
  }
  return false;
}

/// Runs [action] inside a Drift [db.transaction] and retries transient
/// `SQLITE_BUSY` failures up to a monotonic wall-clock [busyTimeout].
///
/// Why this is required alongside `PRAGMA busy_timeout=3000`:
/// On POSIX systems (Linux, Android, macOS/iOS), SQLite's default busy
/// callback sleeps via `unixSleep()` (`usleep()`), which returns early on
/// `EINTR` without looping while still crediting the full requested interval
/// toward `busy_timeout`. Under Dart/Flutter VM signals (e.g. `SIGPROF`
/// profiler ticks at ~1 kHz), a 3000 ms `PRAGMA busy_timeout` can exhaust all
/// 39 sleep slots in ~45 ms and prematurely throw `SqliteException(5)`.
///
/// Retrying the rolled-back transaction with Dart's monotonic [Stopwatch] and
/// async [Future.delayed] restores the real wall-clock contention budget
/// without blocking the isolate thread, and also recovers cleanly from WAL
/// `SQLITE_BUSY_SNAPSHOT` (517) lock-upgrade conflicts.
Future<T> runSqliteWriteTransaction<T>(
  DatabaseConnectionUser db,
  Future<T> Function() action, {
  Duration busyTimeout = sqliteBusyRetryTimeout,
  Future<void> Function(Duration delay)? sleep,
}) async {
  if (Zone.current[_inRetryZoneKey] == true) {
    return db.transaction(action);
  }
  final stopwatch = Stopwatch()..start();
  final wait = sleep ?? Future<void>.delayed;
  var attempt = 0;
  while (true) {
    try {
      return await runZoned(
        () => db.transaction(action),
        zoneValues: const {_inRetryZoneKey: true},
      );
    } on Object catch (error, stackTrace) {
      if (!isSqliteBusyException(error)) {
        Error.throwWithStackTrace(error, stackTrace);
      }
      final remaining = busyTimeout - stopwatch.elapsed;
      if (remaining <= Duration.zero) {
        Error.throwWithStackTrace(error, stackTrace);
      }
      final stepMs = _busyBackoffMillis[attempt < _busyBackoffMillis.length
          ? attempt
          : _busyBackoffMillis.length - 1];
      attempt++;
      final delay = Duration(milliseconds: stepMs);
      await wait(delay < remaining ? delay : remaining);
    }
  }
}
