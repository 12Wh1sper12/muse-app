// Dedicated R1 synthetic database; production main never imports this entry.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'api.dart';
import 'models.dart';
import 'application/chat_draft_file_store.dart';
import 'application/chat_draft_store.dart';
import 'application/chat_m26dr1_fixture.dart';
import 'application/chat_reading_preferences.dart';
import 'application/chat_recovery_store.dart';
import 'application/chat_session.dart';
import 'application/chat_verified_draft_store.dart';
import 'core/chat/chat_recovery_identity.dart';
import 'core/chat/game_engine_store.dart';
import 'core/engine.dart';
import 'ui/chat/chat_page.dart';
import 'ui/chat/muse_chat_app.dart';

class _NoGeneration extends ApiChatGateway {
  int denied = 0;
  _NoGeneration(super.api);
  @override
  Future<ChatTurnResult> generate(ChatTurnRequest request,
      ChatCancellation cancellation, void Function(ChatEvent) emit) async {
    denied++;
    throw StateError('R1 fixture does not permit generation');
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final directory = await getApplicationDocumentsDirectory();
  final engine = await Engine.initForTesting(
      filePath: p.join(directory.path, 'chat_m26dr1_acceptance.db'));
  final db = engine.db;
  final api = ApiClient();
  final manifest = File(p.join(directory.path, 'chat_m26dr1_fixture.json'));
  final recovery =
      ChatRecoveryStore(p.join(directory.path, 'chat_m26dr1_recovery'));
  final path = p.join(directory.path, 'chat_m26dr1_drafts');
  final drafts = ChatVerifiedDraftStore(
      ChatDraftFileStore(path), recovery, ChatRecoveryIdentity(db),
      directoryPath: path);
  late SnapshotAcceptanceData data;
  if (await manifest.exists()) {
    final raw = jsonDecode(await manifest.readAsString()) as Map;
    data = SnapshotAcceptanceData(
        raw['session'] as String,
        raw['lineB'] as String,
        raw['invalid'] as String,
        (raw['members'] as List).cast<String>());
  } else {
    if ((await db.select(db.conversations).get()).isNotEmpty) {
      throw StateError('R1 existing data has no verified fixture manifest');
    }
    data = await createSnapshotAcceptanceFixture(api, db);
    for (final pair in [
      ('main', 'M26DR1_A_DRAFT'),
      (data.lineB, 'M26DR1_B_DRAFT')
    ]) {
      await drafts.save(ChatDraftRecord(
          scope:
              FormalDraftScope(sessionId: data.session, storyLineId: pair.$1),
          text: pair.$2,
          selectionBase: pair.$2.length,
          selectionExtent: pair.$2.length,
          editSerial: 1,
          updatedAt: DateTime.now()));
    }
    await manifest.writeAsString(
        jsonEncode({
          'session': data.session,
          'lineB': data.lineB,
          'invalid': data.invalidLine,
          'members': data.members
        }),
        flush: true);
  }
  final audit = File(p.join(directory.path, 'chat_m26dr1_audit.jsonl'));
  Future<void> tail = Future.value();
  Future<void> log(Map<String, dynamic> event) {
    tail = tail.then((_) => audit.writeAsString(
        '${jsonEncode({
              'at': DateTime.now().toUtc().toIso8601String(),
              ...event
            })}\n',
        mode: FileMode.append,
        flush: true));
    return tail;
  }

  final gateway = _NoGeneration(api);
  final reading = ChatReadingPreferences(key: 'chat_m26dr1_reading');
  Future<void> projection() async {
    final row = await (db.select(db.conversations)
          ..where((t) => t.id.equals(data.session)))
        .getSingle();
    final target = File(p.join(directory.path, 'chat_m26dr1_projection.json'));
    final view = await loadGameEngineView(db, row);
    final content = {
      'at': DateTime.now().toUtc().toIso8601String(),
      'session': data.session,
      'lineB': data.lineB,
      'invalid': data.invalidLine,
      'generation_denied_calls': gateway.denied,
      'defined_events': view['director']['events'],
      'actor_state': row.actorState,
      'engine': row.gameEngineConfig,
      'story_lines': row.storyLines,
      'members': row.memberIds,
      'bindings': row.memberRevisions,
      'messages':
          (await db.select(db.messages).get()).map((m) => m.toJson()).toList()
    };
    final temp = File('${target.path}.tmp');
    await temp.writeAsString(jsonEncode(content), flush: true);
    await temp.rename(target.path);
  }

  Future<void> projectTail = Future.value();
  void scheduleProjection() {
    projectTail = projectTail
        .then((_) => projection())
        .catchError((Object _) => log({'event': 'projection-error'}));
  }

  await projection();
  Timer.periodic(const Duration(seconds: 2), (_) => scheduleProjection());
  await log({'event': 'boot', 'session': data.session});
  runApp(MuseChatApp(
      api: api,
      versionHistory: MessageVersionHistory(db),
      gateway: gateway,
      draftStore: drafts,
      recoveryStore: recovery,
      chatPageBuilder: (w) =>
          ChatPage(workspace: w, readingPreferences: reading),
      onWorkspaceOpened: (w) async {
        await log({'event': 'opened', 'line': w.chat!.state.storyLineId});
        var last = '';
        w.addListener(() {
          final s = w.chat!.state;
          final signature =
              '${s.storyLineId}:${w.error}:${w.recoveryBlocked}:${w.canSwitchStoryLine}';
          if (signature == last) return;
          last = signature;
          log({
            'event': 'workspace',
            'line': s.storyLineId,
            'error': w.error,
            'blocked': w.recoveryBlocked,
            'draft_sha256': sha256.convert(utf8.encode(w.draft)).toString()
          });
          scheduleProjection();
        });
      }));
}
