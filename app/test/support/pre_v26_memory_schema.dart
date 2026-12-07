import 'pre_v29_fixture.dart';

// Shared physical fixture for releases before v26 added memory scopes.
const createPreV26Memories = '''
CREATE TABLE memories (
  id TEXT NOT NULL,
  session_id TEXT NOT NULL,
  character_id TEXT,
  content TEXT NOT NULL DEFAULT '',
  embedding TEXT NOT NULL DEFAULT '[]',
  importance REAL NOT NULL DEFAULT 0.0,
  importance_dims TEXT NOT NULL DEFAULT '{}',
  prev_id TEXT,
  is_superseded INTEGER NOT NULL DEFAULT 0 CHECK (is_superseded IN (0, 1)),
  created_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER)),
  PRIMARY KEY (id)
)
''';

const _legacyColumns =
    'rowid, id, session_id, character_id, content, embedding, '
    'importance, importance_dims, prev_id, is_superseded, created_at';

/// Remove objects added from v26 onward when a historical fixture uses a fresh
/// database for its seed. Keep the memory rows and their physical order.
const removeV26MemorySchema = [
  ...removeV29MessageSchema,
  'ALTER TABLE conversations DROP COLUMN strict_model_overrides',
  'DROP TABLE character_agent_states',
  'DROP TABLE character_private_summaries',
  'ALTER TABLE turn_story_revisions DROP COLUMN non_append_revision',
  'DROP TABLE character_agent_bindings',
  'DROP TABLE conversation_public_summaries',
  'ALTER TABLE memories RENAME TO seed_memories',
  createPreV26Memories,
  'INSERT INTO memories ($_legacyColumns) SELECT $_legacyColumns FROM seed_memories',
  'DROP TABLE seed_memories',
];
