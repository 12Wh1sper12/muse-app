import 'dart:async';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/llm/llm.dart';
import 'package:muse_app/core/turn_commit_buffer.dart';
import 'package:muse_app/core/turn_coordinator.dart';
import 'package:muse_app/core/turn_repository.dart';
import 'package:muse_app/core/turn_run_protocol.dart';
import 'support/turn_live_fixture.dart';

void main() {
  for (final stage in [
    'stage',
    'begin',
    'append',
    'before-transaction',
    'in-transaction'
  ]) {
    test('cancel at $stage observes actual business transaction boundary',
        () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final cancel = CancelToken();
      final repo = _BarrierRepo(db, stage, cancel);
      try {
        await seedTurnLiveFixture(db);
        final before = await liveBusinessRows(db);
        final running = handleUser(db,
            sessionId: 's1',
            content: 'hello',
            cards: const {},
            cancelToken: cancel,
            turnCoordinator: TurnCoordinator(repository: repo, ownerId: 'o'),
            runId: 'r',
            attemptId: 'a');
        await repo.entered.future;
        if (stage != 'in-transaction') cancel.cancel();
        repo.release.complete();
        final results = await running;
        final durable = stage == 'in-transaction';
        expect(results, durable ? hasLength(2) : isEmpty);
        expect((await repo.getRun('r'))!.phase,
            durable ? TurnRunPhase.committed : TurnRunPhase.cancelled);
        if (!durable) expect(await liveBusinessRows(db), before);
        expect(
            (await repo.readEvents('r'))
                .where((e) => e.kind == TurnEventKind.turnCompleted),
            durable ? hasLength(1) : isEmpty);
        expect(
            (await repo.readEvents('r'))
                .where((e) => e.kind == TurnEventKind.turnCancelled),
            durable ? isEmpty : hasLength(1));
      } finally {
        await db.close();
      }
    });
  }
}

class _BarrierRepo extends TurnRepository {
  final String stage;
  final CancelToken token;
  final entered = Completer<void>(), release = Completer<void>();
  bool paused = false;
  _BarrierRepo(super.db, this.stage, this.token);
  Future<void> pause(String at) async {
    if (paused || stage != at) return;
    paused = true;
    entered.complete();
    await release.future;
  }

  @override
  Future<TurnEffectStageResult> stageEffect(TurnEffect effect,
      {required String ownerId}) async {
    final result = await super.stageEffect(effect, ownerId: ownerId);
    await pause('stage');
    return result;
  }

  @override
  Future<void> beginCommit(
      {required String runId,
      required String ownerId,
      required String attemptId}) async {
    await super
        .beginCommit(runId: runId, ownerId: ownerId, attemptId: attemptId);
    await pause('begin');
  }

  @override
  Future<List<TurnRepositoryEventResult>> appendEvents(
      Iterable<TurnEvent> events) async {
    final result = await super.appendEvents(events);
    await pause('append');
    return result;
  }

  @override
  Future<TurnCommitResult> commit(
      {required String runId,
      required String ownerId,
      required String attemptId,
      required TurnRevision baseRevision,
      TurnCommitBuffer? messageBuffer,
      TurnCommitEventBuilder? buildTerminalEvents,
      void Function()? onTransactionStart}) async {
    await pause('before-transaction');
    return super.commit(
        runId: runId,
        ownerId: ownerId,
        attemptId: attemptId,
        baseRevision: baseRevision,
        messageBuffer: messageBuffer,
        buildTerminalEvents: buildTerminalEvents,
        onTransactionStart: () {
          onTransactionStart?.call();
          if (stage == 'in-transaction') {
            token.cancel();
            entered.complete();
          }
        });
  }
}
