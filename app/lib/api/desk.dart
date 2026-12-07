// ApiClient 编剧台领域（剧场模式 D15）：全知作者三通道的持久化与应用。
//
// - getAuthorDeskContext：组装助手上下文（小说/成员卡含🔒私密/世界书条目/
//   导演状态/公开流近 20 条——只渲染旁路行已滤）
// - getAuthorChat / appendAuthorChat：作者对话历史（runtime.author_chat，
//   封顶 40 条，构造 prompt 取尾 20）
// - saveAuthorNotes：只补丁写 runtime.director.author_notes，保留其余运行时
//   字段与未知键；保存时返回 warn 级泄漏扫描
// - applyAuthorEdit：逐条应用提案（卡/世界书/小说），返回人话摘要与跳过原因
part of '../api.dart';

String _authorWorldbookIdentity(dynamic row) => jsonEncode([
      row.id,
      row.novelId,
      row.memberIds,
      row.memberRevisions,
      row.worldbookIds,
      row.worldbook,
      row.storyLines,
    ]);

class AuthorWorldbookEditBase {
  final AppDatabase _database;
  final String sessionId, _identity;
  final List<WorldbookEntryDocument> _books;
  final _applications = Expando<Future<Map<String, dynamic>>>();
  AuthorWorldbookEditBase._(this._database, this.sessionId, this._identity,
      List<WorldbookEntryDocument> books)
      : _books = List.unmodifiable(books);
}

class AuthorDeskEditingContext {
  final Map<String, dynamic> context;
  final AuthorWorldbookEditBase worldbookBase;
  AuthorDeskEditingContext._(this.context, this.worldbookBase);
}

extension ApiDesk on ApiClient {
  Future<AuthorDeskEditingContext> getAuthorDeskEditingContext(String sid) =>
      _db.transaction(() async {
        final context = await getAuthorDeskContext(sid);
        final row = await _deskConversationRow(sid);
        if (row == null) {
          throw WorldbookEntryEditException(WorldbookEntryStatus.missing);
        }
        final scope = row.novelId == null
            ? const WorldbookManagementScope.global()
            : WorldbookManagementScope.novel(row.novelId as String);
        final books = <WorldbookEntryDocument>[];
        for (final id in decodeStrList(row.worldbookIds)) {
          books.add(
              await inspectManagedWorldbookEntries(scope: scope, bookId: id));
        }
        return AuthorDeskEditingContext._(
            context,
            AuthorWorldbookEditBase._(
                _db, sid, _authorWorldbookIdentity(row), books));
      });

  Future<void> _assertAuthorWorldbookEditBase(
      AuthorWorldbookEditBase base) async {
    if (!identical(base._database, _db)) {
      throw WorldbookEntryEditException(WorldbookEntryStatus.scopeInvalid);
    }
    final row = await _deskConversationRow(base.sessionId);
    if (row == null || _authorWorldbookIdentity(row) != base._identity) {
      throw WorldbookEntryEditException(WorldbookEntryStatus.scopeInvalid);
    }
  }

  // 注意：api.dart 对 app_database hide 了 Conversation（与 models 撞名），
  // 行类型用动态访问（字段与 drift 生成行一致，调用点都在本文件内）。
  Future<dynamic> _deskConversationRow(String sid) async {
    return (_db.select(_db.conversations)..where((t) => t.id.equals(sid)))
        .getSingleOrNull();
  }

  Future<void> _deskWriteEngineColumn(
      String sid, Map<String, dynamic> structure) async {
    await (_db.update(_db.conversations)..where((t) => t.id.equals(sid))).write(
        ConversationsCompanion(
            gameEngineConfig: Value(encodeGameEngineColumn(structure))));
  }

  /// 编剧台上下文（喂给 buildAuthorDeskContext）。
  Future<Map<String, dynamic>> getAuthorDeskContext(String sid) async {
    final row = await _deskConversationRow(sid);
    final memberIds = row == null ? <String>[] : decodeStrList(row.memberIds);
    final cards = <Map<String, dynamic>>[];
    for (final id in memberIds) {
      final card = await boundCard(_db, sid, id);
      if (card.isEmpty) continue;
      cards.add({
        'id': id,
        'name': card['name']?.toString() ?? id,
        'description': card['description']?.toString() ?? '',
        'personality': card['personality']?.toString() ?? '',
        'private': card['private']?.toString() ?? '',
      });
    }

    // 世界书条目：会话内嵌 + 挂载库书
    final entries = row == null
        ? <Map<String, dynamic>>[]
        : (await GenerationWorldbookScope.resolve(_db, sid)).sessionEntries();

    // 导演状态（展开视图 director 子键：plan/world_state/游标/author_notes）
    final engine = await getGameEngineConfig(sid);
    final director = (engine['director'] as Map<String, dynamic>?) ?? {};

    // M2-B4 T3：怀疑台账 + 已揭示真相（只读，供编剧台查看；真相揭示走
    // revealTruth 手动 API，不走自动结算）。
    final suspicionRows = parseSuspicionRuntime(director);
    final truthRows = parseRevealedTruthsRuntime(director);

    // 公开流近 20 条（variant 旁路行不进上下文）
    final storyLineId = row == null
        ? defaultStoryLineId
        : decodeStoryLineState(row.storyLines).currentId;
    final msgs = await getMessages(sid, limit: 60, storyLineId: storyLineId);
    final recent = msgs.where((m) => m.variant == null).toList();
    final tail =
        recent.length > 20 ? recent.sublist(recent.length - 20) : recent;
    final recentMaps = tail
        .map((m) => {
              'role': m.role,
              'content': m.content,
              if (m.characterId != null) 'character_id': m.characterId,
            })
        .toList();

    var novelName = '';
    var novelDescription = '';
    if (row?.novelId != null) {
      final novel = await getNovel(row!.novelId!);
      if (novel != null) {
        novelName = novel['name']?.toString() ?? '';
        novelDescription = novel['description']?.toString() ?? '';
      }
    }

    return {
      'novel_name': novelName,
      'novel_description': novelDescription,
      'cards': cards,
      'worldbook_entries': entries,
      'recent_messages': recentMaps,
      'director_plan': director['director_plan']?.toString() ?? '',
      'world_state': director['world_state']?.toString() ?? '',
      'current_event': director['current_event']?.toString() ?? '',
      'current_location': director['current_location']?.toString() ?? '',
      'author_notes': director['author_notes']?.toString() ?? '',
      'director_enabled': director['enabled'] == true,
      // M2-B4 T3 只读段：怀疑台账行 + 已揭示真相快照（含知情者名单）。
      'suspicion': suspicionLedgerJson(
        suspicionRows,
        idToName: {
          for (final c in cards) c['id'].toString(): c['name'].toString()
        },
      ),
      'revealed_truths': revealedTruthsRuntimeJson(truthRows),
    };
  }

  /// 作者对话历史（runtime.author_chat，未持久化返回空）。
  Future<List<Map<String, dynamic>>> getAuthorChat(String sid) async {
    final row = await _deskConversationRow(sid);
    if (row == null) return const [];
    final structure = decodeGameEngineColumn(row.gameEngineConfig);
    final chat = (structure['runtime'] as Map<String, dynamic>)['author_chat'];
    if (chat is! List) return const [];
    return chat
        .whereType<Map>()
        .map((m) => Map<String, dynamic>.from(m))
        .toList();
  }

  /// 追加作者对话（封顶 40 条：老消息丢弃——编剧台对话是工作记忆不是档案）。
  Future<void> appendAuthorChat(
      String sid, List<Map<String, dynamic>> turns) async {
    if (turns.isEmpty) return;
    final row = await _deskConversationRow(sid);
    if (row == null) return;
    final structure = decodeGameEngineColumn(row.gameEngineConfig);
    final runtime = structure['runtime'] as Map<String, dynamic>;
    final merged = [...await getAuthorChat(sid), ...turns];
    runtime['author_chat'] =
        merged.length > 40 ? merged.sublist(merged.length - 40) : merged;
    await _deskWriteEngineColumn(sid, structure);
  }

  /// 保存作者舞台指令（runtime.director.author_notes）。
  /// 返回 warn 级泄漏扫描命中（作者全知不拦截；theater 模式下注入侧
  /// 发前断言会再硬拦一次）。会话无导演配置时指令仍可保存（导演开启即生效）。
  Future<List<String>> saveAuthorNotes(String sid, String notes) async {
    return _db.transaction(() async {
      final row = await _deskConversationRow(sid);
      if (row == null) return const <String>[];
      final structure = decodeGameEngineColumn(row.gameEngineConfig);
      final runtime = structure['runtime'] as Map<String, dynamic>;
      final raw = runtime['director'];
      if (raw != null && raw is! Map) {
        throw StateError('作者笔记运行时无法核实');
      }
      final director = raw == null
          ? <String, dynamic>{}
          : Map<String, dynamic>.from(raw as Map);
      final needles = await _memberSecretNeedles(sid);
      final trimmed = notes.trim();
      if (trimmed.isEmpty) {
        director.remove('author_notes');
      } else {
        director['author_notes'] = trimmed;
      }
      runtime['director'] = director;
      await _deskWriteEngineColumn(sid, structure);
      return scanAuthorNotesLeaks(notes, needles);
    });
  }

  // ── M2-B4 T3 真相揭示（编剧台手动 API，不走自动结算） ───────────────────
  // resolveReveal 硬门槛（怀疑值达证实档）+ applyReveal 落库（重复合并）；
  // 私密文本取自归属角色卡 `private` 整段（B1 体例，无 index 寻址）；
  // 真相文本绝不进公开流——只按知情者注入角色轮（character_turn 知情者段）。
  //
  // [targetCharId] 归属角色 id；[knowerNames] 知情者名字（经成员卡显示名归一）；
  // [privateTextOverride] 显式传入私密文本时跳过读卡（测试/导入用）；
  // 返回 {ok, merged?, truth?, error?}（ok=false 时 error 说明拒绝原因）。
  Future<Map<String, dynamic>> revealTruth(
    String sid, {
    required String targetCharId,
    required List<String> knowerNames,
    String how = '',
    String? privateTextOverride,
  }) async {
    Map<String, dynamic> fail(String error) => {'ok': false, 'error': error};
    // 归一映射：成员卡显示名/id → id。
    final row = await _deskConversationRow(sid);
    final memberIds = row == null ? <String>[] : decodeStrList(row.memberIds);
    final cards = <String, Map<String, dynamic>>{};
    final nameToId = <String, String>{};
    for (final id in memberIds) {
      final card = await boundCard(_db, sid, id);
      if (card.isEmpty) continue;
      cards[id] = card;
      final name = card['name']?.toString() ?? '';
      if (name.isNotEmpty) nameToId[name] = id;
      nameToId[id] = id;
    }
    // M2 审查修复：目标同时接受显示名与 id（与知情者输入口径一致——
    // 编剧台只读台账区显示的是名字，用户照抄即可）。
    final resolvedTarget = nameToId[targetCharId.trim()] ?? targetCharId.trim();
    if (!cards.containsKey(resolvedTarget)) {
      return fail('目标角色不存在：$targetCharId');
    }
    final suspicion = await loadSuspicion(_db, sid);
    SuspicionEntry? entry;
    for (final e in suspicion) {
      if (e.targetId == resolvedTarget) {
        entry = e;
        break;
      }
    }
    final suspicionValue = entry?.value ?? 0;
    if (!canReveal(suspicionValue)) {
      return fail('怀疑值未达"证实"档（$suspicionValue < $suspicionConfirmedThreshold）');
    }
    final privateText = privateTextOverride ??
        (cards[resolvedTarget]!['private']?.toString() ?? '');
    final existing = await loadRevealedTruths(_db, sid);
    final resolved = resolveReveal(
      targetCharId: resolvedTarget,
      privateText: privateText,
      how: how,
      knowers: knowerNames,
      suspicionValue: suspicionValue,
      nameToId: nameToId,
      existing: existing,
      now: DateTime.now().millisecondsSinceEpoch,
    );
    if (!resolved.ok || resolved.truth == null) {
      return fail(resolved.error);
    }
    final next = [...existing];
    applyReveal(next, resolved.truth!);
    await writeRevealedTruths(_db, sid, next);
    return {
      'ok': true,
      'merged': resolved.merged,
      'truth': resolved.truth!.toJson(),
    };
  }

  /// 清除一条已揭示真相（编剧台手动：撤回扩散；不存在的 charId 静默 no-op）。
  Future<void> clearTruth(String sid, String targetCharId) async {
    final existing = await loadRevealedTruths(_db, sid);
    final next = existing.where((t) => t.charId != targetCharId).toList();
    if (next.length == existing.length) return;
    await writeRevealedTruths(_db, sid, next);
  }

  /// 成员卡私密 needle（作者全知通道的泄漏扫描用——warn 不拦截）。
  Future<List<String>> _memberSecretNeedles(String sid) async {
    final row = await _deskConversationRow(sid);
    final cards = <String, Map<String, dynamic>>{};
    for (final id in row == null ? <String>[] : decodeStrList(row.memberIds)) {
      final card = await boundCard(_db, sid, id);
      if (card.isNotEmpty) cards[id] = card;
    }
    return collectAllSecretNeedles(cards);
  }

  /// 应用一条编辑提案（逐条确认——调用方每条单独调）。
  /// 返回 {ok, summary, reason}；ok=false 时 reason 说明跳过原因。
  Future<Map<String, dynamic>> applyAuthorEdit(String sid, AuthorEdit edit,
      {AuthorWorldbookEditBase? expectedWorldbookBase}) async {
    final context = await getAuthorDeskContext(sid);
    final charNames = {
      for (final c in (context['cards'] as List))
        if (c is Map) c['id'].toString(): c['name'].toString(),
    };
    final wbNames = <String, String>{};
    for (final e in (context['worldbook_entries'] as List)) {
      if (e is Map) {
        final uid = (e['uid'] ?? e['id'])?.toString();
        if (uid != null) {
          final name = e['name'];
          final title = e['title'];
          final comment = e['comment'];
          final rawKeys = e['keys'] ?? e['key'];
          final firstKey = rawKeys is String
              ? rawKeys
              : rawKeys is List
                  ? rawKeys.whereType<String>().firstWhere(
                      (key) => key.trim().isNotEmpty,
                      orElse: () => '')
                  : '';
          wbNames[uid] = name is String && name.trim().isNotEmpty
              ? name
              : title is String && title.trim().isNotEmpty
                  ? title
                  : comment is String && comment.trim().isNotEmpty
                      ? comment
                      : firstKey.isNotEmpty
                          ? firstKey
                          : uid;
        }
      }
    }
    final summary =
        summarizeAuthorEdit(edit, charNames: charNames, wbEntryNames: wbNames);
    Map<String, dynamic> skip(String reason) =>
        {'ok': false, 'summary': summary, 'reason': reason};

    switch (edit.kind) {
      case 'character_public':
      case 'character_private':
        final card = await getCard(edit.charId);
        if (card.isEmpty) return skip('角色不存在');
        if (edit.kind == 'character_public') {
          card[edit.field] = edit.value;
        } else {
          card['private'] = edit.value;
        }
        await updateCard(edit.charId, card);
        return {
          'ok': true,
          'summary': '$summary；已保存到角色库，当前会话仍使用原修订，请在会话资料版本中比较并升级'
        };
      case 'worldbook':
        if (expectedWorldbookBase == null) {
          return skip('缺少提案读取时的世界书基值，未修改');
        }
        return expectedWorldbookBase._applications[edit] ??=
            _applyWorldbookEdit(
                sid, edit, summary, skip, expectedWorldbookBase);
      case 'novel':
        final row = await _deskConversationRow(sid);
        if (row?.novelId == null) return skip('会话未归属小说');
        await updateNovel(row!.novelId!,
            name: edit.field == 'name' ? edit.value : null,
            description: edit.field == 'description' ? edit.value : null);
        return {'ok': true, 'summary': summary};
      case 'world_state':
        // 直改导演世界状态（B7 整篇替换语义）；theater 下注入在回合槽
        // 不可硬断言——保存时 warn 扫描 + 导演产出 leakWarnings 兜底
        final engine = await getGameEngineConfig(sid);
        final directorData = engine['director'] as Map<String, dynamic>?;
        final config = directorData != null
            ? DirectorConfig.fromJson(directorData)
            : const DirectorConfig();
        final leaks = await _memberSecretNeedles(sid);
        await writeDirectorRuntime(
            _db, sid, config.copyWith(worldState: edit.value));
        return {
          'ok': true,
          'summary': summary,
          'leaks': scanAuthorNotesLeaks(edit.value, leaks),
        };
      case 'event_card':
        return _applyEventCardEdit(sid, edit, summary, skip);
      default:
        return skip('未知提案类型');
    }
  }

  /// 事件卡提案：只作用于编剧台自定义卡（packId=custom，不受包同步清
  /// 除）；包模板卡不可改（模板由包定义，改动会被 sync 冲掉）。
  /// events 走 config_overrides（normalize 剥 status，runtime event_status
  /// 不动——新卡 status=available）。
  Future<Map<String, dynamic>> _applyEventCardEdit(
    String sid,
    AuthorEdit edit,
    String summary,
    Map<String, dynamic> Function(String) skip,
  ) async {
    final engine = await getGameEngineConfig(sid);
    final directorData = engine['director'] as Map<String, dynamic>?;
    if (directorData == null || directorData['enabled'] != true) {
      return skip('导演未启用（先在会话设置开启剧情导演）');
    }
    final config = DirectorConfig.fromJson(directorData);
    final events = [...config.events];

    String summaryOf(String content) {
      final firstLine = content
          .trim()
          .split(RegExp(" + NL_EXP + "))
          .firstWhere((l) => l.trim().isNotEmpty, orElse: () => '');
      return firstLine.length > 80 ? firstLine.substring(0, 80) : firstLine;
    }

    if (edit.op == 'update') {
      final idx = events.indexWhere((e) =>
          e.packId == 'custom' &&
          ((edit.eventId != null && e.id == edit.eventId) ||
              (edit.eventId == null &&
                  edit.name.isNotEmpty &&
                  e.name == edit.name)));
      if (idx < 0) return skip('未找到要更新的自定义事件卡');
      events[idx] = events[idx].copyWith(
        name: edit.name.isNotEmpty ? edit.name : null,
        descriptionMarkdown: edit.value.isNotEmpty ? edit.value : null,
        summary: edit.value.isNotEmpty ? summaryOf(edit.value) : null,
        publicSummary: edit.value.isNotEmpty ? summaryOf(edit.value) : null,
        intensity: edit.intensity.isNotEmpty
            ? _parseEventIntensity(edit.intensity)
            : null,
      );
    } else {
      if (events.any((e) => e.name == edit.name)) {
        return skip('已存在同名事件卡');
      }
      events.add(DirectorEvent(
        id: newId(),
        name: edit.name,
        category: 'custom',
        summary: summaryOf(edit.value),
        publicSummary: summaryOf(edit.value),
        descriptionMarkdown: edit.value,
        intensity: edit.intensity.isEmpty
            ? 'medium'
            : _parseEventIntensity(edit.intensity),
        packId: 'custom',
      ));
    }
    await writeConfigOverrides(_db, sid, {
      'director': {'events': events.map((e) => e.toJson()).toList()},
    });
    return {'ok': true, 'summary': summary};
  }

  String _parseEventIntensity(String s) =>
      ['low', 'medium', 'high'].contains(s) ? s : 'medium';

  /// 世界书提案：只作用于会话挂载的库书（会话内嵌条目走会话设置编辑）。
  Future<Map<String, dynamic>> _applyWorldbookEdit(
    String sid,
    AuthorEdit edit,
    String summary,
    Map<String, dynamic> Function(String) skip,
    AuthorWorldbookEditBase? expected,
  ) async {
    if (expected == null || expected.sessionId != sid) {
      return skip('缺少提案读取时的世界书基值，未修改');
    }
    try {
      await _assertAuthorWorldbookEditBase(expected);
    } on WorldbookEntryEditException catch (e) {
      return skip('世界书修改已拒绝：${e.status.name}');
    }
    for (final base in expected._books) {
      try {
        if (!base.editable) return skip('世界书格式无法安全编辑：${base.issue!.name}');
        final count = base.entryCount!;
        WorldbookEntryMutation mutation;
        if (edit.op == 'update') {
          final matches = <int>[];
          for (var i = 0; i < count; i++) {
            final uid =
                (base.value(i, 'uid') ?? base.value(i, 'id'))?.toString();
            final title = base.displayTitle(i);
            if (edit.worldbookId != null
                ? uid == edit.worldbookId
                : edit.name.isNotEmpty && title == edit.name) {
              matches.add(i);
            }
          }
          if (matches.isEmpty) continue;
          if (matches.length != 1) return skip('世界书条目定位有歧义，未修改');
          final index = matches.single;
          mutation = WorldbookEntryMutation.patch(base.entry(index), {
            if (edit.name.isNotEmpty) base.renameField(index): edit.name,
            if (edit.keys.isNotEmpty)
              base.fieldFor(index, ['keys', 'key']): edit.keys,
            if (edit.value.isNotEmpty) 'content': edit.value,
          });
        } else {
          if (List.generate(count, (i) => base.displayTitle(i))
              .contains(edit.name)) {
            continue;
          }
          mutation = WorldbookEntryMutation.add({
            'name': edit.name,
            'keys': edit.keys,
            'content': edit.value,
            'enabled': true,
          });
        }
        final attempt = prepareWorldbookEntryEdit(
            base: base, intentId: newId(), mutation: mutation);
        attempt._authorBase = expected;
        final receipt = await commitWorldbookEntryEdit(attempt);
        if (!receipt.succeeded) {
          return {
            'ok': false,
            'summary': summary,
            'reason': '世界书修改未确认：${receipt.status.name}',
            'entry_status': receipt.status.name
          };
        }
        return {'ok': true, 'summary': summary};
      } on WorldbookEntryEditException catch (e) {
        return skip('世界书修改已拒绝：${e.status.name}');
      }
    }
    return skip('会话未挂载可写的世界书（内嵌条目请走会话设置编辑）');
  }
}
