// Synthetic B1 device entry only. Production main never imports this file.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:drift/drift.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'api.dart';
import 'application/chat_configuration.dart';
import 'application/chat_session.dart';
import 'application/chat_draft_file_store.dart';
import 'core/engine.dart';
import 'core/db/app_database.dart' show ConversationsCompanion;
import 'ui/chat/chat_page.dart';
import 'ui/chat/muse_chat_app.dart';

class _DeviceAccess extends ChatConfigurationAccess {
  final File control;
  _DeviceAccess(super.api, this.control);
  Future<String> mode() async => await control.exists()
      ? ((jsonDecode(await control.readAsString()) as Map)['mode'] as String? ??
          '')
      : '';
  @override
  Future<void> writeWorldbooks(String sid, List<String> ids) async {
    final flag = await mode();
    if (flag == 'fail-before') {
      throw const FileSystemException('synthetic B1 before-write failure');
    }
    if (flag == 'conflict') {
      // Synthetic competing writer: changes only this dedicated fixture DB.
      await api.updateSessionWorldbookIds(
          sid, [...mountBase!.manualIds!, 'b1-concurrent']);
    }
    await super.writeWorldbooks(sid, ids);
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final docs = await getApplicationDocumentsDirectory();
  final root = Directory(p.join(docs.path, 'w3_b1_acceptance'));
  await root.create(recursive: true);
  final engine =
      await Engine.initForTesting(filePath: p.join(root.path, 'fixture.db'));
  final api = ApiClient.forDatabase(engine.db);
  if ((await api.listSessions()).isEmpty) {
    final novel = await api.createNovel(name: 'B1 · 灯塔小说', data: {});
    final other = await api.createNovel(name: 'B1 · 其他小说', data: {});
    final global = await api.saveWorldbook(name: 'B1 全局灯塔原件', entries: []);
    final own = await api.saveWorldbook(
        novelId: novel,
        name: 'B1 本小说私有世界书——关于海边灯塔、雾夜航线与守望人的长名称',
        entries: [
          {'uid': 'b1', 'constant': true, 'content': 'B1 合成设定'}
        ]);
    await api.saveWorldbook(novelId: novel, name: 'B1 本小说港口规则', entries: []);
    final foreign =
        await api.saveWorldbook(novelId: other, name: '不得显示的外作书名', entries: [
      {'content': '不得显示的外作正文'}
    ]);
    final card = (await api.createCard({
      'name': 'B1 灯塔向导',
      'description': '独立验收资料',
      'default_model_id': 'mock:b1'
    }))['id'] as String;
    final bad = (await api.createCard({
      'name': 'B1 旧绑定向导',
      'default_model_id': 'mock:b1',
      'worldbook_ids': [foreign],
      'character_book': {
        'entries': [
          {
            'nested': {'worldbook_id': foreign}
          }
        ]
      }
    }))['id'] as String;
    await api.createSession(
        mode: 'single',
        memberIds: [card],
        novelId: novel,
        name: 'B1 ① 小说合法挂载',
        worldbookIds: [own]);
    await api.createSession(
        mode: 'single',
        memberIds: [card],
        name: 'B1 ② 独立游戏',
        worldbookIds: [global]);
    await api.createSession(
        mode: 'single',
        memberIds: [bad],
        novelId: novel,
        name: 'B1 ③ 历史异常来源',
        worldbookIds: [global, foreign, 'b1-missing'],
        worldbook: [
          {
            'nested': {
              'worldbook_ids': [foreign]
            }
          }
        ]);
    final malformed = (await api.createSession(
            mode: 'single',
            memberIds: [card],
            novelId: novel,
            name: 'B1 ④ 原始挂载损坏'))
        .id;
    await (engine.db.update(engine.db.conversations)
          ..where((t) => t.id.equals(malformed)))
        .write(const ConversationsCompanion(worldbookIds: Value('{broken')));
  }
  Future<void> projection() async {
    final rows = await engine.db.select(engine.db.conversations).get();
    await File(p.join(root.path, 'projection.json')).writeAsString(
        jsonEncode([
          for (final row in rows)
            {
              'id': row.id,
              'name': row.name,
              'manual': row.worldbookIds,
              'embedded': row.worldbook,
              'bindings': row.memberRevisions,
              'state': row.worldbookState
            },
        ]),
        flush: true);
  }

  Timer.periodic(const Duration(seconds: 2), (_) => projection());
  await projection();
  final opened = <String>{};
  runApp(MuseChatApp(
      api: api,
      versionHistory: MessageVersionHistory(engine.db),
      draftStore: ChatDraftFileStore(p.join(root.path, 'drafts')),
      onWorkspaceOpened: (w) async {
        if (opened.add(w.chat!.sessionId) && w.draft.isEmpty) {
          w.updateDraft('B1 未发送草稿：回到聊天后仍应保留。');
        }
      },
      chatPageBuilder: (w) => Builder(builder: (context) {
            final mq = MediaQuery.of(context);
            File(p.join(root.path, 'screen.json')).writeAsString(jsonEncode({
              'logical_width': mq.size.width,
              'logical_height': mq.size.height,
              'device_pixel_ratio': mq.devicePixelRatio,
              'font_scale_at_16': mq.textScaler.scale(16) / 16,
              'entry': 'main_worldbook_b1_acceptance.dart',
              'head': '007becddcf2f91ceb41d92d902b9cf325d552351',
              'source': 'B1 uncommitted candidate',
            }));
            return ChatPage(
                workspace: w,
                configurationAccess: _DeviceAccess(
                    api, File(p.join(root.path, 'control.json'))));
          })));
}
