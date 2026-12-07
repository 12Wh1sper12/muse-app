// Dedicated M2-5 device entry. Production main never imports this fixture.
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
      filePath: p.join(dir.path, 'chat_m25_acceptance.db'));
  final api = ApiClient.forDatabase(engine.db);
  final audit = File(p.join(dir.path, 'm25_audit.jsonl'));
  final control = File(p.join(dir.path, 'm25_control.json'));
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

  Future<String> setting() async =>
      await control.exists() ? (await control.readAsString()).trim() : '';
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  var serial = 0;
  server.listen((request) async {
    final body = jsonDecode(await utf8.decoder.bind(request).join())
        as Map<String, dynamic>;
    final index = ++serial;
    final system = (body['messages'] as List)
        .where((m) => m['role'] == 'system')
        .map((m) => m['content'])
        .join('\n');
    final role = system.contains('M25_ROLE_B_REV0') ? '乙' : '甲';
    await log({'http': index, 'actor': role, 'body': body});
    request.response.headers.contentType =
        ContentType('text', 'event-stream', charset: 'utf-8');
    request.response.bufferOutput = false;
    try {
      final slow = await setting() == 'slow';
      final content = '*$role 拨亮纸页旁的灯。*\n\n“这是$role的第 $index 次受控回复。故事留在同一页。”';
      for (final part in slow ? content.split('') : [content]) {
        request.response.write('data: ${jsonEncode({
              'choices': [
                {
                  'delta': {'content': part}
                }
              ]
            })}\n\n');
        await request.response.flush();
        if (slow) await Future<void>.delayed(const Duration(milliseconds: 500));
      }
      request.response.write(
          'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n');
      await request.response.close();
    } catch (_) {
      await log({'transportClosed': index});
      await request.response.close();
    }
  });
  await const FlutterSecureStorage().write(
      key: 'base_url_m25device', value: 'http://127.0.0.1:${server.port}/v1');
  final recovery = ChatRecoveryStore(p.join(dir.path, 'chat_m25_recovery'));
  final roleIds = <String>[];
  if ((await api.listGameCards()).isEmpty) {
    for (final role in ['A', 'B']) {
      roleIds.add((await api.createCard({
        'name': role == 'A' ? '甲 · 守灯人' : '乙 · 旅伴',
        'description': 'M25_ROLE_${role}_REV0',
        'default_model_id': 'm25device:actor',
        'first_mes': '“我们在这一页相遇。”',
        'alternate_greetings': [
          List.generate(9, (i) => '*第${i + 1}段，夜色中的纸页。*\n\n“慢慢读，原来的话会留在这里。”')
              .join('\n\n'),
          '“换一个开始，也保留原来的话。”'
        ]
      }))['id'] as String);
    }
    for (final label in ['手动群聊', '有限轮次', '绑定变化', '成员失效', '待确认']) {
      final session = await api.createSession(
          mode: 'group',
          memberIds: roleIds,
          name: 'M25 · $label',
          speakerStrategy: label == '有限轮次' ? 'round_robin' : 'manual');
      if (label == '待确认') {
        await recovery.write('turn:${session.id}', {
          'identity':
              await ChatRecoveryIdentity(engine.db).formal(session.id, 'main'),
          'line': 'main',
          'kind': 'send',
          'content': 'M25_UNKNOWN_INPUT'
        });
      }
    }
  }
  // 既有资料（Codex M2-5 种子）时按卡名回填 roleIds，不重复建卡；
  // 守灯人（A）必须排首位，F1 移除后保留的就是 A。
  if (roleIds.length != 2) {
    final cards = await api.listGameCards();
    final a = cards.where((c) => c.name.contains('守灯人')).firstOrNull;
    final b = cards.where((c) => c.name.contains('旅伴')).firstOrNull;
    roleIds
      ..clear()
      ..addAll([a, b].whereType<GameCardSummary>().map((c) => c.id));
  }
  // F1 验收专用会话：允许在 Codex 既有种子之后独立补建，不动旧数据。
  if (roleIds.length == 2 &&
      (await api.listGameSessions())
          .every((s) => !s.name.contains('F1单成员'))) {
    await api.createSession(
        mode: 'group',
        memberIds: roleIds,
        name: 'M25 · F1单成员重写',
        speakerStrategy: 'manual');
  }
  final draftPath = p.join(dir.path, 'chat_m25_drafts');
  await log({
    'boot': true,
    'database': 'chat_m25_acceptance.db',
    'source': 'on-device controlled HTTP/SSE'
  });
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
          'strategy': w.speakerStrategy,
          'selected': c.state.selectedSpeaker
        });
        c.addListener(() {
          log({
            'state': c.sessionId,
            'line': c.state.storyLineId,
            'selected': c.state.selectedSpeaker,
            'phase': c.state.phase.name,
            'auto': c.state.autoMode,
            'ticks': c.state.autoTicks,
            'count': c.state.messages.length,
            'feedback': c.state.feedback?.message
          });
        });
        final point = await setting();
        final members = c.memberIds;
        if (point == 'upgrade' && w.title.contains('绑定变化')) {
          await api
              .updateCard(members.first, {'description': 'M25_ROLE_A_REV1'});
          final version = (await api.sessionCardVersions(c.sessionId)).first;
          await api.upgradeSessionCard(c.sessionId, members.first,
              expectedRevisionId: version.revisionId,
              targetRevisionId: version.currentRevisionId!);
          await log({
            'injection': 'binding upgraded after workspace snapshot',
            'session': c.sessionId
          });
        }
        if (point == 'remove' && w.title.contains('成员失效')) {
          await api.updateSessionMembers(c.sessionId, [members.first]);
          await log({
            'injection': 'member removed after workspace snapshot',
            'session': c.sessionId
          });
        }
        if (point == 'f1-remove' && w.title.contains('F1单成员')) {
          await api.updateSessionMembers(c.sessionId, [members.first]);
          await log({'injection': 'f1 member removed', 'session': c.sessionId});
        }
        if (point == 'f1-upgrade' && w.title.contains('F1单成员')) {
          await api.updateCard(members.first, {'description': 'M25_ROLE_A_REV2'});
          final version = (await api.sessionCardVersions(c.sessionId)).first;
          await api.upgradeSessionCard(c.sessionId, members.first,
              expectedRevisionId: version.revisionId,
              targetRevisionId: version.currentRevisionId!);
          await log({
            'injection': 'f1 binding upgraded after open',
            'session': c.sessionId
          });
        }
      }));
}
