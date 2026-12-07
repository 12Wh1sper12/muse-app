import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

import 'api.dart';
import 'application/bootstrap.dart';
import 'application/chat_draft_file_store.dart';
import 'application/chat_recovery_store.dart';
import 'application/chat_session.dart';
import 'application/chat_verified_draft_store.dart';
import 'core/card_art.dart';
import 'core/chat/chat_recovery_identity.dart';
import 'core/chat/story_line.dart' show encodeStoryLineState;
import 'core/db/app_database.dart';
import 'core/effective_history.dart';
import 'core/engine.dart';
import 'core/llm/chat_params.dart';
import 'core/services/key_store.dart';
import 'ui/muse_app.dart';

const _dataDir = String.fromEnvironment('PHASE4B_DATA_DIR',
    defaultValue: 'phase4b_acceptance');
const _router = String.fromEnvironment('PHASE4B_ROUTER_URL',
    defaultValue: 'http://127.0.0.1:3425/v1');
const _primary = String.fromEnvironment('PHASE4B_PRIMARY_MODEL',
    defaultValue: 'minimax-code/MiniMax-M3.1-Flash');
const _secondary = String.fromEnvironment('PHASE4B_SECONDARY_MODEL',
    defaultValue: 'grok/grok-4.7@500k');
const _apiKey =
    String.fromEnvironment('PHASE4B_API_KEY', defaultValue: 'local-router');
const _emptyKeys = bool.fromEnvironment('PHASE4B_EMPTY_KEYS');
const _legacyUpgrade = String.fromEnvironment('PHASE4B_SEED_LEGACY_UPGRADE');

// The acceptance target uses the same Android app ID and KeyStore as Muse.
// Give the storage plugin a separate preference file before any reads/writes.
class _AcceptanceBinding extends WidgetsFlutterBinding {
  @override
  BinaryMessenger createBinaryMessenger() =>
      _AcceptanceMessenger(super.createBinaryMessenger());
}

class _AcceptanceMessenger implements BinaryMessenger {
  _AcceptanceMessenger(this.delegate);

  final BinaryMessenger delegate;
  static const _codec = StandardMethodCodec();

  @override
  Future<ByteData?>? send(String channel, ByteData? message) {
    if (channel == 'plugins.it_nomads.com/flutter_secure_storage' &&
        message != null) {
      final call = _codec.decodeMethodCall(message);
      final arguments = Map<Object?, Object?>.of(call.arguments as Map);
      arguments['options'] = {
        ...?arguments['options'] as Map?,
        'sharedPreferencesName': '${_dataDir}_secure_storage',
        'preferencesKeyPrefix': _dataDir,
      };
      message = _codec.encodeMethodCall(MethodCall(call.method, arguments));
    }
    return delegate.send(channel, message);
  }

  @override
  void setMessageHandler(String channel, MessageHandler? handler) =>
      delegate.setMessageHandler(channel, handler);

  @override
  @Deprecated('Use ServicesBinding.instance.channelBuffers.push.')
  Future<void> handlePlatformMessage(
      String channel, ByteData? data, PlatformMessageResponseCallback? callback) async {
    ServicesBinding.instance.channelBuffers.push(channel, data, (response) {
      callback?.call(response);
    });
  }
}

Future<void> main() async {
  if (!Platform.isAndroid) {
    throw UnsupportedError('The Phase 4b acceptance target requires Android.');
  }
  if (!RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(_dataDir) ||
      const {'muse', 'chat_drafts', 'chat_recovery'}.contains(_dataDir)) {
    throw ArgumentError(
        'PHASE4B_DATA_DIR must identify an isolated directory.');
  }
  final binding = _AcceptanceBinding();
  final docs = await getApplicationDocumentsDirectory();
  final root = await Directory(p.join(docs.path, _dataDir)).create();
  final file = File(p.join(root.path, 'phase4b.db'));
  final sourceVersion = switch (_legacyUpgrade) {
    '' => null,
    'v25' => 25,
    'v27' => 27,
    'v29' => 29,
    _ => throw ArgumentError('Invalid PHASE4B_SEED_LEGACY_UPGRADE'),
  };
  if (sourceVersion != null && !await file.exists()) {
    await _writeHistoricalDatabase(file, sourceVersion);
  }
  final engine = await Engine.initForTesting(filePath: file.path);
  final db = engine.db;
  final art = await Directory(p.join(root.path, 'card_art')).create();
  final draftsPath =
      (await Directory(p.join(root.path, 'drafts')).create()).path;
  final recoveryPath =
      (await Directory(p.join(root.path, 'recovery')).create()).path;
  final api = _AcceptanceApi(db, root, art);
  await recoverBusinessFiles(api);

  final manifest = File(p.join(root.path, 'manifest.json'));
  if (!await manifest.exists()) {
    if (!_emptyKeys) await _configureModels();
    final fixtures = <String, Object?>{'migration_seed': sourceVersion};
    if (sourceVersion == null) {
      fixtures.addAll(await _seedFixtures(db, api));
      await _writeFile(File(p.join(root.path, 'strict_snapshot_v30.json')),
          await api.exportAll());
    }
    await _writeFile(manifest, jsonEncode(fixtures));
  }

  final drafts = ChatDraftFileStore(draftsPath);
  await drafts.pruneTempFiles();
  final recovery = ChatRecoveryStore(recoveryPath);
  final status = _AcceptanceStatus(db, root);
  binding.addObserver(status);
  await status.write();
  runApp(MuseApp(
    api: api,
    versionHistory: MessageVersionHistory(db),
    environmentLabel: 'Phase 4b 验收库',
    recoveryStore: recovery,
    draftStore: ChatVerifiedDraftStore(
        drafts, recovery, ChatRecoveryIdentity(db),
        directoryPath: draftsPath),
  ));
  binding.addPostFrameCallback((_) => status.refresh());
  Timer.periodic(const Duration(seconds: 2), (_) => status.refresh());
}

class _AcceptanceApi extends ApiClient {
  _AcceptanceApi(super.db, Directory root, Directory art)
      : _covers = CardArtStore(root.path, subdir: novelCoverDir),
        super.forDatabase(
          cardArtStore: CardArtStore(root.path, subdir: p.basename(art.path)),
          strictSessionAllowed: (_) => true,
        );

  final CardArtStore _covers;

  @override
  Future<CardArtStore?> get coverStore async => _covers;
}

Future<void> _configureModels() async {
  await KeyStore.writeBaseUrl('openai', _router);
  await KeyStore.write('openai', _apiKey);
  await KeyStore.writeModelEntriesStrict([
    for (final model in {_primary, _secondary})
      {
        'id': 'openai:$model',
        'provider': 'openai',
        'model': model,
        'enabled': true,
      },
  ]);
  await KeyStore.writeDefaultModel('openai:$_primary');
}

Future<Map<String, Object?>> _seedFixtures(AppDatabase db, ApiClient api) =>
    db.transaction(() async {
      final novel = await api
          .createNovel(name: 'Phase 4b · 雨夜档案馆', data: {'mode': 'group'});
      await api.createChapter(
        novelId: novel,
        title: '第一章 雨夜来客',
        content: '\u3000\u3000雨点敲在档案馆的铁皮屋顶上，像一场迟到的掌声。\n\n'
            '\u3000\u3000林砚合上借阅簿，水珠顺着旧油布伞的伞骨滴在石阶上。她抬头看见二楼阅览室的暖灯还亮着。\n\n'
            '\u3000\u3000“你终于来了。”书架后传来一个低沉的声音，“机械钟停在午夜十二点，比约定晚了七分钟。”\n\n'
            '\u3000\u3000她握紧了口袋里的那张编号卡片，指尖微微发凉。“这本借阅簿的最后一页，是你撕掉的吗？”\n\n'
            '\u3000\u3000整个档案室安静得只能听见窗外连绵的雨声。',
      );
      await api.createChapter(
        novelId: novel,
        title: '第二章 停摆的机械钟',
        content: '\u3000\u3000金库门后的空气带着陈年纸张与松节油的气味。周野蹲在铁柜旁，用手电筒扫过最后一排编号。\n\n'
            '\u3000\u3000“这本账册被人撕掉了最后两页。”他说，“不过封底还留着半枚火漆印。”',
      );
      final cards = <String>[];
      for (final (name, persona, secret, model) in [
        ('林砚', '冷静分析，先核实证据，再提出判断。', 'VAULT_CODE_ALPHA_9173', _primary),
        ('周野', '直率冲动，倾向先行动，说话简短。', 'LEDGER_KEY_BETA_4826', _primary),
        ('沈青', '敏锐的档案员，常留意物件和记录里的细节。', 'CIPHER_SIGIL_GAMMA_6351', _secondary),
      ]) {
        final card = await api.createCard({
          'name': name,
          'description': persona,
          'private': secret,
          'default_model_id': 'openai:$model',
        }, novelId: novel);
        cards.add(card['id'] as String);
      }
      final book = await api.saveWorldbook(
        novelId: novel,
        name: '雨夜档案馆规则',
        entries: [
          {
            'uid': 'phase4b-vault',
            'constant': true,
            'keys': ['档案馆', '金库'],
            'content': '金库的机械钟停在午夜十二点。验收时可修改这段内容。',
          }
        ],
      );

      Future<String> group(ApiClient client, String name) async =>
          (await client.createSession(
            mode: 'group',
            memberIds: cards,
            novelId: novel,
            name: name,
            speakerStrategy: 'all',
            worldbookIds: [book],
          ))
              .id;

      final strict = await group(api, 'Phase 4b · Strict 群聊验收');
      final long = await group(api, 'Phase 4b · 长会话性能验收');
      final legacy = await group(
          ApiClient.forDatabase(db, strictSessionAllowed: (_) => false),
          'Phase 4b · 旧会话升级验收');
      for (final session in [strict, long, legacy]) {
        await api.updateChatParams(session, const ChatParams(maxTokens: 4096));
      }
      await _seedLegacyHistory(db, legacy);
      await withEffectiveHistoryMutation(db, long, 'main', () async {
        final now = DateTime.now().toUtc();
        await db.batch((batch) {
          batch.insertAll(db.messages, [
            for (var i = 0; i < 110; i++)
              MessagesCompanion.insert(
                id: 'phase4b-long-$i',
                sessionId: long,
                role: i.isEven ? 'user' : 'assistant',
                characterId:
                    Value(i.isEven ? null : cards[(i ~/ 2) % cards.length]),
                content: Value(i.isEven
                    ? '第 ${i ~/ 2 + 1} 轮，翻开下一页。这里记录了什么？'
                    : '窗外的雨没有停。“第 ${i ~/ 2 + 1} 页夹着一张借阅单，”她低声说，“有人在右下角标了日期，又用墨水划掉了一个名字。”'),
                createdAt: Value(now.subtract(Duration(minutes: 120 - i))),
              ),
          ]);
        });
      });
      // Seed 4 story lines on `long` so the 3-row scrollable top drawer is demonstrable.
      const longLines = StoryLineState(lines: [
        StoryLine(id: 'main', name: '主线', createdAt: '2026-01-01T00:00:00Z'),
        StoryLine(
            id: 'alley',
            name: '雨夜暗巷支线',
            createdAt: '2026-01-02T00:00:00Z'),
        StoryLine(
            id: 'clock',
            name: '机械钟真相线',
            createdAt: '2026-01-03T00:00:00Z'),
        StoryLine(
            id: 'basement',
            name: '档案馆地下室',
            createdAt: '2026-01-04T00:00:00Z'),
      ]);
      await (db.update(db.conversations)..where((row) => row.id.equals(long)))
          .write(ConversationsCompanion(
        storyLines: Value(encodeStoryLineState(longLines)),
      ));
      return {
        'strict': strict,
        'legacy': legacy,
        'long': long,
        'worldbook': book
      };
    });

Future<void> _seedLegacyHistory(AppDatabase db, String session) async {
  const lines = StoryLineState(lines: [
    StoryLine(id: 'main', name: '主线', createdAt: '2026-01-01T00:00:00Z'),
    StoryLine(id: 'branch_b', name: '侧线 B', createdAt: '2026-01-01T00:00:00Z'),
  ]);
  await (db.update(db.conversations)..where((row) => row.id.equals(session)))
      .write(ConversationsCompanion(
    storyLines: Value(encodeStoryLineState(lines)),
    memory: const Value('旧共享摘要：档案馆曾在雨夜关门。'),
  ));
  for (final line in lines.lines) {
    await db.into(db.memories).insert(MemoriesCompanion.insert(
          id: 'phase4b-memory-${line.id}',
          sessionId: session,
          storyLineId: Value(line.id),
          content: Value('未经分类的旧档案 · ${line.name}'),
        ));
    await withEffectiveHistoryMutation(db, session, line.id, () async {
      await db.into(db.messages).insert(MessagesCompanion.insert(
            id: 'phase4b-history-${line.id}',
            sessionId: session,
            storyLineId: Value(line.id),
            role: 'user',
            content: Value('我在${line.name}打开档案。'),
          ));
    });
  }
}

Future<void> _writeHistoricalDatabase(File file, int version) async {
  final staging = await file.parent.createTemp('migration_seed_');
  try {
    final staged = File(p.join(staging.path, p.basename(file.path)));
    await _seedHistoricalSchema(staged, version);
    await staged.rename(file.path);
  } finally {
    await staging.delete(recursive: true);
  }
}

Future<void> _seedHistoricalSchema(File staged, int version) async {
  final db = AppDatabase.forTesting(NativeDatabase(staged));
  try {
    final api = ApiClient.forDatabase(db, strictSessionAllowed: (_) => false);
    final card = await api.createCard({'name': '旧档案馆守门人'});
    final session = await api.createSession(
        mode: 'single',
        memberIds: [card['id'] as String],
        name: 'Phase 4b · 物理 v$version 升级');
    await _seedLegacyHistory(db, session.id);
    await db.customSelect('PRAGMA wal_checkpoint(TRUNCATE)').get();
  } finally {
    await db.close();
  }
  final old = sqlite.sqlite3.open(staged.path);
  try {
    old.execute('BEGIN');
    old.execute('DROP TRIGGER conversations_v30_validate_insert');
    old.execute('DROP TRIGGER conversations_v30_validate_update');
    for (final column in [
      'isolation_mode',
      'isolation_decision',
      'isolation_revision',
      'isolation_pending_lines',
      'isolation_restore_pending_lines',
      'isolation_bootstrap_lines',
      'archived_legacy_memory',
      'isolation_recovery_bindings',
      if (version < 29) 'strict_model_overrides',
    ]) {
      old.execute('ALTER TABLE conversations DROP COLUMN $column');
    }
    if (version < 29) {
      old.execute('DROP TABLE quarantine_audits');
      old.execute('ALTER TABLE messages RENAME TO seed_messages');
      old.execute('''
        CREATE TABLE messages (
          id TEXT NOT NULL PRIMARY KEY, session_id TEXT NOT NULL, role TEXT NOT NULL,
          character_id TEXT, content TEXT NOT NULL DEFAULT '', model_id TEXT,
          provenance TEXT, group_id TEXT, version INTEGER NOT NULL DEFAULT 0,
          is_selected INTEGER NOT NULL DEFAULT 1 CHECK (is_selected IN (0, 1)),
          variant TEXT, story_line_id TEXT NOT NULL DEFAULT 'main',
          created_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER)),
          UNIQUE (group_id, version)
        )
      ''');
      const columns = 'rowid, id, session_id, role, character_id, content, '
          'model_id, provenance, group_id, version, is_selected, variant, story_line_id, created_at';
      old.execute('INSERT INTO messages ($columns) SELECT $columns FROM seed_messages');
      old.execute('DROP TABLE seed_messages');
    }
    if (version == 25) {
      for (final table in [
        'character_agent_states',
        'character_private_summaries',
        'character_agent_bindings',
        'conversation_public_summaries',
      ]) {
        old.execute('DROP TABLE $table');
      }
      old.execute(
          'ALTER TABLE turn_story_revisions DROP COLUMN non_append_revision');
      // Pre-v26 memories had no story-line or ownership provenance.
      old.execute('ALTER TABLE memories RENAME TO seed_memories');
      old.execute('''
        CREATE TABLE memories (
          id TEXT NOT NULL PRIMARY KEY, session_id TEXT NOT NULL, character_id TEXT,
          content TEXT NOT NULL DEFAULT '', embedding TEXT NOT NULL DEFAULT '[]',
          importance REAL NOT NULL DEFAULT 0.0,
          importance_dims TEXT NOT NULL DEFAULT '{}', prev_id TEXT,
          is_superseded INTEGER NOT NULL DEFAULT 0 CHECK (is_superseded IN (0, 1)),
          created_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER))
        )
      ''');
      const columns =
          'rowid, id, session_id, character_id, content, embedding, '
          'importance, importance_dims, prev_id, is_superseded, created_at';
      old.execute(
          'INSERT INTO memories ($columns) SELECT $columns FROM seed_memories');
      old.execute('DROP TABLE seed_memories');
    }
    old.userVersion = version;
    old.execute('COMMIT');
    old.execute('PRAGMA journal_mode=DELETE');
  } finally {
    old.dispose();
  }
}

Future<void> _writeFile(File file, String text) async {
  final staged =
      await File('${file.path}.tmp').writeAsString(text, flush: true);
  await staged.rename(file.path);
}

class _AcceptanceStatus with WidgetsBindingObserver {
  _AcceptanceStatus(this.db, this.root);

  final AppDatabase db;
  final Directory root;
  bool _writing = false;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => refresh();

  @override
  void didChangeMetrics() => refresh();

  void refresh() => unawaited(write().catchError((Object error) {
        debugPrint('Phase 4b status write failed: ${error.runtimeType}');
      }));

  Future<void> write() async {
    if (_writing) return;
    _writing = true;
    try {
      final data = await db.transaction(() async {
        final schema = await db.customSelect('PRAGMA user_version').getSingle();
        final sessions = await db.customSelect('''
          SELECT c.id, c.name, c.mode, c.isolation_mode, c.isolation_decision,
                 c.isolation_revision, c.isolation_pending_lines,
                 COUNT(m.id) AS message_count,
                 COUNT(CASE WHEN m.visibility = 'quarantined' THEN 1 END)
                   AS quarantined_count
            FROM conversations c LEFT JOIN messages m ON c.id = m.session_id
           GROUP BY c.id ORDER BY c.id
        ''').get();
        final revisions = await db.customSelect('''
          SELECT session_id, story_line_id, revision, non_append_revision
            FROM turn_story_revisions ORDER BY session_id, story_line_id
        ''').get();
        final agents = await db.customSelect('''
          SELECT session_id, story_line_id, character_id, revision
            FROM character_agent_states ORDER BY session_id, story_line_id, character_id
        ''').get();
        return {
          'user_version': schema.read<int>('user_version'),
          'sessions': sessions.map((row) => row.data).toList(),
          'history_revisions': revisions.map((row) => row.data).toList(),
          'agent_revisions': agents.map((row) => row.data).toList(),
        };
      });
      final binding = WidgetsBinding.instance;
      final view = binding.platformDispatcher.implicitView;
      final metrics = view == null ? null : MediaQueryData.fromView(view);
      final encoded = jsonEncode({
        ...data,
        'lifecycle': binding.lifecycleState?.name,
        'screen': {
          'logical_width': metrics?.size.width,
          'logical_height': metrics?.size.height,
          'dpr': metrics?.devicePixelRatio,
          'scaled_font_16': metrics?.textScaler.scale(16),
        },
      });
      await _writeFile(File(p.join(root.path, 'status.json')), encoded);
    } finally {
      _writing = false;
    }
  }
}
