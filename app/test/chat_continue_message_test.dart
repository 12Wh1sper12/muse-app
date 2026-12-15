// 继续写（legacy 会话）：接着最后一条 AI 消息往下写，存成它的新版本。
// 严格会话的同一流程见 acceptance/phase2c_2_model_turn_test.dart。
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/effective_history.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/core/services/key_store.dart';
import 'package:muse_app/core/turn_repository.dart';

class _MemoryKeys implements KeyStoreBackend {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

void main() {
  setUp(() async {
    KeyStore.setBackendsForTesting(
        secret: _MemoryKeys(), preferences: _MemoryKeys());
    await Engine.initForTesting();
  });
  tearDown(() {
    Engine.reset();
    KeyStore.resetBackendsForTesting();
  });

  const cards = {
    'c1': {'name': 'Aria'}
  };

  Future<String> newSession(AppDatabase db) async {
    const id = 'continue-session';
    await db.into(db.conversations).insert(ConversationsCompanion.insert(
        id: id,
        memberIds: const Value('["c1"]'),
        speakerStrategy: const Value('manual')));
    return id;
  }

  Future<List<SpeakerResult>> say(AppDatabase db, String id, String text) =>
      handleUser(db,
          sessionId: id, content: text, cards: cards, defaultProvider: 'mock');

  Future<List<SpeakerResult>> continueWriting(
          AppDatabase db, String id, String target) =>
      handleUser(db,
          sessionId: id,
          content: '[CONTINUED]',
          cards: cards,
          defaultProvider: 'mock',
          speakerOverride: 'c1',
          onlySpeakerId: 'c1',
          skipUserSave: true,
          replyToMessageId: target,
          extendMessage: true);

  test('the continuation is appended to the reply as its next version',
      () async {
    final db = Engine.instance.db;
    final id = await newSession(db);
    final first = (await say(db, id, '你好')).single;

    final extended = (await continueWriting(db, id, first.messageId)).single;
    // The mock model echoes the last prompt message: the continue cue sent
    // after the whole reply so far.
    expect(extended.content, startsWith(first.content));
    expect(extended.content.substring(first.content.length),
        contains('你刚才说：[CONTINUED]'));

    final history = await readEffectiveHistory(db, id, 'main');
    expect(history.map((m) => m.role), ['user', 'assistant']);
    expect(history.last.content, extended.content);
    expect((history.last.groupId, history.last.version), (first.messageId, 1));
    // The original stays as version 0 and can be swiped back to.
    final original = await (db.select(db.messages)
          ..where((t) => t.id.equals(first.messageId)))
        .getSingle();
    expect((original.content, original.version, original.isSelected),
        (first.content, 0, false));
  });

  test('only the latest reply can be continued', () async {
    final db = Engine.instance.db;
    final id = await newSession(db);
    final first = (await say(db, id, '你好')).single;
    await say(db, id, '然后呢');
    final before = await readEffectiveHistory(db, id, 'main');

    await expectLater(continueWriting(db, id, first.messageId),
        throwsA(isA<TurnRepositoryScopeException>()));
    final after = await readEffectiveHistory(db, id, 'main');
    expect(after.map((m) => (m.id, m.content)),
        before.map((m) => (m.id, m.content)));
  });
}
