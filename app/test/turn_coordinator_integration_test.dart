import 'dart:convert';

import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/api.dart';
import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/llm/llm.dart';
import 'package:muse_app/core/turn_coordinator.dart';
import 'package:muse_app/core/turn_commit_buffer.dart';
import 'package:muse_app/core/turn_repository.dart';
import 'package:muse_app/core/turn_run_protocol.dart';

void main() {
  late AppDatabase db;
  late TurnRepository repository;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repository = TurnRepository(db);
  });

  tearDown(() => db.close());

  for (final persistText in [true, false]) {
    test('200 回调只落一条 provisional 事件（保存正文 = $persistText）', () async {
      const sessionId = 'fragmented-session';
      const runId = 'fragmented-run';
      await db.into(db.conversations).insert(ConversationsCompanion.insert(id: sessionId));
      final callbacks = <String>[];
      const token = '正文样本';
      final result = await TurnCoordinator(repository: repository, ownerId: 'owner')
          .execute(
        sessionId: sessionId, storyLineId: 'main', runId: runId,
        attemptId: 'fragmented-attempt',
        persistProvisionalText: persistText,
        events: _RecordingEvents(callbacks),
        produce: (events) async {
          events.onSpeakerStart('c1', 'A');
          for (var i = 0; i < 200; i++) {
            events.onToken('c1', token);
          }
          expect(callbacks.where((kind) => kind == 'token'), hasLength(200));
          events.onSpeakerEnd('c1', '', '');
          return const [];
        },
      );
      expect(result.state.phase, TurnRunPhase.committed);
      final journal = await repository.readEvents(runId);
      final sample = journal.where((e) => e.kind == TurnEventKind.provisionalToken).single;
      final payload = sample.payload as Map;
      expect(payload['speakerId'], 'c1');
      expect(payload['text'], persistText ? (token * 200).substring(0, 512) : '');
      expect(journal.map((e) => e.sequence),
          List.generate(journal.length, (i) => journal.first.sequence + i));

      final api = ApiClient.forDatabase(db);
      final snapshot = await api.exportAll();
      expect(jsonDecode(snapshot)['formatVersion'], 6);
      final restored = AppDatabase.forValidation();
      addTearDown(restored.close);
      await ApiClient.forDatabase(restored).importAll(snapshot);
      final roundTrip = await TurnRepository(restored).readEvents(runId);
      expect(roundTrip.map((e) => e.sequence), journal.map((e) => e.sequence));
      expect(roundTrip.where((e) => e.kind == TurnEventKind.provisionalToken).single.payload,
          sample.payload);
    });
  }

  test('real handleUser path commits journal before durable callbacks',
      () async {
    const sessionId = 'session-integration';
    await db.into(db.conversations).insert(ConversationsCompanion.insert(
          id: sessionId,
          memberIds: const Value('["c1"]'),
          storyLines: Value(jsonEncode({
            'current_id': 'line-b',
            'lines': [
              {'id': 'main', 'name': '主线'},
              {'id': 'line-b', 'name': '支线'},
            ],
          })),
        ));

    final callbackKinds = <String>[];
    final results = await handleUser(
      db,
      sessionId: sessionId,
      content: 'hello',
      cards: const {
        'c1': {'name': 'A'},
      },
      defaultProvider: 'mock',
      // Passing the default story id exercises the active-line lookup in the
      // real handler; the coordinator must capture line-b.
      events: _RecordingEvents(callbackKinds),
      turnCoordinator: TurnCoordinator(
        repository: repository,
        ownerId: 'integration-owner',
      ),
      runId: 'run-integration',
      attemptId: 'attempt-integration',
    );

    expect(results, hasLength(1));
    final run = await repository.getRun('run-integration');
    expect(run?.phase, TurnRunPhase.committed);
    expect(run?.sessionId, sessionId);
    expect(run?.storyLineId, 'line-b');
    expect(callbackKinds, containsAll(<String>['speaker_end', 'done']));

    final messages = await (db.select(db.messages)
          ..where((t) => t.sessionId.equals(sessionId)))
        .get();
    expect(messages.map((message) => message.role), ['user', 'assistant']);
    expect(
        messages.every((message) => message.storyLineId == 'line-b'), isTrue);

    final journal = await repository.readEvents('run-integration');
    expect(journal.every((event) => event.storyLineId == 'line-b'), isTrue);
    expect(journal.any((event) => event.kind == TurnEventKind.provisionalToken),
        isTrue);
    expect(journal.last.kind, TurnEventKind.turnCompleted);
    expect(journal.last.semantics, TurnEventSemantics.committed);
  });

  test(
      'provider failure exposes only retryable failure and no durable callback',
      () async {
    final callbacks = <String>[];
    final result = await TurnCoordinator(
      repository: repository,
      ownerId: 'provider-owner',
    ).execute(
      sessionId: 'session-provider-failure',
      storyLineId: 'line-a',
      runId: 'run-provider-failure',
      attemptId: 'attempt-provider-failure',
      events: _RecordingEvents(callbacks),
      produce: (_) async {
        throw StateError('provider down');
      },
    );

    expect(result.state.phase, TurnRunPhase.failed);
    expect(result.state.canRetry, isTrue);
    expect(callbacks, containsAll(<String>['error', 'done']));
    expect(callbacks, isNot(contains('speaker_end')));
    final journal = await repository.readEvents('run-provider-failure');
    expect(
        journal.any((event) => event.kind == TurnEventKind.turnFailed), isTrue);
    expect(journal.any((event) => event.kind == TurnEventKind.turnCompleted),
        isFalse);
  });

  test('CAS conflict drops deferred speaker callback and remains scoped',
      () async {
    final callbacks = <String>[];
    final result = await TurnCoordinator(
      repository: repository,
      ownerId: 'conflict-owner',
    ).execute(
      sessionId: 'session-conflict',
      storyLineId: 'line-a',
      runId: 'run-conflict',
      attemptId: 'attempt-conflict',
      events: _RecordingEvents(callbacks),
      produce: (events) async {
        events.onSpeakerEnd('c1', 'message-conflict', 'provisional');
        // Simulate a legacy writer advancing the guarded session revision
        // between acquire and the short commit transaction.
        await db.customStatement(
          'UPDATE turn_session_revisions SET revision = 1 WHERE session_id = ?',
          ['session-conflict'],
        );
        return const [];
      },
    );

    expect(result.commit?.status, TurnCommitStatus.revisionConflict);
    expect(result.state.phase, TurnRunPhase.conflicted);
    expect(callbacks, containsAll(<String>['error', 'done']));
    expect(callbacks, isNot(contains('speaker_end')));
    final journal = await repository.readEvents('run-conflict');
    expect(journal.every((event) => event.sessionId == 'session-conflict'),
        isTrue);
    expect(journal.any((event) => event.kind == TurnEventKind.turnCompleted),
        isFalse);
  });

  test('producer failure rolls back buffered messages', () async {
    const sessionId = 'session-buffer-failure';
    final buffer =
        TurnCommitBuffer(sessionId: sessionId, storyLineId: 'line-a');
    final result = await TurnCoordinator(
      repository: repository,
      ownerId: 'buffer-failure-owner',
    ).execute(
      sessionId: sessionId,
      storyLineId: 'line-a',
      runId: 'run-buffer-failure',
      attemptId: 'attempt-buffer-failure',
      commitBuffer: buffer,
      produce: (events) async {
        // This effect was produced before the provider failed. It is
        // provisional and must be removed with the failed attempt.
        events.onSpeakerEnd('c1', 'provider-effect', 'partial');
        buffer.insertMessage(
          id: 'message-buffer-failure',
          sessionId: sessionId,
          storyLineId: 'line-a',
          values: MessagesCompanion.insert(
            id: 'message-buffer-failure',
            sessionId: sessionId,
            role: 'assistant',
            content: const Value('must rollback'),
            storyLineId: const Value('line-a'),
          ),
        );
        throw StateError('provider down');
      },
    );

    expect(result.state.phase, TurnRunPhase.failed);
    expect(
        await (db.select(db.messages)
              ..where((t) => t.id.equals('message-buffer-failure')))
            .get(),
        isEmpty);
    expect(
        await repository.getEffect('run-buffer-failure', 'provider-effect'),
        isNull);
  });

  test(
      'a new attempt drops retained effects after commit failure before retry',
      () async {
    const sessionId = 'session-commit-retry';
    // Force the first short commit to fail while applying its message. The
    // transaction must roll back the message and leave only a staged effect;
    // the next attempt must not inherit that effect with a new producer and
    // buffer.
    await db.into(db.messages).insert(MessagesCompanion.insert(
          id: 'old-message',
          sessionId: sessionId,
          role: 'assistant',
          content: const Value('already durable'),
          storyLineId: const Value('line-a'),
        ));
    final oldBuffer = TurnCommitBuffer(
      sessionId: sessionId,
      storyLineId: 'line-a',
    )..insertMessage(
        id: 'old-message',
        sessionId: sessionId,
        storyLineId: 'line-a',
        values: MessagesCompanion.insert(
          id: 'old-message',
          sessionId: sessionId,
          role: 'assistant',
          content: const Value('must roll back'),
          storyLineId: const Value('line-a'),
        ),
      );

    final first = await TurnCoordinator(
      repository: repository,
      ownerId: 'retry-owner',
    ).execute(
      sessionId: sessionId,
      storyLineId: 'line-a',
      runId: 'commit-retry-run',
      attemptId: 'commit-retry-attempt-1',
      commitBuffer: oldBuffer,
      produce: (events) async {
        events.onSpeakerEnd('c1', 'old-message', 'must roll back');
        return const [];
      },
    );
    expect(first.state.phase, TurnRunPhase.failed);
    expect(await repository.getEffect('commit-retry-run', 'old-message'),
        isNot(isNull),
        reason: 'commit failure retains a key for same-attempt DB retry');
    expect(
      await (db.select(db.messages)
            ..where((t) => t.id.equals('old-message')))
          .get(),
      hasLength(1),
    );

    final newBuffer = TurnCommitBuffer(
      sessionId: sessionId,
      storyLineId: 'line-a',
    )..insertMessage(
        id: 'new-message',
        sessionId: sessionId,
        storyLineId: 'line-a',
        values: MessagesCompanion.insert(
          id: 'new-message',
          sessionId: sessionId,
          role: 'assistant',
          content: const Value('new producer'),
          storyLineId: const Value('line-a'),
        ),
      );
    final second = await TurnCoordinator(
      repository: repository,
      ownerId: 'retry-owner',
    ).execute(
      sessionId: sessionId,
      storyLineId: 'line-a',
      runId: 'commit-retry-run',
      attemptId: 'commit-retry-attempt-2',
      commitBuffer: newBuffer,
      produce: (events) async {
        events.onSpeakerEnd('c1', 'new-message', 'new producer');
        return const [];
      },
    );
    expect(second.state.phase, TurnRunPhase.committed,
        reason: second.state.errorCode);
    expect(await repository.getEffect('commit-retry-run', 'old-message'),
        isNull,
        reason: 'old attempt effect cannot become a ghost committed effect');
    expect(
      await (db.select(db.messages)
            ..where((t) => t.sessionId.equals(sessionId)))
          .get(),
      hasLength(2),
    );
    expect((await repository.getEffect('commit-retry-run', 'new-message'))?
        ['status'], 'committed');
  });

  test('cancellation keeps tokens provisional and never replays speaker end',
      () async {
    final callbacks = <String>[];
    final cancel = CancelToken();
    final result = await TurnCoordinator(
      repository: repository,
      ownerId: 'cancel-owner',
    ).execute(
      sessionId: 'session-cancel',
      storyLineId: 'line-a',
      runId: 'run-cancel-integration',
      attemptId: 'attempt-cancel-integration',
      events: _RecordingEvents(callbacks),
      cancelToken: cancel,
      produce: (events) async {
        events.onToken('c1', 'partial');
        events.onSpeakerEnd('c1', 'message-cancelled', 'partial');
        cancel.cancel();
        return const [];
      },
    );

    expect(result.state.phase, TurnRunPhase.cancelled);
    expect(callbacks, contains('token'));
    expect(callbacks, contains('done'));
    expect(callbacks, isNot(contains('speaker_end')));
    final journal = await repository.readEvents('run-cancel-integration');
    expect(journal.any((event) => event.kind == TurnEventKind.turnCompleted),
        isFalse);
    expect(journal.any((event) => event.kind == TurnEventKind.turnCancelled),
        isTrue);
  });
}

class _RecordingEvents implements GenerationEvents {
  final List<String> values;

  _RecordingEvents(this.values);

  @override
  void onSpeakerStart(String characterId, String characterName) {
    values.add('speaker_start');
  }

  @override
  void onToken(String characterId, String token) {
    values.add('token');
  }

  @override
  void onSpeakerEnd(String characterId, String messageId, String content) {
    values.add(messageId.isEmpty ? 'discarded' : 'speaker_end');
  }

  @override
  void onChoices(List<Map<String, String>> choices) {
    values.add('choices');
  }

  @override
  void onError(String content) {
    values.add('error');
  }

  @override
  void onDone() {
    values.add('done');
  }

  @override
  void onContentRuleViolations(List<Map<String, dynamic>> violations) {}

  @override
  void onReview(String characterId, Map<String, dynamic> review) {}

  @override
  void onActorStateUpdate(List<Map<String, dynamic>> updates) {}

  @override
  void onDiceResult(String characterId, String messageId, String content) {}

  @override
  void onMonologue(String characterId, String messageId, String content) {}

  @override
  void onDirectorLedger(String messageId, String content) {}

  @override
  void onRelationshipLedger(String messageId, String content) {}

  @override
  void onSuspicionLedger(String messageId, String content) {}
}
