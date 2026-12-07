import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'api.dart';
import 'application/bootstrap.dart';
import 'application/chat_draft_file_store.dart';
import 'application/chat_recovery_store.dart';
import 'application/chat_session.dart';
import 'application/chat_verified_draft_store.dart';
import 'core/card_art.dart';
import 'core/chat/chat_recovery_identity.dart';
import 'core/engine.dart';
import 'ui/muse_app.dart';

/// Persistent, explicitly isolated acceptance storage. Production main does not
/// import this entrypoint, seed its records, or change the user's data root.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final dir = await getApplicationDocumentsDirectory();
  final root = p.join(dir.path, 'frontend_fui2_acceptance');
  final engine = await Engine.initForTesting(
      filePath: p.join(dir.path, 'frontend_fui2_acceptance.db'));
  final api =
      ApiClient.forDatabase(engine.db, cardArtStore: CardArtStore(root));
  await recoverBusinessFiles(api);
  if ((await api.listNovels()).isEmpty) {
    await api.createNovel(
        name: '雾港书房 · F-UI-2',
        description: '独立验收作品，角色由真实文件选择器导入。',
        data: {'mode': 'single'});
    await api.createNovel(name: '群像故事 · F-UI-2', data: {'mode': 'group'});
  }
  final recovery = ChatRecoveryStore(p.join(root, 'recovery'));
  final drafts = ChatDraftFileStore(p.join(root, 'drafts'));
  await drafts.pruneTempFiles();
  runApp(MuseApp(
      api: api,
      versionHistory: MessageVersionHistory(engine.db),
      environmentLabel: 'F-UI-2 验收库',
      recoveryStore: recovery,
      draftStore: ChatVerifiedDraftStore(
          drafts, recovery, ChatRecoveryIdentity(engine.db),
          directoryPath: p.join(root, 'drafts'))));
}
