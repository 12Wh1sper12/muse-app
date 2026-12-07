import 'dart:convert';

import 'package:drift/drift.dart';

import 'agent_binding.dart';
import 'chat/chat_recovery_identity.dart';
import 'chat/story_line.dart';
import 'db/app_database.dart';
import 'db/sqlite_busy_retry.dart';
import 'session_contract.dart';
import 'turn_snapshot.dart';
import 'util.dart';

enum SessionModelSource {
  agent('session_agent'),
  all('session_all');

  const SessionModelSource(this.wire);
  final String wire;
}

typedef SessionModelOverride = ({
  String modelId,
  SessionModelSource source,
  String changeId,
});

typedef SessionModelOverrideLine = ({
  int revision,
  String? handledLegacyDigest,
  Map<String, SessionModelOverride> byCharacter,
});

const _emptyLine = (
  revision: 0,
  handledLegacyDigest: null,
  byCharacter: <String, SessionModelOverride>{},
);
const _invalid = FormatException('invalid strict session model overrides');

bool _validId(String id) =>
    id.isNotEmpty && id.trim() == id && !id.contains('\u0000');

bool isSessionModelChangeId(Object? id) =>
    id is String && _validId(id) && !id.contains(RegExp(r'\s'));

Map<String, SessionModelOverrideLine> decodeSessionModelOverrides(String? raw) {
  if (raw == null) return {};
  final decoded = jsonDecode(raw);
  if (decoded is! Map<String, dynamic> ||
      decoded.length != 2 ||
      decoded['version'] is! int ||
      decoded['version'] != 1 ||
      decoded['by_story_line'] is! Map<String, dynamic> ||
      canonicalJson(decoded) != raw) {
    throw _invalid;
  }
  final lines = <String, SessionModelOverrideLine>{};
  final changes = <String, (String, String, SessionModelSource)>{};
  for (final MapEntry(key: lineId, value: line)
      in (decoded['by_story_line'] as Map<String, dynamic>).entries) {
    if (!_validId(lineId) ||
        line is! Map<String, dynamic> ||
        line.length != 3 ||
        line['revision'] is! int ||
        (line['revision'] as int) <= 0 ||
        !line.containsKey('handled_legacy_digest') ||
        line['by_character'] is! Map<String, dynamic>) {
      throw _invalid;
    }
    final handled = line['handled_legacy_digest'];
    if (handled != null &&
        (handled is! String || !RegExp(r'^[0-9a-f]{64}$').hasMatch(handled))) {
      throw _invalid;
    }
    final entries = <String, SessionModelOverride>{};
    for (final MapEntry(key: owner, value: entry)
        in (line['by_character'] as Map<String, dynamic>).entries) {
      if (!_validId(owner) ||
          entry is! Map<String, dynamic> ||
          entry.length != 3 ||
          entry['model_id'] is! String ||
          !isQualifiedAgentModelId(entry['model_id'] as String) ||
          (entry['model_id'] as String).contains(RegExp(r'\s')) ||
          !isSessionModelChangeId(entry['change_id'])) {
        throw _invalid;
      }
      final source = SessionModelSource.values
          .where((source) => source.wire == entry['source'])
          .singleOrNull;
      if (source == null) throw _invalid;
      final model = entry['model_id'] as String;
      final change = entry['change_id'] as String;
      final identity = (lineId, model, source);
      final prior = changes[change];
      if (prior != null &&
          (prior != identity || source == SessionModelSource.agent)) {
        throw _invalid;
      }
      changes[change] = identity;
      entries[owner] = (modelId: model, source: source, changeId: change);
    }
    lines[lineId] = (
      revision: line['revision'] as int,
      handledLegacyDigest: handled as String?,
      byCharacter: Map.unmodifiable(entries),
    );
  }
  if (lines.isEmpty) throw _invalid;
  return lines;
}

String? _encode(Map<String, SessionModelOverrideLine> lines) => lines.isEmpty
    ? null
    : canonicalJson({
        'version': 1,
        'by_story_line': {
          for (final entry in lines.entries)
            entry.key: {
              'revision': entry.value.revision,
              'handled_legacy_digest': entry.value.handledLegacyDigest,
              'by_character': {
                for (final owner in entry.value.byCharacter.entries)
                  owner.key: {
                    'model_id': owner.value.modelId,
                    'source': owner.value.source.wire,
                    'change_id': owner.value.changeId,
                  },
              },
            },
        },
      });

Map<String, SessionModelOverrideLine> readSessionModelOverrideLines(
    Conversation session) {
  final lines = decodeSessionModelOverrides(session.strictModelOverrides);
  if (lines.isEmpty) return lines;
  final story = decodeStoryLineState(session.storyLines);
  final owners = sessionMemberIds(session);
  if (!isActiveStoryLine(session.storyLines, story.currentId) ||
      lines.entries.any((entry) =>
          story.lines.where((line) => line.id == entry.key).length != 1 ||
          !entry.value.byCharacter.keys.every(owners.contains))) {
    throw _invalid;
  }
  return lines;
}

Future<String?> planLegacyModelDisposition(
    Conversation session, String lineId, SessionModelOverrideAction? decision,
    {String? adoptChangeId}) async {
  final lines = readSessionModelOverrideLines(session);
  final line = lines[lineId] ?? _emptyLine;
  final model = session.modelOverride;
  if (model == null ||
      model.isEmpty ||
      line.handledLegacyDigest == _legacyDigest(model)) {
    return session.strictModelOverrides;
  }
  if (decision != SessionModelOverrideAction.adoptLegacy &&
      decision != SessionModelOverrideAction.dismissLegacy) {
    throw const AgentBindingException(
        'override_legacy_pending', '请选择沿用或弃用本故事线的旧模型覆盖。');
  }
  final entries = Map.of(line.byCharacter);
  if (decision == SessionModelOverrideAction.adoptLegacy) {
    await resolveStrictAgentRoute(model);
    final changeId = adoptChangeId ?? newId();
    for (final owner in sessionMemberIds(session)) {
      entries[owner] =
          (modelId: model, source: SessionModelSource.all, changeId: changeId);
    }
  }
  lines[lineId] = (
    revision: line.revision + 1,
    handledLegacyDigest: _legacyDigest(model),
    byCharacter: entries
  );
  return _encode(lines);
}

Value<String?> removeStoryModelOverrides(Conversation session, String lineId) {
  final lines = readSessionModelOverrideLines(session);
  return lines.remove(lineId) == null
      ? const Value.absent()
      : Value(_encode(lines));
}

Value<String?> removeMemberModelOverrides(
    Conversation session, Set<String> removed) {
  final lines = readSessionModelOverrideLines(session);
  var changed = false;
  for (final MapEntry(key: id, value: line) in lines.entries.toList()) {
    final next = Map.of(line.byCharacter)
      ..removeWhere((owner, _) => removed.contains(owner));
    if (next.length == line.byCharacter.length) continue;
    lines[id] = (
      revision: line.revision + 1,
      handledLegacyDigest: line.handledLegacyDigest,
      byCharacter: next,
    );
    changed = true;
  }
  return changed ? Value(_encode(lines)) : const Value.absent();
}

enum SessionModelOverrideAction {
  setAgent,
  clearAgent,
  setAll,
  clearAll,
  adoptLegacy,
  dismissLegacy
}

class SessionModelOverrideSettings {
  final String sessionId;
  final String storyLineId;
  final List<String> members;
  final String? pendingLegacyModel;
  final Map<String, SessionModelOverride> byCharacter;
  final Map<String, AgentBindingException> modelIssues;
  final String _scopeIdentity;
  final SessionModelOverrideLine _line;

  SessionModelOverrideSettings._(
      this.sessionId,
      this.storyLineId,
      List<String> members,
      this.pendingLegacyModel,
      this._scopeIdentity,
      this._line,
      [Map<String, AgentBindingException> modelIssues = const {}])
      : members = List.unmodifiable(members),
        byCharacter = _line.byCharacter,
        modelIssues = Map.unmodifiable(modelIssues);
}

class SessionModelOverrideProposal {
  final SessionModelOverrideSettings base;
  final SessionModelOverrideAction action;
  final List<String> targets;
  final AgentModelRoute? route;

  SessionModelOverrideProposal._(
      this.base, this.action, List<String> targets, this.route)
      : targets = List.unmodifiable(targets);
}

const _conflict =
    AgentBindingException('override_conflict', '故事线、成员或模型覆盖已变化，请刷新后重新确认。');

class SessionModelOverrideService {
  final AppDatabase db;
  final StrictSessionAllowed allowed;

  const SessionModelOverrideService(this.db, this.allowed);

  Future<SessionModelOverrideSettings> inspect(
      String sessionId, String lineId) async {
    final (_, _, base) = await db.transaction(() => _read(sessionId, lineId));
    final issues = <String, AgentBindingException>{};
    for (final model
        in base.byCharacter.values.map((entry) => entry.modelId).toSet()) {
      try {
        await resolveStrictAgentRoute(model);
      } on AgentBindingException catch (issue) {
        issues[model] = issue;
      }
    }
    _requireAllowed(sessionId);
    return SessionModelOverrideSettings._(sessionId, lineId, base.members,
        base.pendingLegacyModel, base._scopeIdentity, base._line, issues);
  }

  Future<SessionModelOverrideProposal> preview(
    SessionModelOverrideSettings base, {
    required SessionModelOverrideAction action,
    String? characterId,
    String? modelId,
  }) async {
    final (session, _, current) =
        await db.transaction(() => _read(base.sessionId, base.storyLineId));
    _check(base, current, action);
    final targets = switch (action) {
      SessionModelOverrideAction.setAgent ||
      SessionModelOverrideAction.clearAgent =>
        [
          if (characterId != null && current.members.contains(characterId))
            characterId,
        ],
      _ => current.members,
    };
    if (targets.isEmpty) throw _conflict;
    final route = switch (action) {
      SessionModelOverrideAction.setAgent ||
      SessionModelOverrideAction.setAll =>
        await resolveStrictAgentRoute(modelId ?? ''),
      SessionModelOverrideAction.adoptLegacy =>
        await resolveStrictAgentRoute(current.pendingLegacyModel!),
      _ => null,
    };
    if (route != null) await _requireFixedTargets(session, targets);
    _requireAllowed(base.sessionId);
    return SessionModelOverrideProposal._(base, action, targets, route);
  }

  Future<void> confirm(SessionModelOverrideProposal proposal,
      {bool Function()? editorOwnsScope}) async {
    final base = proposal.base;
    final id = base.sessionId;
    _requireAllowed(id, editorOwnsScope);
    if (proposal.route case final route?) {
      if (await resolveStrictAgentRoute(route.modelId) != route) {
        throw _conflict;
      }
    }
    _requireAllowed(id, editorOwnsScope);
    enterSessionGeneration(db, id);
    try {
      await runSqliteWriteTransaction(db, () async {
        // Claim the writer before reading the CAS base, across SQLite handles.
        await db.customStatement(
            'UPDATE conversations SET strict_model_overrides = strict_model_overrides WHERE 0');
        final (session, lines, current) = await _read(id, base.storyLineId);
        final action = proposal.action;
        _check(base, current, action);
        final route = proposal.route;
        final targets = proposal.targets;
        if (route != null) await _requireFixedTargets(session, targets);
        final next = Map.of(current.byCharacter);
        var handled = current._line.handledLegacyDigest;
        switch (action) {
          case SessionModelOverrideAction.setAgent:
          case SessionModelOverrideAction.setAll:
          case SessionModelOverrideAction.adoptLegacy:
            final change = newId();
            final source = action == SessionModelOverrideAction.setAgent
                ? SessionModelSource.agent
                : SessionModelSource.all;
            for (final owner in targets) {
              next[owner] =
                  (modelId: route!.modelId, source: source, changeId: change);
            }
            if (action == SessionModelOverrideAction.adoptLegacy) {
              handled = _legacyDigest(current.pendingLegacyModel!);
            }
          case SessionModelOverrideAction.clearAgent:
            if (next.remove(targets.single) == null) return;
          case SessionModelOverrideAction.clearAll:
            if (next.isEmpty) return;
            next.clear();
          case SessionModelOverrideAction.dismissLegacy:
            handled = _legacyDigest(current.pendingLegacyModel!);
        }
        lines[base.storyLineId] = (
          revision: current._line.revision + 1,
          handledLegacyDigest: handled,
          byCharacter: next,
        );
        await (db.update(db.conversations)..where((row) => row.id.equals(id)))
            .write(ConversationsCompanion(
                strictModelOverrides: Value(_encode(lines))));
        _requireAllowed(id, editorOwnsScope);
      });
    } finally {
      leaveSessionGeneration(db, id);
    }
  }

  Future<
      (
        Conversation,
        Map<String, SessionModelOverrideLine>,
        SessionModelOverrideSettings
      )> _read(String id, String lineId) async {
    _requireAllowed(id);
    final session = await (db.select(db.conversations)
          ..where((row) => row.id.equals(id)))
        .getSingleOrNull();
    if (session == null || !isActiveStoryLine(session.storyLines, lineId)) {
      throw _conflict;
    }
    requirePersistedStrict(session, lineId, allowed, requireReadyLine: false);
    final lines = readSessionModelOverrideLines(session);
    final line = lines[lineId] ?? _emptyLine;
    final legacy = session.modelOverride;
    final pending = legacy != null &&
            legacy.isNotEmpty &&
            _legacyDigest(legacy) != line.handledLegacyDigest
        ? legacy
        : null;
    final base = SessionModelOverrideSettings._(
        id,
        lineId,
        sessionMemberIds(session),
        pending,
        await ChatRecoveryIdentity(db).formal(id, lineId),
        line);
    return (session, lines, base);
  }

  void _check(SessionModelOverrideSettings base,
      SessionModelOverrideSettings current, SessionModelOverrideAction action) {
    final legacy = action == SessionModelOverrideAction.adoptLegacy ||
        action == SessionModelOverrideAction.dismissLegacy;
    if (base._scopeIdentity != current._scopeIdentity ||
        base._line.revision != current._line.revision ||
        base._line.handledLegacyDigest != current._line.handledLegacyDigest ||
        base.byCharacter.length != current.byCharacter.length ||
        base.byCharacter.entries
            .any((entry) => current.byCharacter[entry.key] != entry.value) ||
        (legacy &&
            (base.pendingLegacyModel == null ||
                base.pendingLegacyModel != current.pendingLegacyModel))) {
      throw _conflict;
    }
  }

  Future<void> _requireFixedTargets(
      Conversation session, List<String> targets) async {
    for (final owner in targets) {
      if (await readFixedAgentCard(db, session, owner) == null) {
        throw const AgentBindingException(
            'override_card', '角色的固定资料无法核实，请刷新后重试。');
      }
    }
  }

  void _requireAllowed(String id, [bool Function()? ownsScope]) {
    if (!allowed(id) || !(ownsScope?.call() ?? true)) {
      throw const AgentBindingException(
          'override_not_allowed', '当前会话的严格模式设置入口已失效。');
    }
  }
}

String _legacyDigest(String value) =>
    turnSnapshotDigest({'legacy_model': value});
