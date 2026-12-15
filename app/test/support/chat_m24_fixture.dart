// Dedicated persistent M2-4 acceptance data. Never imported by production main.
import 'dart:io';
import 'package:drift/drift.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/models.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/core/chat/chat_recovery_identity.dart';
import 'package:muse_app/application/bootstrap.dart';
import 'package:muse_app/application/chat_recovery_store.dart';

Future<ApiClient> createChatM24Fixture(
    String path, ChatRecoveryStore recovery) async {
  final engine = await Engine.initForTesting(filePath: path);
  final api = ApiClient.forDatabase(engine.db);
  await recoverBusinessFiles(api);
  final cards = await api.listGameCards();
  if (!cards.any((c) => c.name == 'M24 · 开场回归')) {
    await api.createCard({
      'name': 'M24 · 开场回归',
      'default_model_id': 'mock:m24',
      'first_mes': '“慢慢写，我在这里。”',
      'alternate_greetings': [
        List.generate(
                10,
                (i) =>
                    '*第${i + 1}段，夜色中的纸页。*\n\n“这一段很长，我们可以慢慢往下读。不要急着回应，原来的话会留在这里。”')
            .join('\n\n'),
        '*灯火轻轻摇晃。*\n\n“换个开始，也保留你还没说完的话。”',
      ],
    });
  }
  if (cards.isNotEmpty) return api;
  final card = (await api.createCard({
    'name': '知遥',
    'first_mes': '“这次，写下你的原话。”',
    'default_model_id': 'mock:m24'
  }))['id'] as String;
  await api.startGameChat(
      operationId: 'm24-tail-user',
      cardId: card,
      name: 'M24 · 可编辑末句',
      opening: GameChatOpening.firstMes('“这次，写下你的原话。”'),
      initialUserMessage: 'M24_EDIT **原文**\n第二行\n\n空行保留');
  final versions = await api.createSession(
      mode: 'single',
      memberIds: [card],
      name: 'M24 · 回复版本',
      modelOverride: 'mock:m24');
  var order = 0;
  Future<void> row(String id, String role, String text,
      {String? group,
      int version = 0,
      bool selected = true,
      String status = 'complete'}) async {
    await engine.db.into(engine.db.messages).insert(MessagesCompanion.insert(
        id: id,
        sessionId: versions.id,
        role: role,
        content: Value(text),
        characterId: role == 'assistant' ? Value(card) : const Value.absent(),
        groupId: Value(group),
        version: Value(version),
        isSelected: Value(selected),
        provenance: Value('{"generation_status":"$status"}'),
        createdAt:
            Value(DateTime.utc(2026, 10, 25).add(Duration(seconds: order++)))));
  }

  await row('m24-history-user', 'user', '历史用户 **只读**\n保留换行');
  await row('m24-history-ai', 'assistant', '*旧剧情的旁白。*\n\n“这是历史回复。”');
  await row('m24-version-user', 'user', 'M24_VERSION_PROMPT ${'a' * 130}');
  await row('m24-v0', 'assistant', '*旧版本旁白*\n\n“旧版原文。”',
      group: 'm24-versions', selected: false, status: 'stopped');
  await row('m24-v1', 'assistant', '*当前版本旁白*\n\n“当前版原文。”',
      group: 'm24-versions', version: 1);
  final pending = await api.startGameChat(
      operationId: 'm24-pending',
      cardId: card,
      name: 'M24 · 待确认',
      opening: GameChatOpening.firstMes('待确认场景'),
      initialUserMessage: '已保存的用户句');
  await recovery.write('turn:${pending.sessionId}', {
    'identity':
        await ChatRecoveryIdentity(engine.db).formal(pending.sessionId, 'main'),
    'line': 'main',
    'kind': 'send',
    'content': 'M24_UNKNOWN_SUBMISSION',
  });
  return api;
}

class ChatM24Faults extends ApiChatGateway {
  final File marker;
  ChatM24Faults(super.api, String directory)
      : marker = File('$directory/m24_fault.txt');
  @override
  Future<ChatTurnResult> generate(ChatTurnRequest request,
      ChatCancellation cancellation, void Function(ChatEvent) onEvent) async {
    final point =
        await marker.exists() ? (await marker.readAsString()).trim() : '';
    if (point == 'generate-before' && request.skipUserSave) {
      // Explicitly a known pre-provider failure. No message was submitted.
      // ignore: avoid_print -- acceptance-only marker, never user text
      print('M24_FAULT generate-before');
      return const ChatTurnResult(
          outcome: ChatTurnOutcome.failed,
          error: 'M24 故障注入：生成前失败',
          retrySafe: true);
    }
    return super.generate(request, cancellation, onEvent);
  }

  @override
  Future<void> edit(String sid, String line, String mid, String content) async {
    final point =
        await marker.exists() ? (await marker.readAsString()).trim() : '';
    if (point == 'edit-before') {
      // ignore: avoid_print -- explicit acceptance-only fault, no text logged
      print('M24_FAULT edit-before');
      throw const FileSystemException('injected edit failure');
    }
    await super.edit(sid, line, mid, content);
    if (point == 'edit-after') {
      // ignore: avoid_print -- confirms the existing UPDATE ran inside rollback
      print('M24_FAULT edit-after');
      throw const FileSystemException('injected receipt failure');
    }
  }
}
