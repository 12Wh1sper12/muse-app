import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/db/sqlite_busy_retry.dart';
import 'package:muse_app/core/turn_repository.dart';
import 'package:sqlite3/common.dart' show SqlError, SqliteException;

import 'support/session_isolation_fixture.dart';

class _HoldAfterStatement extends QueryInterceptor {
  final String match;
  final Completer<void> entered = Completer<void>();
  final Completer<void> release = Completer<void>();
  bool armed = false;

  _HoldAfterStatement(this.match);

  @override
  Future<void> runCustom(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    await super.runCustom(executor, statement, args);
    if (armed && statement.contains(match)) {
      armed = false;
      entered.complete();
      await release.future;
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('isSqliteBusyException', () {
    test('recognizes direct and wrapped SQLITE_BUSY codes only', () {
      expect(
        isSqliteBusyException(
          SqliteException(SqlError.SQLITE_BUSY, 'database is locked'),
        ),
        isTrue,
      );
      // SQLITE_BUSY_SNAPSHOT (517) has primary resultCode == SQLITE_BUSY (5).
      expect(
        isSqliteBusyException(
          SqliteException(517, 'database snapshot is stale'),
        ),
        isTrue,
      );
      expect(
        isSqliteBusyException(
          DriftWrappedException(
            message: 'wrapped busy',
            cause: SqliteException(SqlError.SQLITE_BUSY, 'database is locked'),
          ),
        ),
        isTrue,
      );
      expect(
        isSqliteBusyException(
          SqliteException(SqlError.SQLITE_CONSTRAINT, 'constraint failed'),
        ),
        isFalse,
      );
      expect(
        isSqliteBusyException(
          SqliteException(SqlError.SQLITE_ABORT, 'trigger abort'),
        ),
        isFalse,
      );
      expect(
        isSqliteBusyException(
          CouldNotRollBackException(
            SqliteException(SqlError.SQLITE_BUSY, 'busy'),
            StackTrace.current,
            SqliteException(SqlError.SQLITE_BUSY, 'rollback busy'),
          ),
        ),
        isFalse,
      );
      expect(
        isSqliteBusyException(
          const AgentBindingException('binding_conflict', 'conflict'),
        ),
        isFalse,
      );
      expect(isSqliteBusyException(StateError('other')), isFalse);
    });
  });

  group('runSqliteWriteTransaction', () {
    test('retries transient SQLITE_BUSY and stops on non-busy or budget expiry',
        () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      var attempts = 0;
      final sleeps = <Duration>[];
      final value = await runSqliteWriteTransaction<int>(
        db,
        () async {
          attempts++;
          if (attempts < 3) {
            throw SqliteException(SqlError.SQLITE_BUSY, 'transient lock');
          }
          return 42;
        },
        sleep: (d) async => sleeps.add(d),
      );
      expect(value, 42);
      expect(attempts, 3);
      expect(sleeps, [
        const Duration(milliseconds: 5),
        const Duration(milliseconds: 10),
      ]);

      // Non-busy errors must fail immediately without retry.
      var abortAttempts = 0;
      await expectLater(
        runSqliteWriteTransaction<void>(
          db,
          () async {
            abortAttempts++;
            throw SqliteException(SqlError.SQLITE_ABORT, 'trigger abort');
          },
          sleep: (_) async {},
        ),
        throwsA(isA<SqliteException>()),
      );
      expect(abortAttempts, 1);

      // Expired wall-clock budget rethrows the original SQLITE_BUSY error.
      var budgetAttempts = 0;
      await expectLater(
        runSqliteWriteTransaction<void>(
          db,
          () async {
            budgetAttempts++;
            throw SqliteException(SqlError.SQLITE_BUSY, 'still locked');
          },
          busyTimeout: const Duration(milliseconds: 30),
        ),
        throwsA(
          isA<SqliteException>().having(
            (e) => e.resultCode,
            'resultCode',
            SqlError.SQLITE_BUSY,
          ),
        ),
      );
      expect(budgetAttempts, greaterThanOrEqualTo(2));

      // Nested calls do not multiply retry budgets.
      var nestedAttempts = 0;
      await expectLater(
        runSqliteWriteTransaction<void>(
          db,
          () => runSqliteWriteTransaction<void>(
            db,
            () async {
              nestedAttempts++;
              throw SqliteException(SqlError.SQLITE_BUSY, 'nested busy');
            },
            busyTimeout: const Duration(milliseconds: 500),
          ),
          busyTimeout: const Duration(milliseconds: 25),
        ),
        throwsA(isA<SqliteException>()),
      );
      expect(nestedAttempts, greaterThanOrEqualTo(1));
    });
  });

  group('two-connection background SQLite contention past POSIX EINTR window',
      () {
    const storage =
        MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late Directory dir;
    final keys = <String, String>{
      'default_model': 'wire:global',
      'global_llm_params': '{"temperature":0.4,"top_p":0.8,"max_tokens":1200}',
      'base_url_wire': 'http://127.0.0.1:45190/v1',
      'api_key_wire': 'synth-key',
      'model_entries': jsonEncode([
        for (final model in ['alpha', 'global', 'alternate'])
          {
            'id': 'wire:$model',
            'provider': 'wire',
            'model': model,
            'enabled': true,
          }
      ]),
    };

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('muse-busy-retry-');
      messenger.setMockMethodCallHandler(storage, (call) async {
        final key = (call.arguments as Map)['key'];
        return call.method == 'read' ? keys[key] : null;
      });
    });

    tearDown(() async {
      messenger.setMockMethodCallHandler(storage, null);
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    });

    test(
      'confirmAgentBindingChange and confirmSessionModelOverride wait past a 250ms writer hold and reject stale revisions',
      () async {
        // Holding the WAL write lock for 250ms deterministically exceeds the
        // ~45ms wall-clock cutoff seen on Linux Flutter VMs where SIGPROF
        // interrupts SQLite unixSleep() via EINTR.
        final holdBinding = _HoldAfterStatement('character_agent_bindings');
        final holdOverride = _HoldAfterStatement('strict_model_overrides');
        final file = File.fromUri(dir.uri.resolve('muse.db'));
        final db1 = AppDatabase.forTesting(
          NativeDatabase.createInBackground(
            file,
            setup: (db) => db.execute('PRAGMA busy_timeout=3000'),
          ).interceptWith(holdBinding).interceptWith(holdOverride),
        );
        final db2 = AppDatabase.forTesting(
          NativeDatabase.createInBackground(
            file,
            setup: (db) => db.execute('PRAGMA busy_timeout=3000'),
          ),
        );
        addTearDown(() async {
          await db1.close();
          await db2.close();
        });

        late String session;
        ApiClient client(AppDatabase d) => ApiClient.forDatabase(
              d,
              cardArtStore: CardArtStore(dir.uri.resolve('res').toFilePath()),
              strictSessionAllowed: (id) => id == session,
            );
        final api1 = client(db1);
        final api2 = client(db2);
        final a = (await api1.createCard({
          'name': '角色甲',
          'default_model_id': 'wire:alpha',
          'preset': {'top_p': 0.45, 'frequency_penalty': -0.2},
        }))['id'] as String;
        final b = (await api1.createCard({'name': '角色乙'}))['id'] as String;
        session = (await legacyChatApi(db1)
                .createSession(mode: 'group', memberIds: [a, b], name: 'retry'))
            .id;
        await markFixtureStrict(db1, session);

        // 1) AgentBindingService.confirm under 250ms writer contention
        final scope = (sessionId: session, storyLineId: 'main', characterId: a);
        await api1.confirmAgentBindingChange(
          await api1.previewAgentBindingChange(
            await api1.inspectAgentBinding(scope),
            action: AgentBindingAction.initialize,
          ),
          authorizePrivateContext: true,
        );
        final base2 = await api2.inspectAgentBinding(scope);
        final prop1 = await api1.previewAgentBindingChange(
          await api1.inspectAgentBinding(scope),
          action: AgentBindingAction.edit,
          sampling: {'temperature': 0.2},
        );
        final prop2 = await api2.previewAgentBindingChange(
          base2,
          action: AgentBindingAction.edit,
          sampling: {'temperature': 0.9},
        );

        holdBinding.armed = true;
        final f1 = api1
            .confirmAgentBindingChange(prop1, authorizePrivateContext: true)
            .then<Object>((v) => v, onError: (Object e) => e);
        await holdBinding.entered.future;
        final f2 = api2
            .confirmAgentBindingChange(prop2, authorizePrivateContext: true)
            .then<Object>((v) => v, onError: (Object e) => e);
        await Future<void>.delayed(const Duration(milliseconds: 250));
        holdBinding.release.complete();

        final bindingResults = await Future.wait([f1, f2]);
        expect(
          bindingResults,
          unorderedEquals([
            isA<AgentBindingSettings>(),
            isA<AgentBindingException>()
                .having((e) => e.code, 'code', 'binding_conflict'),
          ]),
          reason: 'bindingResults=$bindingResults',
        );

        // 2) SessionModelOverrideService.confirm under 250ms writer contention
        await api1.updateModelOverride(session, 'wire:alternate');
        await api1.confirmSessionModelOverride(
          await api1.previewSessionModelOverride(
            await api1.inspectSessionModelOverrides(session, 'main'),
            action: SessionModelOverrideAction.adoptLegacy,
          ),
        );
        final ov1 = await api1.previewSessionModelOverride(
          await api1.inspectSessionModelOverrides(session, 'main'),
          action: SessionModelOverrideAction.clearAgent,
          characterId: a,
        );
        final ov2 = await api2.previewSessionModelOverride(
          await api2.inspectSessionModelOverrides(session, 'main'),
          action: SessionModelOverrideAction.clearAgent,
          characterId: b,
        );

        holdOverride.armed = true;
        final o1 = api1
            .confirmSessionModelOverride(ov1)
            .then<Object?>((_) => null, onError: (Object e) => e);
        await holdOverride.entered.future;
        final o2 = api2
            .confirmSessionModelOverride(ov2)
            .then<Object?>((_) => null, onError: (Object e) => e);
        await Future<void>.delayed(const Duration(milliseconds: 250));
        holdOverride.release.complete();

        final overrideResults = await Future.wait([o1, o2]);
        expect(
          overrideResults,
          unorderedEquals([
            isNull,
            isA<AgentBindingException>()
                .having((e) => e.code, 'code', 'override_conflict'),
          ]),
          reason: 'overrideResults=$overrideResults',
        );
      },
    );

    test(
      'TurnRepository.renewLease waits past a 250ms writer hold without reading the clock early',
      () async {
        final file = File.fromUri(dir.uri.resolve('turn.sqlite'));
        final holder = AppDatabase.forTesting(NativeDatabase(file));
        final waiting = AppDatabase.forTesting(
          NativeDatabase.createInBackground(
            file,
            setup: (raw) => raw.execute('PRAGMA busy_timeout=3000'),
          ),
        );
        addTearDown(() async {
          await holder.close();
          await waiting.close();
        });

        var now = 10000;
        var timeReads = 0;
        final owner = TurnRepository(holder, nowMillis: () => now);
        final queued = TurnRepository(waiting, nowMillis: () {
          timeReads++;
          return now;
        });

        await owner.acquire(
          sessionId: 's',
          storyLineId: 'main',
          runId: 'r',
          ownerId: 'o',
          leaseDuration: const Duration(milliseconds: 90),
        );
        await owner.startAttempt(
          runId: 'r',
          ownerId: 'o',
          attemptId: 'a',
          leaseDuration: const Duration(milliseconds: 90),
        );
        await waiting.customSelect('SELECT 1').get();

        final entered = Completer<void>();
        final release = Completer<void>();
        final held = holder.transaction(() async {
          await holder.customStatement(
            "UPDATE turn_runs SET updated_at = updated_at WHERE run_id = 'r'",
          );
          entered.complete();
          await release.future;
        });
        await entered.future;

        final renewal =
            queued.renewLease(runId: 'r', ownerId: 'o', attemptId: 'a');
        final rejected =
            expectLater(renewal, throwsA(isA<TurnStaleRunException>()));
        await Future<void>.delayed(const Duration(milliseconds: 250));
        expect(
          timeReads,
          0,
          reason:
              'renewal must keep waiting for the SQLite write lock before reading the clock',
        );
        now = 10090;
        release.complete();
        await held;
        await rejected;
      },
    );
  });
}
