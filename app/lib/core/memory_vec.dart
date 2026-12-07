// 向量记忆：摄入（ingest）与检索（retrieve）——翻译自 Python app/memory_vec.py。
//
// 摄入：把对话片段嵌入后存入 Memories 表。若与已有未废弃记忆高度相似，
// 构成"事实版本链"——新记忆 supersede 旧记忆（旧记忆 is_superseded=True，
// 新记忆 prev_id 指向它）。三维重要度（emotional/plot/factual）启发式打分。
//
// 检索：先构造 session/line/owner/namespace/history 均合法的候选集，再做
// 余弦相似度排序和 top-K；禁止先取 top-K 再删除越权或失效行。
library;

import 'dart:convert';
import 'dart:math';

import 'package:drift/drift.dart';

import 'chat/story_line.dart';
import 'db/app_database.dart';
import 'effective_history.dart';
import 'embed.dart';
import 'memory_scope.dart';
import 'util.dart';

const _emotional = [
  '爱',
  '恨',
  '怕',
  '怒',
  '喜',
  '悲',
  '哭',
  '笑',
  '恐惧',
  '愤怒',
  '开心',
  '伤心'
];
const _plot = [
  '去',
  '来',
  '杀',
  '救',
  '战',
  '逃',
  '找',
  '发现',
  '决定',
  '开始',
  '结束',
  '攻',
  '守'
];
const _factual = [
  '是',
  '叫',
  '名',
  '住',
  '年',
  '岁',
  '职业',
  '身份',
  '魔法',
  '剑',
  '王国',
  '属于'
];

/// 三维重要度启发式打分 → (emotional, plot, factual)，归一化到 0~1。
({double emotional, double plot, double factual}) importance(String text) {
  double norm(int x) => (min(1.0, x / 3.0) * 1000).round() / 1000;
  var emo = 0, plot = 0, fact = 0;
  for (final w in _emotional) {
    emo += _count(text, w);
  }
  for (final w in _plot) {
    plot += _count(text, w);
  }
  for (final w in _factual) {
    fact += _count(text, w);
  }
  return (emotional: norm(emo), plot: norm(plot), factual: norm(fact));
}

int _count(String text, String word) {
  var count = 0;
  var idx = 0;
  while ((idx = text.indexOf(word, idx)) != -1) {
    count++;
    idx += word.length;
  }
  return count;
}

/// Explicit v25 compatibility writer. It never fabricates a trusted history
/// proof and therefore remains invisible to strict reads.
Future<void> ingest(
  AppDatabase db,
  String sessionId,
  List<Map<String, dynamic>> items,
  Embedder embedder, {
  double supersedeThreshold = 0.9,
  String? storyLineId,
}) =>
    _ingestRouted(db, sessionId, items.map(_memoryInput), embedder,
        supersedeThreshold: supersedeThreshold,
        storyLineId: storyLineId,
        route: const MemoryWriteRoute.legacyUnclassified());

/// Derived writer with agent ownership by default. Public promotion requires an
/// explicitly authorized [route], never text content. Items need a persisted
/// `source_message_id`. Explicit global routes persist in their own namespace.
Future<void> ingestDerived(
  AppDatabase db,
  String sessionId,
  List<Map<String, dynamic>> items,
  Embedder embedder, {
  double supersedeThreshold = 0.9,
  String? storyLineId,
  MemoryWriteRoute route = const MemoryWriteRoute.agent(),
}) =>
    _ingestRouted(db, sessionId, items.map(_memoryInput), embedder,
        supersedeThreshold: supersedeThreshold,
        storyLineId: storyLineId,
        route: route);

typedef _MemoryInput = ({
  String? sourceId,
  String? role,
  String? owner,
  String content,
  String? prefixDigest,
});

_MemoryInput _memoryInput(Map<String, dynamic> item) => (
      sourceId: item['source_message_id'] as String?,
      role: switch (item['role']) { final String role => role, _ => null },
      owner: item['character_id'] as String?,
      content: (item['content'] ?? '').toString(),
      prefixDigest: null,
    );

/// The producer's verified source material, frozen with the business patch.
class StagedDerivedMemory {
  final List<_MemoryInput> _sources;
  final Embedder _embedder;

  StagedDerivedMemory._(Iterable<_MemoryInput> sources, this._embedder)
      : _sources = List.unmodifiable(sources);

  List<Object?> get fingerprintPayload => [
        for (final source in _sources)
          [
            source.sourceId,
            source.role,
            source.owner,
            source.content,
            source.prefixDigest,
          ],
      ];
}

Future<StagedDerivedMemory> stageDerivedMemory(
  AppDatabase db,
  String sessionId,
  String storyLineId,
  List<Map<String, dynamic>> items,
  Embedder embedder,
) =>
    db.transaction(() async {
      final history = await _DerivedHistory.read(db, sessionId, storyLineId);
      final sources = <_MemoryInput>[];
      for (final input in items.map(_memoryInput)) {
        final match = history.match(input, const MemoryWriteRoute.agent());
        if (match == null) continue;
        sources.add((
          sourceId: match.row.id,
          role: match.row.role,
          owner: match.row.characterId,
          content: match.row.content,
          prefixDigest: match.digest,
        ));
      }
      return StagedDerivedMemory._(sources, embedder);
    });

/// The real history must agree with the source frozen by the producer. Use
/// the revision of the surrounding commit when writing the lasting proof.
Future<void> ingestCommittedDerived(
  AppDatabase db,
  String sessionId,
  StagedDerivedMemory staged, {
  required String storyLineId,
  required int committedHistoryRevision,
}) =>
    _ingestRouted(db, sessionId, staged._sources, staged._embedder,
        supersedeThreshold: 0.9,
        storyLineId: storyLineId,
        route: const MemoryWriteRoute.agent(),
        committedHistoryRevision: committedHistoryRevision);

class _DerivedHistory {
  final List<Message> rows;
  final Set<String> members;
  final int revision;

  _DerivedHistory(this.rows, this.members, this.revision);

  static Future<_DerivedHistory> read(
      AppDatabase db, String sessionId, String line,
      {bool requireOwnedCard = false}) async {
    final session = await (db.select(db.conversations)
          ..where((t) => t.id.equals(sessionId)))
        .getSingleOrNull();
    final revision = await readHistoryRevision(db, sessionId, line);
    if (session == null || !memoryStoryLineExists(session, line)) {
      return _DerivedHistory(const [], const {}, revision);
    }
    final members = memoryMemberIds(session).toSet();
    if (requireOwnedCard) {
      final cards = await (db.select(db.characterCards)
            ..where((t) => t.id.isIn(members)))
          .get();
      members.retainAll(cards
          .where(
              (card) => card.novelId == null || card.novelId == session.novelId)
          .map((card) => card.id));
    }
    return _DerivedHistory(
        await readEffectiveHistory(db, sessionId, line), members, revision);
  }

  ({Message row, String digest})? match(
      _MemoryInput input, MemoryWriteRoute route) {
    if (input.sourceId == null ||
        input.sourceId!.isEmpty ||
        input.content.trim().isEmpty) {
      return null;
    }
    final cursor = rows.indexWhere((row) => row.id == input.sourceId);
    if (cursor < 0) return null;
    final row = rows[cursor];
    if (!matchesDerivedMemoryMessage(row,
        role: input.role,
        content: input.content,
        owner: input.owner,
        members: members,
        requiresOwner: route.requiresOwner)) {
      return null;
    }
    final digest = effectiveHistoryDigest(rows.take(cursor + 1));
    if (input.prefixDigest != null && input.prefixDigest != digest) return null;
    return (row: row, digest: digest);
  }
}

Future<void> _ingestRouted(
  AppDatabase db,
  String sessionId,
  Iterable<_MemoryInput> items,
  Embedder embedder, {
  required double supersedeThreshold,
  required String? storyLineId,
  required MemoryWriteRoute route,
  int? committedHistoryRevision,
}) async {
  if (items.isEmpty) return;
  await db.transaction(() async {
    final line = await resolveMemoryStoryLineId(db, sessionId, storyLineId);
    final classified = route.namespace != MemoryNamespace.legacyUnclassified;
    final history = classified
        ? await _DerivedHistory.read(db, sessionId, line,
            requireOwnedCard: route.namespace == MemoryNamespace.global)
        : null;
    if (committedHistoryRevision != null &&
        history?.revision != committedHistoryRevision) {
      throw StateError('committed memory source revision mismatch');
    }
    // Version-chain candidates share the complete write scope and namespace.
    final known =
        <({String id, String? owner, List<double> vec, String text})>[];
    final rows = await (db.select(db.memories)
          ..where((t) =>
              t.sessionId.equals(sessionId) &
              t.storyLineId.equals(line) &
              t.visibility.equals(route.visibility) &
              t.isSuperseded.equals(false)))
        .get();
    for (final r in rows) {
      known.add((
        id: r.id,
        owner: r.characterId,
        vec: _decodeVec(r.embedding),
        text: r.content
      ));
    }

    for (final it in items) {
      final source = history?.match(it, route);
      if (classified && source == null) continue;
      final owner = source == null ? it.owner : source.row.characterId;
      final content = source?.row.content ?? it.content;
      final vec = embedder.embed(content);
      var prevId = '';
      var prevVecId = '';
      var prevTextId = '';
      var best = 0.0;
      var bestText = 0.0;
      for (final k in known) {
        if (k.owner != owner) continue;
        final sim = cosine(vec, k.vec);
        if (sim > best) {
          best = sim;
          prevVecId = k.id;
        }
        final ts = _textJaccard(content, k.text);
        if (ts > bestText) {
          bestText = ts;
          prevTextId = k.id;
        }
      }
      if (best >= supersedeThreshold) {
        prevId = prevVecId;
      } else if (bestText >= _textSimThreshold) {
        prevId = prevTextId;
      }

      final (emotional: emo, plot: plot, factual: fact) = importance(content);
      final id = newId();
      if (prevId.isNotEmpty) {
        await (db.update(db.memories)..where((t) => t.id.equals(prevId)))
            .write(const MemoriesCompanion(isSuperseded: Value(true)));
        known.removeWhere((row) => row.id == prevId);
      }
      await db.into(db.memories).insert(MemoriesCompanion.insert(
            id: id,
            sessionId: sessionId,
            characterId: Value(owner),
            content: Value(content),
            embedding: Value(jsonEncode(vec)),
            importance: Value(((emo + plot + fact) / 3 * 1000).round() / 1000),
            importanceDims: Value(jsonEncode({
              'emotional': emo,
              'plot': plot,
              'factual': fact,
            })),
            prevId: Value(prevId.isEmpty ? null : prevId),
            storyLineId: Value(line),
            visibility: Value(route.visibility),
            sourceMessageId: Value(source?.row.id),
            effectiveHistoryRevision: Value(history?.revision ?? 0),
            effectiveHistoryDigest: Value(source?.digest ?? ''),
          ));
      known.add((id: id, owner: owner, vec: vec, text: content));
    }
  });
}

/// 短文本字符集 Jaccard 相似度（1-gram 集合交并比）。
double _textJaccard(String a, String b) {
  if (a.isEmpty || b.isEmpty) return 0.0;
  final sa = a.split('').where((c) => c.trim().isNotEmpty).toSet();
  final sb = b.split('').where((c) => c.trim().isNotEmpty).toSet();
  final inter = sa.intersection(sb).length;
  final uni = sa.union(sb).length;
  return uni == 0 ? 0.0 : inter / uni;
}

const _textSimThreshold = 0.75;

/// Resolve live scope for recall or for a specific set of injected rows.
Future<List<Memory>> _scopedMemoryRows(
  AppDatabase db, {
  required String? sessionId,
  required String? characterId,
  required String? excludeSessionId,
  required bool strict,
  required String? storyLineId,
  required String? privateOwnerId,
  Set<String>? requestedIds,
}) async {
  if (sessionId != null) {
    final session = await (db.select(db.conversations)
          ..where((t) => t.id.equals(sessionId)))
        .getSingleOrNull();
    if (session == null && requestedIds != null) return const [];
    final state =
        session == null ? null : decodeStoryLineState(session.storyLines);
    final explicitLine = storyLineId?.trim();
    final line = explicitLine != null && explicitLine.isNotEmpty
        ? explicitLine
        : state?.current.id ?? defaultStoryLineId;
    if (state != null && !storyLineExists(state.lines, line)) {
      return const [];
    }
    final stmt = db.select(db.memories)
      ..where((t) {
        final legacy = strict
            ? const Constant(false)
            : t.visibility.equals('legacy_unclassified');
        final classified = (t.visibility.equals('public') |
                (t.visibility.equals('private') &
                    t.characterId.equalsNullable(privateOwnerId) &
                    t.characterId.isNotNull())) &
            t.effectiveHistoryDigest.isNotValue('');
        return t.sessionId.equals(sessionId) &
            t.storyLineId.equals(line) &
            t.isSuperseded.equals(false) &
            (legacy | classified);
      });
    if (excludeSessionId != null) {
      stmt.where((t) => t.sessionId.isNotValue(excludeSessionId));
    }
    if (characterId != null) {
      stmt.where((t) => t.characterId.equals(characterId));
    }
    if (requestedIds != null) stmt.where((t) => t.id.isIn(requestedIds));
    return stmt.get();
  } else {
    // Global reads need a concrete target and owner. Public session memory is
    // never promoted into this namespace. Conversation/member/novel ownership
    // is checked before any source memory row is read.
    if (characterId == null || excludeSessionId == null) return const [];
    final target = await (db.select(db.conversations)
          ..where((t) => t.id.equals(excludeSessionId)))
        .getSingleOrNull();
    if (target == null ||
        target.memoryScope == 'independent' ||
        !memoryMemberIds(target).contains(characterId)) {
      return const [];
    }
    // The current recall policy admits only legacy compatibility rows across
    // sessions. Explicit global rows stay outside all candidates in this batch.
    if (strict) return const [];
    final sourceQuery = db.select(db.conversations)
      ..where((t) =>
          t.id.isNotValue(excludeSessionId) &
          t.memoryScope.equals('legacy') &
          (target.novelId == null
              ? t.novelId.isNull()
              : t.novelId.equals(target.novelId!)));
    if (requestedIds != null) {
      final memorySources = db.selectOnly(db.memories)
        ..addColumns([db.memories.sessionId])
        ..where(db.memories.id.isIn(requestedIds));
      sourceQuery.where((t) => t.id.isInQuery(memorySources));
    }
    final possibleSources = await sourceQuery.get();
    final sources = {
      for (final source in possibleSources)
        if (memoryMemberIds(source).contains(characterId)) source.id: source,
    };
    if (sources.isEmpty) return const [];
    final memoryQuery = db.select(db.memories)
      ..where((t) =>
          t.sessionId.isIn(sources.keys) &
          t.characterId.equals(characterId) &
          t.isSuperseded.equals(false) &
          t.visibility.equals('legacy_unclassified'));
    if (requestedIds != null) memoryQuery.where((t) => t.id.isIn(requestedIds));
    final shared = await memoryQuery.get();
    final sourceLines = {
      for (final entry in sources.entries)
        entry.key: decodeStoryLineState(entry.value.storyLines)
            .lines
            .map((line) => line.id)
            .toSet(),
    };
    return [
      for (final row in shared)
        if (sourceLines[row.sessionId]!.contains(row.storyLineId)) row,
    ];
  }
}

/// 检索未废弃记忆，按余弦相似度召回 top-K。
Future<List<Memory>> retrieve(
  AppDatabase db,
  String? sessionId,
  String queryText,
  Embedder embedder, {
  int? topK,
  String? characterId,
  String? excludeSessionId,
  double retrieveThreshold = 0.05,
  bool strict = false,
  String? storyLineId,
  String? privateOwnerId,
}) async {
  topK ??= 5;
  final rows = await db.transaction(() async {
    final scoped = await _scopedMemoryRows(db,
        sessionId: sessionId,
        characterId: characterId,
        excludeSessionId: excludeSessionId,
        strict: strict,
        storyLineId: storyLineId,
        privateOwnerId: privateOwnerId);
    final validator = MemoryHistoryValidator(db, strict: strict);
    return [for (final row in scoped) if (await validator.accept(row)) row];
  });
  final q = embedder.embed(queryText);
  var scored = <({double sim, Memory row})>[];
  for (final r in rows) {
    final sim = cosine(q, _decodeVec(r.embedding));
    if (sim >= retrieveThreshold) {
      scored.add((sim: sim, row: r));
    }
  }
  scored.sort((a, b) => b.sim.compareTo(a.sim));

  // Global dedup remains after validity filtering and before Top-K.
  if (sessionId == null) {
    final picked = <List<double>>[];
    final deduped = <({double sim, Memory row})>[];
    for (final s in scored) {
      final vec = _decodeVec(s.row.embedding);
      if (picked.any((pe) => cosine(vec, pe) > 0.92)) continue;
      picked.add(vec);
      deduped.add(s);
    }
    scored = deduped;
  }

  final result = scored.take(topK).map((s) => s.row).toList();
  for (final m in result.where((m) => m.visibility == 'legacy_unclassified')) {
    Map<String, dynamic> dims;
    try {
      dims = jsonDecode(m.importanceDims) as Map<String, dynamic>;
    } catch (_) {
      dims = <String, dynamic>{};
    }
    dims['access_count'] = ((dims['access_count'] as num?)?.toInt() ?? 0) + 1;
    await (db.update(db.memories)..where((t) => t.id.equals(m.id)))
        .write(MemoriesCompanion(importanceDims: Value(jsonEncode(dims))));
  }
  return result;
}

/// Last fail-closed assertion before a caller is allowed to format rows into a
/// prompt. It re-runs the same scope and history checks without applying Top-K.
Future<void> assertMemoryInjectionValid(
  AppDatabase db,
  List<Memory> rows, {
  required String? sessionId,
  String? characterId,
  String? excludeSessionId,
  bool strict = false,
  String? storyLineId,
  String? privateOwnerId,
}) async {
  if (rows.isEmpty) return;
  await db.transaction(() async {
    final scoped = await _scopedMemoryRows(db,
        sessionId: sessionId,
        characterId: characterId,
        excludeSessionId: excludeSessionId,
        strict: strict,
        storyLineId: storyLineId,
        privateOwnerId: privateOwnerId,
        requestedIds: {for (final row in rows) row.id});
    final byId = {for (final row in scoped) row.id: row};
    final validator = MemoryHistoryValidator(db, strict: strict);
    for (final row in rows) {
      final current = byId[row.id];
      if (current == null ||
          !_sameInjectionIdentity(row, current) ||
          !await validator.accept(current)) {
        throw StateError(
            'memory ${row.id} failed scope or history validation before prompt injection');
      }
    }
  });
}

bool _sameInjectionIdentity(Memory before, Memory current) =>
    before.sessionId == current.sessionId &&
    before.storyLineId == current.storyLineId &&
    before.characterId == current.characterId &&
    before.visibility == current.visibility &&
    before.content == current.content &&
    before.importance == current.importance &&
    before.sourceMessageId == current.sourceMessageId &&
    before.effectiveHistoryRevision == current.effectiveHistoryRevision &&
    before.effectiveHistoryDigest == current.effectiveHistoryDigest &&
    before.isSuperseded == current.isSuperseded;

/// 格式化记忆为提示文本（与 Python format_memories 一致）。
String formatMemories(List<Memory> rows) {
  if (rows.isEmpty) return '';
  return rows
      .map((r) =>
          '- ${r.content} (importance ${r.importance.toStringAsFixed(3)})')
      .join('\n');
}

List<double> _decodeVec(String embedding) {
  try {
    final list = jsonDecode(embedding) as List;
    return list.map((e) => (e as num).toDouble()).toList();
  } catch (_) {
    return const [];
  }
}
