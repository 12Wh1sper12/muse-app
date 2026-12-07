/// W2-1b：生成回合世界书快照（schema v23 `generation_worldbook_snapshots`）。
///
/// 一个逻辑操作（[operationId]）对应至多一张快照，在首次模型 HTTP 之前
/// 持久化「授权范围 + 内容版本 + 扫描配置 + 实际命中（含概率掷骰结果与
/// scanner 计数）」。同操作重试以快照为唯一权威恢复，不重读实时世界书、
/// 挂载或卡，也不重新掷概率；快照随会话删除，绝不随源世界书级联。
///
/// 完整性（digest）与身份（session/storyLine/novel/锚/卡修订）分开校验，
/// 恢复时先验身份再验 digest，任一失败都不回退到实时读取。
library;

import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;

import '../db/app_database.dart';
import '../util.dart';
import '../session_contract.dart';
import '../turn_snapshot.dart';
import 'director_batch.dart' show directorBatchDigest;
import 'worldbook_scope.dart';
import 'worldbook_source_policy.dart';

/// 历史快照缺失／损坏／身份不符。阻断并提示重新生成，不重建、不回填。
class WorldbookSnapshotException implements Exception {
  const WorldbookSnapshotException();

  @override
  String toString() =>
      'worldbook_snapshot_unavailable: 本轮世界书快照无法安全恢复，请核对后重新生成。';
}

/// 新快照超过体积上限。安全拒绝（不截断），在首次 HTTP 前抛出。
class WorldbookSnapshotTooLargeException implements Exception {
  const WorldbookSnapshotTooLargeException();

  @override
  String toString() => 'worldbook_snapshot_too_large: 本轮世界书快照过大，无法安全保存，请精简后重试。';
}

/// 快照体积上限（规范化 UTF-8 序列化后的 manifest+payload 总字节数）。
/// 依据隔离合成数据测量提出（见 handoff/w2-1b-b-20261103/REPORT.md）；
/// 会明显限制正常大型世界书时为待 Lydia 决定事项。
const int worldbookSnapshotMaxBytes = 4 * 1024 * 1024;

const int worldbookSnapshotFormatVersion = 2;

/// 一名发言人的冻结角色扫描（含掷骰命中与 scanner 计数终值）。
class FrozenCharacterScan {
  final List<Map<String, dynamic>> matched;
  final List<Map<String, dynamic>> explains;
  final Map<String, dynamic> stateAfter;
  const FrozenCharacterScan({
    required this.matched,
    required this.explains,
    required this.stateAfter,
  });

  Map<String, dynamic> toJson() => {
        'matched': matched,
        'explains': explains,
        'state_after': stateAfter,
      };

  static FrozenCharacterScan fromJson(Map<String, dynamic> json) {
    final matched = json['matched'];
    final explains = json['explains'];
    final stateAfter = json['state_after'];
    if (matched is! List || explains is! List || stateAfter is! Map) {
      throw const WorldbookSnapshotException();
    }
    return FrozenCharacterScan(
      matched: [
        for (final entry in matched)
          if (entry is! Map)
            throw const WorldbookSnapshotException()
          else
            Map<String, dynamic>.from(entry),
      ],
      explains: [
        for (final entry in explains)
          if (entry is! Map)
            throw const WorldbookSnapshotException()
          else
            Map<String, dynamic>.from(entry),
      ],
      stateAfter: Map<String, dynamic>.from(stateAfter),
    );
  }
}

Map<String, dynamic> _stripRuntimeMetadata(Map<String, dynamic> entry) =>
    Map<String, dynamic>.from(entry)
      ..removeWhere((key, _) => const {
            '_worldbook_id',
            '_entry_id',
            '_book_recursive_scanning',
          }.contains(key));

/// 用户锚采纳结果（W2-1b-R1）：[snapshot] 为采纳的快照（null＝按新操作
/// 继续）；[hadCandidates] 区分「同锚完全没有候选」（低层 reusesUser 的
/// 中断拒绝仍适用）与「候选存在但仅成员绑定不同」（成员刷新/替换流程，
/// 按新操作继续）。
class UserAnchorAdoption {
  final TurnWorldbookSnapshot? snapshot;
  final bool hadCandidates;
  const UserAnchorAdoption(this.snapshot, this.hadCandidates);
}

/// 一轮生成操作的世界书快照。恢复后经 [buildScope] 重建与创建时
/// 逐字节一致的 [GenerationWorldbookScope]。
class TurnWorldbookSnapshot {
  final String id;
  final String operationId;
  final String sessionId;
  final String storyLineId;
  final String? novelId;
  final String operationKind;
  final String anchorType;
  final String? anchorMessageId;
  final int? anchorVersion;
  final Map<String, dynamic> manifest;
  final Map<String, dynamic> payload;
  final String digest;

  /// true 表示 create() 命中已存在的同操作快照（幂等复用，未覆盖）。
  final bool existing;
  final int formatVersion;

  const TurnWorldbookSnapshot._({
    required this.id,
    required this.operationId,
    required this.sessionId,
    required this.storyLineId,
    required this.novelId,
    required this.operationKind,
    required this.anchorType,
    required this.anchorMessageId,
    required this.anchorVersion,
    required this.manifest,
    required this.payload,
    required this.digest,
    this.existing = false,
    this.formatVersion = worldbookSnapshotFormatVersion,
  });

  /// 冻结的会话扫描命中（条目数组，与创建时 sessionEntries 同源同序）。
  List<Map<String, dynamic>> get sessionMatched {
    final scan = payload['session_scan'];
    if (scan is! Map) throw const WorldbookSnapshotException();
    final matched = scan['matched'];
    if (matched is! List) throw const WorldbookSnapshotException();
    return [
      for (final entry in matched)
        if (entry is! Map)
          throw const WorldbookSnapshotException()
        else
          Map<String, dynamic>.from(entry),
    ];
  }

  /// 会话扫描后的 scanner 计数终值（幂等 SET 的目标值）。
  Map<String, dynamic> get sessionStateAfter {
    final scan = payload['session_scan'];
    if (scan is! Map) throw const WorldbookSnapshotException();
    final state = scan['state_after'];
    if (state is! Map) throw const WorldbookSnapshotException();
    return Map<String, dynamic>.from(state);
  }

  /// 冻结的逐角色扫描。仅覆盖创建时的计划发言人；缺失的发言人由
  /// 消费方回退为现场扫描（该角色从未被本操作推进过状态）。
  Map<String, FrozenCharacterScan> get characterScans {
    final raw = payload['character_scans'];
    if (raw is! Map) throw const WorldbookSnapshotException();
    final scans = <String, FrozenCharacterScan>{};
    for (final entry in raw.entries) {
      if (entry.key is! String || entry.value is! Map) {
        throw const WorldbookSnapshotException();
      }
      scans[entry.key as String] = FrozenCharacterScan.fromJson(
          Map<String, dynamic>.from(entry.value as Map));
    }
    return scans;
  }

  FrozenCharacterScan? characterScan(String memberId) =>
      characterScans[memberId];

  /// W2-1b-R2：会话挂载的世界书 ID（冻结值）。只有合法快照缺少整个
  /// scope 时才返回 null；字段缺失、显式 null 或类型错误均拒绝，不能把
  /// 「无世界书」解释为保留实时挂载。
  List<String>? get sessionWorldbookIds {
    final scope = payload['scope'];
    if (scope is! Map) return null;
    final ids = scope['session_worldbook_ids'];
    if (ids is! List) throw const WorldbookSnapshotException();
    return _stringList(ids);
  }

  /// W2-1b-R2：某张卡冻结的 worldbook_ids。空数组是显式空挂载，必须与
  /// null 区分；缺字段的损坏快照拒绝，不能回退到实时卡。
  List<String>? cardWorldbookIds(String memberId) {
    final scope = payload['scope'];
    if (scope is! Map) return null;
    final map = scope['character_worldbook_ids'];
    if (map is! Map || !map.containsKey(memberId)) {
      throw const WorldbookSnapshotException();
    }
    final ids = map[memberId];
    if (ids is! List) throw const WorldbookSnapshotException();
    return _stringList(ids);
  }

  /// W2-1b-R2：某张卡冻结的 character_book。writer 已将 null／空对象
  /// 规范化为空 entries；恢复该空集合，不得保留实时 character_book。
  Map<String, dynamic>? cardCharacterBook(String memberId) {
    final scope = payload['scope'];
    if (scope is! Map) return null;
    final map = scope['character_embedded_entries'];
    if (map is! Map || !map.containsKey(memberId)) {
      throw const WorldbookSnapshotException();
    }
    final entries = map[memberId];
    if (entries is! List) throw const WorldbookSnapshotException();
    final list = <Map<String, dynamic>>[];
    for (final entry in entries) {
      if (entry is! Map) throw const WorldbookSnapshotException();
      list.add(Map<String, dynamic>.from(entry));
    }
    return <String, dynamic>{'entries': list};
  }

  Map<String, dynamic> cardForGeneration(
      String memberId, Map<String, dynamic> current) {
    final raw = (payload['scope'] as Map)['cards'] as Map;
    if (formatVersion == 2) {
      final frozen = raw[memberId];
      if (frozen is! Map) throw const WorldbookSnapshotException();
      return Map<String, dynamic>.from(frozen);
    }
    final ids = cardWorldbookIds(memberId);
    final book = cardCharacterBook(memberId);
    return {
      ...current,
      if (ids != null) 'worldbook_ids': ids,
      if (book != null) 'character_book': book
    };
  }

  static List<String> _stringList(List<dynamic> values) {
    final result = <String>[];
    for (final value in values) {
      if (value is! String) throw const WorldbookSnapshotException();
      result.add(value);
    }
    return result;
  }

  /// W2-1b 体积口径：规范化 UTF-8 序列化后的 manifest+payload 总字节数
  /// （与持久化列一致；测量与上限检查共用同一口径）。
  int get serializedBytes =>
      utf8.encode(jsonEncode(manifest)).length +
      utf8.encode(jsonEncode(payload)).length;

  /// 依据快照重建 scope。存储时保留创建顺序，重建结果与创建时的
  /// live resolve 逐字节一致（同一私有构造、同一派生代码路径）。
  GenerationWorldbookScope buildScope() {
    try {
      final scope = payload['scope'];
      if (scope is! Map) throw const WorldbookSnapshotException();
      final cards = scope['cards'];
      final sessionIds = scope['session_worldbook_ids'];
      final characterIds = scope['character_worldbook_ids'];
      final sessionEmbedded = scope['session_embedded_entries'];
      final characterEmbedded = scope['character_embedded_entries'];
      final books = scope['books'];
      if (cards is! Map ||
          sessionIds is! List ||
          characterIds is! Map ||
          sessionEmbedded is! List ||
          characterEmbedded is! Map ||
          books is! List) {
        throw const WorldbookSnapshotException();
      }
      return GenerationWorldbookScope.fromFrozen(
        sourcePolicy: formatVersion == 1
            ? const WorldbookSourcePolicy.includeAll()
            : WorldbookSourcePolicy.parse(
                jsonEncode(manifest['source_policy'])),
        revisionSources: formatVersion == 1
            ? const {}
            : {
                for (final entry in (scope['revision_sources'] as Map).entries)
                  entry.key as String:
                      Map<String, dynamic>.from(entry.value as Map),
              },
        sessionId: sessionId,
        novelId: novelId,
        cards: {
          for (final entry in cards.entries)
            entry.key as String: Map<String, dynamic>.from(entry.value as Map),
        },
        books: [
          for (final row in books)
            if (row is! Map)
              throw const WorldbookSnapshotException()
            else
              _worldbookFromJson(Map<String, dynamic>.from(row)),
        ],
        sessionWorldbookIds: [
          for (final id in sessionIds)
            if (id is! String) throw const WorldbookSnapshotException() else id,
        ],
        characterWorldbookIds: {
          for (final entry in characterIds.entries)
            entry.key as String: [
              for (final id in (entry.value as List? ?? const []))
                if (id is! String)
                  throw const WorldbookSnapshotException()
                else
                  id,
            ],
        },
        sessionEmbeddedEntries: [
          for (final entry in sessionEmbedded)
            if (entry is! Map)
              throw const WorldbookSnapshotException()
            else
              Map<String, dynamic>.from(entry),
        ],
        characterEmbeddedEntries: {
          for (final entry in characterEmbedded.entries)
            entry.key as String: [
              for (final value in (entry.value as List? ?? const []))
                if (value is! Map)
                  throw const WorldbookSnapshotException()
                else
                  Map<String, dynamic>.from(value),
            ],
        },
      );
    } on WorldbookSnapshotException {
      rethrow;
    } on WorldbookScopeException {
      rethrow;
    } catch (_) {
      throw const WorldbookSnapshotException();
    }
  }

  static Worldbook _worldbookFromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final name = json['name'];
    final entries = json['entries'];
    if (id is! String || name is! String || entries is! String) {
      throw const WorldbookSnapshotException();
    }
    return Worldbook(
      id: id,
      name: name,
      description: json['description'] as String? ?? '',
      entries: entries,
      loadMode: json['load_mode'] as String? ?? 'auto',
      recursiveScanning: (json['recursive_scanning'] as num?)?.toInt(),
      novelId: json['novel_id'] as String?,
      createdAt: DateTime.tryParse(json['created_at'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }

  static Map<String, dynamic> _worldbookToJson(Worldbook book) => {
        'id': book.id,
        'name': book.name,
        'description': book.description,
        'entries': book.entries,
        'load_mode': book.loadMode,
        'recursive_scanning': book.recursiveScanning,
        'novel_id': book.novelId,
        'created_at': book.createdAt.toIso8601String(),
      };

  // ── 创建 ────────────────────────────────────────────────────────────────

  /// 在首次模型 HTTP 之前持久化本轮快照。同操作 ID 已存在且身份一致时
  /// 幂等复用（返回 existing=true 的既有快照，绝不覆盖）；身份不一致拒绝。
  static Future<TurnWorldbookSnapshot> create(
    AppDatabase db, {
    required String operationId,
    required String sessionId,
    required String storyLineId,
    required String? novelId,
    required String operationKind,
    required String anchorType,
    required String? anchorMessageId,
    required int? anchorVersion,
    required GenerationWorldbookScope scope,
    required Map<String, String> bindings,
    required List<Map<String, dynamic>> sessionMatched,
    required Map<String, dynamic> sessionStateBefore,
    required Map<String, dynamic> sessionStateAfter,
    required Map<String, FrozenCharacterScan> characterScans,
  }) async {
    final sessionBookIds = scope.sessionWorldbookIds.toList();
    final manifest = {
      'formatVersion': worldbookSnapshotFormatVersion,
      'source_policy': scope.sourcePolicy.toJson(),
      'member_ids': scope.cards.keys.toList(),
      'replaced_sources': [
        for (final item in scope.sourcePolicy.replacements)
          {
            ...item,
            'status': 'replaced',
            'source_owner': null,
            'selected_owner': novelId,
            'embedded_digest': directorBatchDigest(
                scope.cards[item['cardId']]?['character_book']),
          }
      ],
      'session_id': sessionId,
      'story_line_id': storyLineId,
      'novel_id': novelId,
      'bindings': bindings,
      'sources': [
        for (final book in scope.books)
          {
            'id': book.id,
            // 归属类型：会话挂载 or 角色关联（同一本书可能同时被两类引用，
            // 按会话挂载优先标注；类型仅为清单记录，不参与授权判定）。
            'kind': sessionBookIds.contains(book.id)
                ? 'session_mounted'
                : 'character_linked',
            'novel_id': book.novelId,
            'load_mode': book.loadMode,
            'recursive_scanning': book.recursiveScanning,
            'name': book.name,
            'entries_digest': directorBatchDigest(jsonDecode(book.entries)),
          },
      ],
      'session_embedded_count': scope.sessionEntries().length,
    };
    final payload = {
      'scope': {
        'revision_sources': scope.revisionSources,
        'cards': scope.cards,
        'session_worldbook_ids': sessionBookIds,
        'character_worldbook_ids': {
          for (final entry in scope.characterWorldbookIds.entries)
            entry.key: entry.value.toList(),
        },
        'session_embedded_entries':
            scope.sessionEmbeddedEntries.map(_stripRuntimeMetadata).toList(),
        'character_embedded_entries': {
          for (final entry in scope.characterEmbeddedEntries.entries)
            entry.key: entry.value.map(_stripRuntimeMetadata).toList(),
        },
        'books': [
          for (final book in scope.books) _worldbookToJson(book),
        ],
      },
      'session_scan': {
        'matched': sessionMatched,
        'state_before': sessionStateBefore,
        'state_after': sessionStateAfter,
      },
      'character_scans': {
        for (final entry in characterScans.entries)
          entry.key: entry.value.toJson(),
      },
    };
    final manifestJson = jsonEncode(manifest);
    final payloadJson = jsonEncode(payload);
    TurnWorldbookSnapshot._(
            id: '',
            operationId: operationId,
            sessionId: sessionId,
            storyLineId: storyLineId,
            novelId: novelId,
            operationKind: operationKind,
            anchorType: anchorType,
            anchorMessageId: anchorMessageId,
            anchorVersion: anchorVersion,
            manifest: manifest,
            payload: payload,
            digest: '')
        ._validateFormat2(bindings);
    final totalBytes =
        utf8.encode(manifestJson).length + utf8.encode(payloadJson).length;
    if (totalBytes > worldbookSnapshotMaxBytes) {
      throw const WorldbookSnapshotTooLargeException();
    }
    final digest = envelopeDigest(
      formatVersion: worldbookSnapshotFormatVersion,
      manifest: manifest,
      payload: payload,
      operationId: operationId,
      sessionId: sessionId,
      storyLineId: storyLineId,
      novelId: novelId,
      anchorType: anchorType,
      anchorMessageId: anchorMessageId,
      anchorVersion: anchorVersion,
    );

    Future<TurnWorldbookSnapshot?> readExisting() async {
      final row = await _selectByOperation(db, operationId);
      if (row == null) return null;
      // W2-1b-R1：幂等复用前做与恢复同级的完整校验——身份（session/
      // storyLine/novel/锚）+ 解析 + digest 重算 + 绑定；任一失败拒绝，
      // 绝不覆盖原记录。
      if (row.sessionId != sessionId ||
          row.storyLineId != storyLineId ||
          row.novelId != novelId ||
          row.anchorType != anchorType ||
          row.anchorMessageId != anchorMessageId ||
          row.anchorVersion != anchorVersion) {
        throw const WorldbookSnapshotException();
      }
      final snapshot = _verified(
        row,
        sessionId: sessionId,
        storyLineId: storyLineId,
        expectedNovelId: novelId,
        expectedBindings: bindings,
        existing: true,
      );
      await _verifyFormat2Members(db, snapshot);
      return snapshot;
    }

    final existingSnapshot = await readExisting();
    if (existingSnapshot != null) return existingSnapshot;
    try {
      await db.into(db.generationWorldbookSnapshots).insert(
            GenerationWorldbookSnapshotsCompanion.insert(
              id: newId(),
              operationId: operationId,
              sessionId: sessionId,
              storyLineId: storyLineId,
              novelId: Value(novelId),
              operationKind: operationKind,
              anchorType: anchorType,
              anchorMessageId: Value(anchorMessageId),
              anchorVersion: Value(anchorVersion),
              sourceManifest: manifestJson,
              payloadJson: payloadJson,
              digest: digest,
              formatVersion: worldbookSnapshotFormatVersion,
            ),
          );
    } catch (_) {
      // UNIQUE(operation_id) 竞态：并发创建只允许产生一个快照。
      final raced = await readExisting();
      if (raced == null) rethrow;
      return raced;
    }
    final row = await _selectByOperation(db, operationId);
    if (row == null) throw const WorldbookSnapshotException();
    return _fromRow(row);
  }

  // ── 恢复 ────────────────────────────────────────────────────────────────

  /// 按请求锚恢复原操作快照。解析次序：操作 ID → 目标 AI 消息（provenance
  /// 反查）→ 用户消息锚。任一路径失败（缺失／损坏／身份不符）都抛
  /// [WorldbookSnapshotException]，绝不回退到实时读取。
  static Future<TurnWorldbookSnapshot> recover(
    AppDatabase db, {
    required String sessionId,
    required String storyLineId,
    required String? expectedNovelId,
    required Map<String, String> expectedBindings,
    String? operationId,
    String? targetMessageId,
    bool reusesUser = false,
  }) async {
    try {
      if (operationId != null) {
        final row = await _selectByOperation(db, operationId);
        if (row == null) throw const WorldbookSnapshotException();
        final snapshot = _verified(
          row,
          sessionId: sessionId,
          storyLineId: storyLineId,
          expectedNovelId: expectedNovelId,
          expectedBindings: expectedBindings,
        );
        await _verifyTargetBinding(
          db,
          snapshot,
          sessionId: sessionId,
          storyLineId: storyLineId,
          targetMessageId: targetMessageId,
        );
        return snapshot;
      }
      if (targetMessageId != null) {
        final target =
            await _targetRow(db, sessionId, storyLineId, targetMessageId);
        if (target == null) throw const WorldbookSnapshotException();
        final binding = _provenanceOperation(target);
        if (binding == null) throw const WorldbookSnapshotException();
        final row = await _selectByOperation(db, binding);
        if (row == null) throw const WorldbookSnapshotException();
        final snapshot = _verified(
          row,
          sessionId: sessionId,
          storyLineId: storyLineId,
          expectedNovelId: expectedNovelId,
          expectedBindings: expectedBindings,
        );
        await _verifyTargetBinding(
          db,
          snapshot,
          sessionId: sessionId,
          storyLineId: storyLineId,
          targetMessageId: targetMessageId,
        );
        return snapshot;
      }
      if (reusesUser) {
        final lastUser = await _lastUserRow(db, sessionId, storyLineId);
        if (lastUser == null) throw const WorldbookSnapshotException();
        final rows = await _selectByUserAnchor(db, sessionId, lastUser.id);
        if (rows.length != 1) throw const WorldbookSnapshotException();
        final snapshot = _verified(
          rows.single,
          sessionId: sessionId,
          storyLineId: storyLineId,
          expectedNovelId: expectedNovelId,
          expectedBindings: expectedBindings,
        );
        if (snapshot.anchorType != 'user_message' ||
            snapshot.anchorMessageId != lastUser.id) {
          throw const WorldbookSnapshotException();
        }
        await _verifyFormat2Members(db, snapshot);
        return snapshot;
      }
      throw const WorldbookSnapshotException();
    } on WorldbookSnapshotException {
      rethrow;
    } catch (_) {
      throw const WorldbookSnapshotException();
    }
  }

  /// userAlreadySaved／低层 reusesUser 请求尝试采纳「该用户行」的既有快照
  /// （W2-1b-R1 多候选规则，Lydia 已拍板）：
  /// 1. 同锚任一候选损坏（解析/digest/锚字段/绑定形状）→ 整体拒绝；
  /// 2. 候选与请求的 session/storyLine/novel 不一致 → 拒绝（身份冲突，
  ///    不得当作成员替换过滤）；
  /// 3. 身份完全匹配（含成员绑定）恰 1 份 → 采纳；多于 1 份 → 歧义拒绝；
  /// 4. 候选存在但仅成员绑定不同（成员刷新/替换流程）→ 不采纳，按新操作
  ///    继续；旧快照保留，不删除、不更新、不复用；
  /// 5. 完全没有候选 → 返回 hadCandidates=false，由调用方决定低层
  ///    reusesUser 的中断拒绝或按新操作继续。
  static Future<UserAnchorAdoption> adoptByUserMessage(
    AppDatabase db, {
    required String sessionId,
    required String storyLineId,
    required String userMessageId,
    required String? expectedNovelId,
    required Map<String, String> expectedBindings,
  }) async {
    try {
      final rows = await _selectByUserAnchor(db, sessionId, userMessageId);
      if (rows.isEmpty) return const UserAnchorAdoption(null, false);
      final candidates = <TurnWorldbookSnapshot>[];
      for (final row in rows) {
        if (row.sessionId != sessionId ||
            row.storyLineId != storyLineId ||
            row.novelId != expectedNovelId) {
          throw const WorldbookSnapshotException();
        }
        final snapshot = _fromRow(row);
        final bindings = snapshot.manifest['bindings'];
        if (bindings is! Map) {
          throw const WorldbookSnapshotException();
        }
        final digest = envelopeDigest(
          formatVersion: row.formatVersion,
          manifest: snapshot.manifest,
          payload: snapshot.payload,
          operationId: snapshot.operationId,
          sessionId: snapshot.sessionId,
          storyLineId: snapshot.storyLineId,
          novelId: snapshot.novelId,
          anchorType: snapshot.anchorType,
          anchorMessageId: snapshot.anchorMessageId,
          anchorVersion: snapshot.anchorVersion,
        );
        if (digest != snapshot.digest ||
            snapshot.anchorType != 'user_message' ||
            snapshot.anchorMessageId != userMessageId) {
          throw const WorldbookSnapshotException();
        }
        if (snapshot.formatVersion == 2) {
          snapshot._validateFormat2(Map<String, String>.from(bindings));
        }
        candidates.add(snapshot);
      }
      final full = candidates
          .where((s) =>
              _stringMapEquals(s.manifest['bindings'] as Map, expectedBindings))
          .toList();
      if (full.length == 1) {
        await _verifyFormat2Members(db, full.single);
        return UserAnchorAdoption(full.single, true);
      }
      if (full.length > 1) {
        throw const WorldbookSnapshotException();
      }
      return const UserAnchorAdoption(null, true);
    } on WorldbookSnapshotException {
      rethrow;
    } catch (_) {
      throw const WorldbookSnapshotException();
    }
  }

  /// 备份导入用的整行校验（形状 + digest）。损坏 → FormatException，
  /// 与现有备份契约校验风格一致（整包拒绝）。
  static TurnWorldbookSnapshot validateRow(
    GenerationWorldbookSnapshot row, {
    String? expectedSessionId,
  }) {
    if (expectedSessionId != null && row.sessionId != expectedSessionId) {
      throw const FormatException('snapshot session identity mismatch');
    }
    final snapshot = _fromRow(row);
    final digest = envelopeDigest(
      formatVersion: row.formatVersion,
      manifest: snapshot.manifest,
      payload: snapshot.payload,
      operationId: snapshot.operationId,
      sessionId: snapshot.sessionId,
      storyLineId: snapshot.storyLineId,
      novelId: snapshot.novelId,
      anchorType: snapshot.anchorType,
      anchorMessageId: snapshot.anchorMessageId,
      anchorVersion: snapshot.anchorVersion,
    );
    if (digest != snapshot.digest) {
      throw const FormatException('snapshot digest mismatch');
    }
    if (snapshot.formatVersion == 2) {
      final bindings = snapshot.manifest['bindings'];
      if (bindings is! Map) throw const WorldbookSnapshotException();
      snapshot._validateFormat2(Map<String, String>.from(bindings));
    }
    return snapshot;
  }

  // ── 内部 ────────────────────────────────────────────────────────────────

  /// 规范化信封 digest：只证明 payload 未被篡改；授权/来源/身份另行核对。
  static String envelopeDigest({
    required int formatVersion,
    required Map<String, dynamic> manifest,
    required Map<String, dynamic> payload,
    required String operationId,
    required String sessionId,
    required String storyLineId,
    required String? novelId,
    required String anchorType,
    required String? anchorMessageId,
    required int? anchorVersion,
  }) =>
      directorBatchDigest({
        'format_version': formatVersion,
        'source_manifest': manifest,
        'payload': payload,
        'operation': {
          'operation_id': operationId,
          'session_id': sessionId,
          'story_line_id': storyLineId,
          'novel_id': novelId,
          'anchor_type': anchorType,
          'anchor_message_id': anchorMessageId,
          'anchor_version': anchorVersion,
        },
      });

  static TurnWorldbookSnapshot _fromRow(GenerationWorldbookSnapshot row,
      {bool existing = false}) {
    try {
      final manifest = jsonDecode(row.sourceManifest);
      final payload = jsonDecode(row.payloadJson);
      if (row.formatVersion == 2) {
        WorldbookSourcePolicy.validateUniqueFields(row.sourceManifest);
        WorldbookSourcePolicy.validateUniqueFields(row.payloadJson);
      }
      if (manifest is! Map || payload is! Map) {
        throw const WorldbookSnapshotException();
      }
      if (row.formatVersion != 1 && row.formatVersion != 2) {
        throw const WorldbookSnapshotException();
      }
      return TurnWorldbookSnapshot._(
        id: row.id,
        operationId: row.operationId,
        sessionId: row.sessionId,
        storyLineId: row.storyLineId,
        novelId: row.novelId,
        operationKind: row.operationKind,
        anchorType: row.anchorType,
        anchorMessageId: row.anchorMessageId,
        anchorVersion: row.anchorVersion,
        manifest: Map<String, dynamic>.from(manifest),
        payload: Map<String, dynamic>.from(payload),
        digest: row.digest,
        existing: existing,
        formatVersion: row.formatVersion,
      );
    } catch (_) {
      throw const WorldbookSnapshotException();
    }
  }

  /// 身份核对（先于 digest）：session/storyLine/novel/卡修订绑定。
  /// digest 相等绝不证明授权或来源。
  static TurnWorldbookSnapshot _verified(
    GenerationWorldbookSnapshot row, {
    required String sessionId,
    required String storyLineId,
    required String? expectedNovelId,
    required Map<String, String> expectedBindings,
    bool existing = false,
  }) {
    final snapshot = _fromRow(row, existing: existing);
    if (snapshot.sessionId != sessionId ||
        snapshot.storyLineId != storyLineId ||
        snapshot.novelId != expectedNovelId) {
      throw const WorldbookSnapshotException();
    }
    final bindings = snapshot.manifest['bindings'];
    if (bindings is! Map || !_stringMapEquals(bindings, expectedBindings)) {
      throw const WorldbookSnapshotException();
    }
    final digest = envelopeDigest(
      formatVersion: row.formatVersion,
      manifest: snapshot.manifest,
      payload: snapshot.payload,
      operationId: snapshot.operationId,
      sessionId: snapshot.sessionId,
      storyLineId: snapshot.storyLineId,
      novelId: snapshot.novelId,
      anchorType: snapshot.anchorType,
      anchorMessageId: snapshot.anchorMessageId,
      anchorVersion: snapshot.anchorVersion,
    );
    if (digest != snapshot.digest) {
      throw const WorldbookSnapshotException();
    }
    if (snapshot.formatVersion == 2) {
      snapshot._validateFormat2(expectedBindings);
    }
    return snapshot;
  }

  void _validateFormat2(Map<String, String> bindings) {
    try {
      if (manifest['formatVersion'] != 2 || manifest['source_policy'] is! Map) {
        throw const WorldbookSnapshotException();
      }
      final scope = buildScope();
      final byId = {for (final book in scope.books) book.id: book};
      if (byId.length != scope.books.length ||
          scope.allowedWorldbookIds.length != byId.length ||
          scope.books.any((book) => book.novelId != novelId) ||
          scope.allowedWorldbookIds.any((id) => !byId.containsKey(id))) {
        throw const WorldbookSnapshotException();
      }
      final members = manifest['member_ids'];
      if (members is! List ||
          members.any((id) => id is! String) ||
          members.toSet().length != members.length ||
          members.length != scope.cards.length ||
          !members.every(scope.cards.containsKey) ||
          scope.characterWorldbookIds.length != scope.cards.length ||
          scope.characterEmbeddedEntries.length != scope.cards.length ||
          scope.cards.keys.any((id) =>
              !scope.characterWorldbookIds.containsKey(id) ||
              !scope.characterEmbeddedEntries.containsKey(id))) {
        throw const WorldbookSnapshotException();
      }
      for (final entry in scope.revisionSources.entries) {
        final value = entry.value;
        if (value['cardId'] != entry.key ||
            value['revisionId'] != bindings[entry.key] ||
            value['data'] is! String ||
            jsonDecode(value['data'] as String) is! Map) {
          throw const WorldbookSnapshotException();
        }
      }
      for (final item in scope.sourcePolicy.replacements) {
        final cardId = item['cardId']!;
        final source = scope.revisionSources[cardId];
        final selected = byId[item['selectedWorldbookId']];
        if (bindings[cardId] != item['revisionId'] ||
            source == null ||
            source['sourceWorldbookId'] != item['sourceWorldbookId'] ||
            selected == null ||
            !scope.sessionWorldbookIds.contains(selected.id) ||
            scope.characterEmbeddedEntries[cardId]?.isEmpty != true) {
          throw const WorldbookSnapshotException();
        }
        final raw = jsonDecode(source['data'] as String) as Map;
        final book = raw['character_book'];
        if (book is! Map ||
            book['entries'] is! List ||
            (book['entries'] as List).isEmpty ||
            directorBatchDigest(raw) !=
                directorBatchDigest(scope.cards[cardId])) {
          throw const WorldbookSnapshotException();
        }
      }
      final expected = [
        for (final item in scope.sourcePolicy.replacements)
          {
            ...item,
            'status': 'replaced',
            'source_owner': null,
            'selected_owner': novelId,
            'embedded_digest': directorBatchDigest(
                scope.cards[item['cardId']]?['character_book']),
          }
      ];
      if (directorBatchDigest(manifest['replaced_sources']) !=
          directorBatchDigest(expected)) {
        throw const WorldbookSnapshotException();
      }
      final sources = manifest['sources'];
      if (sources is! List || sources.length != scope.books.length) {
        throw const WorldbookSnapshotException();
      }
      for (var index = 0; index < sources.length; index++) {
        final book = scope.books[index];
        final source = sources[index];
        if (source is! Map ||
            source['id'] != book.id ||
            source['novel_id'] != book.novelId ||
            source['load_mode'] != book.loadMode ||
            source['entries_digest'] !=
                directorBatchDigest(jsonDecode(book.entries)) ||
            source['recursive_scanning'] != book.recursiveScanning) {
          throw const WorldbookSnapshotException();
        }
      }
    } catch (_) {
      throw const WorldbookSnapshotException();
    }
  }

  /// 目标锚核对：请求带 replyToMessageId 时，目标必须存在、是公开 assistant
  /// 行；且二选一成立——目标是快照的目标锚（id+version 一致，重试原请求），
  /// 或目标是本操作产出的消息（provenance 绑定等于操作 ID，续写未完成
  /// 消息）。二者都不满足 → 拒绝（同操作对应不同目标）。
  static Future<void> _verifyTargetBinding(
    AppDatabase db,
    TurnWorldbookSnapshot snapshot, {
    required String sessionId,
    required String storyLineId,
    String? targetMessageId,
  }) async {
    await _verifyFormat2Members(db, snapshot);
    if (targetMessageId == null) return;
    final target =
        await _targetRow(db, sessionId, storyLineId, targetMessageId);
    if (target == null ||
        target.role != 'assistant' ||
        target.variant != null) {
      throw const WorldbookSnapshotException();
    }
    if (snapshot.anchorType == 'target_message' &&
        snapshot.anchorMessageId == target.id) {
      if (snapshot.anchorVersion != target.version) {
        throw const WorldbookSnapshotException();
      }
      return;
    }
    if (_provenanceOperation(target) != snapshot.operationId) {
      throw const WorldbookSnapshotException();
    }
  }

  static Future<void> _verifyFormat2Members(
      AppDatabase db, TurnWorldbookSnapshot snapshot) async {
    if (snapshot.formatVersion == 1) return;
    final session = await (db.select(db.conversations)
          ..where((t) => t.id.equals(snapshot.sessionId)))
        .getSingleOrNull();
    if (session == null || session.novelId != snapshot.novelId) {
      throw const WorldbookSnapshotException();
    }
    final members = sessionMemberIds(session);
    final frozen = snapshot.manifest['member_ids'] as List;
    if (members.length != frozen.length ||
        !members.every(frozen.contains) ||
        !_stringMapEquals(
            snapshot.manifest['bindings'] as Map, activeBindings(session))) {
      throw const WorldbookSnapshotException();
    }
  }

  static Future<GenerationWorldbookSnapshot?> _selectByOperation(
      AppDatabase db, String operationId) async {
    return (db.select(db.generationWorldbookSnapshots)
          ..where((t) => t.operationId.equals(operationId)))
        .getSingleOrNull();
  }

  static Future<List<GenerationWorldbookSnapshot>> _selectByUserAnchor(
      AppDatabase db, String sessionId, String userMessageId) async {
    return (db.select(db.generationWorldbookSnapshots)
          ..where((t) =>
              t.sessionId.equals(sessionId) &
              t.anchorType.equals('user_message') &
              t.anchorMessageId.equals(userMessageId)))
        .get();
  }

  static Future<Message?> _targetRow(
      AppDatabase db, String sessionId, String storyLineId, String id) async {
    return (db.select(db.messages)
          ..where((t) =>
              t.id.equals(id) &
              t.sessionId.equals(sessionId) &
              t.storyLineId.equals(storyLineId) &
              t.visibility.equals('public')))
        .getSingleOrNull();
  }

  static Future<Message?> _lastUserRow(
      AppDatabase db, String sessionId, String storyLineId) async {
    final rows = await (db.select(db.messages)
          ..where((t) =>
              t.sessionId.equals(sessionId) &
              t.storyLineId.equals(storyLineId) &
              t.role.equals('user') &
              t.variant.isNull())
          ..orderBy([
            (t) => OrderingTerm.desc(t.createdAt),
            (_) => OrderingTerm.desc(const CustomExpression<int>('rowid')),
          ])
          ..limit(1))
        .get();
    return rows.isEmpty ? null : rows.single;
  }

  static String? _provenanceOperation(Message row) {
    try {
      final decoded = jsonDecode(row.provenance ?? '{}');
      if (decoded is! Map) return null;
      final value = decoded['generation_operation_id'];
      return value is String && value.isNotEmpty ? value : null;
    } catch (_) {
      return null;
    }
  }

  static bool _stringMapEquals(Map<dynamic, dynamic> a, Map<String, String> b) {
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      if (entry.key is! String) return false;
      if (b[entry.key as String] != entry.value) return false;
    }
    return true;
  }
}

String strictWorldbookScanDigest(TurnWorldbookSnapshot snapshot) =>
    turnSnapshotDigest({
      'session_scan': snapshot.payload['session_scan'],
      'character_scans': snapshot.payload['character_scans'],
    });

String strictWorldbookSourceDigest(
        GenerationWorldbookScope scope, String? scannerState) =>
    turnSnapshotDigest({
      'novel_id': scope.novelId,
      'policy': scope.sourcePolicy.toJson(),
      'revisions': scope.revisionSources,
      'session_worldbook_ids': scope.sessionWorldbookIds.toList(),
      'character_worldbook_ids': {
        for (final entry in scope.characterWorldbookIds.entries)
          entry.key: entry.value.toList(),
      },
      'session_entries': scope.sessionEmbeddedEntries,
      'character_entries': scope.characterEmbeddedEntries,
      'books': scope.books.map((book) => book.toJson()).toList(),
      'scanner_state': scannerState,
    });
