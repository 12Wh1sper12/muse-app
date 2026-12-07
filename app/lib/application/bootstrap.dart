import 'package:path/path.dart' as p;

import '../api.dart';
import '../core/card_art.dart';
import '../core/db/app_database.dart';
import '../core/engine.dart';
import '../core/services/json_file_key_store.dart';
import '../core/services/key_store.dart';
import '../core/util.dart' show logSwallowed;
import 'workspace_queries.dart';

class BusinessRuntime {
  final ApiClient api;
  final AppDatabase db;
  final String? dataDir;
  final WorkspaceQueries workspaceQueries;

  BusinessRuntime({
    required this.api,
    required this.db,
    this.dataDir,
    WorkspaceQueries? workspaceQueries,
  }) : workspaceQueries = workspaceQueries ?? ApiWorkspaceQueries(api);
}

/// Preserves startup recovery independently of any application widget/router.
Future<BusinessRuntime> initializeBusinessRuntime({
  String? dataDir,
  KeyStoreBackend? preferencesBackend,
}) async {
  final engine = await Engine.init();
  if (preferencesBackend != null) {
    KeyStore.setPreferencesBackend(preferencesBackend);
  } else if (dataDir != null && dataDir.isNotEmpty) {
    KeyStore.setPreferencesBackend(MigratingKeyStoreBackend(
      primary: JsonFileKeyStoreBackend(p.join(dataDir, 'muse_prefs.json')),
      legacy: KeyStore.secretBackend,
    ));
  }
  final artStore =
      dataDir != null && dataDir.isNotEmpty ? CardArtStore(dataDir) : null;
  final api = ApiClient.forDatabase(
    engine.db,
    cardArtStore: artStore,
    // Preserve document-directory recovery for callers of initializeBusiness().
    useDefaultDocumentsDir: artStore == null,
  );
  await recoverBusinessFiles(api);
  return BusinessRuntime(api: api, db: engine.db, dataDir: dataDir);
}

Future<ApiClient> initializeBusiness({String? dataDir}) async =>
    (await initializeBusinessRuntime(dataDir: dataDir)).api;

Future<void> recoverBusinessFiles(ApiClient api) async {
  try {
    await api.recoverCardFileOperations();
  } catch (error) {
    logSwallowed('character file recovery', error);
  }
  try {
    await api.recoverBackupRestoreOperations();
  } catch (error) {
    logSwallowed('backup restore recovery', error);
  }
}
