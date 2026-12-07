import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/core/chat/character_turn.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/llm/llm.dart';
import 'package:muse_app/core/turn_coordinator.dart';
import 'package:muse_app/core/turn_lease_heartbeat.dart';
import 'package:muse_app/core/turn_repository.dart';
import 'package:muse_app/core/turn_run_protocol.dart';

void main() {
  late AppDatabase db;
  late TurnRepository repo;
  var now = 10000;
  setUp(() {
    now = 10000;
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repo = TurnRepository(db, nowMillis: () => now);
  });
  tearDown(() => db.close());

  Future<void> start() async {
    await repo.acquire(
        sessionId: 's',
        storyLineId: 'main',
        runId: 'r',
        ownerId: 'o',
        leaseDuration: const Duration(milliseconds: 90));
    await repo.startAttempt(
        runId: 'r',
        ownerId: 'o',
        attemptId: 'a',
        leaseDuration: const Duration(milliseconds: 90));
  }

  Future<void> renew(
          {String run = 'r', String owner = 'o', String attempt = 'a'}) =>
      repo.renewLease(
          runId: run,
          ownerId: owner,
          attemptId: attempt,
          leaseDuration: const Duration(milliseconds: 90));

  test('renew extends exact live owner/run/attempt without changing revision',
      () async {
    await start();
    now += 60;
    await renew();
    final run = (await repo.getRun('r'))!;
    expect(run.leaseExpiresAt, 10150);
    expect(run.baseRevision, const TurnRevision());
    now -= 10;
    await renew();
    expect((await repo.getRun('r'))!.leaseExpiresAt, 10150);
  });
  for (final mismatch in ['owner', 'run', 'attempt']) {
    test('renew rejects wrong $mismatch without modifying lease', () async {
      await start();
      now += 20;
      await expectLater(
          renew(
              run: mismatch == 'run' ? 'other' : 'r',
              owner: mismatch == 'owner' ? 'other' : 'o',
              attempt: mismatch == 'attempt' ? 'old' : 'a'),
          throwsA(isA<TurnStaleRunException>()));
      expect((await repo.getRun('r'))!.leaseExpiresAt, 10090);
    });
  }
  test(
      'expired lease cannot renew, acquire same ID or commit; fresh ID succeeds',
      () async {
    await start();
    now = 10090;
    await expectLater(renew(), throwsA(isA<TurnStaleRunException>()));
    await expectLater(
        repo.beginCommit(runId: 'r', ownerId: 'o', attemptId: 'a'),
        throwsA(isA<TurnStaleRunException>()));
    expect(await repo.recoverStaleRuns(), 1);
    await expectLater(
        repo.acquire(
            sessionId: 's', storyLineId: 'main', runId: 'r', ownerId: 'o'),
        throwsA(isA<TurnStaleRunException>()));
    expect(
        (await repo.acquire(
                sessionId: 's',
                storyLineId: 'main',
                runId: 'new',
                ownerId: 'new-owner'))
            .phase,
        TurnRunPhase.created);
  });
  test('obsolete attempt cannot renew or cancel the retry', () async {
    await start();
    await repo.markFailed(
        runId: 'r', ownerId: 'o', attemptId: 'a', errorCode: 'provider');
    await repo.startAttempt(runId: 'r', ownerId: 'o', attemptId: 'a2');
    await expectLater(renew(), throwsA(isA<TurnStaleRunException>()));
    await expectLater(
        repo.markCancelled(runId: 'r', ownerId: 'o', attemptId: 'a'),
        throwsA(isA<TurnRepositoryException>()));
    await repo.markFailed(
        runId: 'r', ownerId: 'o', attemptId: 'a', errorCode: 'late');
    expect((await repo.getRun('r'))!.activeAttemptId, 'a2');
  });
  for (final phase in [
    'committing',
    'committed',
    'cancelled',
    'failed',
    'conflicted'
  ]) {
    test('renew cannot revive $phase run', () async {
      await start();
      await db.customStatement(
          'UPDATE turn_runs SET phase = ? WHERE run_id = ?', [phase, 'r']);
      await expectLater(renew(), throwsA(isA<TurnStaleRunException>()));
      expect((await repo.getRun('r'))!.phase.name, phase);
      expect((await repo.getRun('r'))!.leaseExpiresAt, 10090);
    });
  }
  test('renew checks attempt phase even when run says running', () async {
    await start();
    await db.customStatement(
        "UPDATE turn_attempts SET phase = 'failed' WHERE run_id = 'r'");
    await expectLater(renew(), throwsA(isA<TurnStaleRunException>()));
  });
  test('explicit restore abandons healthy run and renewal cannot undo it',
      () async {
    await start();
    await repo.recoverOnStartup();
    await expectLater(renew(), throwsA(isA<TurnStaleRunException>()));
    await expectLater(
        repo.startAttempt(runId: 'r', ownerId: 'o', attemptId: 'a2'),
        throwsA(isA<TurnStaleRunException>()));
  });
  test('duplicate active acquire cannot extend lease', () async {
    await start();
    now += 20;
    await expectLater(
        repo.acquire(
            sessionId: 's', storyLineId: 'main', runId: 'r', ownerId: 'o'),
        throwsA(isA<TurnLeaseConflictException>()));
    expect((await repo.getRun('r'))!.leaseExpiresAt, 10090);
  });

  test('heartbeat serializes renewals and stop waits for the in-flight SQL',
      () async {
    final scheduler = _Schedule();
    final pending = Completer<void>();
    var calls = 0;
    final heartbeat = TurnLeaseHeartbeat(
        interval: const Duration(seconds: 1),
        renew: () {
          calls++;
          return pending.future;
        },
        onLost: (_) => fail('unexpected lease loss'),
        schedule: scheduler.schedule);
    heartbeat.start();
    scheduler.fire();
    expect(calls, 1);
    expect(scheduler.pending, 0);
    var stopped = false;
    final stopping = heartbeat.stop().then((_) => stopped = true);
    await Future<void>.delayed(Duration.zero);
    expect(stopped, false);
    pending.complete();
    await stopping;
    expect(stopped, true);
    expect(scheduler.pending, 0);
    heartbeat.start();
    expect(scheduler.pending, 0);
  });
  test('heartbeat failure records cause once and never retries', () async {
    final scheduler = _Schedule();
    final failure = StateError('SQL unavailable');
    var losses = 0;
    final heartbeat = TurnLeaseHeartbeat(
        interval: const Duration(seconds: 1),
        renew: () async => throw failure,
        onLost: (error) {
          expect(error, failure);
          losses++;
        },
        schedule: scheduler.schedule);
    heartbeat.start();
    scheduler.fire();
    await heartbeat.stop();
    expect(losses, 1);
    expect(heartbeat.error, failure);
    expect(scheduler.pending, 0);
  });
  test(
      'controlled heartbeat lets request outlive original lease and stops at Done',
      () async {
    final scheduler = _Schedule();
    final entered = Completer<void>();
    final release = Completer<void>();
    final running = TurnCoordinator(
            repository: repo,
            ownerId: 'o',
            leaseDuration: const Duration(milliseconds: 90),
            heartbeatSchedule: scheduler.schedule)
        .execute(
            sessionId: 's',
            storyLineId: 'main',
            runId: 'r',
            attemptId: 'a',
            produce: (events) async {
              entered.complete();
              await release.future;
              events.onDone();
              return const [];
            });
    await entered.future;
    for (var i = 0; i < 4; i++) {
      now += 60;
      scheduler.fire();
      await _until(() => scheduler.pending == 1);
    }
    expect(now, 10240);
    expect((await repo.getRun('r'))!.leaseExpiresAt, 10330);
    release.complete();
    final result = await running;
    expect(result.committed, true);
    expect(scheduler.pending, 0);
    expect((await repo.getRun('r'))!.phase, TurnRunPhase.committed);
  });
  for (final change in ['owner', 'attempt', 'expired', 'sql']) {
    test(
        'coordinator fails closed and cancels provider on $change renewal loss',
        () async {
      final scheduler = _Schedule();
      final cancel = CancelToken();
      final entered = Completer<void>();
      final release = Completer<void>();
      final events = _Events();
      final running = TurnCoordinator(
              repository: repo,
              ownerId: 'o',
              leaseDuration: const Duration(milliseconds: 90),
              heartbeatSchedule: scheduler.schedule)
          .execute(
              sessionId: 's',
              storyLineId: 'main',
              runId: 'r',
              attemptId: 'a',
              cancelToken: cancel,
              events: events,
              produce: (bridge) async {
                bridge.onSpeakerStart('c', 'C');
                bridge.onToken('c', 'before');
                entered.complete();
                await release.future;
                bridge.onToken('c', 'late');
                bridge.onSpeakerEnd('c', 'late-id', 'late');
                return [
                  SpeakerResult(
                      characterId: 'c',
                      modelName: 'mock',
                      content: 'late',
                      messageId: 'late-id')
                ];
              });
      await entered.future;
      if (change == 'owner') {
        await db.customStatement(
            "UPDATE turn_runs SET owner_id = 'other' WHERE run_id = 'r'");
      }
      if (change == 'attempt') {
        await db.customStatement(
            "UPDATE turn_runs SET active_attempt_id = 'other' WHERE run_id = 'r'");
      }
      if (change == 'expired') now += 90;
      if (change == 'sql') {
        await db.customStatement(
            "CREATE TRIGGER renew_fail BEFORE UPDATE OF lease_expires_at ON turn_runs BEGIN SELECT RAISE(ABORT,'renew failure'); END");
      }
      scheduler.fire();
      await _until(() => cancel.isCancelled);
      release.complete();
      final result = await running;
      expect(result.results, isEmpty);
      expect(result.state.errorCode, 'lease_lost');
      expect(events.tokens, ['before']);
      expect(events.ends, [
        ['c', '', '']
      ]);
      expect(events.errors, ['lease_lost']);
      expect(scheduler.pending, 0);
      expect(await db.select(db.messages).get(), isEmpty);
    });
  }
  test('user cancellation while renewal is in flight is checked before commit',
      () async {
    final scheduler = _Schedule();
    final token = CancelToken();
    final entered = Completer<void>();
    final release = Completer<void>();
    final running = TurnCoordinator(
            repository: repo,
            ownerId: 'o',
            heartbeatSchedule: scheduler.schedule)
        .execute(
            sessionId: 's',
            storyLineId: 'main',
            runId: 'r',
            attemptId: 'a',
            cancelToken: token,
            produce: (_) async {
              entered.complete();
              await release.future;
              return const [];
            });
    await entered.future;
    scheduler.fire();
    token.cancel();
    release.complete();
    final result = await running;
    expect(result.state.phase, TurnRunPhase.cancelled);
    expect(result.committed, false);
    expect(scheduler.pending, 0);
  });
  for (final termination in ['success', 'cancel', 'failure']) {
    test('$termination closes bridge and drops every late callback', () async {
      final scheduler = _Schedule();
      final token = CancelToken();
      final events = _Events();
      late GenerationEvents retained;
      await TurnCoordinator(
              repository: repo,
              ownerId: 'o',
              heartbeatSchedule: scheduler.schedule)
          .execute(
              sessionId: 's',
              storyLineId: 'main',
              cancelToken: token,
              events: events,
              produce: (bridge) async {
                retained = bridge;
                bridge.onSpeakerStart('c', 'C');
                bridge.onToken('c', 'before');
                if (termination == 'cancel') token.cancel();
                if (termination == 'failure') throw StateError('provider');
                bridge.onDone();
                return const [];
              });
      final before = events.observed;
      final rows = await db.customSelect('SELECT * FROM turn_events').get();
      retained.onSpeakerStart('old', 'Old');
      retained.onToken('old', 'late');
      retained.onSpeakerEnd('old', 'late-id', 'late');
      retained.onChoices([]);
      retained.onError('late-error');
      retained.onDone();
      retained.onActorStateUpdate([]);
      retained.onDiceResult('old', 'x', 'late');
      retained.onMonologue('old', 'x', 'late');
      retained.onDirectorLedger('x', 'late');
      retained.onRelationshipLedger('x', 'late');
      retained.onSuspicionLedger('x', 'late');
      retained.onReview('old', {});
      retained.onContentRuleViolations([]);
      expect(events.observed, before);
      expect(
          (await db.customSelect('SELECT * FROM turn_events').get())
              .map((r) => r.data)
              .toList(),
          rows.map((r) => r.data).toList());
      expect(scheduler.pending, 0);
    });
  }
  test(
      'new journal events reject obsolete attempt and terminal tail; replay is a no-op',
      () async {
    await start();
    await repo.markFailed(
        runId: 'r', ownerId: 'o', attemptId: 'a', errorCode: 'provider');
    await repo.startAttempt(runId: 'r', ownerId: 'o', attemptId: 'a2');
    TurnEvent event(String attempt, int sequence, TurnEventKind kind) =>
        TurnEvent(
            runId: 'r',
            attemptId: attempt,
            sessionId: 's',
            storyLineId: 'main',
            sequence: sequence,
            baseRevision: const TurnRevision(),
            kind: kind,
            semantics: kind.isTerminal
                ? TurnEventSemantics.committed
                : TurnEventSemantics.provisional);
    await expectLater(
        repo.appendEvents([event('a', 0, TurnEventKind.provisionalToken)]),
        throwsA(isA<TurnRepositoryScopeException>()));
    final terminal = event('a2', 0, TurnEventKind.turnCancelled);
    await repo.appendEvents([terminal]);
    expect((await repo.appendEvents([terminal])).single.wasDuplicate, true);
    await expectLater(
        repo.appendEvents([event('a2', 1, TurnEventKind.provisionalToken)]),
        throwsA(isA<TurnEventSequenceException>()));
  });
  test(
      'independent connection startup preserves healthy lease and staged effect then recovers expiry',
      () async {
    final dir = await Directory.systemTemp.createTemp('muse_task5_lease_');
    final file = File('${dir.path}/isolated.sqlite');
    final first = AppDatabase.forTesting(NativeDatabase(file));
    final second = AppDatabase.forTesting(NativeDatabase(file));
    final a = TurnRepository(first, nowMillis: () => now);
    final b = TurnRepository(second, nowMillis: () => now);
    try {
      await a.acquire(
          sessionId: 's', storyLineId: 'main', runId: 'r', ownerId: 'first');
      await a.startAttempt(runId: 'r', ownerId: 'first', attemptId: 'a');
      await a.stageEffect(
          const TurnEffect(
              effectId: 'e',
              runId: 'r',
              attemptId: 'a',
              storyLineId: 'main',
              kind: 'test',
              fingerprint: 'v1'),
          ownerId: 'first');
      final report = await b.recoverOnStartup(abandonUnexpired: false);
      expect(report.changed, false);
      expect((await b.getRun('r'))!.activeAttemptId, 'a');
      expect(
          (await second
                  .customSelect('SELECT status FROM turn_effects')
                  .getSingle())
              .read<String>('status'),
          'staged');
      await expectLater(
          b.acquire(
              sessionId: 's',
              storyLineId: 'main',
              runId: 'other',
              ownerId: 'second'),
          throwsA(isA<TurnLeaseConflictException>()));
      now += 120001;
      expect((await b.recoverOnStartup(abandonUnexpired: false)).staleRuns, 1);
      expect(
          (await second
                  .customSelect('SELECT status FROM turn_effects')
                  .getSingle())
              .read<String>('status'),
          'abandoned');
      await expectLater(
          a.renewLease(runId: 'r', ownerId: 'first', attemptId: 'a'),
          throwsA(isA<TurnStaleRunException>()));
      expect(
          (await b.acquire(
                  sessionId: 's',
                  storyLineId: 'main',
                  runId: 'fresh',
                  ownerId: 'second'))
              .phase,
          TurnRunPhase.created);
    } finally {
      await first.close();
      await second.close();
      await dir.delete(recursive: true);
    }
  });
  test(
      'failed attempt terminal does not block the next attempt journal in the same run',
      () async {
    final coordinator = TurnCoordinator(repository: repo, ownerId: 'o');
    final failed = await coordinator.execute(
        sessionId: 's',
        storyLineId: 'main',
        runId: 'r',
        attemptId: 'a',
        produce: (_) async => throw StateError('provider failure'));
    expect(failed.state.phase, TurnRunPhase.failed);
    final retry = await coordinator.execute(
        sessionId: 's',
        storyLineId: 'main',
        runId: 'r',
        attemptId: 'a2',
        produce: (events) async {
          final running = (await repo.getRun('r'))!;
          expect(running.phase, TurnRunPhase.running);
          expect(running.activeAttemptId, 'a2');
          expect(running.errorCode, isNull,
              reason: 'a new attempt must clear the prior failure for renewal');
          await repo.renewLease(runId: 'r', ownerId: 'o', attemptId: 'a2');
          expect(
              (await db.customSelect(
                      "SELECT error_code FROM turn_attempts WHERE run_id='r' AND attempt_id='a'")
                  .getSingle())
                  .read<String>('error_code'),
              'provider_or_commit_error',
              reason: 'the failed attempt keeps its diagnostic history');
          events.onDone();
          return const [];
        });
    expect(retry.committed, true, reason: retry.state.errorCode);
    expect((await repo.getRun('r'))!.phase, TurnRunPhase.committed);
    expect((await repo.readEvents('r')).last.kind, TurnEventKind.turnCompleted);
  });
  test(
      'renewal that waits for the SQLite writer cannot revive a lease that expired while queued',
      () async {
    final dir = await Directory.systemTemp.createTemp('muse_task5_lock_');
    final file = File('${dir.path}/isolated.sqlite');
    final holder = AppDatabase.forTesting(NativeDatabase(file));
    final waiting = AppDatabase.forTesting(NativeDatabase.createInBackground(
        file,
        setup: (raw) => raw.execute('PRAGMA busy_timeout=3000')));
    var timeReads = 0;
    final owner = TurnRepository(holder, nowMillis: () => now);
    final queued = TurnRepository(waiting, nowMillis: () {
      timeReads++;
      return now;
    });
    final entered = Completer<void>(), release = Completer<void>();
    try {
      await owner.acquire(
          sessionId: 's',
          storyLineId: 'main',
          runId: 'r',
          ownerId: 'o',
          leaseDuration: const Duration(milliseconds: 90));
      await owner.startAttempt(
          runId: 'r',
          ownerId: 'o',
          attemptId: 'a',
          leaseDuration: const Duration(milliseconds: 90));
      await waiting.customSelect('SELECT 1').get();
      final held = holder.transaction(() async {
        await holder.customStatement(
            "UPDATE turn_runs SET updated_at=updated_at WHERE run_id='r'");
        entered.complete();
        await release.future;
      });
      await entered.future;
      final renewal =
          queued.renewLease(runId: 'r', ownerId: 'o', attemptId: 'a');
      final rejected =
          expectLater(renewal, throwsA(isA<TurnStaleRunException>()));
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(timeReads, 0,
          reason: 'renewal must get the write lock before reading the clock');
      now = 10090;
      release.complete();
      await held;
      await rejected;
      expect((await queued.getRun('r'))!.leaseExpiresAt, 10090);
    } finally {
      if (!release.isCompleted) release.complete();
      await holder.close();
      await waiting.close();
      await dir.delete(recursive: true);
    }
  });
}

Future<void> _until(bool Function() condition) async {
  for (var i = 0; i < 300 && !condition(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  expect(condition(), true);
}

class _Schedule {
  final List<void Function()> _callbacks = [];
  int get pending => _callbacks.length;
  void Function() schedule(Duration _, void Function() callback) {
    _callbacks.add(callback);
    return () => _callbacks.remove(callback);
  }

  void fire() => _callbacks.removeAt(0)();
}

class _Events extends GenerationEvents {
  final List<String> tokens = [], errors = [];
  final List<List<String>> ends = [];
  int extra = 0;
  String get observed => '$tokens/$errors/$ends/$extra';
  @override
  void onSpeakerStart(String id, String name) => extra++;
  @override
  void onToken(String id, String token) => tokens.add(token);
  @override
  void onSpeakerEnd(String id, String message, String content) =>
      ends.add([id, message, content]);
  @override
  void onChoices(List<Map<String, String>> choices) => extra++;
  @override
  void onError(String content) => errors.add(content);
  @override
  void onDone() => extra++;
  @override
  void onActorStateUpdate(List<Map<String, dynamic>> updates) => extra++;
  @override
  void onDiceResult(String c, String m, String content) => extra++;
  @override
  void onMonologue(String c, String m, String content) => extra++;
  @override
  void onDirectorLedger(String m, String content) => extra++;
  @override
  void onRelationshipLedger(String m, String content) => extra++;
  @override
  void onSuspicionLedger(String m, String content) => extra++;
  @override
  void onReview(String c, Map<String, dynamic> review) => extra++;
  @override
  void onContentRuleViolations(List<Map<String, dynamic>> violations) =>
      extra++;
}
