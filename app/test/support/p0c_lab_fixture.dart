// P0-c acceptance only: disposable in-memory SQLite, never the user's database.
import 'dart:convert';

import 'package:drift/drift.dart';

import 'package:muse_app/api.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/application/bootstrap.dart';
import 'package:muse_app/application/chat_session.dart';

const p0cParagraph = '*她拂去书页上的雨水，抬头望向窗外。*'
    '夜色沉在旧城的屋檐下，远处有钟声缓缓传来。'
    '“先别急着决定，”她说，“故事还有另一种可能。”';

class P0cLabGateway extends ApiChatGateway {
  P0cLabGateway(super.api);
  bool failNextSwitch = false;
  @override
  Future<void> switchVersion(
      String sid, String line, String group, int index) async {
    if (failNextSwitch) {
      failNextSwitch = false;
      throw StateError('受控故障：切换写入前失败');
    }
    await super.switchVersion(sid, line, group, index);
  }
}

class P0cLabFixture {
  final ChatController controller;
  final P0cLabGateway gateway;
  final AppDatabase db;
  const P0cLabFixture(this.controller, this.gateway, this.db);

  static Future<P0cLabFixture> create() async {
    final engine = await Engine.initForTesting();
    final db = engine.db;
    final api = ApiClient.forDatabase(db);
    await recoverBusinessFiles(api);
    final card =
        await api.createCard({'name': '闻笛', 'default_model_id': 'mock:p0c'});
    final id = card['id'] as String;
    final session = await api.startGameChat(
        operationId: 'p0c-acceptance',
        cardId: id,
        name: 'P0-c 隔离验收',
        opening: GameChatOpening.custom('“欢迎回来。” *她合上书。*'),
        initialUserMessage: '请继续这个故事。');
    final sid = session.sessionId;
    var order = 0;
    Future<void> row(String mid, String content,
        {String? group,
        int version = 0,
        bool selected = true,
        String? status,
        String role = 'assistant',
        String? variant}) async {
      await db.into(db.messages).insert(MessagesCompanion.insert(
            id: mid,
            sessionId: sid,
            role: role,
            content: Value(content),
            characterId: role == 'assistant' ? Value(id) : const Value.absent(),
            groupId: Value(group),
            version: Value(version),
            isSelected: Value(selected),
            variant: Value(variant),
            provenance: Value(jsonEncode({'generation_status': status})),
            createdAt: Value(DateTime.now().add(Duration(seconds: ++order))),
          ));
    }

    // Keep fixture order stable even when rewriting at the current wall clock.
    await (db.update(db.messages)..where((t) => t.sessionId.equals(sid)))
        .write(MessagesCompanion(createdAt: Value(DateTime.utc(2026, 1, 1))));
    await row('p0c-h0', '“我们曾在桥边相遇。”', group: 'p0c-history', selected: false);
    await row('p0c-h1', '“我们曾在书店相遇。”',
        group: 'p0c-history', version: 1, status: 'complete');
    // Long controlled input makes the real MockProvider stream long enough for
    // frame sampling and human/device cancellation. No external API is called.
    await row(
        'p0c-user', '请继续这个故事。\n${List.filled(80, p0cParagraph).join('\n\n')}',
        role: 'user');
    await row(
        'p0c-v0', '旧版本 · 已停止\n\n${List.filled(80, p0cParagraph).join('\n\n')}',
        group: 'p0c-tail', selected: false, status: 'stopped');
    await row('p0c-v1',
        '当前版本 · 书页的另一面\n\n${List.filled(8, p0cParagraph).join('\n\n')}',
        group: 'p0c-tail', version: 1, status: 'complete');
    await row('p0c-ledger', '旁路检定记录：只展示，不是 AI 正文。', variant: 'dice_check');
    // All seeded rows predate future generated versions.
    await db.customStatement(
        "UPDATE messages SET created_at = 1767225600 + rowid WHERE session_id = ?",
        [sid]);
    final gateway = P0cLabGateway(api);
    final c = ChatController(
        gateway: gateway,
        sessionId: sid,
        memberIds: [id],
        versionHistory: MessageVersionHistory(db));
    await c.initialize();
    return P0cLabFixture(c, gateway, db);
  }
}
