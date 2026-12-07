/// Persisted card bindings and process-local generation exclusion.
library;

import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'chat/story_line.dart';
import 'db/app_database.dart';
import 'db/sqlite_busy_retry.dart';
import 'effective_history.dart';
import 'turn_snapshot.dart';

final _active = Expando<Set<String>>();
final _restoring = Expando<bool>();
final _legacyWriters = Expando<int>();

void _requireDatabaseWritable(AppDatabase db) {
  if (_restoring[db] == true) throw StateError('资料库正在恢复，请稍后重试');
}

void enterDatabaseRestore(AppDatabase db) {
  _requireDatabaseWritable(db);
  if (_runs(db).isNotEmpty || (_legacyWriters[db] ?? 0) > 0) {
    throw StateError('资料库正在生成或保存回合，请稍后恢复');
  }
  _restoring[db] = true;
}

void leaveDatabaseRestore(AppDatabase db) => _restoring[db] = null;

Set<String> _runs(AppDatabase db) => _active[db] ??= <String>{};
void requireSessionIdle(AppDatabase db, String sid) {
  _requireDatabaseWritable(db);
  if (_runs(db).contains(sid)) throw StateError('生成中，请等待回合结束后修改成员或资料版本');
}

void enterSessionGeneration(AppDatabase db, String sid) {
  requireSessionIdle(db, sid);
  _runs(db).add(sid);
}

void leaveSessionGeneration(AppDatabase db, String sid) =>
    _runs(db).remove(sid);

Map<String, String> decodeBindings(String? raw) {
  if (raw == null) return {};
  final decoded = jsonDecode(raw);
  if (decoded is! Map<String, dynamic> ||
      decoded.entries.any((e) =>
          e.key.trim().isEmpty ||
          e.value is! String ||
          (e.value as String).trim().isEmpty)) {
    throw const FormatException('invalid fixed card bindings');
  }
  return decoded.cast<String, String>();
}

List<String> sessionMemberIds(Conversation session) {
  final ids = jsonDecode(session.memberIds);
  if (ids is! List || ids.any((id) => id is! String || id.trim().isEmpty)) {
    throw const FormatException('invalid session members');
  }
  return ids.cast<String>();
}

Map<String, String> activeBindings(Conversation session) {
  final all = decodeBindings(session.memberRevisions);
  final members = sessionMemberIds(session);
  if (session.memoryScope == 'independent' &&
      (session.memberRevisions == null ||
          members.any((id) => !all.containsKey(id)))) {
    throw const FormatException(
        'independent session is missing fixed card bindings');
  }
  return {
    for (final id in members)
      if (all.containsKey(id)) id: all[id]!
  };
}

Future<Map<String, String>> currentBindings(AppDatabase db, List<String> ids,
    {String? novelId}) async {
  final result = <String, String>{};
  for (final id in ids) {
    final card = await (db.select(db.characterCards)
          ..where((t) => t.id.equals(id)))
        .getSingleOrNull();
    if (card == null || (card.novelId != null && card.novelId != novelId)) {
      throw StateError('角色不存在、资料版本缺失或不属于当前作品');
    }
    var revision = card.currentRevisionId;
    if (revision == null) {
      revision = 'legacy:$id';
      await db.into(db.cardRevisions).insert(CardRevisionsCompanion.insert(
          id: revision,
          cardId: id,
          data: card.data,
          sourceStatus: 'legacy_no_original'));
      await (db.update(db.characterCards)..where((t) => t.id.equals(id)))
          .write(CharacterCardsCompanion(currentRevisionId: Value(revision)));
    }
    result[id] = revision;
  }
  return result;
}

Future<Map<String, dynamic>> boundCard(
    AppDatabase db, String sid, String id) async {
  final session = await (db.select(db.conversations)
        ..where((t) => t.id.equals(sid)))
      .getSingleOrNull();
  if (session == null) throw StateError('会话不存在');
  return boundCardForSession(db, session, id);
}

Future<Map<String, dynamic>> boundCardForSession(
    AppDatabase db, Conversation session, String id) async {
  final live = await (db.select(db.characterCards)
        ..where((t) => t.id.equals(id)))
      .getSingleOrNull();
  if (live?.novelId != null && live!.novelId != session.novelId) {
    throw StateError('角色不属于当前作品');
  }
  activeBindings(session);
  final binding = decodeBindings(session.memberRevisions)[id];
  if (binding == null) {
    if (session.memoryScope == 'legacy' && session.memberRevisions == null) {
      return live == null ? {} : jsonDecode(live.data) as Map<String, dynamic>;
    }
    if (session.memoryScope == 'legacy' && live == null) return {};
    throw StateError('会话资料绑定缺失，已拒绝读取全局资料；请恢复有效备份');
  }
  final revision = await _ownedCardRevision(db, id, binding);
  if (revision == null) throw StateError('会话绑定的资料修订已缺失');
  return jsonDecode(revision.data) as Map<String, dynamic>;
}

Future<CardRevision?> _ownedCardRevision(
        AppDatabase db, String owner, String revision) =>
    (db.select(db.cardRevisions)
          ..where((t) => t.id.equals(revision) & t.cardId.equals(owner)))
        .getSingleOrNull();

typedef FixedAgentAuthorization = ({
  CharacterAgentBinding binding,
  CardRevision cardRevision,
  String? sessionNovelId,
  String? cardNovelId,
});

typedef FixedAgentCard = ({
  CardRevision cardRevision,
  String? sessionNovelId,
  String? cardNovelId,
});

Future<FixedAgentCard?> readFixedAgentCard(
    AppDatabase db, Conversation session, String owner,
    {bool allowDeparted = false}) async {
  final revisionId = (allowDeparted
      ? decodeBindings(session.memberRevisions)
      : activeBindings(session))[owner];
  if (revisionId == null) return null;
  final card = await (db.select(db.characterCards)
        ..where((t) => t.id.equals(owner)))
      .getSingleOrNull();
  if (card == null ||
      (card.novelId != null && card.novelId != session.novelId)) {
    return null;
  }
  final revision = await _ownedCardRevision(db, owner, revisionId);
  if (revision == null) return null;
  return (
    cardRevision: revision,
    sessionNovelId: session.novelId,
    cardNovelId: card.novelId,
  );
}

typedef AgentGenerationIdentity = ({
  String? cardRevisionId,
  String modelId,
  Map<String, dynamic>? card,
});

bool matchesFixedAgentGeneration(FixedAgentAuthorization authorization,
        AgentGenerationIdentity generation) =>
    authorization.cardRevision.id == generation.cardRevisionId &&
    authorization.binding.modelId == generation.modelId &&
    canonicalJson(jsonDecode(authorization.cardRevision.data)) ==
        canonicalJson(generation.card);

String fixedAgentAuthorizationDigest(FixedAgentAuthorization authorization) =>
    sha256
        .convert(utf8.encode(canonicalJson({
          'binding': authorization.binding.toJson(),
          'cardRevision': authorization.cardRevision.toJson(),
          'sessionNovelId': authorization.sessionNovelId,
          'cardNovelId': authorization.cardNovelId,
        })))
        .toString();

Future<FixedAgentAuthorization?> readFixedAgentAuthorization(
    AppDatabase db, String sessionId, String storyLineId, String owner,
    {bool allowDeparted = false}) async {
  if ([sessionId, storyLineId, owner].any((id) => id.trim().isEmpty)) {
    return null;
  }
  final session = await (db.select(db.conversations)
        ..where((t) => t.id.equals(sessionId)))
      .getSingleOrNull();
  if (session == null) return null;
  final FixedAgentCard? fixed;
  try {
    if (!storyLineExists(
        decodeStoryLineState(session.storyLines).lines, storyLineId)) {
      return null;
    }
    fixed = await readFixedAgentCard(db, session, owner,
        allowDeparted: allowDeparted);
  } on FormatException {
    return null;
  }
  if (fixed == null) return null;
  final binding = await (db.select(db.characterAgentBindings)
        ..where((t) =>
            t.sessionId.equals(sessionId) &
            t.storyLineId.equals(storyLineId) &
            t.characterId.equals(owner)))
      .getSingleOrNull();
  if (binding == null ||
      binding.cardRevisionId != fixed.cardRevision.id ||
      !isQualifiedAgentModelId(binding.modelId)) {
    return null;
  }
  return (
    binding: binding,
    cardRevision: fixed.cardRevision,
    sessionNovelId: fixed.sessionNovelId,
    cardNovelId: fixed.cardNovelId,
  );
}

/// Initialize only old, unbound rows. Never rewrites an established binding.
Future<void> initializeLegacyBindings(AppDatabase db) async {
  final columns =
      await db.customSelect('PRAGMA table_info(character_cards)').get();
  if (columns.isEmpty) return;
  // This also runs midway through historical schema upgrades.
  final sessions = await db
      .customSelect(
          'SELECT id, member_ids FROM conversations WHERE member_revisions IS NULL')
      .get();
  for (final session in sessions) {
    final bindings = <String, String>{};
    for (final id in (jsonDecode(session.read<String>('member_ids')) as List)
        .whereType<String>()) {
      final card = await db.customSelect(
          'SELECT current_revision_id FROM character_cards WHERE id = ?',
          variables: [Variable(id)]).getSingleOrNull();
      final revision = card?.readNullable<String>('current_revision_id');
      if (revision != null) bindings[id] = revision;
    }
    await (db.update(db.conversations)
          ..where((t) => t.id.equals(session.read<String>('id'))))
        .write(ConversationsCompanion(
            memberRevisions: Value(jsonEncode(bindings))));
  }
}

Future<void> validateSessionBindings(AppDatabase db,
    {bool allowUnboundLegacy = false}) async {
  for (final session in await db.select(db.conversations).get()) {
    if (!['legacy', 'independent'].contains(session.memoryScope)) {
      throw const FormatException('invalid session memory scope');
    }
    final bindings = decodeBindings(session.memberRevisions);
    activeBindings(session);
    if (allowUnboundLegacy &&
        session.memoryScope == 'legacy' &&
        session.memberRevisions == null) {
      sessionMemberIds(session);
      continue;
    }
    for (final id in sessionMemberIds(session)) {
      if (bindings.containsKey(id)) continue;
      final live = await (db.select(db.characterCards)
            ..where((t) => t.id.equals(id)))
          .getSingleOrNull();
      if (live != null) {
        throw const FormatException(
            'current member is missing its fixed revision');
      }
    }
    for (final entry in bindings.entries) {
      final revision = await (db.select(db.cardRevisions)
            ..where(
                (t) => t.id.equals(entry.value) & t.cardId.equals(entry.key)))
          .getSingleOrNull();
      if (revision == null) {
        throw const FormatException('missing member revision');
      }
      final card = await (db.select(db.characterCards)
            ..where((t) => t.id.equals(entry.key)))
          .getSingleOrNull();
      if (card != null &&
          card.novelId != null &&
          card.novelId != session.novelId) {
        throw const FormatException('member outside novel scope');
      }
    }
  }
}

const _strictLegacyArchive = 'strict_legacy_archive_version';

Map<String, dynamic> _legacyMemoryMetadata(Memory row) {
  try {
    final value = jsonDecode(row.importanceDims);
    if (value is Map<String, dynamic>) return value;
  } on FormatException {
    // Preserve malformed historical metadata when explicitly archiving it.
  }
  return {'legacy_importance_dims': row.importanceDims};
}

String strictLegacyArchiveMetadata(Memory row) =>
    jsonEncode({..._legacyMemoryMetadata(row), _strictLegacyArchive: 1});

Future<void> archiveLegacyAgentMemories(
    AppDatabase db, List<Memory> rows) async {
  for (final row in rows) {
    await (db.update(db.memories)..where((t) => t.id.equals(row.id))).write(
        MemoriesCompanion(
            isSuperseded: const Value(true),
            importanceDims: Value(strictLegacyArchiveMetadata(row))));
  }
}

Future<List<Memory>> readUnarchivedLegacyAgentMemories(
    AppDatabase db, String sessionId, String storyLineId) async {
  final rows = await (db.select(db.memories)
        ..where((t) =>
            t.sessionId.equals(sessionId) &
            t.storyLineId.equals(storyLineId) &
            t.visibility.equals('legacy_unclassified'))
        ..orderBy([(t) => OrderingTerm.asc(t.id)]))
      .get();
  return rows
      .where((row) =>
          !row.isSuperseded ||
          _legacyMemoryMetadata(row)[_strictLegacyArchive] != 1)
      .toList();
}

Expression<bool> agentStateScope($CharacterAgentStatesTable row,
        String sessionId, String storyLineId, String characterId) =>
    row.sessionId.equals(sessionId) &
    row.storyLineId.equals(storyLineId) &
    row.characterId.equals(characterId);

Future<CharacterAgentState?> readOpaqueAgentState(
        AppDatabase db, CharacterAgentBinding binding) =>
    (db.select(db.characterAgentStates)
          ..where((t) => agentStateScope(
              t, binding.sessionId, binding.storyLineId, binding.characterId)))
        .getSingleOrNull();

Expression<bool> matchesOpaqueAgentState(
        $CharacterAgentStatesTable row, CharacterAgentState expected) =>
    agentStateScope(
        row, expected.sessionId, expected.storyLineId, expected.characterId) &
    row.revision.equals(expected.revision) &
    row.stateJson.equals(expected.stateJson) &
    row.effectiveHistoryRevision.equals(expected.effectiveHistoryRevision) &
    row.effectiveHistoryDigest.equals(expected.effectiveHistoryDigest) &
    (expected.authorizationDigest == null
        ? row.authorizationDigest.isNull()
        : row.authorizationDigest.equals(expected.authorizationDigest!)) &
    row.createdAt.equals(expected.createdAt) &
    row.updatedAt.equals(expected.updatedAt);

Future<bool> advanceVerifiedOpaqueAgentState(AppDatabase db,
    CharacterAgentState row, EffectiveHistoryState history) async {
  if (row.effectiveHistoryRevision == history.revision &&
      row.effectiveHistoryDigest == history.digest) {
    return true;
  }
  final now = DateTime.now();
  final updated = await (db.update(db.characterAgentStates)
        ..where((t) => matchesOpaqueAgentState(t, row)))
      .write(CharacterAgentStatesCompanion(
    effectiveHistoryRevision: Value(history.revision),
    effectiveHistoryDigest: Value(history.digest),
    revision: Value(row.revision + 1),
    updatedAt: Value(now.isBefore(row.updatedAt) ? row.updatedAt : now),
  ));
  return updated == 1;
}

Future<void> _requireLegacyAgentMemoryHandled(
    AppDatabase db, Conversation session, String storyLineId) async {
  if (session.memory?.isNotEmpty ?? false) {
    throw StateError('strict Agent blocked by conversations.memory');
  }
  if ((await readUnarchivedLegacyAgentMemories(db, session.id, storyLineId))
      .isNotEmpty) {
    throw StateError('strict Agent blocked by legacy_unclassified memory');
  }
}

/// Require an independently verified state and explicit legacy disposition.
Future<void> requireStrictAgentReady(AppDatabase db, String sessionId,
        String storyLineId, String characterId) =>
    db.transaction(() async {
      final authorization = await readFixedAgentAuthorization(
          db, sessionId, storyLineId, characterId);
      if (authorization == null) {
        throw StateError('strict Agent has no fixed authorized binding');
      }
      final session = await (db.select(db.conversations)
            ..where((t) => t.id.equals(sessionId)))
          .getSingle();
      await _requireLegacyAgentMemoryHandled(db, session, storyLineId);
      if (await readVerifiedOpaqueAgentState(db, authorization) == null) {
        throw StateError('strict Agent state missing or invalid scope');
      }
    });

/// Caller supplies the fixed authorization read in the same database view.
Future<CharacterAgentState?> readVerifiedOpaqueAgentState(
    AppDatabase db, FixedAgentAuthorization authorization,
    {EffectiveHistoryState? history}) async {
  final binding = authorization.binding;
  final state = await readOpaqueAgentState(db, binding);
  if (state == null ||
      state.authorizationDigest !=
          fixedAgentAuthorizationDigest(authorization)) {
    return null;
  }
  history ??= await readEffectiveHistoryState(
      db, binding.sessionId, binding.storyLineId);
  if (state.effectiveHistoryRevision != history.revision ||
      state.effectiveHistoryDigest != history.digest) {
    return null;
  }
  try {
    return jsonDecode(state.stateJson) is Map ? state : null;
  } on FormatException {
    return null;
  }
}

bool isQualifiedAgentModelId(String modelId) {
  final separator = modelId.indexOf(':');
  return separator > 0 &&
      modelId == modelId.trim() &&
      !modelId.substring(0, separator).contains(RegExp(r'\s')) &&
      modelId.substring(separator + 1).trim().isNotEmpty;
}

typedef StrictSessionAllowed = bool Function(String sessionId);

Set<String> decodeIsolationLines(String raw) {
  final decoded = jsonDecode(raw);
  if (decoded is! List ||
      decoded.any((id) => id is! String || id.trim().isEmpty) ||
      decoded.toSet().length != decoded.length) {
    throw const FormatException('invalid isolation story lines');
  }
  return decoded.cast<String>().toSet();
}

String encodeIsolationLines(Set<String> ids) =>
    jsonEncode(ids.toList()..sort());

const strictRolloutRevoked =
    StrictAgentGateException('strict_rollout_revoked', '此会话的严格模式灰度许可已撤销，请确认本机配置后重试。');
const strictLinePending =
    StrictAgentGateException('strict_line_pending', '请先完成这条故事线的独立角色代理迁移。');
const strictRouteUnverified = StrictAgentGateException(
    'strict_route_unverified', '请先在对话设置中核验恢复后的本机模型路由。');

void requirePersistedStrict(
    Conversation session, String line, StrictSessionAllowed allowed,
    {bool requireReadyLine = true}) {
  if (session.isolationMode != 'strict' || !allowed(session.id)) {
    throw strictRolloutRevoked;
  }
  if (!requireReadyLine) return;
  if (decodeIsolationLines(session.isolationPendingLines).contains(line)) {
    throw strictLinePending;
  }
  if (decodeIsolationLines(session.isolationRestorePendingLines)
      .contains(line)) {
    throw strictRouteUnverified;
  }
}

Future<T> legacyGenerationWrite<T>(
    AppDatabase db, String sessionId, Future<T> Function() write) async {
  _requireDatabaseWritable(db);
  _legacyWriters[db] = (_legacyWriters[db] ?? 0) + 1;
  try {
    return await runSqliteWriteTransaction(db, () async {
      await requireLegacyGenerationWriter(db, sessionId);
      return write();
    });
  } finally {
    _legacyWriters[db] = _legacyWriters[db]! - 1;
  }
}

Future<void> requireLegacyGenerationWriter(
    AppDatabase db, String sessionId, {bool allowMissing = false}) async {
  _requireDatabaseWritable(db);
  // Take the writer before establishing the read view on a second handle.
  await db.customStatement(
      'UPDATE conversations SET isolation_revision = isolation_revision WHERE 0');
  _requireDatabaseWritable(db);
  final mode = await db.customSelect(
      'SELECT isolation_mode FROM conversations WHERE id = ?',
      variables: [Variable(sessionId)]).getSingleOrNull();
  if (mode == null && allowMissing) return;
  if (mode?.read<String>('isolation_mode') != 'legacy') {
    throw const StrictAgentGateException(
        'session_isolation_changed', '会话模式已变化，请刷新对话后重试。');
  }
}

class StrictAgentGateException implements Exception {
  final String code;
  final String message;

  const StrictAgentGateException(this.code, this.message);

  @override
  String toString() => message;
}

/// Frozen admission for one coordinator attempt. The history is read from the
/// captured durable baseline before provisional messages enter the copy.
class StrictAgentTurn {
  final String sessionId;
  final String storyLineId;
  final StrictSessionAllowed _allowed;
  late final EffectiveHistoryState _baseline;
  late final int _isolationRevision;
  late final Map<String, FixedAgentAuthorization> _authorizations;
  late final Map<String, CharacterAgentState> _verifiedStates;

  Map<String, CharacterAgentState> get verifiedStates => _verifiedStates;

  StrictAgentTurn(this.sessionId, this.storyLineId, this._allowed);

  Future<void> capture(AppDatabase copy, AppDatabase live,
      Map<String, AgentGenerationIdentity> speakers) async {
    _baseline = await readEffectiveHistoryState(copy, sessionId, storyLineId);
    final authorizations = <String, FixedAgentAuthorization>{};
    for (final entry in speakers.entries) {
      final authorization = await readFixedAgentAuthorization(
          copy, sessionId, storyLineId, entry.key);
      if (authorization == null ||
          !matchesFixedAgentGeneration(authorization, entry.value)) {
        throw const StrictAgentGateException(
            'strict_binding_mismatch', '请核对发言角色的固定资料版本和实际使用的模型绑定，再重试。');
      }
      authorizations[entry.key] = authorization;
    }
    final states = <String, CharacterAgentState>{};
    final session = await (copy.select(copy.conversations)
          ..where((row) => row.id.equals(sessionId)))
        .getSingle();
    requirePersistedStrict(session, storyLineId, _allowed);
    _isolationRevision = session.isolationRevision;
    for (final owner in sessionMemberIds(session)) {
      final authorization = authorizations[owner] ??
          await readFixedAgentAuthorization(
              copy, sessionId, storyLineId, owner);
      final state = authorization == null
          ? null
          : await readVerifiedOpaqueAgentState(copy, authorization,
              history: _baseline);
      if (state == null) {
        if (speakers.containsKey(owner)) throw _unready;
        continue;
      }
      authorizations[owner] = authorization!;
      states[owner] = state;
    }
    _authorizations = Map.unmodifiable(authorizations);
    _verifiedStates = Map.unmodifiable(states);
    await live.transaction(() => revalidate(live));
  }

  /// Call within the request admission view or the live commit transaction.
  Future<void> revalidate(AppDatabase db) async {
    _requireAllowed();
    final session = await (db.select(db.conversations)
          ..where((row) => row.id.equals(sessionId)))
        .getSingleOrNull();
    final current = await readEffectiveHistoryState(db, sessionId, storyLineId);
    if (session == null ||
        decodeStoryLineState(session.storyLines).currentId != storyLineId ||
        current.revision != _baseline.revision ||
        current.nonAppendRevision != _baseline.nonAppendRevision ||
        current.digest != _baseline.digest) {
      throw const StrictAgentGateException(
          'strict_history_changed', '会话故事线或已保存的历史有变化，请刷新并重新验源后重试。');
    }
    requirePersistedStrict(session, storyLineId, _allowed);
    if (session.isolationRevision != _isolationRevision) {
      throw strictRolloutRevoked;
    }
    try {
      await _requireLegacyAgentMemoryHandled(db, session, storyLineId);
    } on StateError {
      throw _unready;
    }
    for (final entry in _authorizations.entries) {
      final current = await readFixedAgentAuthorization(
          db, sessionId, storyLineId, entry.key);
      if (current != entry.value) {
        throw const StrictAgentGateException(
            'strict_binding_changed', '生成期间角色资料或模型授权有变化，请更新授权后重试。');
      }
      if (await readOpaqueAgentState(db, entry.value.binding) !=
          verifiedStates[entry.key]) {
        throw _unready;
      }
    }
    _requireAllowed();
  }

  void _requireAllowed() {
    if (!_allowed(sessionId)) {
      throw const StrictAgentGateException(
          'strict_rollout_revoked', '此会话的严格模式灰度许可已撤销，请确认本机配置后重试。');
    }
  }
}

const _unready = StrictAgentGateException(
    'strict_agent_unready', '请核对这条故事线的 Agent 状态来源和遗留记忆，完成独立验源后重试。');
