// ApiClient 游戏侧领域：角色直开单聊、幂等创建、会话列表与导入预览承载。
//
// 批次2（角色卡直接开聊与导航）新增：
// - 幂等创建：创建身份 operationId 确定性派生 sessionId（sha256），同一身份
//   重放返回同一会话；同身份但成员/开场内容变化显式拒绝——不静默混用；
// - 开场写入与创建同事务，失败回滚，不留半个会话；
// - 对话列表预览复用既有有效历史口径（variant 旁路排除、有 group 只留
//   选中版、同秒按 rowid 插入序），不引入第三套过滤；
// - 独立游戏单聊保持 novelId=null，不经过 ensureDefaultNovel 收编。
part of '../api.dart';

/// 开局准备的开场来源（本地文本，不自动请求模型）。
enum GameOpeningKind { none, firstMes, alternate, custom }

class GameChatOpening {
  final GameOpeningKind kind;
  final String text;

  /// [alternateIndex] 仅 kind == alternate 时有效，指向
  /// alternate_greetings 列表的 0 基下标。
  final int? alternateIndex;

  const GameChatOpening._(this.kind, this.text, this.alternateIndex);

  static const GameChatOpening none =
      GameChatOpening._(GameOpeningKind.none, '', null);
  static GameChatOpening firstMes(String text) =>
      GameChatOpening._(GameOpeningKind.firstMes, text, null);
  static GameChatOpening alternate(int index, String text) =>
      GameChatOpening._(GameOpeningKind.alternate, text, index);
  static GameChatOpening custom(String text) =>
      GameChatOpening._(GameOpeningKind.custom, text, null);

  String get provenance => switch (kind) {
        GameOpeningKind.none => 'none',
        GameOpeningKind.firstMes => 'first_mes',
        GameOpeningKind.alternate => 'alternate:${alternateIndex ?? 0}',
        GameOpeningKind.custom => 'custom',
      };
}

/// 会话摘要（游戏“对话”页列表与卡片历史/继续共用）。
class GameSessionSummary {
  final String id;
  final String name;
  final String mode;
  final List<String> memberIds;
  final List<String> memberNames;
  final String? lastMessage;
  final DateTime? lastTime;
  final String? lastCharacterId;
  final String? sourceNovelId;
  final String? sourceNovelName;
  final DateTime createdAt;

  /// 会话插入顺序（SQLite rowid）：时间戳同秒时按插入序稳定排序，
  /// 不使用随机 ID 词典序。
  final int sequence;

  const GameSessionSummary({
    required this.id,
    required this.name,
    required this.mode,
    required this.memberIds,
    required this.memberNames,
    required this.lastMessage,
    required this.lastTime,
    required this.lastCharacterId,
    required this.sourceNovelId,
    required this.sourceNovelName,
    required this.createdAt,
    required this.sequence,
  });

  bool get hasHistory => lastTime != null;

  /// 成员摘要：单聊为角色名，群聊为“A、B 等 N 人”。
  String get memberSummary {
    if (memberNames.isEmpty) return '无成员';
    if (memberIds.length == 1) return memberNames.first;
    if (memberNames.length <= 2) return memberNames.join('、');
    return '${memberNames.take(2).join('、')} 等 ${memberIds.length} 人';
  }
}

/// 全局角色卡摘要（游戏“角色”页列表行）。
class GameCardSummary {
  final String id;
  final String name;
  final String description;
  final String? avatarPath;

  /// 卡里存的多角色结论；没写过时为 null，按普通卡处理。
  final MultiCharacterMark? multiCharacter;

  /// 卡的标签（原样，未去重）。
  final List<String> tags;

  const GameCardSummary({
    required this.id,
    required this.name,
    required this.description,
    required this.avatarPath,
    this.multiCharacter,
    this.tags = const [],
  });

  bool get isMultiCharacter => multiCharacter?.multiCharacter == true;
}

/// 导入预览 + 既有条目（同指纹）呈现所需的只读摘要。
class GameCardImportView {
  final CardImportPreview preview;
  final String name;
  final String description;
  final int greetingCount;
  final int embeddedLoreCount;
  final List<String> effectiveFields;
  final List<String> savedOnlyFields;
  final List<String> needsMappingFields;
  final List<GameArchiveRef> duplicates;

  /// 规则初筛的多角色结果（不调用 AI）。
  final MultiCharacterDetection multiCharacter;

  /// 文件里已经写好的多角色结论（比如从 Muse 导出的卡）；没有时为 null。
  final MultiCharacterMark? existingMark;

  /// 卡里带的正则脚本；导入后默认按卡里的开关生效。
  final List<CardRegexScript> regexScripts;

  /// 卡里用到酒馆变量或 MVU（存进每条故事线的状态）。
  final bool usesStoryVariables;

  /// 卡里用到酒馆的全局变量（跨对话共享），Muse 不支持。
  final bool usesGlobalVariables;

  const GameCardImportView({
    required this.preview,
    required this.name,
    required this.description,
    required this.greetingCount,
    required this.embeddedLoreCount,
    required this.effectiveFields,
    required this.savedOnlyFields,
    required this.needsMappingFields,
    required this.duplicates,
    this.multiCharacter = const MultiCharacterDetection(evidence: []),
    this.existingMark,
    this.regexScripts = const [],
    this.usesStoryVariables = false,
    this.usesGlobalVariables = false,
  });

  bool get hasDuplicates => duplicates.isNotEmpty;

  /// 导入预览的初始结论：文件里写过就用文件的，否则按初筛建议（多角色卡
  /// 预选主持）；两者都没有时为 null，导入时不写标记。
  MultiCharacterMark? get suggestedMark =>
      existingMark ??
      (multiCharacter.likely ? const MultiCharacterMark.multi() : null);
}

class GameArchiveRef {
  final String archiveId;
  final String cardId;
  final String cardName;

  const GameArchiveRef({
    required this.archiveId,
    required this.cardId,
    required this.cardName,
  });
}

/// 同一 operationId 恒定派生同一 sessionId（sha256），双击、失败重试与
/// 导航失败重试不会产生第二份会话；重放校验成员与名称，内容变化显式拒绝。
String _gameSessionIdFor(String operationId) {
  final token = sha256.convert(utf8.encode('muse-game-chat-v1:$operationId'));
  return 'g${token.toString().substring(0, 30)}';
}

extension ApiGame on ApiClient {
  // ─── 游戏“角色”页数据 ───────────────────────────────────────────────────

  /// 全局角色卡摘要（默认只含全局角色；不泄漏作品私有卡）。
  ///
  /// 按插入顺序返回（新卡在前）；同名卡按稳定 ID 区分，不按名称合并。
  Future<List<GameCardSummary>> listGameCards() async {
    final rows = await (_db.select(_db.characterCards)
          ..where((t) => t.novelId.isNull())
          ..orderBy([
            (_) => OrderingTerm.desc(const CustomExpression<int>('rowid')),
          ]))
        .get();
    final out = <GameCardSummary>[];
    for (final r in rows) {
      Map<String, dynamic> data;
      try {
        data = jsonDecode(r.data) as Map<String, dynamic>;
      } catch (_) {
        data = const {};
      }
      out.add(GameCardSummary(
        id: r.id,
        name: r.name,
        description: data['description']?.toString() ?? '',
        avatarPath: data['avatar']?.toString(),
        multiCharacter: readMultiCharacterMark(data),
        tags: [
          if (data['tags'] case final List tags)
            for (final tag in tags)
              if (tag is String && tag.trim().isNotEmpty) tag.trim(),
        ],
      ));
    }
    return out;
  }

  // ─── 导入预览（批次1导入流程的界面承载）─────────────────────────────────

  Future<CardImportPreview> previewGameCardImport(
          List<int> bytes, String fileName,
          {String? novelId}) =>
      previewCardImport(bytes, fileName, novelId: novelId);

  /// 预览只读摘要：开场数量、内嵌世界书数量、真实兼容报告分组。
  Future<GameCardImportView> describeCardImport(
    CardImportPreview suppliedPreview, {
    /// 目标归属作用域：null = 全局导入（只看全局卡）；非 null = 该作品
    /// 私有导入（只看该作品卡）。跨作用域的卡不提供为“已有条目”。
    String? novelId,
  }) async {
    final preview = await previewCardImport(
        suppliedPreview.bytes, suppliedPreview.fileName,
        novelId: novelId);
    final card = preview.card;
    final greetings = card['alternate_greetings'] is List
        ? card['alternate_greetings'] as List
        : const [];
    final firstMes = card['first_mes']?.toString() ?? '';
    final book = card['character_book'];
    final lore = book is Map && book['entries'] is List
        ? (book['entries'] as List).length
        : 0;
    final fields =
        (preview.compatibility['fields'] as Map?)?.cast<String, dynamic>() ??
            const <String, dynamic>{};
    final effective = <String>[];
    final savedOnly = <String>[];
    final needsMapping = <String>[];
    for (final entry in fields.entries) {
      final value = entry.value?.toString() ?? '';
      if (value == 'effective_with_existing_prompt_rules' ||
          value == 'effective') {
        effective.add(entry.key);
      } else if (value.startsWith('needs_mapping')) {
        needsMapping.add(entry.key);
      } else {
        savedOnly.add(entry.key);
      }
    }
    final variables = cardVariableUse(card);
    final duplicates = <GameArchiveRef>[];
    for (final archiveId in preview.duplicateArchiveIds) {
      final ref = await _archiveCardRef(archiveId, novelId: novelId);
      if (ref != null) duplicates.add(ref);
    }
    return GameCardImportView(
      preview: preview,
      name: card['name']?.toString() ?? '',
      description: card['description']?.toString() ?? '',
      greetingCount: (firstMes.trim().isEmpty ? 0 : 1) + greetings.length,
      embeddedLoreCount: lore,
      effectiveFields: effective,
      savedOnlyFields: savedOnly,
      needsMappingFields: needsMapping,
      duplicates: duplicates,
      multiCharacter: detectMultiCharacter(card),
      existingMark: readMultiCharacterMark(card),
      regexScripts: describeCardRegexScripts(card),
      usesStoryVariables: variables.story,
      usesGlobalVariables: variables.global,
    );
  }

  /// 同指纹命中的既有条目（限定目标归属作用域）。
  ///
  /// 一个档案在一次或多次编辑后会有多条修订（批次1每次编辑追加修订并
  /// 延续 archiveId）；必须经“卡的 currentRevisionId → 修订 → archiveId”
  /// 关联查询，不能假设单行。删卡后的孤立档案返回 null（不提供编辑入口）。
  Future<GameArchiveRef?> _archiveCardRef(String archiveId,
      {String? novelId}) async {
    final query = _db.select(_db.characterCards).join([
      innerJoin(
        _db.cardRevisions,
        _db.cardRevisions.id.equalsExp(_db.characterCards.currentRevisionId),
      ),
    ])
      ..where(_db.cardRevisions.archiveId.equals(archiveId));
    if (novelId == null) {
      query.where(_db.characterCards.novelId.isNull());
    } else {
      query.where(_db.characterCards.novelId.equals(novelId));
    }
    final rows = await query.get();
    if (rows.isEmpty) return null;
    final card = rows.first.readTable(_db.characterCards);
    return GameArchiveRef(
        archiveId: archiveId, cardId: card.id, cardName: card.name);
  }

  // ─── 单聊创建（幂等、原子）──────────────────────────────────────────────

  /// 创建独立单聊（novelId 恒为 null），可同步写入开场及首条用户消息。
  /// [initialUserMessage] 提供时三者同事务提交；模型生成仍走原 ChatGateway。
  ///
  /// [operationId] 是稳定创建身份：同身份且**原始创建请求完全一致**时
  /// 重放返回同一会话；同身份但请求（成员/命名/开场类型、文本、备选索引）
  /// 已变化则显式拒绝（[StateError]），不静默混用。原始请求指纹持久化在
  /// 会话行（creation_record），不依赖用户可编辑的开场消息。数据库失败
  /// 整体回滚，不留半个会话。
  Future<({String sessionId, List<String> memberIds, bool reused})>
      startGameChat({
    required String operationId,
    required String cardId,
    required GameChatOpening opening,
    String? name,
    String? initialUserMessage,
  }) async {
    if (!RegExp(r'^[a-zA-Z0-9_-]{1,128}$').hasMatch(operationId)) {
      throw const FormatException('invalid operation ID');
    }
    final trimmedName = (name ?? '').trim();
    final openingText = opening.text.trim();
    final firstReply = initialUserMessage?.trim();
    if (firstReply != null && firstReply.isEmpty) {
      throw const FormatException('首条回复不能为空');
    }
    final requestJson = jsonEncode({
      'card': cardId,
      'name': trimmedName,
      'opening_kind': opening.kind.name,
      'opening_text': openingText,
      'opening_alternate': opening.alternateIndex,
      if (firstReply != null) 'initial_user_message': firstReply,
    });
    return _db.transaction(() async {
      final memberIds = [cardId];
      final sessionId = _gameSessionIdFor(operationId);
      final existing = await (_db.select(_db.conversations)
            ..where((t) => t.id.equals(sessionId)))
          .getSingleOrNull();
      if (existing != null) {
        final storedRequest = _storedCreationRequest(existing.creationRecord);
        if (storedRequest == null) {
          throw StateError('创建身份记录缺失，无法确认重试内容一致；请使用新的创建身份');
        }
        final sameRequest = _sameCreationRequest(storedRequest, requestJson) &&
            existing.mode == 'single' &&
            existing.novelId == null;
        if (!sameRequest) {
          throw StateError('操作身份已被不同内容使用，请重新开始一次创建（新身份）');
        }
        return (sessionId: sessionId, memberIds: memberIds, reused: true);
      }
      final card = await getCard(cardId);
      if (card.isEmpty) {
        throw StateError('角色卡不存在，无法开始对话');
      }
      final sessionName =
          trimmedName.isNotEmpty ? trimmedName : '${card['name']} 的会话';
      final bindings = await currentBindings(_db, memberIds);
      final isolation = _newSessionIsolation(sessionId);
      final firstMessageId = firstReply == null ? null : newId();
      // 首句和之后的玩家消息一样，保存前按卡里的玩家输入脚本改写。
      // 创建请求指纹仍记原文，重放比对不受脚本影响。
      final savedReply = firstReply == null || cardRegexScripts(card).isEmpty
          ? firstReply
          : rewriteUserInput(
              firstReply, {cardId: card}, await persona_store.readPlayerPersona());
      final mounts = <String>[];
      final policy = await WorldbookSourcePolicy.forNewSession(_db,
          bindings: bindings, novelId: null, selections: null, mounts: mounts);
      // 无开场时保持空白单聊，允许直接发送。
      await _db.into(_db.conversations).insert(ConversationsCompanion.insert(
            id: sessionId,
            name: Value(sessionName),
            mode: const Value('single'),
            memberRevisions: Value(jsonEncode(bindings)),
            memoryScope: const Value('independent'),
            isolationMode: isolation.isolationMode,
            isolationDecision: isolation.isolationDecision,
            worldbookIds: Value(jsonEncode(mounts)),
            worldbookSourcePolicy: Value(jsonEncode(policy.toJson())),
            memberIds: Value(jsonEncode(memberIds)),
            creationRecord: Value(jsonEncode({
              'operation_id': operationId,
              'request': jsonDecode(requestJson),
              if (firstMessageId != null)
                'initial_user_message_id': firstMessageId,
              if (savedReply != firstReply)
                'initial_user_message_saved': savedReply,
            })),
          ));
      final historyState = await captureEffectiveHistoryState(
          _db, sessionId, defaultStoryLineId);
      if (opening.kind != GameOpeningKind.none && openingText.isNotEmpty) {
        await _db.into(_db.messages).insert(MessagesCompanion.insert(
              id: newId(),
              sessionId: sessionId,
              role: 'assistant',
              characterId: Value(cardId),
              content: Value(openingText),
              provenance: Value(jsonEncode({
                'kind': 'game_opening',
                'source': opening.provenance,
              })),
            ));
      }
      if (firstReply != null) {
        await _db.into(_db.messages).insert(MessagesCompanion.insert(
              id: firstMessageId!,
              sessionId: sessionId,
              role: 'user',
              content: Value(savedReply!),
            ));
      }
      await finalizeEffectiveHistoryMutation(
          _db, sessionId, defaultStoryLineId, historyState);
      await _initializeNewStrictLine(sessionId, defaultStoryLineId);
      return (sessionId: sessionId, memberIds: memberIds, reused: false);
    });
  }

  /// Reopen the original saved player row only while no answer was committed.
  Future<({String messageId, String content})?> pendingFirstGameReply(
          String sid, String line) =>
      _db.transaction(() async {
        if (line != defaultStoryLineId) return null;
        final session = await _isolationSession(sid);
        final record = decodeDict(session.creationRecord);
        final operation = record['operation_id'];
        final saved = record['initial_user_message_saved'];
        final content = saved is String
            ? saved
            : _storedCreationRequest(
                session.creationRecord)?['initial_user_message'];
        if (operation is! String ||
            _gameSessionIdFor(operation) != sid ||
            session.mode != 'single' ||
            content is! String ||
            content.isEmpty) {
          return null;
        }
        final history = await readEffectiveHistory(_db, sid, line);
        final first = history.where((row) => row.role == 'user').firstOrNull;
        if (first == null ||
            history.last.id != first.id ||
            first.content != content ||
            (record.containsKey('initial_user_message_id') &&
                record['initial_user_message_id'] != first.id)) {
          return null;
        }
        final result = await _db.customSelect(r'''
      SELECT EXISTS (
        SELECT 1 FROM messages AS answer, messages AS first
        WHERE first.id = ? AND answer.session_id = first.session_id
          AND answer.story_line_id = first.story_line_id AND answer.rowid > first.rowid
          AND answer.role = 'assistant' AND answer.variant IS NULL
      ) OR EXISTS (
        SELECT 1 FROM turn_events AS prepared JOIN turn_events AS committed
        ON committed.session_id = prepared.session_id
          AND committed.story_line_id = prepared.story_line_id
          AND json_extract(committed.payload_json, '$.operation_id')
            = json_extract(prepared.payload_json, '$.operation_id')
        WHERE prepared.session_id = ? AND prepared.story_line_id = ?
          AND prepared.kind = ? AND committed.kind = ?
          AND json_extract(prepared.payload_json, '$.anchor_message_id') = ?
      ) AS answered
      ''', variables: [
          Variable(first.id),
          Variable(sid),
          Variable(line),
          const Variable(turnModelSnapshotKind),
          const Variable(turnModelSnapshotCommittedKind),
          Variable(first.id),
        ]).getSingle();
        return result.read<int>('answered') == 1
            ? null
            : (messageId: first.id, content: content);
      });

  /// 解析持久化的创建请求指纹；缺失或损坏返回 null（重放按拒绝处理）。
  Map<String, dynamic>? _storedCreationRequest(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final request = decoded['request'];
      if (request is! Map) return null;
      return request.cast<String, dynamic>();
    } catch (_) {
      return null;
    }
  }

  /// 逐字段比较创建请求（顺序无关）：角色、命名输入、开场类型/文本/备选索引。
  bool _sameCreationRequest(Map<String, dynamic> stored, String wantedJson) {
    final wanted = jsonDecode(wantedJson) as Map<String, dynamic>;
    if (stored.length != wanted.length) return false;
    for (final key in wanted.keys) {
      if (stored[key] != wanted[key]) return false;
    }
    return true;
  }

  // ─── 游戏侧会话列表 ─────────────────────────────────────────────────────

  /// 游戏“对话”页列表：单聊 + 群聊，含成员摘要、最后有效消息与来源提示。
  ///
  /// 有效历史口径与既有投影一致：只渲染旁路行（variant）不参与预览；有
  /// group 的只取 isSelected=true；独立消息全保留；同秒并列按 rowid 降序
  /// （与消息插入/展示顺序契约一致）。排序按最后有效消息时间，无消息
  /// 会话按创建时间次之；同秒保持插入顺序（不再用随机 ID 词典序）。
  Future<List<GameSessionSummary>> listGameSessions(
      {bool includeRepairable = false}) async {
    final rows = await _db
        .customSelect(
          'SELECT rowid, id, name, mode, member_ids, novel_id, story_lines, '
          'created_at, member_revisions, memory_scope FROM conversations ORDER BY rowid ASC',
        )
        .get();
    if (rows.isEmpty) return const [];
    final convs = rows;
    final novelNames = await _novelNameMap();
    final memberNames = await _memberNameMap();
    final revisionNames = <String, String>{};
    final revisionOwners = <String, String>{};
    for (final revision in await _db.select(_db.cardRevisions).get()) {
      revisionOwners[revision.id] = revision.cardId;
      final data = includeRepairable
          ? decodeDict(revision.data)
          : jsonDecode(revision.data);
      if (data is Map && data['name'] is String) {
        revisionNames[revision.id] = data['name'] as String;
      }
    }
    final previews = await _validLastMessages(convs);
    final out = <GameSessionSummary>[];
    for (final row in rows) {
      final members = decodeStrList(row.read<String>('member_ids'));
      Map<String, String> bindings;
      try {
        bindings = decodeBindings(row.readNullable<String>('member_revisions'));
      } on FormatException {
        if (!includeRepairable) rethrow;
        bindings = {};
      }
      if (!includeRepairable &&
          row.read<String>('memory_scope') == 'independent' &&
          (row.readNullable<String>('member_revisions') == null ||
              members.any((id) => !bindings.containsKey(id)))) {
        throw StateError('会话资料绑定缺失，请恢复有效备份');
      }
      for (final id in members) {
        if (!includeRepairable &&
            bindings.containsKey(id) &&
            revisionOwners[bindings[id]] != id) {
          throw StateError('会话成员的资料修订缺失或归属无效');
        }
      }
      final preview = previews[row.read<String>('id')];
      out.add(GameSessionSummary(
        id: row.read<String>('id'),
        name: row.read<String>('name'),
        mode: row.read<String>('mode'),
        memberIds: members,
        memberNames: [
          for (final id in members)
            bindings.containsKey(id)
                ? (revisionOwners[bindings[id]] == id
                        ? revisionNames[bindings[id]]
                        : null) ??
                    '(资料修订缺失)'
                : row.readNullable<String>('member_revisions') == null
                    ? memberNames[id] ?? '(已删除角色)'
                    : '(资料绑定缺失)'
        ],
        lastMessage: preview?.content,
        lastTime: preview?.at,
        lastCharacterId: preview?.characterId,
        sourceNovelId: row.readNullable<String>('novel_id'),
        sourceNovelName: row.readNullable<String>('novel_id') == null
            ? null
            : novelNames[row.readNullable<String>('novel_id')],
        createdAt: DateTime.fromMillisecondsSinceEpoch(
            row.read<int>('created_at') * 1000),
        sequence: row.read<int>('rowid'),
      ));
    }
    out.sort((a, b) {
      // 有历史在前；同组按最后有效消息时间（无消息用创建时间）倒序；
      // 时间同秒保持插入顺序（sequence 升序降级为倒序稳定 break）。
      final ha = a.lastTime != null ? 1 : 0;
      final hb = b.lastTime != null ? 1 : 0;
      if (ha != hb) return hb.compareTo(ha);
      final ta = a.lastTime ?? a.createdAt;
      final tb = b.lastTime ?? b.createdAt;
      final cmp = tb.compareTo(ta);
      if (cmp != 0) return cmp;
      // 空会话按创建时间倒序；有消息同秒按插入顺序（后插者更新）优先。
      return b.sequence.compareTo(a.sequence);
    });
    return out;
  }

  Future<Map<String, String>> _novelNameMap() async {
    final rows = await _db.select(_db.scenarios).get();
    return {for (final r in rows) r.id: r.name};
  }

  Future<Map<String, String>> _memberNameMap() async {
    final rows = await _db.select(_db.characterCards).get();
    return {for (final r in rows) r.id: r.name};
  }

  /// 每个会话的“最后有效消息”——单条 SQL 覆盖全部会话，按全局
  /// createdAt + rowid 降序取每会话第一条；不引入逐会话 N+1。
  Future<Map<String, ({String content, DateTime at, String? characterId})>>
      _validLastMessages(List<QueryRow> convs) async {
    final storyLines = <String, String>{};
    final sessionIds = <String>[];
    for (final c in convs) {
      final id = c.read<String>('id');
      final rawLines = c.readNullable<String>('story_lines');
      sessionIds.add(id);
      storyLines[id] = _activeStoryLineId(rawLines);
    }
    final lines = storyLines.values.toSet();
    final rows = await (_db.select(_db.messages)
          ..where((t) =>
              t.sessionId.isIn(sessionIds) &
              t.storyLineId.isIn(lines) &
              t.visibility.equals('public') &
              t.variant.isNull() &
              (t.groupId.isNull() |
                  t.groupId.equals('') |
                  t.isSelected.equals(true)))
          ..orderBy([
            (t) => OrderingTerm.desc(t.createdAt),
            (_) => OrderingTerm.desc(const CustomExpression<int>('rowid')),
          ]))
        .get();
    final result =
        <String, ({String content, DateTime at, String? characterId})>{};
    for (final m in rows) {
      if (storyLines[m.sessionId] != m.storyLineId) continue;
      if (result.containsKey(m.sessionId)) continue; // 已取到最新一条
      result[m.sessionId] =
          (content: m.content, at: m.createdAt, characterId: m.characterId);
    }
    return result;
  }

  /// 读取会话 story_lines 列的活跃线；空/损坏回退 main（既有回退语义）。
  String _activeStoryLineId(String? raw) {
    if (raw == null || raw.isEmpty) return defaultStoryLineId;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return decoded['current_id'] as String? ?? defaultStoryLineId;
      }
      if (decoded is List) {
        return StoryLineState.fromJson({'lines': decoded}).currentId;
      }
    } catch (_) {
      // 损坏字段按既有回退语义处理（main），不产生第三套错误口径。
    }
    return defaultStoryLineId;
  }
}
