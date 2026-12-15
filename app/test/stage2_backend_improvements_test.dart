import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/llm/resolve.dart';
import 'package:muse_app/core/services/key_store.dart';
import 'package:muse_app/core/turn_working_copy.dart';
import 'package:muse_app/core/writing.dart';

class _SelectLog extends QueryInterceptor {
  final statements = <String>[];

  @override
  Future<List<Map<String, Object?>>> runSelect(
      QueryExecutor executor, String sql, List<Object?> args) {
    statements.add(sql);
    return executor.runSelect(sql, args);
  }
}

class _MemoryKeyStore implements KeyStoreBackend {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}

void main() {
  test('bookshelf reads six projections and preserves counts and timestamps',
      () async {
    final log = _SelectLog();
    final db = AppDatabase.forTesting(NativeDatabase.memory().interceptWith(log));
    addTearDown(db.close);
    final api = ApiClient.forDatabase(db);
    final createdAt = DateTime.utc(2026, 1, 1, 10);
    final chapterBody = '正文' * 32000;
    await db.batch((batch) {
      batch.insertAll(db.scenarios, [
        ScenariosCompanion.insert(
          id: 'novel',
          name: '作品',
          description: const Value('简介'),
          cover: const Value('cover.png'),
          data: const Value('{"version":2,"mode":"group","speakerStrategy":42}'),
        ),
        ScenariosCompanion.insert(
          id: 'empty',
          name: '空作品',
          data: const Value('{"version":2}'),
          createdAt: Value(createdAt),
        ),
        ScenariosCompanion.insert(
          id: 'legacy', name: '旧剧本', data: const Value('{"version":1}'),
        ),
      ]);
      batch.insertAll(db.conversations, [
        ConversationsCompanion.insert(id: 'one', novelId: const Value('novel')),
        ConversationsCompanion.insert(id: 'two', novelId: const Value('novel')),
        ConversationsCompanion.insert(id: 'unassigned'),
        ConversationsCompanion.insert(id: 'legacy-chat', novelId: const Value('legacy')),
      ]);
      batch.insertAll(db.characterCards, [
        CharacterCardsCompanion.insert(
            id: 'private-card', name: '私有', novelId: const Value('novel')),
        CharacterCardsCompanion.insert(id: 'global-card', name: '全局'),
      ]);
      batch.insertAll(db.worldbooks, [
        WorldbooksCompanion.insert(
            id: 'private-book', name: '私有', novelId: const Value('novel')),
        WorldbooksCompanion.insert(id: 'global-book', name: '全局'),
      ]);
      batch.insertAll(db.manuscriptChapters, [
        for (final (id, title, day) in [('old', '续写位置', 2), ('new', '最新章节', 3)])
          ManuscriptChaptersCompanion.insert(
            id: id,
            novelId: 'novel',
            title: title,
            content: Value(chapterBody),
            summary: Value(chapterBody),
            updatedAt: Value(DateTime.utc(2026, 1, day, 10)),
          ),
      ]);
    });
    final chapters = {
      for (final c in await api.listChapters('novel')) c['id']: c,
    };
    final empty = await (db.select(db.scenarios)
          ..where((t) => t.id.equals('empty')))
        .getSingle();
    log.statements.clear();

    final fallback = await api.listNovels();
    expect(log.statements, hasLength(6));
    expect(log.statements.where((sql) => sql.contains('COUNT(*)')), hasLength(3));
    expect(log.statements.singleWhere((sql) => sql.contains('manuscript_chapters')),
        startsWith('SELECT id, novel_id, title, updated_at FROM manuscript_chapters'));
    expect(fallback, [
      {
        'id': 'novel',
        'name': '作品',
        'description': '简介',
        'kind': 'book',
        'cover': 'cover.png',
        'mode': 'group',
        'speakerStrategy': '42',
        'conversation_count': 2,
        'card_count': 1,
        'worldbook_count': 1,
        'recent_chapter': '最新章节',
        'updated_at': chapters['new']!['updated_at'],
      },
      {
        'id': 'empty',
        'name': '空作品',
        'description': '',
        'kind': 'book',
        'cover': null,
        'mode': 'single',
        'speakerStrategy': 'manual',
        'conversation_count': 0,
        'card_count': 0,
        'worldbook_count': 0,
        'recent_chapter': null,
        'updated_at': empty.createdAt.toIso8601String(),
      },
    ]);

    await api.rememberWritingChapter('novel', 'old');
    final recent = (await api.listNovels()).first;
    expect(recent['recent_chapter'], '续写位置');
    expect(recent['updated_at'], chapters['old']!['updated_at']);
    await db.update(db.writingWorkspaces).write(
        const WritingWorkspacesCompanion(chapterId: Value('missing')));
    await expectLater(api.listNovels(), throwsA(isA<WritingTargetMissing>()));
  });

  test('injected KeyStore backends isolate preferences and resolve a model',
      () async {
    final secrets = _MemoryKeyStore();
    final preferences = _MemoryKeyStore();
    KeyStore.setBackendsForTesting(secret: secrets, preferences: preferences);
    addTearDown(KeyStore.resetBackendsForTesting);
    await KeyStore.write('openai', 'in-memory-key');
    await KeyStore.writeBaseUrl('openai', 'https://example.com/v1');
    await KeyStore.writeDefaultModel('openai:fixture');
    await KeyStore.writeCustomProvidersStrict(['custom']);
    await KeyStore.writePref('theme', 'dark');

    final model = await resolveLlm(await defaultModelName());
    expect(model.id, 'openai');
    expect(model.model, 'fixture');
    expect(model.apiKey, 'in-memory-key');
    expect(model.baseUrl, 'https://example.com/v1');
    expect(await KeyStore.readCustomProvidersStrict(), ['custom']);
    expect(await KeyStore.readPref('theme'), 'dark');
    expect(secrets.values.containsKey('pref_theme'), isFalse);
    expect(preferences.values, {'pref_theme': 'dark'});

    await KeyStore.write('openai', '');
    await KeyStore.writePref('theme', '');
    expect(await KeyStore.readApiKeyStrict('openai'), isEmpty);
    expect(preferences.values, isEmpty);

    KeyStore.setBackendsForTesting(secret: secrets);
    await KeyStore.writePref('theme', 'light');
    expect(secrets.values['pref_theme'], 'light');
    expect(await KeyStore.readPref('theme'), 'light');
    expect(preferences.values, isEmpty);
  });

  test('TurnWorkingCopy captures and closes cleanly on background DriftIsolate',
      () async {
    final db = AppDatabase.forTesting(
      NativeDatabase.memory(),
      usesBackgroundWorkingCopy: true,
    );
    addTearDown(db.close);
    final api = ApiClient.forDatabase(db);
    final card = await api.createCard({'name': '孤立测试角色'});
    final cardId = card['id'] as String;
    final session = await api.createSession(mode: 'single', memberIds: [cardId]);
    final copy = await TurnWorkingCopy.capture(
      db,
      sessionId: session.id,
      storyLineId: 'main',
      cards: {cardId: card},
    );
    try {
      final rows = await copy.db.select(copy.db.conversations).get();
      expect(rows.single.id, session.id);
    } finally {
      await copy.close();
      await copy.close(); // idempotent close
    }
  });
}
