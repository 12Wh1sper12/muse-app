// Frozen SQLite definitions from the physical v26 database.
// Keep independent of the current Drift table definitions.
const v26SchemaDefinitions = <String, String>{
  'memories': '''
CREATE TABLE "memories" ("id" TEXT NOT NULL,
  "session_id" TEXT NOT NULL,
  "character_id" TEXT NULL,
  "content" TEXT NOT NULL DEFAULT '',
  "embedding" TEXT NOT NULL DEFAULT '[]',
  "importance" REAL NOT NULL DEFAULT 0.0,
  "importance_dims" TEXT NOT NULL DEFAULT '{}',
  "prev_id" TEXT NULL,
  "is_superseded" INTEGER NOT NULL DEFAULT 0 CHECK ("is_superseded" IN (0, 1)),
  "story_line_id" TEXT NOT NULL DEFAULT 'main',
  "visibility" TEXT NOT NULL DEFAULT 'legacy_unclassified',
  "source_message_id" TEXT NULL,
  "effective_history_revision" INTEGER NOT NULL DEFAULT 0,
  "effective_history_digest" TEXT NOT NULL DEFAULT '',
  "created_at" INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER)),
  PRIMARY KEY ("id"),
  CHECK (visibility IN ('public', 'private', 'legacy_unclassified')),
  CHECK (visibility <> 'private' OR character_id IS NOT NULL),
  CHECK (effective_history_revision >= 0),
  CHECK (effective_history_digest = '' OR (length(effective_history_digest) = 64 AND effective_history_digest NOT GLOB '*[^0-9a-f]*')))
''',
  'character_agent_bindings': '''
CREATE TABLE "character_agent_bindings" ("session_id" TEXT NOT NULL,
  "story_line_id" TEXT NOT NULL,
  "character_id" TEXT NOT NULL,
  "card_revision_id" TEXT NOT NULL,
  "model_id" TEXT NOT NULL,
  "preset_json" TEXT NOT NULL DEFAULT '{}',
  "revision" INTEGER NOT NULL DEFAULT 0,
  "created_at" INTEGER NOT NULL,
  "updated_at" INTEGER NOT NULL,
  PRIMARY KEY ("session_id",
  "story_line_id",
  "character_id"),
  CHECK (length(session_id) > 0 AND length(story_line_id) > 0 AND length(character_id) > 0),
  CHECK (length(card_revision_id) > 0 AND length(model_id) > 0),
  CHECK (json_valid(preset_json) AND json_type(preset_json) = 'object'),
  CHECK (revision >= 0 AND updated_at >= created_at))
''',
  'character_agent_states': '''
CREATE TABLE "character_agent_states" ("session_id" TEXT NOT NULL,
  "story_line_id" TEXT NOT NULL,
  "character_id" TEXT NOT NULL,
  "private_summary" TEXT NOT NULL DEFAULT '',
  "summary_cursor_message_id" TEXT NULL,
  "summary_cursor_rowid" INTEGER NULL,
  "summary_revision" INTEGER NOT NULL DEFAULT 0,
  "state_json" TEXT NOT NULL DEFAULT '{}',
  "revision" INTEGER NOT NULL DEFAULT 0,
  "effective_history_revision" INTEGER NOT NULL DEFAULT 0,
  "effective_history_digest" TEXT NOT NULL DEFAULT '',
  "summary_prefix_message_id" TEXT NULL,
  "summary_prefix_rowid" INTEGER NULL,
  "summary_prefix_digest" TEXT NULL,
  "created_at" INTEGER NOT NULL,
  "updated_at" INTEGER NOT NULL,
  PRIMARY KEY ("session_id",
  "story_line_id",
  "character_id"),
  CHECK (length(session_id) > 0 AND length(story_line_id) > 0 AND length(character_id) > 0),
  CHECK ((summary_cursor_message_id IS NULL AND summary_cursor_rowid IS NULL) OR (summary_cursor_message_id IS NOT NULL AND summary_cursor_rowid IS NOT NULL AND summary_cursor_rowid >= 0)),
  CHECK ((summary_prefix_message_id IS NULL AND summary_prefix_rowid IS NULL AND (summary_prefix_digest IS NULL OR summary_prefix_digest = '')) OR (summary_prefix_message_id IS NOT NULL AND summary_prefix_rowid IS NOT NULL AND summary_prefix_rowid >= 0 AND summary_prefix_digest IS NOT NULL AND length(summary_prefix_digest) = 64 AND summary_prefix_digest NOT GLOB '*[^0-9a-f]*')),
  CHECK (json_valid(state_json) AND json_type(state_json) = 'object'),
  CHECK (summary_revision >= 0 AND revision >= 0 AND effective_history_revision >= 0),
  CHECK (effective_history_digest = '' OR (length(effective_history_digest) = 64 AND effective_history_digest NOT GLOB '*[^0-9a-f]*')),
  CHECK (updated_at >= created_at))
''',
  'conversation_public_summaries': '''
CREATE TABLE "conversation_public_summaries" ("session_id" TEXT NOT NULL,
  "story_line_id" TEXT NOT NULL,
  "summary" TEXT NOT NULL DEFAULT '',
  "summary_cursor_message_id" TEXT NULL,
  "summary_cursor_rowid" INTEGER NULL,
  "summary_revision" INTEGER NOT NULL DEFAULT 0,
  "effective_history_revision" INTEGER NOT NULL DEFAULT 0,
  "effective_history_digest" TEXT NOT NULL DEFAULT '',
  "summary_prefix_message_id" TEXT NULL,
  "summary_prefix_rowid" INTEGER NULL,
  "summary_prefix_digest" TEXT NULL,
  "revision" INTEGER NOT NULL DEFAULT 0,
  "created_at" INTEGER NOT NULL,
  "updated_at" INTEGER NOT NULL,
  PRIMARY KEY ("session_id",
  "story_line_id"),
  CHECK (length(session_id) > 0 AND length(story_line_id) > 0),
  CHECK ((summary_cursor_message_id IS NULL AND summary_cursor_rowid IS NULL) OR (summary_cursor_message_id IS NOT NULL AND summary_cursor_rowid IS NOT NULL AND summary_cursor_rowid >= 0)),
  CHECK ((summary_prefix_message_id IS NULL AND summary_prefix_rowid IS NULL AND (summary_prefix_digest IS NULL OR summary_prefix_digest = '')) OR (summary_prefix_message_id IS NOT NULL AND summary_prefix_rowid IS NOT NULL AND summary_prefix_rowid >= 0 AND summary_prefix_digest IS NOT NULL AND length(summary_prefix_digest) = 64 AND summary_prefix_digest NOT GLOB '*[^0-9a-f]*')),
  CHECK (summary_revision >= 0 AND revision >= 0 AND effective_history_revision >= 0),
  CHECK (effective_history_digest = '' OR (length(effective_history_digest) = 64 AND effective_history_digest NOT GLOB '*[^0-9a-f]*')),
  CHECK (updated_at >= created_at))
''',
  'turn_story_revisions': '''
CREATE TABLE turn_story_revisions (
      session_id TEXT NOT NULL,
      story_line_id TEXT NOT NULL,
      revision INTEGER NOT NULL DEFAULT 0,
      PRIMARY KEY (session_id, story_line_id)
    )
''',
  'memories_scope_visibility_idx': '''
CREATE INDEX memories_scope_visibility_idx ON memories (session_id, story_line_id, visibility, character_id)
''',
  'memories_scope_source_idx': '''
CREATE INDEX memories_scope_source_idx ON memories (session_id, story_line_id, source_message_id)
''',
  'memories_scope_revision_idx': '''
CREATE INDEX memories_scope_revision_idx ON memories (session_id, story_line_id, effective_history_revision)
''',
  'character_agent_bindings_scope_idx': '''
CREATE INDEX character_agent_bindings_scope_idx ON character_agent_bindings (session_id, story_line_id)
''',
  'character_agent_bindings_revision_idx': '''
CREATE INDEX character_agent_bindings_revision_idx ON character_agent_bindings (card_revision_id)
''',
  'character_agent_states_scope_revision_idx': '''
CREATE INDEX character_agent_states_scope_revision_idx ON character_agent_states (session_id, story_line_id, effective_history_revision)
''',
  'character_agent_states_revision_idx': '''
CREATE INDEX character_agent_states_revision_idx ON character_agent_states (session_id, story_line_id, character_id, revision)
''',
  'conversation_public_summaries_scope_revision_idx': '''
CREATE INDEX conversation_public_summaries_scope_revision_idx ON conversation_public_summaries (session_id, effective_history_revision)
''',
  'memories_v26_validate_insert': '''
CREATE TRIGGER memories_v26_validate_insert
    BEFORE INSERT ON memories
    WHEN NEW.visibility NOT IN ('public', 'private', 'legacy_unclassified')
      OR (NEW.visibility = 'private' AND NEW.character_id IS NULL)
      OR NEW.effective_history_revision < 0
      OR (NEW.effective_history_digest <> '' AND
          (length(NEW.effective_history_digest) <> 64 OR
           NEW.effective_history_digest GLOB '*[^0-9a-f]*'))
    BEGIN SELECT RAISE(ABORT, 'invalid v26 memory scope'); END
''',
  'memories_v26_validate_update': '''
CREATE TRIGGER memories_v26_validate_update
    BEFORE UPDATE OF visibility, character_id, effective_history_revision,
      effective_history_digest ON memories
    WHEN NEW.visibility NOT IN ('public', 'private', 'legacy_unclassified')
      OR (NEW.visibility = 'private' AND NEW.character_id IS NULL)
      OR NEW.effective_history_revision < 0
      OR (NEW.effective_history_digest <> '' AND
          (length(NEW.effective_history_digest) <> 64 OR
           NEW.effective_history_digest GLOB '*[^0-9a-f]*'))
    BEGIN SELECT RAISE(ABORT, 'invalid v26 memory scope'); END
''',
};
