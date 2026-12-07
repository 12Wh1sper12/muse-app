import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'application/bootstrap.dart';
import 'application/chat_draft_file_store.dart';
import 'application/chat_draft_store.dart';
import 'application/chat_recovery_store.dart';
import 'application/chat_session.dart';
import 'application/chat_verified_draft_store.dart';
import 'core/chat/chat_recovery_identity.dart';
import 'ui/muse_app.dart';
import 'ui/muse_theme.dart';

/// Production entry preserves startup recovery and uses the user's local data.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MuseStartup());
}

Future<Widget> _initializeApp() async {
  final dir = await getApplicationDocumentsDirectory();
  final runtime = await initializeBusinessRuntime(dataDir: dir.path);
  final recovery = ChatRecoveryStore(p.join(dir.path, 'chat_recovery'));
  final drafts = await _openDraftStore(dir.path);
  return MuseApp(
      api: runtime.api,
      workspaceQueries: runtime.workspaceQueries,
      versionHistory: MessageVersionHistory(runtime.db),
      recoveryStore: recovery,
      draftStore: drafts == null
          ? null
          : ChatVerifiedDraftStore(
              drafts, recovery, ChatRecoveryIdentity(runtime.db),
              directoryPath: p.join(dir.path, 'chat_drafts')));
}

/// Startup recovery finishes before any library or Chat command becomes usable.
class MuseStartup extends StatefulWidget {
  const MuseStartup({super.key});
  @override
  State<MuseStartup> createState() => _MuseStartupState();
}

class _MuseStartupState extends State<MuseStartup> {
  late Future<Widget> app = _initializeApp();
  @override
  Widget build(BuildContext context) => FutureBuilder<Widget>(
      future: app,
      builder: (context, snapshot) {
        if (snapshot.hasData) return snapshot.data!;
        return MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: museTheme(),
            home: Scaffold(
                body: SafeArea(
                    child: Center(
                        child: snapshot.hasError
                            ? Column(mainAxisSize: MainAxisSize.min, children: [
                                const Text('暂时无法打开本地书房'),
                                const SizedBox(height: 16),
                                const Text('请重试，已有资料会保留。'),
                                TextButton(
                                    onPressed: () => setState(() {
                                          app = _initializeApp();
                                        }),
                                    child: const Text('重新打开')),
                              ])
                            : const CircularProgressIndicator()))));
      });
}

/// 应用私有目录下的 Chat 草稿存储；目录不可用时降级为不持久化，
/// 不阻断应用启动。残留 .tmp 在启动时清理。
Future<ChatDraftStore?> _openDraftStore(String dataDir) async {
  try {
    final store = ChatDraftFileStore(p.join(dataDir, 'chat_drafts'));
    await store.pruneTempFiles();
    return store;
  } on Exception {
    return null;
  }
}
