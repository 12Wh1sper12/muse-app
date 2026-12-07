import 'package:drift/drift.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/db/app_database.dart';

ApiClient legacyChatApi(AppDatabase db) =>
    ApiClient.forDatabase(db, strictSessionAllowed: (_) => false);

/// For existing service tests that deliberately start with no binding/state.
Future<void> markFixtureStrict(AppDatabase db, String sid) async {
  final count = await (db.update(db.conversations)
        ..where(
            (row) => row.id.equals(sid) & row.isolationMode.equals('legacy')))
      .write(const ConversationsCompanion(
          isolationMode: Value('strict'),
          isolationDecision: Value('new'),
          isolationRevision: Value(1),
          memoryScope: Value('independent')));
  if (count != 1) throw StateError('Expected one legacy fixture conversation');
}
