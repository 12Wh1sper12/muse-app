// ApiClient 小说（作品）领域。scenarios 表里 data.version=1 的行是早期剧本包，
// 作品相关接口都会跳过这些行；剧本包的导入/导出/建会话接口已移除。
// 新小说（version=2）：角色卡/世界书通过 novelId 私有化，会话共享而非克隆。
part of '../api.dart';

extension ApiNovels on ApiClient {
  /// 写入一行 scenarios（新建或覆盖），返回 id。新建作品请用 [createNovel]；
  /// 这里只保留给需要构造原始行（例如早期剧本包 version=1）的调用方。
  Future<String> saveScenario({
    String? id,
    required String name,
    String description = '',
    required Map<String, dynamic> data,
  }) async {
    final sid = id ?? newId();
    await _db.into(_db.scenarios).insert(
          ScenariosCompanion.insert(
            id: sid,
            name: name,
            description: Value(description),
            data: Value(jsonEncode(data)),
          ),
          mode: InsertMode.insertOrReplace,
        );
    return sid;
  }

  // ─── 小说（Novel）──────────────────────────────────────────────────────────

  /// 迁移旧数据：将未归属小说的会话归到默认小说。幂等。
  ///
  /// 批次2 起不再从 HomeScreen 普通加载路径调用——独立游戏单聊必须保持
  /// novelId=null 且不被收编；此方法保留为显式迁移助手，只在明确需要整理
  /// 旧无归属数据时调用。不批量改写、不删除任何已有归属。
  Future<void> ensureDefaultNovel() async {
    // 查找所有 novelId 为 null 的会话
    final orphans = await (_db.select(_db.conversations)
          ..where((t) => t.novelId.isNull()))
        .get();
    if (orphans.isEmpty) return;

    // 创建默认小说（如不存在）
    final existing = await (_db.select(_db.scenarios)
          ..where((t) => t.name.equals('已有对话')))
        .getSingleOrNull();
    String novelId;
    if (existing != null) {
      novelId = existing.id;
    } else {
      novelId = newId();
      await _db.into(_db.scenarios).insert(ScenariosCompanion.insert(
            id: novelId,
            name: '已有对话',
            description: const Value('迁移自旧版本的会话'),
            data: Value(jsonEncode({
              'version': 2,
              'mode': 'single',
              'speakerStrategy': 'manual',
            })),
          ));
    }
    // 将孤立会话归属到默认小说
    for (final conv in orphans) {
      await (_db.update(_db.conversations)..where((t) => t.id.equals(conv.id)))
          .write(ConversationsCompanion(novelId: Value(novelId)));
    }
  }

  /// 列出所有小说（含统计：会话数/角色卡数/世界书数）。
  Future<List<Map<String, dynamic>>> listNovels() => _db.transaction(() async {
    final rows = await _db.select(_db.scenarios).get();
    Future<Map<String, int>> counts(String table) async => {
          for (final row in await _db.customSelect(
            'SELECT novel_id, COUNT(*) AS cnt FROM $table '
            'WHERE novel_id IS NOT NULL GROUP BY novel_id',
          ).get())
            row.read<String>('novel_id'): row.read<int>('cnt'),
        };
    final conversationCounts = await counts('conversations');
    final cardCounts = await counts('character_cards');
    final worldbookCounts = await counts('worldbooks');
    final chapters =
        <String, List<({String id, String title, String updatedAt})>>{};
    for (final row in await _db.customSelect(
      'SELECT id, novel_id, title, updated_at FROM manuscript_chapters '
      'ORDER BY volume, sort',
    ).get()) {
      (chapters[row.read<String>('novel_id')] ??= []).add((
        id: row.read<String>('id'),
        title: row.read<String>('title'),
        updatedAt: row.read<DateTime>('updated_at').toIso8601String(),
      ));
    }
    final recentIds = {
      for (final row in await _db.customSelect(
        'SELECT novel_id, chapter_id FROM writing_workspaces',
      ).get())
        row.read<String>('novel_id'): row.read<String>('chapter_id'),
    };
    final result = <Map<String, dynamic>>[];
    for (final r in rows) {
      final data = jsonDecode(r.data) as Map<String, dynamic>;
      if (data['version'] != 2) continue;
      final novelChapters = chapters[r.id] ?? [];
      final recentId = recentIds[r.id];
      var recent = novelChapters.where((c) => c.id == recentId).firstOrNull;
      if (recentId != null && recent == null) {
        // Match recentWritingChapter's validation of the stored pointer.
        throw const WritingTargetMissing();
      }
      if (recent == null && novelChapters.isNotEmpty) {
        novelChapters.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
        recent = novelChapters.first;
      }
      result.add({
        'id': r.id,
        'name': r.name,
        'description': r.description,
        'kind': r.kind,
        'cover': r.cover,
        'mode': data['mode'] ?? 'single',
        'speakerStrategy': data['speakerStrategy']?.toString() ?? 'manual',
        'conversation_count': conversationCounts[r.id] ?? 0,
        'card_count': cardCounts[r.id] ?? 0,
        'worldbook_count': worldbookCounts[r.id] ?? 0,
        'recent_chapter': recent?.title,
        'updated_at': recent?.updatedAt ?? r.createdAt.toIso8601String(),
      });
    }
    return result;
  });

  /// 作品列表的强类型视图；给出 [kind] 时只列副本或只列书。
  Future<List<NovelSummary>> listNovelSummaries({NovelKind? kind}) async => [
        for (final summary in (await listNovels()).map(NovelSummary.fromRow))
          if (kind == null || summary.kind == kind) summary,
      ];

  /// 作品内的私有角色（强类型）。顺序与 [writingCharacters] 一致。
  Future<List<NovelMember>> listNovelMembers(String novelId) async => [
        for (final row in await writingCharacters(novelId))
          NovelMember(
            id: row['id'] as String,
            name: row['name'] as String,
            avatar: (row['data'] as Map)['avatar']?.toString(),
            revisionId: row['revision_id'] as String?,
            sourceCardId: row['source_card_id'] as String?,
            sourceRevisionId: row['source_revision_id'] as String?,
            multiCharacter: switch (row['data']) {
              final Map data => readMultiCharacterMark(data.cast()),
              _ => null,
            },
          ),
      ];

  /// 作品下的对话（一条故事线 = 一个对话），带最后一条消息摘要，供列表页
  /// 使用；只要会话行本身时用 [listNovelSessions]。顺序与 [listGameSessions]
  /// 相同。
  Future<List<GameSessionSummary>> listNovelConversations(String novelId) async {
    await _assertWritingNovel(novelId);
    return [
      for (final session in await listGameSessions())
        if (session.sourceNovelId == novelId) session,
    ];
  }

  /// 获取小说完整信息（含 data 配置 + 统计）。
  Future<Map<String, dynamic>?> getNovel(String id) async {
    final row = await (_db.select(_db.scenarios)..where((t) => t.id.equals(id)))
        .getSingleOrNull();
    if (row == null) return null;
    final data = jsonDecode(row.data) as Map<String, dynamic>;
    final cards = await listCards(novelId: id);
    final wbs = await (_db.select(_db.worldbooks)
          ..where((t) => t.novelId.equals(id)))
        .get();
    final convs = await (_db.select(_db.conversations)
          ..where((t) => t.novelId.equals(id)))
        .get();
    return {
      'id': row.id,
      'name': row.name,
      'description': row.description,
      'kind': row.kind,
      'cover': row.cover,
      'data': data,
      'cards': cards.map((c) => {'id': c.id, 'name': c.name}).toList(),
      'worldbooks': wbs
          .map((w) => {
                'id': w.id,
                'name': w.name,
                'description': w.description,
                'entry_count': (jsonDecode(w.entries) as List?)?.length ?? 0,
              })
          .toList(),
      'conversations': convs
          .map((c) => {
                'id': c.id,
                'name': c.name,
                'mode': c.mode,
                'created_at': c.createdAt.toIso8601String(),
              })
          .toList(),
    };
  }

  /// 创建小说（持久容器）。[kind] 建好后不再改变：副本或书。
  /// [data] 配置 JSON，包含 mode/speakerStrategy/gameEngineConfig 等。
  Future<String> createNovel({
    required String name,
    String description = '',
    String? cover,
    required Map<String, dynamic> data,
    NovelKind kind = NovelKind.book,
  }) async {
    final id = newId();
    await _db.into(_db.scenarios).insert(ScenariosCompanion.insert(
          id: id,
          name: name,
          description: Value(description),
          cover: cover != null ? Value(cover) : const Value.absent(),
          data: Value(jsonEncode({
            'version': 2,
            ...data,
          })),
          kind: Value(kind.name),
        ));
    return id;
  }

  /// 新建副本或书，并把所选角色库卡按当前修订复制进去，一个事务完成：
  /// 任何一张卡不可用都整体回滚，不留半个作品。返回作品 id 和按
  /// [sourceCardIds] 顺序排列的私有角色 id。之后建对话用
  /// [createSessionFromNovel]。
  Future<({String novelId, List<String> memberIds})> createNovelFromLibrary({
    required NovelKind kind,
    required String name,
    String description = '',
    required List<String> sourceCardIds,
  }) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) throw const FormatException('作品名称不能为空');
    if (sourceCardIds.isEmpty) throw const FormatException('至少选择一个角色');
    if (sourceCardIds.toSet().length != sourceCardIds.length) {
      throw const FormatException('同一个角色只能加入一次');
    }
    return _db.transaction(() async {
      final novelId = await createNovel(
          name: trimmed, description: description, data: {}, kind: kind);
      final memberIds = <String>[];
      for (final sourceCardId in sourceCardIds) {
        final source = await (_db.select(_db.characterCards)
              ..where((t) => t.id.equals(sourceCardId) & t.novelId.isNull()))
            .getSingleOrNull();
        final revisionId = source?.currentRevisionId;
        if (revisionId == null) throw StateError('角色库里没有这个角色：$sourceCardId');
        memberIds.add(await referenceWritingCharacter(
            novelId: novelId,
            sourceCardId: sourceCardId,
            sourceRevisionId: revisionId));
      }
      return (novelId: novelId, memberIds: memberIds);
    });
  }

  /// 更新小说配置（合并写入，保留运行时字段）。
  Future<void> updateNovel(String id,
      {String? name,
      String? description,
      Map<String, dynamic>? dataPatch}) async {
    final row = await (_db.select(_db.scenarios)..where((t) => t.id.equals(id)))
        .getSingleOrNull();
    if (row == null) return;
    final existing = jsonDecode(row.data) as Map<String, dynamic>;
    final merged = Map<String, dynamic>.from(existing);
    if (dataPatch != null) merged.addAll(dataPatch);
    await (_db.update(_db.scenarios)..where((t) => t.id.equals(id)))
        .write(ScenariosCompanion(
      name: name != null ? Value(name) : const Value.absent(),
      description:
          description != null ? Value(description) : const Value.absent(),
      data:
          dataPatch != null ? Value(jsonEncode(merged)) : const Value.absent(),
    ));
  }

  /// 更换小说封面（M1 P0-3）：存文件 + 写 scenarios.cover 列。
  /// 返回封面相对路径；调用方负责刷新 UI。
  Future<String> setNovelCover(String id, Uint8List bytes, String ext) =>
      _withCardFileWrite(this, () => _setNovelCover(id, bytes, ext));
  Future<String> _setNovelCover(String id, Uint8List bytes, String ext) async {
    final store = await coverStore;
    if (store == null) throw Exception('cover store unavailable');
    final rel = await store.saveForCard(id, bytes, ext: ext);
    await (_db.update(_db.scenarios)..where((t) => t.id.equals(id)))
        .write(ScenariosCompanion(cover: Value(rel)));
    return rel;
  }

  /// 删除小说。同时删除其下的会话、私有卡、私有世界书与封面文件。
  Future<void> deleteNovel(String id) =>
      _withCardFileWrite(this, () => _deleteNovel(id));
  Future<void> _deleteNovel(String id) async {
    final row = await (_db.select(_db.scenarios)..where((t) => t.id.equals(id)))
        .getSingleOrNull();
    final locked = <String>[];
    try {
      await _db.transaction(() async {
        // Scope is derived from the rows deleted by this transaction, never
        // from a caller-supplied list of supposedly internal references.
        final sessions = await (_db.select(_db.conversations)
              ..where((t) => t.novelId.equals(id)))
            .get();
        for (final session in sessions) {
          enterSessionGeneration(_db, session.id);
          locked.add(session.id);
        }
        final requests = await (_db.select(_db.writingAgentRequests)
              ..where((t) => t.novelId.equals(id)))
            .get();
        const knownRequestStates = {
          'prepared',
          'running',
          'completed',
          'stopped',
          'failed',
          'invalid',
          'interrupted'
        };
        if (requests.any((r) => !knownRequestStates.contains(r.status))) {
          throw StateError('无法核实作品写作请求状态，已阻止删除');
        }
        if (requests
            .any((r) => r.status == 'prepared' || r.status == 'running')) {
          throw StateError('作品有进行中的写作请求，请等待结束后删除');
        }
        final cards = await (_db.select(_db.characterCards)
              ..where((t) => t.novelId.equals(id)))
            .get();
        final agents = await (_db.select(_db.writingAgentSessions)
              ..where((t) => t.novelId.equals(id)))
            .get();
        final books = await (_db.select(_db.worldbooks)
              ..where((t) => t.novelId.equals(id)))
            .get();
        for (final book in books) {
          await _assertWorldbookUnreferenced(book.id,
              deletingSessions: sessions.map((s) => s.id).toSet(),
              deletingCards: cards.map((c) => c.id).toSet(),
              deletingAgents: agents.map((a) => a.id).toSet());
        }
        final ids = sessions.map((s) => s.id).toList();
        await _deleteV26SnapshotsForSessions(ids);
        await _deleteV26SnapshotsForCards(
            cards.map((card) => card.id).toList());
        await (_db.delete(_db.messages)..where((t) => t.sessionId.isIn(ids)))
            .go();
        await (_db.delete(_db.quarantineAudits)
              ..where((t) => t.sessionId.isIn(ids)))
            .go();
        await (_db.delete(_db.memories)..where((t) => t.sessionId.isIn(ids)))
            .go();
        await (_db.delete(_db.characterAgentStates)
              ..where((t) => t.sessionId.isIn(ids)))
            .go();
        await (_db.delete(_db.characterPrivateSummaries)
              ..where((t) => t.sessionId.isIn(ids)))
            .go();
        await (_db.delete(_db.characterAgentBindings)
              ..where((t) => t.sessionId.isIn(ids)))
            .go();
        await (_db.delete(_db.conversationPublicSummaries)
              ..where((t) => t.sessionId.isIn(ids)))
            .go();
        // W2-1b：世界书回合快照随所属会话删除（快照 novel_id 恒来自所属
        // 会话，会话不可迁移小说，按会话清理即完备；不随源世界书级联）。
        await (_db.delete(_db.generationWorldbookSnapshots)
              ..where((t) => t.sessionId.isIn(ids)))
            .go();
        await (_db.delete(_db.conversations)
              ..where((t) => t.novelId.equals(id)))
            .go();
        await _removeModelOverridesForCards(cards.map((card) => card.id).toSet());
        await (_db.delete(_db.characterCards)
              ..where((t) => t.novelId.equals(id)))
            .go();
        await (_db.delete(_db.worldbooks)..where((t) => t.novelId.equals(id)))
            .go();
        await (_db.delete(_db.writingDrafts)
              ..where((t) => t.novelId.equals(id)))
            .go();
        await (_db.delete(_db.writingAgentProposals)
              ..where((t) => t.novelId.equals(id)))
            .go();
        await (_db.delete(_db.writingAgentRequests)
              ..where((t) => t.novelId.equals(id)))
            .go();
        await (_db.delete(_db.writingAgentMessages)
              ..where((t) => t.novelId.equals(id)))
            .go();
        await (_db.delete(_db.writingAgentSessions)
              ..where((t) => t.novelId.equals(id)))
            .go();
        await (_db.delete(_db.writingWorkspaces)
              ..where((t) => t.novelId.equals(id)))
            .go();
        await (_db.delete(_db.writingCardSources)
              ..where((t) => t.novelId.equals(id)))
            .go();
        await (_db.delete(_db.manuscriptChapters)
              ..where((t) => t.novelId.equals(id)))
            .go();
        await (_db.delete(_db.deletedChapterSources)
              ..where((t) => t.novelId.equals(id)))
            .go();
        await (_db.delete(_db.scenarios)..where((t) => t.id.equals(id))).go();
      });
    } finally {
      for (final sid in locked) {
        leaveSessionGeneration(_db, sid);
      }
    }
    // M1 P0-3：封面文件幂等清理（历史封面可能为 png/jpeg/jpg）。
    if (row?.cover != null) {
      final store = await coverStore;
      if (store != null) {
        await store.deleteForCard(id);
        await store.deleteForCard(id, ext: 'jpeg');
        await store.deleteForCard(id, ext: 'jpg');
      }
    }
  }

  /// 列出小说内的会话。
  Future<List<Conversation>> listNovelSessions(String novelId) async {
    final rows = await (_db.select(_db.conversations)
          ..where((t) => t.novelId.equals(novelId)))
        .get();
    return rows
        .map((r) => Conversation(
              id: r.id,
              name: r.name,
              mode: r.mode,
              memberIds: decodeStrList(r.memberIds),
              speakerStrategy: r.speakerStrategy,
              autoContinue: r.autoContinue,
              createdAt: r.createdAt,
            ))
        .toList();
  }

  /// 从小说创建新会话（共享而非克隆）。
  /// 会话引用小说内的私有卡/世界书，导演配置等从小说 data 读取并写入会话。
  ///
  /// 新界面新建对话（一条故事线）的唯一入口，副本和书都走这里；开场可选
  /// 卡片开场白、备选开场白或自定义文本（AI 生成的开场也以自定义文本落库）。
  /// [openingVersions] 是预览里可选的全部开场：[opening] 在其中时，它们一起
  /// 存成第一条消息的版本，聊天里可以左右滑着换。[initialVariables] 是开场里
  /// `{{setvar}}` 写下的故事变量，随故事线一起存进角色状态。
  /// createSession / createGroupSession / createGroupFromSingle / startGameChat
  /// 只服务旧页面，随旧页面一起退场。
  Future<
      ({
        String sessionId,
        List<String> memberIds,
        String mode
      })> createSessionFromNovel(
    String novelId, {
    List<String>? memberIds, // 可选：指定成员卡 ID；为空则用小说内全部卡
    String name = '',
    GameChatOpening opening = GameChatOpening.none,
    List<GameChatOpening> openingVersions = const [],
    Map<String, Object?> initialVariables = const {},
    String? openingCardId,
    Map<String, String?>? managedBookSelections,
    String? speakerStrategy,
    String? mode,
    List<String> extraWorldbookIds = const [],
  }) =>
          _db.transaction(() async {
            final novel = await getNovel(novelId);
            if (novel == null) throw Exception('小说不存在');
            final data = novel['data'] as Map<String, dynamic>;

            // 确定成员卡：传入则用，否则用作品内全部私有角色（按加入顺序）。
            // novel['cards'] 还含角色库原卡，不能当默认成员。
            final mIds = memberIds ??
                [
                  for (final row in await _db.customSelect(
                      'SELECT id FROM character_cards WHERE novel_id = ? '
                      'ORDER BY rowid',
                      variables: [Variable.withString(novelId)]).get())
                    row.read<String>('id'),
                ];
            if (mIds.isEmpty) throw Exception('小说内没有角色卡，无法创建会话');
            if (opening.kind != GameOpeningKind.none &&
                (openingCardId == null || !mIds.contains(openingCardId))) {
              throw StateError('开场角色不属于本次会话');
            }

            final sessionMode = mode ?? data['mode']?.toString() ??
                (mIds.length > 1 ? 'group' : 'single');
            final override = speakerStrategy?.trim();
            final strategy = override != null && override.isNotEmpty
                ? override
                : (data['speakerStrategy']?.toString() ?? 'manual');
            final autoCont = data['autoContinue'] == true;

            // 挂载小说内全部私有世界书
            final wbList = novel['worldbooks'] as List? ?? [];
            final novelBookIds = {
              for (final w in wbList) (w as Map)['id'] as String,
            };
            // Additional mounts are subject to the same novel ownership rule
            // as the books inherited from the workspace.
            if (!novelBookIds.containsAll(extraWorldbookIds)) {
              throw const WorldbookScopeException();
            }
            final wbIds = {...novelBookIds, ...extraWorldbookIds}.toList();

            final conv = await _createSession(
              mode: sessionMode,
              memberIds: mIds,
              novelId: novelId,
              speakerStrategy: strategy,
              autoContinue: autoCont,
              worldbookIds: wbIds,
              managedBookSelections: managedBookSelections,
              name: name,
              finish: (sid) => withEffectiveHistoryMutation(
                  _db, sid, defaultStoryLineId, () async {
                if (initialVariables.isNotEmpty) {
                  await writeActorState(
                      _db,
                      sid,
                      applyStoryOps(null, [
                        for (final e in initialVariables.entries)
                          ActorStateOp(
                              op: ActorStateOpType.set,
                              actorId: storyVariablesActorId,
                              fieldId: e.key,
                              value: e.value,
                              sourceKind: 'story_variable'),
                      ]));
                }
                if (opening.kind == GameOpeningKind.none ||
                    opening.text.trim().isEmpty) {
                  return;
                }
                // 各个开场存成第一条消息的版本（同一组），选中预览里那条；
                // 之后在聊天里左右滑就能换开场，只要还没有后续消息。
                final versions = [
                  for (final v in openingVersions)
                    if (v.kind != GameOpeningKind.none &&
                        v.text.trim().isNotEmpty)
                      v,
                ];
                final selected = versions.indexWhere((v) =>
                    v.kind == opening.kind &&
                    v.alternateIndex == opening.alternateIndex &&
                    v.text.trim() == opening.text.trim());
                final saved = versions.length > 1 && selected >= 0
                    ? versions
                    : [opening];
                final groupId = saved.length > 1 ? newId() : null;
                for (var i = 0; i < saved.length; i++) {
                  await _db.into(_db.messages).insert(MessagesCompanion.insert(
                      id: i == 0 && groupId != null ? groupId : newId(),
                      sessionId: sid,
                      role: 'assistant',
                      characterId: Value(openingCardId),
                      content: Value(saved[i].text.trim()),
                      provenance: Value(jsonEncode({
                        'kind': 'game_opening',
                        'source': saved[i].provenance
                      })),
                      groupId: Value(groupId),
                      version: Value(groupId == null ? 0 : i),
                      isSelected:
                          Value(groupId == null || i == selected)));
                }
              }),
            );

            // v11：不再克隆小说级游戏引擎配置。会话 game_engine_config 列保持空
            // （config_overrides 空 = 全跟随小说级配置，运行时由引擎生成）——
            // 改小说配置，已建会话即时跟随（UI-4「共享值 + 覆盖」语义的根基）。

            return (
              sessionId: conv.id,
              memberIds: mIds,
              mode: sessionMode,
            );
          });

  /// 读取小说级游戏引擎配置（导演/Actor State/事件包等）。
  Future<Map<String, dynamic>> getNovelGameEngineConfig(String novelId) async {
    final row = await (_db.select(_db.scenarios)
          ..where((t) => t.id.equals(novelId)))
        .getSingleOrNull();
    if (row == null) return {};
    final data = jsonDecode(row.data) as Map<String, dynamic>;
    return data['gameEngineConfig'] as Map<String, dynamic>? ?? {};
  }

  /// 写入小说级游戏引擎配置（深度合并）。
  Future<void> updateNovelGameEngineConfig(
      String novelId, Map<String, dynamic> patch) async {
    final row = await (_db.select(_db.scenarios)
          ..where((t) => t.id.equals(novelId)))
        .getSingleOrNull();
    if (row == null) return;
    final data = jsonDecode(row.data) as Map<String, dynamic>;
    final existing = data['gameEngineConfig'] as Map<String, dynamic>? ?? {};
    final merged = Map<String, dynamic>.from(existing)..addAll(patch);
    data['gameEngineConfig'] = merged;
    await (_db.update(_db.scenarios)..where((t) => t.id.equals(novelId)))
        .write(ScenariosCompanion(data: Value(jsonEncode(data))));
  }
}
