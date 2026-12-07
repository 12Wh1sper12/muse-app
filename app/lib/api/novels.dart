// ApiClient 小说 + 旧剧本包领域（两者共享 scenarios 表，语义不同，故同文件）：
//   - 旧剧本包（version=1）：cards/worldbooks 内嵌副本，会话克隆独立
//   - 新小说（version=2）：角色卡/世界书通过 novelId 私有化，会话共享而非克隆
part of '../api.dart';

extension ApiNovels on ApiClient {
  // ─── 剧本包（Scenario）──────────────────────────────────────────────────────

  /// 列出所有剧本包（仅元信息，不拉 data）。
  Future<List<Map<String, dynamic>>> listScenarios() async {
    final rows = await _db.select(_db.scenarios).get();
    return rows.where((r) {
      final data = jsonDecode(r.data) as Map<String, dynamic>;
      return data['version'] != 2;
    }).map((r) {
      final data = jsonDecode(r.data) as Map<String, dynamic>;
      final cards = (data['cards'] as List?) ?? [];
      final wbs = (data['worldbooks'] as List?) ?? [];
      return {
        'id': r.id,
        'name': r.name,
        'description': r.description,
        'card_count': cards.length,
        'worldbook_count': wbs.length,
        'mode': data['mode'] ?? 'single',
      };
    }).toList();
  }

  /// 获取剧本包完整内容。
  Future<Map<String, dynamic>?> getScenario(String id) async {
    final row = await (_db.select(_db.scenarios)..where((t) => t.id.equals(id)))
        .getSingleOrNull();
    if (row == null) return null;
    final data = jsonDecode(row.data) as Map<String, dynamic>;
    if (data['version'] == 2) return null;
    return {
      'id': row.id,
      'name': row.name,
      'description': row.description,
      'data': data,
      'created_at': row.createdAt.toIso8601String(),
    };
  }

  /// 保存剧本包（新建或更新）。返回 id。
  /// [data] 完整剧本包 JSON（含 cards/worldbooks/gameEngineConfig 等）。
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

  /// 删除剧本包。
  Future<void> deleteScenario(String id) async {
    // Shared table: a stale/wrong library id must never delete a novel.
    if (await getScenario(id) == null) return;
    await (_db.delete(_db.scenarios)..where((t) => t.id.equals(id))).go();
  }

  /// 从会话采集生成剧本包 data。
  /// 抓取会话的卡（含 character_book）、挂载的世界书、导演配置等。
  Future<Map<String, dynamic>> collectScenarioFromSession(String sid) async {
    final row = await (_db.select(_db.conversations)
          ..where((t) => t.id.equals(sid)))
        .getSingleOrNull();
    if (row == null) return {};

    // 拉取所有成员卡的完整 JSON
    final memberIds = decodeStrList(row.memberIds);
    final cards = <Map<String, dynamic>>[];
    for (final cid in memberIds) {
      final card = await getCard(cid);
      if (card.isNotEmpty) cards.add(card);
    }

    // 拉取挂载的独立世界书
    final wbIds = decodeStrList(row.worldbookIds);
    final worldbooks = <Map<String, dynamic>>[];
    for (final wid in wbIds) {
      final entries = await getWorldbook(wid);
      final wbRow = await (_db.select(_db.worldbooks)
            ..where((t) => t.id.equals(wid)))
          .getSingleOrNull();
      if (wbRow != null) {
        worldbooks.add({
          'id': wbRow.id,
          'name': wbRow.name,
          'description': wbRow.description,
          'entries': entries,
          'load_mode': wbRow.loadMode,
        });
      }
    }

    // 会话级内嵌世界书
    final sessionWb = decodeList(row.worldbook);

    // 游戏引擎配置（导演/事件包/Actor State 等）
    // v11：导出生效配置的纯用户部分（小说级 + 会话覆盖合并后剥运行时），
    // 包内不携带 runtime / actor_state（剧本包是配置包，非状态包）。
    final gameEngineConfig = await loadEffectiveUserConfig(_db, row);

    return {
      'version': 1,
      'mode': row.mode,
      'speakerStrategy': row.speakerStrategy,
      'autoContinue': row.autoContinue,
      'cards': cards,
      'worldbooks': worldbooks,
      'sessionWorldbook': sessionWb,
      'gameEngineConfig': gameEngineConfig,
    };
  }

  /// 从剧本包创建新会话：克隆卡/世界书/导演配置到新会话。
  /// 返回新建会话的 (id, memberIds, mode)。
  Future<({String sessionId, List<String> memberIds, String mode})>
      createSessionFromScenario(String scenarioId) async {
    final scenario = await getScenario(scenarioId);
    if (scenario == null) {
      throw Exception('剧本包不存在');
    }
    final data = scenario['data'] as Map<String, dynamic>;

    // A failed final config write must not leave clones or a half-created
    // session behind. All operations below write only to this database.
    return _db.transaction(() async {
      // 克隆角色卡（生成新 ID，避免污染原卡）
      final cards = (data['cards'] as List?) ?? [];
      final newMemberIds = <String>[];
      for (final raw in cards) {
        if (raw is! Map<String, dynamic>) continue;
        final card = Map<String, dynamic>.from(raw);
        card.remove('id'); // 让 createCard 生成新 ID
        final created = await createCard(card);
        newMemberIds.add(created['id'] as String);
      }

      // 克隆世界书（生成新 ID，挂载到会话）
      final wbs = (data['worldbooks'] as List?) ?? [];
      final newWbIds = <String>[];
      for (final raw in wbs) {
        if (raw is! Map<String, dynamic>) continue;
        final entries = (raw['entries'] as List?)
                ?.map((e) => e is Map
                    ? Map<String, dynamic>.from(e)
                    : <String, dynamic>{})
                .toList() ??
            [];
        final newWbId = await saveWorldbook(
          name: raw['name']?.toString() ?? '克隆世界书',
          description: raw['description']?.toString() ?? '',
          entries: entries,
          loadMode:
              raw['load_mode']?.toString() == 'resident' ? 'resident' : 'auto',
        );
        newWbIds.add(newWbId);
      }

      // 会话级内嵌世界书
      final sessionWb = (data['sessionWorldbook'] as List?)
              ?.map((e) =>
                  e is Map ? Map<String, dynamic>.from(e) : <String, dynamic>{})
              .toList() ??
          [];

      final mode = data['mode']?.toString() ?? 'single';
      final conv = await _createSession(
        mode: mode,
        memberIds: newMemberIds,
        speakerStrategy: data['speakerStrategy']?.toString() ?? 'manual',
        autoContinue: data['autoContinue'] == true,
        worldbook: sessionWb,
        worldbookIds: newWbIds,
        name: scenario['name']?.toString() ?? '',
        finish: (sid) async {
          // v11: scenario config is a full override, with empty runtime.
          final config = data['gameEngineConfig'];
          if (config is! Map<String, dynamic> || config.isEmpty) return;
          await (_db.update(_db.conversations)..where((t) => t.id.equals(sid)))
              .write(ConversationsCompanion(
                  gameEngineConfig: Value(encodeGameEngineColumn({
            'config_overrides': normalizeGameEngineConfig(config),
            'runtime': <String, dynamic>{},
          }))));
        },
      );

      return (
        sessionId: conv.id,
        memberIds: newMemberIds,
        mode: mode,
      );
    });
  }

  /// 从文件导入剧本包 JSON。
  /// 格式：{name, description?, data: {...}} 或直接 {...剧本包 data}。
  /// 返回新剧本包 id。
  Future<String> importScenarioFile(List<int> bytes, String fileName) async {
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map<String, dynamic>) {
      throw Exception('未识别为剧本包 JSON');
    }
    String name;
    String description = '';
    Map<String, dynamic> data;
    if (decoded.containsKey('data') &&
        decoded['data'] is Map<String, dynamic>) {
      // 标准格式：{name, description, data}
      name = decoded['name']?.toString() ??
          (fileName.endsWith('.json')
              ? fileName.substring(0, fileName.length - 5)
              : fileName);
      description = decoded['description']?.toString() ?? '';
      data = decoded['data'] as Map<String, dynamic>;
    } else {
      // 裸 data 格式：直接是剧本包 data
      data = decoded;
      name = data['name']?.toString() ??
          (fileName.endsWith('.json')
              ? fileName.substring(0, fileName.length - 5)
              : fileName);
    }
    return saveScenario(name: name, description: description, data: data);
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

  Future<List<NovelSummary>> listNovelSummaries() async =>
      (await listNovels()).map(NovelSummary.fromRow).toList();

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

  /// 创建小说（持久容器）。
  /// [data] 配置 JSON，包含 mode/speakerStrategy/gameEngineConfig 等。
  Future<String> createNovel({
    required String name,
    String description = '',
    String? cover,
    required Map<String, dynamic> data,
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
        ));
    return id;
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

            // 确定成员卡：传入则用，否则用小说内全部卡
            final cardList = novel['cards'] as List? ?? [];
            final mIds = memberIds ??
                cardList.map((c) => (c as Map)['id'] as String).toList();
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
                if (opening.kind != GameOpeningKind.none &&
                    opening.text.trim().isNotEmpty) {
                  await _db.into(_db.messages).insert(MessagesCompanion.insert(
                      id: newId(),
                      sessionId: sid,
                      role: 'assistant',
                      characterId: Value(openingCardId),
                      content: Value(opening.text.trim()),
                      provenance: Value(jsonEncode({
                        'kind': 'game_opening',
                        'source': opening.provenance
                      }))));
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
