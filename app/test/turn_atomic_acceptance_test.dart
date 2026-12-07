import 'dart:convert';

import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/llm/llm.dart';
import 'package:muse_app/core/turn_commit_buffer.dart';
import 'package:muse_app/core/turn_coordinator.dart';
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

  test('real handleUser rolls back all messages when the second role fails',
      () async {
    const sessionId = 'multi-fail-session';
    await _insertSession(db, sessionId, ['c1', 'c2'], strategy: 'all');

    final result = await handleUser(
      db,
      sessionId: sessionId,
      content: 'hello both',
      cards: const {
        'c1': {'name': 'One'},
        // A malformed second-role output script throws after the first role
        // has produced output, giving a deterministic producer failure.
        'c2': {
          'name': 'Two',
          'regex_scripts': ['malformed']
        },
      },
      defaultProvider: 'mock',
      turnCoordinator:
          TurnCoordinator(repository: repository, ownerId: 'owner'),
      runId: 'multi-fail-run',
      attemptId: 'multi-fail-attempt',
    );

    expect(result, isEmpty);
    final messages = await (db.select(db.messages)
          ..where((t) => t.sessionId.equals(sessionId)))
        .get();
    expect(messages, isEmpty,
        reason: 'user and first-role rows must stay in the buffer');
    expect((await repository.getRun('multi-fail-run'))?.phase,
        TurnRunPhase.failed);
  });

  test(
      'real handleUser rolls back all messages when cancellation starts at role two',
      () async {
    const sessionId = 'multi-cancel-session';
    await _insertSession(db, sessionId, ['c1', 'c2'], strategy: 'all');
    final cancel = CancelToken();
    final callback = _CancelAtSpeaker(cancel, 'c2');

    final result = await handleUser(
      db,
      sessionId: sessionId,
      content: 'stop after first speaker',
      cards: const {
        'c1': {'name': 'One'},
        'c2': {'name': 'Two'},
      },
      defaultProvider: 'mock',
      events: callback,
      cancelToken: cancel,
      turnCoordinator:
          TurnCoordinator(repository: repository, ownerId: 'owner'),
      runId: 'multi-cancel-run',
      attemptId: 'multi-cancel-attempt',
    );

    // The coordinator only returns committed SpeakerResults.
    expect(result, isEmpty);
    final messages = await (db.select(db.messages)
          ..where((t) => t.sessionId.equals(sessionId)))
        .get();
    expect(messages, isEmpty);
    expect((await repository.getRun('multi-cancel-run'))?.phase,
        TurnRunPhase.cancelled);
    expect(callback.speakers, containsAll(<String>['c1', 'c2']));
  });

  test(
      'regenerate failure and cancellation preserve source selection and branch',
      () async {
    const sessionId = 'regenerate-rollback-session';
    await _insertSession(db, sessionId, ['c1']);
    await db.into(db.messages).insert(MessagesCompanion.insert(
          id: 'source',
          sessionId: sessionId,
          role: 'assistant',
          characterId: const Value('c1'),
          content: const Value('original'),
          isSelected: const Value(true),
          storyLineId: const Value('main'),
        ));

    final failed = await handleUser(
      db,
      sessionId: sessionId,
      content: 'retry',
      cards: const {
        'c1': {
          'name': 'One',
          'regex_scripts': ['malformed']
        },
      },
      defaultProvider: 'mock',
      replyToMessageId: 'source',
      skipUserSave: true,
      turnCoordinator:
          TurnCoordinator(repository: repository, ownerId: 'owner-f'),
      runId: 'regenerate-fail-run',
      attemptId: 'regenerate-fail-attempt',
    );
    expect(failed, isEmpty);
    var source = await _message(db, 'source');
    expect(source.isSelected, isTrue);
    expect(source.groupId, isNull);
    expect(source.version, 0);
    expect(await _messagesFor(db, sessionId), hasLength(1));

    final cancel = CancelToken();
    final cancelled = await handleUser(
      db,
      sessionId: sessionId,
      content: 'cancel retry',
      cards: const {
        'c1': {'name': 'One'}
      },
      defaultProvider: 'mock',
      replyToMessageId: 'source',
      skipUserSave: true,
      cancelToken: cancel,
      events: _CancelImmediately(cancel),
      turnCoordinator:
          TurnCoordinator(repository: repository, ownerId: 'owner-c'),
      runId: 'regenerate-cancel-run',
      attemptId: 'regenerate-cancel-attempt',
    );
    expect(cancelled, isEmpty);
    source = await _message(db, 'source');
    expect(source.isSelected, isTrue);
    expect(source.groupId, isNull);
    expect(await _messagesFor(db, sessionId), hasLength(1));
  });

  test(
      'successful regeneration atomically upgrades source and inserts selected branch',
      () async {
    const sessionId = 'regenerate-success-session';
    await _insertSession(db, sessionId, ['c1']);
    await db.into(db.messages).insert(MessagesCompanion.insert(
          id: 'source-success',
          sessionId: sessionId,
          role: 'assistant',
          characterId: const Value('c1'),
          content: const Value('original'),
          isSelected: const Value(true),
          storyLineId: const Value('main'),
        ));

    final result = await handleUser(
      db,
      sessionId: sessionId,
      content: 'new branch',
      cards: const {
        'c1': {'name': 'One'}
      },
      defaultProvider: 'mock',
      replyToMessageId: 'source-success',
      skipUserSave: true,
      turnCoordinator:
          TurnCoordinator(repository: repository, ownerId: 'owner'),
      runId: 'regenerate-success-run',
      attemptId: 'regenerate-success-attempt',
    );

    expect(result, hasLength(1));
    final rows = await _messagesFor(db, sessionId);
    expect(rows, hasLength(2));
    final source = rows.singleWhere((row) => row.id == 'source-success');
    final replacement = rows.singleWhere((row) => row.id != 'source-success');
    expect(source.groupId, 'source-success');
    expect(source.version, 0);
    expect(source.isSelected, isFalse);
    expect(replacement.groupId, 'source-success');
    expect(replacement.version, 1);
    expect(replacement.isSelected, isTrue);
    expect((await repository.getRun('regenerate-success-run'))?.phase,
        TurnRunPhase.committed);
  });

  test('CAS conflict leaves buffered messages and effects unapplied', () async {
    const sessionId = 'cas-message-session';
    final buffer =
        TurnCommitBuffer(sessionId: sessionId, storyLineId: 'line-a');
    final acquired = await repository.acquire(
      sessionId: sessionId,
      storyLineId: 'line-a',
      runId: 'cas-message-run',
      ownerId: 'owner',
    );
    await repository.startAttempt(
        runId: 'cas-message-run', ownerId: 'owner', attemptId: 'attempt');
    final effect = _effect('cas-message-run', 'attempt',
        sessionId: sessionId, storyLineId: 'line-a');
    await repository.stageEffect(effect, ownerId: 'owner');
    buffer.insertMessage(
      id: 'cas-message',
      sessionId: sessionId,
      storyLineId: 'line-a',
      values: MessagesCompanion.insert(
        id: 'cas-message',
        sessionId: sessionId,
        role: 'assistant',
        content: const Value('must not apply'),
        storyLineId: const Value('line-a'),
      ),
    );
    await repository.beginCommit(
        runId: 'cas-message-run', ownerId: 'owner', attemptId: 'attempt');
    await db.customStatement(
      'UPDATE turn_session_revisions SET revision = 1 WHERE session_id = ?',
      [sessionId],
    );
    final result = await repository.commit(
      runId: 'cas-message-run',
      ownerId: 'owner',
      attemptId: 'attempt',
      baseRevision: acquired.baseRevision,
      messageBuffer: buffer,
    );
    expect(result.status, TurnCommitStatus.revisionConflict);
    expect(await _messagesFor(db, sessionId), isEmpty);
    expect((await repository.getRun('cas-message-run'))?.phase,
        TurnRunPhase.conflicted);
  });

  test(
      'duplicate commit is idempotent and does not insert the buffered row twice',
      () async {
    const sessionId = 'duplicate-session';
    final buffer =
        TurnCommitBuffer(sessionId: sessionId, storyLineId: 'line-a');
    final acquired = await repository.acquire(
      sessionId: sessionId,
      storyLineId: 'line-a',
      runId: 'duplicate-run',
      ownerId: 'owner',
    );
    await repository.startAttempt(
        runId: 'duplicate-run', ownerId: 'owner', attemptId: 'attempt');
    await repository.stageEffect(
        _effect('duplicate-run', 'attempt',
            sessionId: sessionId, storyLineId: 'line-a'),
        ownerId: 'owner');
    buffer.insertMessage(
      id: 'duplicate-message',
      sessionId: sessionId,
      storyLineId: 'line-a',
      values: MessagesCompanion.insert(
        id: 'duplicate-message',
        sessionId: sessionId,
        role: 'assistant',
        content: const Value('once'),
        storyLineId: const Value('line-a'),
      ),
    );
    await repository.beginCommit(
        runId: 'duplicate-run', ownerId: 'owner', attemptId: 'attempt');
    final first = await repository.commit(
      runId: 'duplicate-run',
      ownerId: 'owner',
      attemptId: 'attempt',
      baseRevision: acquired.baseRevision,
      messageBuffer: buffer,
    );
    final second = await repository.commit(
      runId: 'duplicate-run',
      ownerId: 'owner',
      attemptId: 'attempt',
      baseRevision: acquired.baseRevision,
      messageBuffer: buffer,
    );
    expect(first.status, TurnCommitStatus.committed);
    expect(second.status, TurnCommitStatus.committed);
    expect(await _messagesFor(db, sessionId), hasLength(1));
  });

  test('commit rejects a message buffer from another session or story line',
      () async {
    final acquired = await repository.acquire(
      sessionId: 'scope-session',
      storyLineId: 'line-a',
      runId: 'scope-run',
      ownerId: 'owner',
    );
    await repository.startAttempt(
        runId: 'scope-run', ownerId: 'owner', attemptId: 'attempt');
    await repository.stageEffect(
      _effect('scope-run', 'attempt',
          sessionId: 'scope-session', storyLineId: 'line-a'),
      ownerId: 'owner',
    );
    final wrongBuffer =
        TurnCommitBuffer(sessionId: 'other-session', storyLineId: 'line-other');
    wrongBuffer.insertMessage(
      id: 'scope-leak',
      sessionId: 'other-session',
      storyLineId: 'line-other',
      values: MessagesCompanion.insert(
        id: 'scope-leak',
        sessionId: 'other-session',
        role: 'assistant',
        content: const Value('scope leak'),
        storyLineId: const Value('line-other'),
      ),
    );
    await repository.beginCommit(
        runId: 'scope-run', ownerId: 'owner', attemptId: 'attempt');

    expect(
      () => repository.commit(
        runId: 'scope-run',
        ownerId: 'owner',
        attemptId: 'attempt',
        baseRevision: acquired.baseRevision,
        messageBuffer: wrongBuffer,
      ),
      throwsA(isA<TurnRepositoryScopeException>()),
    );
    expect(await _messagesFor(db, 'other-session'), isEmpty);
  });

  test('update companion cannot mutate message identity columns', () {
    final buffer = TurnCommitBuffer(sessionId: 'session', storyLineId: 'line');
    expect(
      () => buffer.updateMessage(
        id: 'message',
        sessionId: 'session',
        storyLineId: 'line',
        values: const MessagesCompanion(
          id: Value('other-id'),
          sessionId: Value('other-session'),
          storyLineId: Value('other-line'),
          content: Value('changed'),
        ),
      ),
      throwsStateError,
    );
  });

  test('message apply rollback can retry after terminal-event builder failure',
      () async {
    const sessionId = 'event-retry-session';
    final buffer =
        TurnCommitBuffer(sessionId: sessionId, storyLineId: 'line-a');
    final acquired = await repository.acquire(
      sessionId: sessionId,
      storyLineId: 'line-a',
      runId: 'event-retry-run',
      ownerId: 'owner',
    );
    await repository.startAttempt(
        runId: 'event-retry-run', ownerId: 'owner', attemptId: 'attempt');
    await repository.stageEffect(
      _effect('event-retry-run', 'attempt',
          sessionId: sessionId, storyLineId: 'line-a'),
      ownerId: 'owner',
    );
    buffer.insertMessage(
      id: 'event-retry-message',
      sessionId: sessionId,
      storyLineId: 'line-a',
      values: MessagesCompanion.insert(
        id: 'event-retry-message',
        sessionId: sessionId,
        role: 'assistant',
        content: const Value('retry me'),
        storyLineId: const Value('line-a'),
      ),
    );
    await repository.beginCommit(
        runId: 'event-retry-run', ownerId: 'owner', attemptId: 'attempt');

    expect(
      () => repository.commit(
        runId: 'event-retry-run',
        ownerId: 'owner',
        attemptId: 'attempt',
        baseRevision: acquired.baseRevision,
        messageBuffer: buffer,
        buildTerminalEvents: (_, __) => throw StateError('event sink down'),
      ),
      throwsStateError,
    );
    expect(await _messagesFor(db, sessionId), isEmpty);
    expect((await repository.getRun('event-retry-run'))?.phase,
        TurnRunPhase.committing);

    final retry = await repository.commit(
      runId: 'event-retry-run',
      ownerId: 'owner',
      attemptId: 'attempt',
      baseRevision: acquired.baseRevision,
      messageBuffer: buffer,
    );
    expect(retry.status, TurnCommitStatus.committed);
    expect(await _messagesFor(db, sessionId), hasLength(1));
  });
}

TurnEffect _effect(String runId, String attempt,
        {required String sessionId, required String storyLineId}) =>
    TurnEffect(
      effectId: 'effect-$runId',
      runId: runId,
      attemptId: attempt,
      storyLineId: storyLineId,
      kind: 'assistant_message',
      fingerprint: 'fingerprint-$runId',
    );

Future<void> _insertSession(AppDatabase db, String id, List<String> members,
    {String strategy = 'manual'}) async {
  await db.into(db.conversations).insert(ConversationsCompanion.insert(
        id: id,
        memberIds: Value(jsonEncode(members)),
        speakerStrategy: Value(strategy),
      ));
}

Future<Message> _message(AppDatabase db, String id) =>
    (db.select(db.messages)..where((t) => t.id.equals(id))).getSingle();

Future<List<Message>> _messagesFor(AppDatabase db, String sessionId) =>
    (db.select(db.messages)..where((t) => t.sessionId.equals(sessionId))).get();

class _CancelAtSpeaker implements GenerationEvents {
  final CancelToken token;
  final String target;
  final List<String> speakers = [];

  _CancelAtSpeaker(this.token, this.target);

  @override
  void onSpeakerStart(String characterId, String characterName) {
    speakers.add(characterId);
    if (characterId == target) token.cancel();
  }

  @override
  void onToken(String characterId, String token) {}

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

  @override
  void onSpeakerEnd(String characterId, String messageId, String content) {}
  @override
  void onChoices(List<Map<String, String>> choices) {}
  @override
  void onError(String content) {}
  @override
  void onDone() {}
}

class _CancelImmediately extends _CancelAtSpeaker {
  _CancelImmediately(CancelToken token) : super(token, 'c1');
}
