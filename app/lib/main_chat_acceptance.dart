// Same production Chat widgets, isolated controlled data. Never user storage.

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'application/chat_draft_file_store.dart';
import 'application/chat_draft_store.dart';
import 'application/chat_recovery_store.dart';
import 'application/chat_verified_draft_store.dart';
import 'application/chat_restart_faults.dart';
import 'core/chat/chat_recovery_identity.dart';
import 'application/chat_m1_fixture.dart';
import 'application/chat_session.dart';
import 'core/engine.dart';
import 'ui/chat/muse_chat_app.dart';

/// CHAT_ACCEPTANCE_PERSISTENT=true 时使用独立文件验收库＋真实文件草稿存储，
/// 用于 M2-2 冷启动/强杀验收；默认内存库＋内存草稿（M1 行为不变）。
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const persistent = bool.fromEnvironment('CHAT_ACCEPTANCE_PERSISTENT');
  const faults = bool.fromEnvironment('CHAT_RESTART_FAULTS');
  ChatDraftStore? draftStore;
  String? dbPath;
  ChatRecoveryStore? recovery;
  String? privateDirectory;
  String? draftDirectory;
  try {
    final dir = await getApplicationDocumentsDirectory();
    privateDirectory = dir.path;
    if (persistent) {
      dbPath = p.join(dir.path,
          faults ? 'chat_m23_acceptance.db' : 'chat_m1_acceptance.db');
      draftDirectory =
          p.join(dir.path, faults ? 'chat_m23_drafts' : 'chat_drafts');
      final store = ChatDraftFileStore(draftDirectory);
      await store.pruneTempFiles();
      draftStore = store;
      recovery = ChatRecoveryStore(p.join(dir.path, 'chat_m23_recovery'));
    } else {
      draftStore = MemoryChatDraftStore();
    }
  } on Exception {
    draftStore = null;
  }
  final api = await createChatM1Fixture(dbPath: dbPath);
  final injection = persistent && faults && privateDirectory != null
      ? ChatRestartFaults(api, privateDirectory)
      : null;
  if (draftStore != null && recovery != null) {
    draftStore = ChatVerifiedDraftStore(
        draftStore, recovery, ChatRecoveryIdentity(Engine.instance.db),
        directoryPath: draftDirectory);
  }
  runApp(MuseChatApp(
      api: api,
      versionHistory: MessageVersionHistory(Engine.instance.db),
      draftStore: draftStore,
      recoveryStore: recovery,
      gateway: injection,
      startCommand: injection?.start,
      onWorkspaceOpened: injection?.onOpen,
      acceptance: true));
}
