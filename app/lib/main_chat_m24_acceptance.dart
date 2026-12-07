import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'application/chat_m24_fixture.dart';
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
  final recovery = ChatRecoveryStore(p.join(dir.path, 'chat_m24_recovery'));
  final api = await createChatM24Fixture(
      p.join(dir.path, 'chat_m24_acceptance.db'), recovery);
  final draftPath = p.join(dir.path, 'chat_m24_drafts');
  runApp(MuseChatApp(
      api: api,
      versionHistory: MessageVersionHistory(Engine.instance.db),
      draftStore: ChatVerifiedDraftStore(ChatDraftFileStore(draftPath),
          recovery, ChatRecoveryIdentity(Engine.instance.db),
          directoryPath: draftPath),
      recoveryStore: recovery,
      gateway: ChatM24Faults(api, dir.path),
      acceptance: true));
}
