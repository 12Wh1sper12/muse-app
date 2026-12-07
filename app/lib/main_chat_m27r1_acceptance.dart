// Independent synthetic R1 data; production main never imports this entry.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'api.dart';
import 'models.dart';
import 'application/chat_draft_file_store.dart';
import 'application/chat_draft_store.dart';
import 'application/chat_reading_preferences.dart';
import 'application/chat_recovery_store.dart';
import 'application/chat_session.dart';
import 'application/chat_verified_draft_store.dart';
import 'core/chat/chat_recovery_identity.dart';
import 'core/engine.dart';
import 'ui/chat/chat_page.dart';
import 'ui/chat/muse_chat_app.dart';

class _AuditedDrafts implements ChatDraftStore {
  final ChatDraftStore inner;
  final Future<void> Function(Map<String, dynamic>) log;
  _AuditedDrafts(this.inner, this.log);
  @override
  Future<ChatDraftLoad> load(ChatDraftScope scope) async {
    final result = await inner.load(scope);
    await log({
      'event': 'load',
      'scope': scope.key,
      'serial_floor': result.serialFloor,
      'record_serial': result.record?.editSerial,
      'chars': result.record?.text.length ?? 0
    });
    return result;
  }

  @override
  Future<ChatDraftSaveOutcome> save(ChatDraftRecord record) async {
    final result = await inner.save(record);
    await log({
      'event': 'save',
      'scope': record.scope.key,
      'serial': record.editSerial,
      'chars': record.text.length,
      'outcome': result.name
    });
    return result;
  }

  @override
  Future<void> clear(ChatDraftScope scope, {required int serial}) async {
    await inner.clear(scope, serial: serial);
    await log({'event': 'clear', 'scope': scope.key, 'serial': serial});
  }

  @override
  Future<void> clearSession(String id, {required int serial}) =>
      inner.clearSession(id, serial: serial);
  @override
  Future<void> clearCard(String id, {required int serial}) =>
      inner.clearCard(id, serial: serial);
  @override
  Future<void> clearAll() => inner.clearAll();
  @override
  Future<void> flush() => inner.flush();
}

class _NoGeneration extends ApiChatGateway {
  int calls = 0;
  _NoGeneration(super.api);
  @override
  Future<ChatTurnResult> generate(ChatTurnRequest request,
      ChatCancellation cancellation, void Function(ChatEvent) emit) async {
    calls++;
    throw StateError('R1 acceptance does not generate');
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final directory = await getApplicationDocumentsDirectory();
  final engine = await Engine.initForTesting(
      filePath: p.join(directory.path, 'chat_m27r1_acceptance.db'));
  final db = engine.db;
  final api = ApiClient.forDatabase(db);
  final manifest = File(p.join(directory.path, 'chat_m27r1_fixture.json'));
  if (!await manifest.exists()) {
    if ((await db.select(db.conversations).get()).isNotEmpty) {
      throw StateError('R1 manifest missing; preserve data');
    }
    final card = (await api.createCard({
      'name': 'M27R1 草稿验收',
      'first_mes': '草稿序号定向验收。',
      'default_model_id': 'mock:r1'
    }))['id'] as String;
    final receipt = await api.startGameChat(
        operationId: 'chat_m27r1_seed',
        cardId: card,
        opening: GameChatOpening.firstMes('草稿序号定向验收。'),
        initialUserMessage: '已存在的合成消息，验收不新增消息。');
    final b = await api.createStoryLineInSession(receipt.sessionId, 'R1 B');
    await manifest.writeAsString(
        jsonEncode({'session': receipt.sessionId, 'card': card, 'lineB': b}),
        flush: true);
  }
  final audit = File(p.join(directory.path, 'chat_m27r1_audit.jsonl'));
  Future<void> tail = Future.value();
  Future<void> log(Map<String, dynamic> event) {
    tail = tail.then((_) async {
      await audit.writeAsString(
          '${jsonEncode({
                'at': DateTime.now().toUtc().toIso8601String(),
                ...event
              })}\n',
          mode: FileMode.append,
          flush: true);
    });
    return tail;
  }

  final recovery =
      ChatRecoveryStore(p.join(directory.path, 'chat_m27r1_recovery'));
  final path = p.join(directory.path, 'chat_m27r1_drafts');
  final drafts = _AuditedDrafts(
      ChatVerifiedDraftStore(
          ChatDraftFileStore(path), recovery, ChatRecoveryIdentity(db),
          directoryPath: path),
      log);
  final gateway = _NoGeneration(api);
  final reading = ChatReadingPreferences(key: 'chat_m27r1_reading');
  Future<void> projection() async {
    final data = {
      'at': DateTime.now().toUtc().toIso8601String(),
      'generation_calls': gateway.calls,
      'conversations': (await db.select(db.conversations).get())
          .map((r) => r.toJson())
          .toList(),
      'messages':
          (await db.select(db.messages).get()).map((r) => r.toJson()).toList(),
    };
    final file = File(p.join(directory.path, 'chat_m27r1_projection.json'));
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode(data), flush: true);
    await tmp.rename(file.path);
  }

  await projection();
  await log({'event': 'boot'});
  Future<void> projectionTail = Future.value();
  Timer.periodic(const Duration(seconds: 2), (_) {
    projectionTail = projectionTail.then((_) => projection());
  });
  runApp(MuseChatApp(
      api: api,
      versionHistory: MessageVersionHistory(db),
      gateway: gateway,
      draftStore: drafts,
      recoveryStore: recovery,
      chatPageBuilder: (w) =>
          ChatPage(workspace: w, readingPreferences: reading),
      onWorkspaceOpened: (w) async {
        await log({
          'event': 'opened',
          'scope': w.chat!.state.storyLineId,
          'revision': w.chat!.draftRevision,
          'chars': w.draft.length
        });
      }));
}
