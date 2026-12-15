import 'dart:convert';

import '../core/chat/game_engine_structure.dart' show splitLegacyGameEngineBlob;
import '../core/chat/quarantine.dart';
import '../core/chat/story_line.dart' show decodeStoryLineState;
import '../core/chat/worldbook_snapshot.dart' show TurnWorldbookSnapshot;
import '../core/db/app_database.dart';
import '../core/effective_history.dart' show effectiveHistoryDigestVersion;
import '../core/session_contract.dart' show decodeBindings, decodeIsolationLines;
import '../core/session_model_overrides.dart' show decodeSessionModelOverrides;
import '../core/turn_model_snapshot.dart';
import '../core/turn_snapshot.dart' show turnSnapshotDigest;

final _historyDigestPattern = RegExp(r'^[0-9a-f]{64}$');
const strictModelOverridesField = 'strict_model_overrides';

bool hasScopedBackupContract(Map<String, dynamic> data) =>
    const {27, 28, 29, 30, 31}.contains(data['physicalSchemaVersion']);

/// Novel kinds stored in scenarios.kind since physical schema v31.
const backupNovelKinds = {'game', 'book'};

/// Checks the snapshot envelope before any database restore work.
Map<String, dynamic> decodeBackupSnapshot(String jsonStr) {
  final data = jsonDecode(jsonStr);
  if (data is! Map<String, dynamic>) throw Exception('invalid backup');
  if (data['version'] != 1) throw Exception('unsupported backup version');
  final formatVersion = data['formatVersion'];
  if (formatVersion != null &&
      (formatVersion is! int || formatVersion < 1 || formatVersion > 7)) {
    throw Exception('unsupported backup format version');
  }

  if (data.containsKey('sessionContractVersion') &&
      data['sessionContractVersion'] != 1) {
    throw const FormatException('unsupported session contract version');
  }
  validatePhysicalBackupDeclaration(data);
  return data;
}

({
  List<DeletedChapterSource> deletedSources,
  List<WritingAgentRequest> agentRequests,
  List<WritingAgentProposal> agentProposals,
  List<WritingAgentSession> agentSessions,
  List<WritingAgentMessage> agentMessages,
  List<WritingDraft> writingDrafts,
  List<WritingWorkspace> writingWorkspaces,
  List<WritingCardSource> writingSources,
}) decodeBackupWritingData(Map<String, dynamic> data) {
  final executionKeys = ['writing_agent_requests', 'writing_agent_proposals'];
  final hasDeleted = data.containsKey('deletedChapterSourcesVersion');
  if ((hasDeleted &&
          (data['deletedChapterSourcesVersion'] != 1 ||
              data['deleted_chapter_sources'] is! List)) ||
      (!hasDeleted && data.containsKey('deleted_chapter_sources'))) {
    throw const FormatException('invalid deleted chapter source contract');
  }
  final deletedSources = (data['deleted_chapter_sources'] as List? ?? [])
      .map((r) =>
          DeletedChapterSource.fromJson(Map<String, dynamic>.from(r as Map)))
      .toList();
  final hasExecution = data.containsKey('writingAgentExecutionVersion');
  if ((hasExecution && data['writingAgentExecutionVersion'] != 1) ||
      (hasExecution && executionKeys.any((k) => data[k] is! List)) ||
      (!hasExecution && executionKeys.any(data.containsKey))) {
    throw const FormatException('invalid writing execution contract');
  }
  final agentRequests = (data['writing_agent_requests'] as List? ?? [])
      .map((r) =>
          WritingAgentRequest.fromJson(Map<String, dynamic>.from(r as Map)))
      .toList();
  final agentProposals = (data['writing_agent_proposals'] as List? ?? [])
      .map((r) =>
          WritingAgentProposal.fromJson(Map<String, dynamic>.from(r as Map)))
      .toList();
  final agentKeys = ['writing_agent_sessions', 'writing_agent_messages'];
  final hasAgent = data.containsKey('writingAgentContractVersion');
  if ((hasAgent && data['writingAgentContractVersion'] != 1) ||
      (hasAgent && agentKeys.any((key) => data[key] is! List)) ||
      (!hasAgent && agentKeys.any(data.containsKey))) {
    throw const FormatException('invalid writing assistant contract');
  }
  final agentSessions = (data['writing_agent_sessions'] as List? ?? const [])
      .map((r) =>
          WritingAgentSession.fromJson(Map<String, dynamic>.from(r as Map)))
      .toList();
  final agentMessages = (data['writing_agent_messages'] as List? ?? const [])
      .map((r) =>
          WritingAgentMessage.fromJson(Map<String, dynamic>.from(r as Map)))
      .toList();
  final writingKeys = [
    'writing_drafts',
    'writing_workspaces',
    'writing_card_sources'
  ];
  final hasWriting = data.containsKey('writingContractVersion');
  if ((hasWriting && data['writingContractVersion'] != 1) ||
      (hasWriting && writingKeys.any((key) => data[key] is! List)) ||
      (!hasWriting && writingKeys.any(data.containsKey))) {
    throw const FormatException('invalid writing contract');
  }
  final writingDrafts = (data['writing_drafts'] as List? ?? const [])
      .map((r) => WritingDraft.fromJson(Map<String, dynamic>.from(r as Map)))
      .toList();
  final writingWorkspaces = (data['writing_workspaces'] as List? ?? const [])
      .map((r) =>
          WritingWorkspace.fromJson(Map<String, dynamic>.from(r as Map)))
      .toList();
  final writingSources = (data['writing_card_sources'] as List? ?? const [])
      .map((r) =>
          WritingCardSource.fromJson(Map<String, dynamic>.from(r as Map)))
      .toList();
  return (
    deletedSources: deletedSources,
    agentRequests: agentRequests,
    agentProposals: agentProposals,
    agentSessions: agentSessions,
    agentMessages: agentMessages,
    writingDrafts: writingDrafts,
    writingWorkspaces: writingWorkspaces,
    writingSources: writingSources,
  );
}

List<GenerationWorldbookSnapshot> decodeBackupWorldbookSnapshots(
    Map<String, dynamic> data) {
  // W2-1b：快照行在删除应用数据前完成形状与 digest 校验；任一行损坏
  // （坏 JSON、digest 不符、身份字段缺失/类型错）→ 整包拒绝，与既有
  // 备份契约风格一致。旧备份无该键 → 空表，不回填。
  final worldbookSnapshots = <GenerationWorldbookSnapshot>[];
  for (final r
      in (data['generation_worldbook_snapshots'] as List? ?? const [])) {
    if (r is! Map) {
      throw const FormatException('invalid worldbook snapshot row');
    }
    try {
      final row =
          GenerationWorldbookSnapshot.fromJson(Map<String, dynamic>.from(r));
      TurnWorldbookSnapshot.validateRow(row);
      worldbookSnapshots.add(row);
    } on FormatException {
      rethrow;
    } catch (_) {
      // TypeError（身份字段缺失/类型错）等统一为备份契约错误。
      throw const FormatException('invalid worldbook snapshot row');
    }
  }
  return worldbookSnapshots;
}

void validateSnapshotEvent(
    Map<String, dynamic> snapshot, Map<String, dynamic> event) {
  for (final key in [
    'run_id',
    'attempt_id',
    'session_id',
    'story_line_id',
    'base_session_revision',
    'base_story_revision',
  ]) {
    if (snapshot[key] != event[key]) {
      throw const FormatException(
          'turn snapshot scope or base revision mismatch');
    }
  }
}

void validatePhysicalBackupDeclaration(Map<String, dynamic> data) {
  const objects = [
    'character_agent_bindings',
    'character_agent_states',
    'character_private_summaries',
    'conversation_public_summaries',
  ];
  const memoryKeys = [
    'story_line_id',
    'visibility',
    'source_message_id',
    'effective_history_revision',
    'effective_history_digest',
  ];
  final physical = data['physicalSchemaVersion'];
  if (data.containsKey('physicalSchemaVersion') &&
      (physical is! int || physical < 1 || physical > 31)) {
    throw const FormatException('unsupported physical schema version');
  }
  if (physical == 26) {
    if (!data.containsKey('v26PhysicalContract') ||
        !data.containsKey('effectiveHistoryDigestVersion')) {
      throw const FormatException('incomplete v26 backup declaration');
    }
    throw const FormatException(
        'unsupported v26 backup contract; expected v27–v31 or compatible pre-v26 backup');
  }
  final current = hasScopedBackupContract(data);
  final v31 = physical == 31;
  final v30 = physical == 30 || v31;
  final v29 = physical == 29 || v30;
  final overrides = physical == 28 || v29;
  final contract = 'v${physical}PhysicalContract';
  if (current) {
    final digestVersion = data['effectiveHistoryDigestVersion'];
    if (!data.containsKey('effectiveHistoryDigestVersion')) {
      throw const FormatException(
          'missing v27 effectiveHistoryDigestVersion declaration');
    }
    if (digestVersion is! int || digestVersion < 1) {
      throw const FormatException(
          'invalid v27 effectiveHistoryDigestVersion declaration');
    }
    if (digestVersion != effectiveHistoryDigestVersion) {
      throw FormatException(
          'unsupported v27 effective history digest version: '
          'expected $effectiveHistoryDigestVersion, actual $digestVersion');
    }
    if (!(v29
            ? data['formatVersion'] == (v31 ? 7 : v30 ? 6 : 5)
            : overrides
                ? data['formatVersion'] == 4
                : const {3, 4}.contains(data['formatVersion'])) ||
        !data.containsKey(contract) ||
        [
          ...objects,
          'effective_history_scopes',
          'memories',
          'turn_events',
          'turn_story_revisions'
        ].any((key) => data[key] is! List)) {
      throw FormatException('incomplete v$physical backup declaration');
    }
    if (data[contract] is! int ||
        data[contract] != 1 ||
        const [26, 27, 28, 29, 30, 31].any((version) =>
            version != physical &&
            data.containsKey('v${version}PhysicalContract'))) {
      throw FormatException(
          'unsupported v$physical physical backup contract version');
    }
    validateScopedProjectionFields(data);
  } else if (const {3, 4, 5, 6, 7}.contains(data['formatVersion']) ||
      [
        'v26PhysicalContract',
        'v27PhysicalContract',
        'v28PhysicalContract',
        'v29PhysicalContract',
        'v30PhysicalContract',
        'v31PhysicalContract',
        'effectiveHistoryDigestVersion',
        'effective_history_scopes',
        ...objects
      ].any(data.containsKey)) {
    throw const FormatException(
        'scoped objects without physical backup declaration');
  }
  validateQuarantineBackupDeclaration(data, v29: v29);
  if (overrides && data['conversations'] is! List) {
    throw const FormatException('missing v28 conversations');
  }
  for (final row in data['conversations'] as List? ?? const []) {
    if (row is! Map || row.containsKey(strictModelOverridesField) != overrides) {
      throw const FormatException('invalid v28 conversation override declaration');
    }
    final value = row[strictModelOverridesField];
    if (value != null && value is! String) {
      throw const FormatException('invalid v28 conversation override storage');
    }
    if (value is String) decodeSessionModelOverrides(value);
    validateBackupIsolation(row, v30: v30);
  }
  for (final row in data['scenarios'] as List? ?? const []) {
    if (row is! Map ||
        row.containsKey('kind') != v31 ||
        (v31 && !backupNovelKinds.contains(row['kind']))) {
      throw const FormatException('invalid v31 novel kind declaration');
    }
  }
  for (final row in data['memories'] as List? ?? const []) {
    if (row is! Map ||
        (current
            ? !memoryKeys.every(row.containsKey)
            : memoryKeys.any(row.containsKey))) {
      throw const FormatException(
          'memory fields do not match physical schema declaration');
    }
    if (current &&
        (row['story_line_id'] is! String ||
            (row['story_line_id'] as String).trim().isEmpty ||
            !const {'public', 'private', 'global', 'legacy_unclassified'}
                .contains(row['visibility']) ||
            row['effective_history_revision'] is! int ||
            row['effective_history_digest'] is! String)) {
      throw const FormatException('invalid v27 memory scope fields');
    }
    if (current &&
        row['visibility'] == 'global' &&
        (row['character_id'] is! String ||
            (row['character_id'] as String).trim().isEmpty ||
            !_historyDigestPattern
                .hasMatch(row['effective_history_digest'] as String) ||
            (row['source_message_id'] == null &&
                row['is_superseded'] != true))) {
      throw const FormatException(
          'invalid global memory owner or source proof');
    }
  }
  for (final item in data['turn_story_revisions'] as List? ?? const []) {
    if (item is Map &&
        (current
            ? !validMutationRevision(
                item['non_append_revision'], item['revision'])
            : item.containsKey('non_append_revision'))) {
      throw const FormatException(
          'invalid journal mutation revision declaration');
    }
  }
  if (!current) return;
  final keys = <(String, String)>{};
  for (final item in data['effective_history_scopes'] as List) {
    if (item is! Map ||
        item['session_id'] is! String ||
        (item['session_id'] as String).trim().isEmpty ||
        item['story_line_id'] is! String ||
        (item['story_line_id'] as String).trim().isEmpty ||
        !validMutationRevision(
            item['non_append_revision'], item['revision']) ||
        item['digest'] is! String ||
        item['digest_version'] is! int ||
        item['digest_version'] != effectiveHistoryDigestVersion ||
        !_historyDigestPattern.hasMatch(item['digest'] as String)) {
      throw const FormatException('invalid effective history scope');
    }
    final key =
        (item['session_id'] as String, item['story_line_id'] as String);
    if (!keys.add(key)) {
      throw const FormatException('duplicate effective history scope');
    }
  }
}

void validateBackupIsolation(Map row, {required bool v30}) {
  const keys = {
    'isolation_mode',
    'isolation_decision',
    'isolation_revision',
    'isolation_pending_lines',
    'isolation_bootstrap_lines',
    'archived_legacy_memory',
    'isolation_recovery_bindings',
  };
  if (row.containsKey('isolation_restore_pending_lines') ||
      (v30 ? !keys.every(row.containsKey) : keys.any(row.containsKey))) {
    throw const FormatException('invalid v30 isolation declaration');
  }
  if (!v30) return;
  final mode = row['isolation_mode'];
  final decision = row['isolation_decision'];
  final revision = row['isolation_revision'];
  final pending = row['isolation_pending_lines'];
  final bootstrap = row['isolation_bootstrap_lines'];
  final archive = row['archived_legacy_memory'];
  final recovery = row['isolation_recovery_bindings'];
  if (revision is! int ||
      revision < 0 ||
      pending is! String ||
      bootstrap is! String ||
      (archive != null && archive is! String) ||
      (mode == 'legacy'
          ? !const {'pending', 'retained'}.contains(decision) ||
              pending != '[]' || bootstrap != '[]'
          : mode != 'strict' ||
              !const {'new', 'upgraded'}.contains(decision) ||
              row['memory_scope'] != 'independent')) {
    throw const FormatException('invalid v30 session isolation');
  }
  if (recovery != null) {
    final alias = recovery is String ? jsonDecode(recovery) : null;
    if (decision != 'upgraded' ||
        alias is! Map<String, dynamic> ||
        alias.length != 2 ||
        !alias.containsKey('before') ||
        (alias['before'] != null && alias['before'] is! String) ||
        alias['after'] is! String ||
        alias['before'] == alias['after']) {
      throw const FormatException('invalid v30 recovery identity');
    }
    final before = decodeBindings(alias['before'] as String?);
    final after = decodeBindings(alias['after'] as String);
    if (before.entries.any((entry) => after[entry.key] != entry.value)) {
      throw const FormatException('invalid v30 recovery binding change');
    }
  }
  final storyState = decodeStoryLineState(row['story_lines'] as String?);
  final validLines = {
    storyState.current.id,
    ...storyState.lines.map((line) => line.id)
  };
  if (!validLines.containsAll({
    ...decodeIsolationLines(pending), ...decodeIsolationLines(bootstrap),
  })) {
    throw const FormatException('invalid v30 pending story lines');
  }
}

void validateQuarantineBackupDeclaration(Map<String, dynamic> data,
    {required bool v29}) {
  final manifest = data['manifest'];
  final tables = manifest is Map ? manifest['tables'] : null;
  final declaresAuditTable =
      tables is List && tables.contains('quarantine_audits');
  if (v29 &&
      (!declaresAuditTable ||
          data['quarantine_audits'] is! List ||
          data['messages'] is! List)) {
    throw const FormatException('incomplete v29 quarantine declaration');
  }
  if (!v29 && (declaresAuditTable || data.containsKey('quarantine_audits'))) {
    throw const FormatException('quarantine audits require v29');
  }
  for (final row in data['messages'] as List? ?? const []) {
    if (row is! Map ||
        row.containsKey('visibility') != v29 ||
        row.containsKey('quarantine_reason') != v29) {
      throw const FormatException('message visibility fields require v29');
    }
    if (!v29) continue;
    final reason = row['quarantine_reason'];
    final valid = switch (row['visibility']) {
      'public' => reason == null,
      'quarantined' => reason is String &&
          reason.trim().isNotEmpty &&
          row['role'] == 'assistant' &&
          row['variant'] == null &&
          row['character_id'] is String &&
          (row['character_id'] as String).trim().isNotEmpty,
      _ => false,
    };
    if (!valid) throw const FormatException('invalid v29 message visibility');
  }
}

List<QuarantineAudit> decodeQuarantineAudits(Map<String, dynamic> data) {
  final ids = <String>{};
  return [
    for (final raw in data['quarantine_audits'] as List? ?? const [])
      _decodeQuarantineAudit(raw, ids),
  ];
}

QuarantineAudit _decodeQuarantineAudit(Object? raw, Set<String> ids) {
  const invalid = FormatException('invalid v29 quarantine audit');
  if (raw is! Map || raw.length != 10) throw invalid;
  String id(String field) {
    final value = raw[field];
    if (value is! String || value.trim().isEmpty) throw invalid;
    return value;
  }

  final auditId = id('id');
  final action = id('action');
  final reason = raw['reason_summary'];
  final before = raw['effective_history_revision_before'];
  final after = raw['effective_history_revision_after'];
  final createdAt = DateTime.tryParse(id('created_at'));
  if (!ids.add(auditId) ||
      !QuarantineAction.values.any((value) => value.code == action) ||
      !raw.containsKey('reason_summary') ||
      (reason != null && !isQuarantineHitSummary(reason)) ||
      before is! int ||
      before < 0 ||
      after is! int ||
      after < before ||
      after - before > 1 ||
      (action == QuarantineAction.discarded.code && after != before) ||
      createdAt == null) {
    throw invalid;
  }
  return QuarantineAudit(
    id: auditId,
    sessionId: id('session_id'),
    storyLineId: id('story_line_id'),
    messageId: id('message_id'),
    characterId: id('character_id'),
    action: action,
    reasonSummary: reason as String?,
    effectiveHistoryRevisionBefore: before,
    effectiveHistoryRevisionAfter: after,
    createdAt: createdAt,
  );
}

bool validMutationRevision(Object? mutation, Object? history) =>
    history is int && mutation is int && mutation >= 0 && mutation <= history;

void validateScopedProjectionFields(Map<String, dynamic> data) {
  const common = {
    'session_id',
    'story_line_id',
    'revision',
    'effective_history_revision',
    'effective_history_digest',
    'created_at',
    'updated_at',
  };
  const private = {'character_id', 'authorization_digest'};
  const summary = {
    'summary_cursor_message_id',
    'summary_cursor_rowid',
    'summary_revision',
    'summary_prefix_message_id',
    'summary_prefix_rowid',
    'summary_prefix_digest',
    'non_append_revision',
  };
  const optionalStrings = {
    'summary_cursor_message_id',
    'summary_prefix_message_id',
    'summary_prefix_digest',
  };
  for (final MapEntry(:key, :value) in {
    'character_agent_states': {...common, ...private, 'state_json'},
    'character_private_summaries': {
      ...common,
      ...private,
      ...summary,
      'private_summary'
    },
    'conversation_public_summaries': {...common, ...summary, 'summary'},
  }.entries) {
    for (final row in data[key] as List) {
      if (row is! Map ||
          row.length != value.length ||
          !value.every(row.containsKey)) {
        throw FormatException('invalid v27 projection fields: $key');
      }
      final digest = row['effective_history_digest'];
      if (digest is! String ||
          (digest.isNotEmpty && !_historyDigestPattern.hasMatch(digest)) ||
          [
            'revision',
            'effective_history_revision'
          ].any((field) => row[field] is! int || (row[field] as int) < 0) ||
          ['session_id', 'story_line_id', 'character_id'].any((field) =>
              value.contains(field) &&
              (row[field] is! String ||
                  (row[field] as String).trim().isEmpty))) {
        throw FormatException(
            'invalid v27 projection scope or history: $key');
      }
      if (value.contains('state_json') && row['state_json'] is! String) {
        throw const FormatException('invalid Agent state JSON');
      }
      if (value.contains('summary_revision') &&
          (row['summary_revision'] is! int ||
              (row['summary_revision'] as int) < 0 ||
              row[value.contains('summary') ? 'summary' : 'private_summary']
                  is! String ||
              optionalStrings.any(
                  (field) => row[field] != null && row[field] is! String) ||
              [
                'summary_cursor_rowid',
                'summary_prefix_rowid'
              ].any((field) => row[field] != null && row[field] is! int))) {
        throw FormatException('invalid v27 summary proof fields: $key');
      }
      final authorization = row['authorization_digest'];
      if (authorization != null &&
          (authorization is! String ||
              !_historyDigestPattern.hasMatch(authorization))) {
        throw FormatException('invalid v27 projection authorization: $key');
      }
      final mutation = row['non_append_revision'];
      if (mutation != null &&
          !validMutationRevision(
              mutation, row['effective_history_revision'])) {
        throw FormatException('invalid v27 summary mutation evidence: $key');
      }
    }
  }
}

int projectionRevision(Map<String, dynamic> row, String key) {
  final value = row[key];
  if (value == null && !row.containsKey(key)) return 0;
  if (value is! int || value < 0) {
    throw FormatException('invalid scoped projection revision: $key');
  }
  return value;
}

DecodedTurnJournal decodeTurnJournal(Map<String, dynamic> data) {
  final events = journalRows(data, 'turn_events');
  final supportsOverrides =
      const {28, 29, 30, 31}.contains(data['physicalSchemaVersion']);
  if (!supportsOverrides &&
      hasTurnModelEvents(events) != (data['formatVersion'] == 4)) {
    throw const FormatException('model journal format declaration mismatch');
  }
  validateTurnModelJournal(events, supportsOverrides: supportsOverrides);
  return DecodedTurnJournal(
    sessionRevisions: journalRows(data, 'turn_session_revisions'),
    storyRevisions: journalRows(data, 'turn_story_revisions'),
    runs: journalRows(data, 'turn_runs'),
    attempts: journalRows(data, 'turn_attempts'),
    effects: journalRows(data, 'turn_effects'),
    events: events,
  );
}

bool hasTurnModelEvents(Object? rows) =>
    rows is List &&
    rows.any(
        (row) => row is Map && turnModelEventKinds.contains(row['kind']));

void validateTurnModelJournal(List<Map<String, dynamic>> events,
    {bool exporting = false, bool supportsOverrides = true}) {
  final originals = <_TurnModelScope, (int, String)>{};
  final prepared = <(String, String), _TurnModelJournalReference>{};
  final committed = <(String, String), _TurnModelJournalReference>{};
  final committedScopes = <_TurnModelScope>{};
  for (final row in events) {
    final kind = row['kind'];
    if (!turnModelEventKinds.contains(kind)) continue;
    final raw = requiredJournalString(row, 'payload_json');
    final original = kind == turnModelSnapshotKind;
    final payload = original
        ? decodeTurnModelSnapshot(raw)
        : decodeTurnModelSnapshotReference(raw);
    final schema = payload['snapshot_schema'] as int;
    if (!supportsOverrides && schema != 1) {
      throw const FormatException('model snapshot schema requires v28');
    }
    final scope = (
      requiredJournalString(payload, 'session_id'),
      requiredJournalString(payload, 'story_line_id'),
      requiredJournalString(payload, 'operation_id'),
    );
    if (row['session_id'] != scope.$1 || row['story_line_id'] != scope.$2) {
      throw const FormatException('model snapshot event scope mismatch');
    }
    final isCommit = kind == turnModelSnapshotCommittedKind;
    if (row['semantics'] != (isCommit ? 'committed' : 'provisional')) {
      throw const FormatException('model snapshot event semantics mismatch');
    }
    final payloadDigest = turnSnapshotDigest(payload);
    if (exporting) {
      row['payload_digest'] = payloadDigest;
    } else if (row['payload_digest'] != payloadDigest) {
      throw const FormatException('model snapshot payload digest mismatch');
    }
    final attempt = (
      requiredJournalString(row, 'run_id'),
      requiredJournalString(row, 'attempt_id'),
    );
    final reference = (
      scope: scope,
      schema: schema,
      digest: original
          ? payloadDigest
          : requiredJournalString(payload, 'snapshot_digest'),
      sequence: requiredJournalInt(row, 'sequence'),
    );
    if (original) {
      if (originals.containsKey(scope) ||
          row['base_session_revision'] != payload['base_session_revision'] ||
          row['base_story_revision'] != payload['base_story_revision']) {
        throw const FormatException(
            'duplicate model snapshot or invalid base');
      }
      originals[scope] = (schema, payloadDigest);
    }
    if (isCommit) {
      if (committed.containsKey(attempt) || !committedScopes.add(scope)) {
        throw const FormatException('duplicate model snapshot commit');
      }
      committed[attempt] = reference;
    } else {
      if (prepared.containsKey(attempt)) {
        throw const FormatException('duplicate model snapshot attempt');
      }
      prepared[attempt] = reference;
    }
  }
  for (final reference in [...prepared.values, ...committed.values]) {
    if (originals[reference.scope] != (reference.schema, reference.digest)) {
      throw const FormatException('model snapshot reference has no origin');
    }
  }
  for (final MapEntry(key: attempt, value: commit) in committed.entries) {
    final prepare = prepared[attempt];
    if (prepare == null ||
        prepare.scope != commit.scope ||
        prepare.schema != commit.schema ||
        prepare.digest != commit.digest ||
        prepare.sequence >= commit.sequence) {
      throw const FormatException('model snapshot commit has no preparation');
    }
  }
}

List<Map<String, dynamic>> journalRows(
    Map<String, dynamic> data, String key) {
  final raw = data[key];
  // v1 backups predate the journal and intentionally omit these keys.
  if (raw == null) return <Map<String, dynamic>>[];
  if (raw is! List) {
    throw FormatException('backup $key must be a list');
  }
  return raw.map<Map<String, dynamic>>((item) {
    if (item is! Map) {
      throw FormatException('backup $key contains a non-map row');
    }
    return Map<String, dynamic>.from(item);
  }).toList(growable: false);
}

class DecodedTurnJournal {
  final List<Map<String, dynamic>> sessionRevisions;
  final List<Map<String, dynamic>> storyRevisions;
  final List<Map<String, dynamic>> runs;
  final List<Map<String, dynamic>> attempts;
  final List<Map<String, dynamic>> effects;
  final List<Map<String, dynamic>> events;

  const DecodedTurnJournal({
    required this.sessionRevisions,
    required this.storyRevisions,
    required this.runs,
    required this.attempts,
    required this.effects,
    required this.events,
  });
}

const turnModelEventKinds = {
  turnModelSnapshotKind,
  turnModelSnapshotAttemptKind,
  turnModelSnapshotCommittedKind,
};

typedef _TurnModelScope = (String, String, String);
typedef _TurnModelJournalReference = ({
  _TurnModelScope scope,
  int schema,
  String digest,
  int sequence,
});

int requiredJournalIntFromRun(
    List<Map<String, dynamic>> rows, String runId, String key) {
  final row = rows.firstWhere(
    (candidate) => candidate['run_id'] == runId,
    orElse: () => throw FormatException('missing turn run $runId'),
  );
  return requiredJournalInt(row, key);
}

String requiredJournalString(Map<String, dynamic> row, String key) {
  final value = row[key];
  if (value is! String || value.trim().isEmpty) {
    throw FormatException('journal field $key must be a non-empty string');
  }
  return value;
}

String? nullableJournalString(Map<String, dynamic> row, String key) {
  final value = row[key];
  if (value == null) return null;
  if (value is! String) {
    throw FormatException('journal field $key must be string');
  }
  return value;
}

int requiredJournalInt(Map<String, dynamic> row, String key) {
  final value = row[key];
  if (value is! num || value is double && value % 1 != 0) {
    throw FormatException('journal field $key must be an integer');
  }
  return value.toInt();
}

int? nullableJournalInt(Map<String, dynamic> row, String key) {
  final value = row[key];
  if (value == null) return null;
  if (value is! num || value is double && value % 1 != 0) {
    throw FormatException('journal field $key must be an integer');
  }
  return value.toInt();
}

DateTime parseBackupDate(dynamic s) {
  if (s is String) {
    final d = DateTime.tryParse(s);
    if (d != null) return d;
  }
  return DateTime.now();
}

/// 备份导入的 game_engine_config 字段适配（v11）：
/// 新格式直接用；旧格式 actor_state_system 在线升级为 {config_overrides,
/// runtime}（与 db v10→v11 迁移共用 splitLegacyGameEngineBlob，单一实现点）。
String? migrateBackupGameEngine(Map<String, dynamic> m) {
  final raw = m['game_engine_config'] as String?;
  if (raw != null) return raw;
  final legacy = m['actor_state_system'] as String?;
  if (legacy == null || legacy.isEmpty) return null;
  try {
    final parsed = jsonDecode(legacy);
    if (parsed is Map<String, dynamic>) {
      return jsonEncode(splitLegacyGameEngineBlob(parsed));
    }
  } catch (_) {}
  return null;
}
