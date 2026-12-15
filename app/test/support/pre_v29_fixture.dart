const createPreV29Messages = '''
CREATE TABLE messages (
  id TEXT NOT NULL,
  session_id TEXT NOT NULL,
  role TEXT NOT NULL,
  character_id TEXT,
  content TEXT NOT NULL DEFAULT '',
  model_id TEXT,
  provenance TEXT,
  group_id TEXT,
  version INTEGER NOT NULL DEFAULT 0,
  is_selected INTEGER NOT NULL DEFAULT 1 CHECK (is_selected IN (0, 1)),
  variant TEXT,
  story_line_id TEXT NOT NULL DEFAULT 'main',
  created_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER)),
  PRIMARY KEY (id),
  UNIQUE (group_id, version)
)
''';

const _messageColumns = 'rowid, id, session_id, role, character_id, content, '
    'model_id, provenance, group_id, version, is_selected, variant, story_line_id, created_at';

/// Recreate the old table for fixtures that use the current schema to seed rows.
const removeV29MessageSchema = [
  ...removeV30IsolationSchema,
  'DROP TABLE quarantine_audits',
  'ALTER TABLE messages RENAME TO seed_messages',
  createPreV29Messages,
  'INSERT INTO messages ($_messageColumns) SELECT $_messageColumns FROM seed_messages',
  'DROP TABLE seed_messages',
];

/// Downgrade a current database to the v30 physical shape.
const removeV31NovelKindSchema = [
  'DROP TRIGGER scenarios_v31_validate_insert',
  'DROP TRIGGER scenarios_v31_validate_update',
  'ALTER TABLE scenarios DROP COLUMN kind',
];

const removeV30IsolationSchema = [
  ...removeV31NovelKindSchema,
  'DROP TRIGGER conversations_v30_validate_insert',
  'DROP TRIGGER conversations_v30_validate_update',
  'ALTER TABLE conversations DROP COLUMN isolation_mode',
  'ALTER TABLE conversations DROP COLUMN isolation_decision',
  'ALTER TABLE conversations DROP COLUMN isolation_revision',
  'ALTER TABLE conversations DROP COLUMN isolation_pending_lines',
  'ALTER TABLE conversations DROP COLUMN isolation_restore_pending_lines',
  'ALTER TABLE conversations DROP COLUMN isolation_bootstrap_lines',
  'ALTER TABLE conversations DROP COLUMN archived_legacy_memory',
  'ALTER TABLE conversations DROP COLUMN isolation_recovery_bindings',
];

/// Downgrade a current snapshot to the v30 backup shape.
void removeV31SnapshotFields(Map<String, dynamic> snapshot) {
  snapshot.remove('v31PhysicalContract');
  for (final row in (snapshot['scenarios'] as List? ?? const []).cast<Map>()) {
    row.remove('kind');
  }
}

void removeV30SnapshotFields(Map<String, dynamic> snapshot) {
  removeV31SnapshotFields(snapshot);
  snapshot.remove('v30PhysicalContract');
  for (final row in (snapshot['conversations'] as List).cast<Map>()) {
    for (final field in [
      'isolation_mode',
      'isolation_decision',
      'isolation_revision',
      'isolation_pending_lines',
      'isolation_bootstrap_lines',
      'archived_legacy_memory',
      'isolation_recovery_bindings',
    ]) {
      row.remove(field);
    }
  }
}

void removeV29SnapshotFields(Map<String, dynamic> snapshot) {
  removeV30SnapshotFields(snapshot);
  snapshot.remove('v29PhysicalContract');
  snapshot.remove('quarantine_audits');
  (snapshot['manifest']['tables'] as List).remove('quarantine_audits');
  for (final row in (snapshot['messages'] as List).cast<Map>()) {
    row.remove('visibility');
    row.remove('quarantine_reason');
  }
}
