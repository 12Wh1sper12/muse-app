import 'dart:convert';
import 'dart:io';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/turn_commit_buffer.dart';
import 'package:muse_app/core/turn_repository.dart';
import 'package:muse_app/core/turn_working_copy.dart';
import 'turn_live_fixture.dart';

void main() {
  final outPath = Platform.environment['MUSE_TASK5_OUT'];
  test('explicit desktop working-copy performance measurements', () async {
    final records = <Map<String, Object?>>[];
    for (final sizes in [
      [200, 100],
      [1000, 400],
      [3000, 1000]
    ]) {
      final dir = await Directory.systemTemp.createTemp('muse_task5_perf_');
      final file = File('${dir.path}/isolated.sqlite');
      final db = AppDatabase.forTesting(NativeDatabase(file));
      try {
        final embedding =
            jsonEncode(List<double>.generate(384, (i) => (i % 20) / 20));
        await db.transaction(() => seedTurnLiveFixture(db,
            messageCount: sizes[0],
            memoryCount: sizes[1],
            memoryEmbedding: embedding));
        final repo = TurnRepository(db);
        final measurements = <Map<String, Object?>>[];
        final rows = await liveBusinessRows(db);
        for (var iteration = 0; iteration < 5; iteration++) {
          final runId = 'perf-$iteration';
          final run = await repo.acquire(
              sessionId: 's1', storyLineId: 'main', runId: runId, ownerId: 'o');
          await repo.startAttempt(runId: runId, ownerId: 'o', attemptId: 'a');
          final clock = Stopwatch()..start();
          final copy = await TurnWorkingCopy.capture(db,
              sessionId: 's1', storyLineId: 'main', cards: const {});
          final capture = clock.elapsedMicroseconds;
          clock.reset();
          await copy.db.into(copy.db.messages).insert(MessagesCompanion.insert(
              id: 'new-$iteration',
              sessionId: 's1',
              role: 'assistant',
              content: const Value('One final reply'),
              storyLineId: const Value('main')));
          clock.reset();
          final patch = await copy.freeze();
          final freeze = clock.elapsedMicroseconds;
          await copy.close();
          final buffer = TurnCommitBuffer(sessionId: 's1', storyLineId: 'main')
            ..attachBusinessPatch(patch);
          await repo.stageEffect(patch.effect(runId, 'a'), ownerId: 'o');
          await repo.beginCommit(runId: runId, ownerId: 'o', attemptId: 'a');
          clock.reset();
          expect(
              (await repo.commit(
                      runId: runId,
                      ownerId: 'o',
                      attemptId: 'a',
                      baseRevision: run.baseRevision,
                      messageBuffer: buffer))
                  .didCommit,
              true);
          measurements.add({
            'iteration': iteration,
            'capture_ms': capture / 1000,
            'freeze_ms': freeze / 1000,
            'commit_ms': clock.elapsedMicroseconds / 1000
          });
        }
        records.add({
          'pid': pid,
          'platform': Platform.operatingSystem,
          'build': 'desktop Flutter tester debug',
          'messages': sizes[0],
          'own_memories': sizes[1],
          'shared_memories': 1,
          'embedding_dimensions': 384,
          'source_json_bytes': utf8.encode(jsonEncode(rows)).length,
          'sqlite_file_bytes': await file.length(),
          'measurements': measurements
        });
      } finally {
        await db.close();
        await dir.delete(recursive: true);
      }
    }
    await File('$outPath/performance-desktop-worker.json')
        .writeAsString(const JsonEncoder.withIndent('  ').convert(records));
    stdout.writeln(
        'Captured/froze/committed three quantified file-DB fixtures, five runs each.');
  }, skip: outPath == null, timeout: const Timeout(Duration(minutes: 4)));
}
