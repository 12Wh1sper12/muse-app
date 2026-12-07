import '../core/db/app_database.dart';
import '../core/usage_stats.dart';

/// Replaces the old statistics page's direct access to Engine.instance.db.
class UsageQuery {
  UsageQuery(this._db);
  final AppDatabase _db;
  Future<UsageSummary> summary() => summarizeUsage(_db);
}
