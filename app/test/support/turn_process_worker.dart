// Each explicit invocation is a separate Flutter tester OS process/executor.
import 'dart:convert';
import 'dart:io';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/turn_commit_buffer.dart';
import 'package:muse_app/core/turn_repository.dart';
import 'package:muse_app/core/turn_run_protocol.dart';
import 'package:muse_app/core/turn_working_copy.dart';
import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/turn_coordinator.dart';
import 'turn_live_fixture.dart';

void main() {
  final path = Platform.environment['MUSE_TASK5_DB'];
  final outPath = Platform.environment['MUSE_TASK5_OUT'];
  final action = Platform.environment['MUSE_TASK5_ACTION'];
  final worker = Platform.environment['MUSE_TASK5_WORKER'] ?? 'worker';
  test('explicit independent process worker', () async {
    final db = AppDatabase.forTesting(NativeDatabase(File(path!), setup: (raw) {
      raw.execute('PRAGMA busy_timeout=3000');
      raw.execute('PRAGMA journal_mode=WAL');
    }));
    final now = int.tryParse(Platform.environment['MUSE_TASK5_NOW'] ?? '');
    final repo = TurnRepository(db, nowMillis: now == null ? null : () => now);
    final out = Directory(outPath!);
    final data = <String, Object?>{
      'pid': pid,
      'worker': worker,
      'action': action,
      'database': path,
      'executor': 'own NativeDatabase/file SQLite connection',
      'now_override': now
    };
    Future<void> barrier(String stage) async {
      await File('${out.path}/$worker.$stage.ready').writeAsString('$pid');
      for (var i = 0; i < 900; i++) {
        if (await File('${out.path}/$action.$stage.go').exists()) return;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      throw StateError('barrier timeout $stage');
    }

    try {
      await db.customSelect('SELECT 1').get();
      if (action == 'seed') {
        await seedTurnLiveFixture(db);
      } else if (action == 'acquire') {
        await barrier('start');
        try {
          final run = await repo.acquire(
              sessionId: 's1',
              storyLineId: 'main',
              runId: worker,
              ownerId: worker);
          await repo.startAttempt(
              runId: worker, ownerId: worker, attemptId: 'a');
          await repo.stageEffect(
              TurnEffect(
                  effectId: 'staged-$worker',
                  runId: worker,
                  attemptId: 'a',
                  storyLineId: 'main',
                  kind: 'probe',
                  fingerprint: 'v1'),
              ownerId: worker);
          data['won'] = true;
          data['base_revision'] = run.baseRevision.toString();
        } on TurnLeaseConflictException catch (_) {
          data['won'] = false;
        }
      } else if (action == 'startup' || action == 'expire') {
        final report = await repo.recoverOnStartup(abandonUnexpired: false);
        data['recovery'] = {
          'stale': report.staleRuns,
          'abandoned': report.abandonedRuns,
          'orphan_effects': report.orphanEffects
        };
        data['runs'] = (await db.customSelect('SELECT * FROM turn_runs').get())
            .map((r) => r.data)
            .toList();
        data['effects'] =
            (await db.customSelect('SELECT * FROM turn_effects').get())
                .map((r) => r.data)
                .toList();
      } else if (action == 'ownership') {
        await repo.acquire(
            sessionId: 's1',
            storyLineId: 'main',
            runId: worker,
            ownerId: worker);
        await repo.startAttempt(runId: worker, ownerId: worker, attemptId: 'a');
        await repo.markFailed(
            runId: worker,
            ownerId: worker,
            attemptId: 'a',
            errorCode: 'provider');
        await repo.startAttempt(
            runId: worker, ownerId: worker, attemptId: 'a2');
        await expectLater(
            repo.renewLease(runId: worker, ownerId: worker, attemptId: 'a'),
            throwsA(isA<TurnStaleRunException>()));
        await expectLater(
            repo.beginCommit(runId: worker, ownerId: worker, attemptId: 'a'),
            throwsA(isA<TurnRepositoryException>()));
        data['old_attempt_rejected'] = true;
        await barrier('captured');
        await expectLater(
            repo.renewLease(runId: worker, ownerId: worker, attemptId: 'a2'),
            throwsA(isA<TurnStaleRunException>()));
        await expectLater(
            repo.beginCommit(runId: worker, ownerId: worker, attemptId: 'a2'),
            throwsA(isA<TurnRepositoryScopeException>()));
        data['old_owner_rejected'] = true;
      } else if (action == 'fresh') {
        final result = await handleUser(db,
            sessionId: 's1',
            content: 'new request after stale owner',
            cards: const {},
            turnCoordinator: TurnCoordinator(repository: repo, ownerId: worker),
            runId: worker,
            attemptId: 'a');
        expect(result, hasLength(2));
        data['new_handleUser_committed_results'] = result.length;
        data['phase'] = (await repo.getRun(worker))!.phase.name;
      } else if (action == 'shared' || action == 'config' || action == 'cas') {
        final sid = worker.endsWith('2') ? 's2' : 's1';
        final run = await repo.acquire(
            sessionId: sid,
            storyLineId: 'main',
            runId: worker,
            ownerId: worker);
        await repo.startAttempt(runId: worker, ownerId: worker, attemptId: 'a');
        final copy = await TurnWorkingCopy.capture(db,
            sessionId: sid, storyLineId: 'main', cards: const {});
        final shared = await (copy.db.select(copy.db.memories)
              ..where((m) => m.id.equals('shared')))
            .getSingle();
        final dims = jsonDecode(shared.importanceDims) as Map<String, dynamic>;
        final capturedAccess = dims['access_count'];
        dims['access_count'] = (dims['access_count'] as int) + 1;
        await (copy.db.update(copy.db.memories)
              ..where((m) => m.id.equals('shared')))
            .write(MemoriesCompanion(importanceDims: Value(jsonEncode(dims))));
        await copy.db.into(copy.db.messages).insert(MessagesCompanion.insert(
            id: 'result-$worker',
            sessionId: sid,
            role: 'assistant',
            content: Value('Independent process $worker'),
            storyLineId: const Value('main')));
        final patch = await copy.freeze();
        await copy.close();
        final buffer = TurnCommitBuffer(sessionId: sid, storyLineId: 'main')
          ..attachBusinessPatch(patch);
        await repo.stageEffect(patch.effect(worker, 'a'), ownerId: worker);
        await barrier('captured');
        await repo.beginCommit(runId: worker, ownerId: worker, attemptId: 'a');
        var commits = 0;
        try {
          final result = await repo.commit(
              runId: worker,
              ownerId: worker,
              attemptId: 'a',
              baseRevision: run.baseRevision,
              messageBuffer: buffer);
          data['committed'] = result.didCommit;
          data['conflicted'] = result.conflict != null;
          commits++;
          if (result.didCommit) {
            await repo.commit(
                runId: worker,
                ownerId: worker,
                attemptId: 'a',
                baseRevision: run.baseRevision,
                messageBuffer: buffer);
            data['replay'] = true;
          }
        } on TurnSnapshotConflictException catch (_) {
          data['snapshot_conflict'] = true;
        }
        data['commit_calls'] = commits;
        data['captured_shared_count'] = capturedAccess;
      }
      data['shared_dims'] = jsonDecode((await (db.select(db.memories)
                ..where((m) => m.id.equals('shared')))
              .getSingle())
          .importanceDims);
      await File('${out.path}/$worker-result-worker.json')
          .writeAsString(const JsonEncoder.withIndent('  ').convert(data));
      stdout.writeln('Worker $worker PID=$pid $action complete');
    } catch (error) {
      data['failure'] = error.toString();
      await File('${out.path}/$worker-result-worker.json')
          .writeAsString(const JsonEncoder.withIndent('  ').convert(data));
      rethrow;
    } finally {
      await db.close();
    }
  },
      skip: path == null || action == null || outPath == null,
      timeout: const Timeout(Duration(minutes: 4)));
}
