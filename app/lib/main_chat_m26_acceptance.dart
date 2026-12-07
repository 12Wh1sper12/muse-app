// Dedicated M2-6A device entry. Production main never imports this fixture.
// Uses its own chat_m26_* database/draft/recovery files; never touches the
// acceptance data of M2-3/M2-4/M2-5.
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'api.dart';
import 'application/chat_draft_file_store.dart';
import 'application/chat_recovery_store.dart';
import 'application/chat_verified_draft_store.dart';
import 'application/chat_session.dart';
import 'core/chat/chat_recovery_identity.dart';
import 'core/engine.dart';
import 'ui/chat/muse_chat_app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final dir = await getApplicationDocumentsDirectory();
  final engine = await Engine.initForTesting(
      filePath: p.join(dir.path, 'chat_m26_acceptance.db'));
  final api = ApiClient.forDatabase(engine.db);
  final audit = File(p.join(dir.path, 'm26_audit.jsonl'));
  var logQueue = Future<void>.value();
  Future<void> log(Map<String, dynamic> entry) {
    final line = '${jsonEncode({
          'at': DateTime.now().toUtc().toIso8601String(),
          ...entry
        })}\n';
    logQueue = logQueue.then((_) async {
      await audit.writeAsString(line, mode: FileMode.append, flush: true);
    });
    return logQueue;
  }

  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  var serial = 0;
  server.listen((request) async {
    final body = jsonDecode(await utf8.decoder.bind(request).join())
        as Map<String, dynamic>;
    final index = ++serial;
    await log({'http': index, 'body': body});
    request.response.headers.contentType =
        ContentType('text', 'event-stream', charset: 'utf-8');
    request.response.bufferOutput = false;
    final content = '*第 $index 次受控回复。故事留在同一页。*';
    request.response.write('data: ${jsonEncode({
          'choices': [
            {
              'delta': {'content': content}
            }
          ]
        })}\n\n');
    request.response.write(
        'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n');
    await request.response.close();
  });
  await const FlutterSecureStorage().write(
      key: 'base_url_m26device', value: 'http://127.0.0.1:${server.port}/v1');

  final recovery = ChatRecoveryStore(p.join(dir.path, 'chat_m26_recovery'));
  if ((await api.listGameCards()).isEmpty) {
    final card = (await api.createCard({
      'name': '守灯人 · M26A',
      'description': 'M26A_ROLE_REV0',
      'default_model_id': 'm26device:actor',
      'first_mes': '「灯下的开场，已在本页固定。」',
    }))['id'] as String;
    final receipt = await api.startGameChat(
        operationId: 'm26a-seed-1',
        cardId: card,
        opening: GameChatOpening.firstMes('「灯下的开场，已在本页固定。」'));
    await api.createStoryLineInSession(receipt.sessionId, '支线');
    await api.createSession(
        mode: 'group',
        memberIds: [card, card], // 同卡双席：仅用于空开场/多线展示
        name: 'M26A · 无开场群聊');
    await log({'seed': receipt.sessionId, 'lines': ['主线', '支线']});
  }
  final draftPath = p.join(dir.path, 'chat_m26_drafts');
  await log({'boot': true, 'database': 'chat_m26_acceptance.db'});
  runApp(MuseChatApp(
      api: api,
      versionHistory: MessageVersionHistory(engine.db),
      draftStore: ChatVerifiedDraftStore(ChatDraftFileStore(draftPath),
          recovery, ChatRecoveryIdentity(engine.db),
          directoryPath: draftPath),
      recoveryStore: recovery,
      onWorkspaceOpened: (w) async {
        final c = w.chat;
        if (c == null) return;
        await log({
          'opened': c.sessionId,
          'line': c.state.storyLineId,
          'lineName': c.state.storyLineName,
          'openingFound': w.savedOpening.found,
        });
        c.addListener(() {
          log({
            'state': c.sessionId,
            'line': c.state.storyLineId,
            'lineName': c.state.storyLineName,
            'phase': c.state.phase.name,
            'count': c.state.messages.length,
            'feedback': c.state.feedback?.message
          });
        });
      }));
}
