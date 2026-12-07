// B2-3 synthetic Android fixture. Not imported by production main.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:drift/drift.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'api.dart';
import 'application/chat_draft_file_store.dart';
import 'application/chat_session.dart';
import 'core/db/app_database.dart' show MessagesCompanion, WorldbooksCompanion;
import 'core/engine.dart';
import 'ui/muse_app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final docs = await getApplicationDocumentsDirectory();
  final root = Directory(p.join(docs.path, 'w3_b2_3_20261105'));
  await root.create(recursive: true);
  final engine =
      await Engine.initForTesting(filePath: p.join(root.path, 'fixture.db'));
  final api = ApiClient.forDatabase(engine.db);
  final manifest = File(p.join(root.path, 'manifest.json'));
  if (!await manifest.exists()) {
    final a = await api.createNovel(
        name: '雾港来信——灯塔、漫长航线与守望人的小说 A', description: 'B2-3 独立合成小说。', data: {});
    final b = await api.createNovel(name: '没有游戏会话的小说 B', data: {});
    final source = await api.saveWorldbook(
        name: '01 灯塔与雾港——关于远海航线、古老城邦和守望者的一部很长名称世界书',
        description: '长描述：${List.filled(6, '航海者在这里留下世界的地理、历史与规则。').join('\n')}',
        entries: [
          {'uid': 'synthetic-entry', 'content': '合成的雾港设定'}
        ]);
    final protected =
        await api.saveWorldbook(name: '02 正被引用的航海规则', entries: []);
    final broken =
        await api.saveWorldbook(name: '03 entries 无法解析的旧资料', entries: []);
    final badMode =
        await api.saveWorldbook(name: '04 加载模式不合法的旧资料', entries: []);
    final own =
        await api.copyGlobalWorldbookToNovel(novelId: a, sourceId: source);
    final privateBroken =
        await api.saveWorldbook(novelId: a, name: 'A 的异常私有书', entries: []);
    await (engine.db.update(engine.db.worldbooks)
          ..where((t) => t.id.isIn([broken, privateBroken])))
        .write(const WorldbooksCompanion(entries: Value('{synthetic-broken')));
    await (engine.db.update(engine.db.worldbooks)
          ..where((t) => t.id.equals(badMode)))
        .write(const WorldbooksCompanion(loadMode: Value('invalid-mode')));
    final card = (await api
        .createCard({'name': '灯塔向导', 'first_mes': '雾港的灯仍亮着。'}))['id'] as String;
    final session = await api.createSession(
        mode: 'single',
        memberIds: [card],
        name: 'B2-3 草稿与挂载回归',
        worldbookIds: [protected]);
    await engine.db.into(engine.db.messages).insert(MessagesCompanion.insert(
        id: 'b2-3-message',
        sessionId: session.id,
        role: 'assistant',
        characterId: Value(card),
        content: const Value('灯塔的光照过窗沿。世界书管理应保留这段聊天和未发草稿。')));
    await manifest.writeAsString(
        jsonEncode({
          'novelA': a,
          'novelB': b,
          'source': source,
          'protected': protected,
          'broken': broken,
          'badMode': badMode,
          'own': own,
          'session': session.id,
          'card': card
        }),
        flush: true);
  }
  var writingProjection = false;
  Future<void> projection() async {
    if (writingProjection) return;
    writingProjection = true;
    try {
      final books = await engine.db.select(engine.db.worldbooks).get();
      final sessions = await engine.db.select(engine.db.conversations).get();
      final snapshot = {
        'worldbooks': books
            .map((b) => {
                  'id': b.id,
                  'name': b.name,
                  'novelId': b.novelId,
                  'entries': b.entries,
                  'loadMode': b.loadMode
                })
            .toList(),
        'sessions': sessions
            .map((s) => {
                  'id': s.id,
                  'worldbookIds': s.worldbookIds,
                  'memberRevisions': s.memberRevisions
                })
            .toList()
      };
      await File(p.join(root.path, 'projection.json'))
          .writeAsString(jsonEncode(snapshot), flush: true);
      MediaQueryData? metrics;
      void visit(Element e) {
        if (e.widget is MediaQuery) metrics ??= (e.widget as MediaQuery).data;
        e.visitChildren(visit);
      }

      WidgetsBinding.instance.rootElement?.visitChildren(visit);
      if (metrics != null) {
        await File(p.join(root.path, 'screen.json')).writeAsString(jsonEncode({
          'entry': 'main_worldbook_b2_acceptance.dart',
          'logical_width': metrics!.size.width,
          'logical_height': metrics!.size.height,
          'dpr': metrics!.devicePixelRatio,
          'scaled_font_12': metrics!.textScaler.scale(12),
          'scaled_font_16': metrics!.textScaler.scale(16),
          'scaled_font_24': metrics!.textScaler.scale(24),
          'textScaler': metrics!.textScaler.toString()
        }));
      }
    } finally {
      writingProjection = false;
    }
  }

  Timer.periodic(const Duration(seconds: 2), (_) => projection());
  runApp(MuseApp(
      api: api,
      versionHistory: MessageVersionHistory(engine.db),
      draftStore: ChatDraftFileStore(p.join(root.path, 'drafts')),
      environmentLabel: 'B2-3 合成验证'));
}
