// 批次2 契约回归：角色卡直开单聊、幂等创建、会话列表与旧迁移入口边界。
//
// 全部使用真实 ApiClient + 隔离 SQLite（Engine.initForTesting 内存库）+ 临时
// 资源目录，不替换本地 API、不接触真实模型与网络。
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart' show NativeDatabase;
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/db/app_database.dart' hide CharacterCard;
import 'package:muse_app/core/cards.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/core/util.dart' show decodeStrList;

Map<String, dynamic> cardJson(String name, {String? first, List<String>? alt}) =>
    {
      'spec': 'chara_card_v3',
      'data': {
        'name': name,
        'description': '$name 的简介',
        if (first != null) 'first_mes': first,
        if (alt != null) 'alternate_greetings': alt,
      },
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late CardArtStore store;
  late ApiClient api;
  late AppDatabase db;

  setUp(() async {
    await Engine.initForTesting();
    db = Engine.instance.db;
    temp = await Directory.systemTemp.createTemp('muse_game_chat_');
    store = CardArtStore(temp.path);
    api = ApiClient.withCardArtStore(store);
  });

  tearDown(() async {
    Engine.reset();
    try {
      await temp.delete(recursive: true);
    } on FileSystemException {
      // Windows 在关闭后可能短暂占用文件句柄；系统临时目录会自行清理。
    }
  });

  Future<({String id, String name})> importCard(
    Map<String, dynamic> json, {
    String fileName = 'card.json',
    String operationId = 'import-op',
    String? novelId,
  }) async {
    final preview = await api.previewCardImport(
        utf8.encode(jsonEncode(json)), fileName);
    return api.confirmCardImport(preview,
        operationId: operationId, novelId: novelId);
  }

  var cardSeq = 0;
  Future<({String id, String name})> newCard(String name) {
    cardSeq += 1;
    return importCard(cardJson(name, first: '开场：$name'),
        fileName: '$name.json', operationId: 'import-card-$cardSeq');
  }

  group('导入预览与确认契约（界面承载）', () {
    test('新建卡 + 单聊在空库可用，单聊保持 novelId=null', () async {
      expect(await db.select(db.scenarios).get(), isEmpty);
      final card = await newCard('爱丽丝');
      final started = await api.startGameChat(
        operationId: 'op-1',
        cardId: card.id,
        opening: GameChatOpening.firstMes('开场：爱丽丝'),
      );
      final conv = await (db.select(db.conversations)
            ..where((t) => t.id.equals(started.sessionId)))
          .getSingle();
      expect(conv.novelId, isNull);
      expect(conv.mode, 'single');
      expect(decodeStrList(conv.memberIds), [card.id]);
      final msgs = await (db.select(db.messages)
            ..where((t) => t.sessionId.equals(started.sessionId)))
          .get();
      expect(msgs.single.role, 'assistant');
      expect(msgs.single.characterId, card.id);
      expect(msgs.single.storyLineId, 'main');
      expect(msgs.single.variant, isNull);
      expect(msgs.single.groupId, isNull);
      final provenance = jsonDecode(msgs.single.provenance!) as Map;
      expect(provenance['kind'], 'game_opening');
      expect(provenance['source'], 'first_mes');
    });

    test('预览取消零写入；确认期间失败重试同 operationId 不重复保存', () async {
      final preview = await api.previewCardImport(
          utf8.encode(jsonEncode(cardJson('鲍勃', first: 'hi'))), 'bob.json');
      expect(await db.select(db.characterCards).get(), isEmpty);
      expect(await db.select(db.cardArchives).get(), isEmpty);
      expect(await db.select(db.cardFileOperations).get(), isEmpty);
      expect(await temp.list().toList(), isEmpty);

      final first = await api.confirmCardImport(preview,
          operationId: 'retry-op', novelId: null);
      final again = await api.confirmCardImport(preview,
          operationId: 'retry-op', novelId: null);
      expect(again.id, first.id);
      expect(await db.select(db.characterCards).get(), hasLength(1));
      expect(await db.select(db.cardArchives).get(), hasLength(1));

      // 另存副本必须显式换新身份，不覆盖已有的同名卡。
      final copy = await api.confirmCardImport(preview,
          operationId: 'retry-op-copy', novelId: null);
      expect(copy.id, isNot(first.id));
      expect(await db.select(db.characterCards).get(), hasLength(2));
      final names = (await db.select(db.characterCards).get())
          .map((r) => r.name)
          .toSet();
      expect(names, {'鲍勃'});
    });

    test('同指纹在预览中报既有条目，可打开已有卡；同名不合并', () async {
      final json = cardJson('卡罗尔', first: 'hello');
      final first = await importCard(json,
          fileName: 'carol.json', operationId: 'carol-a');
      final preview = await api.previewCardImport(
          utf8.encode(jsonEncode(json)), 'carol-copy.json');
      final view = await api.describeCardImport(preview);
      expect(view.hasDuplicates, isTrue);
      expect(view.duplicates.single.cardId, first.id);
      expect(view.duplicates.single.cardName, '卡罗尔');
      expect(view.greetingCount, 1);

      // 同名不同内容 = 另一张卡：稳定 ID 区分，不按名称合并。
      final other = await importCard(
          cardJson('卡罗尔', first: '另一段开场'),
          fileName: 'carol2.json', operationId: 'carol-b');
      expect(other.id, isNot(first.id));
      expect(await db.select(db.characterCards).get(), hasLength(2));
    });

    test('损坏文件与超限文件在预览阶段明确拒绝且零写入', () async {
      expect(
        () => api.previewCardImport(utf8.encode('not json'), 'broken.json'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => api.previewCardImport(utf8.encode('[]'), 'array.json'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => api.previewCardImport(
            Uint8List(maxCardFileBytes + 1), 'huge.bin'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => api.previewCardImport(utf8.encode('{}'), 'weird.bin'),
        throwsA(isA<FormatException>()),
      );
      expect(await db.select(db.characterCards).get(), isEmpty);
      expect(await db.select(db.cardFileOperations).get(), isEmpty);
    });

    test('从作品资料入口导入保持私有归属，不误存为全局卡', () async {
      final novelId = await api.createNovel(name: '旧作品', data: const {'version': 2});
      final card = await importCard(cardJson('私人卡', first: 'hi'),
          fileName: 'private.json',
          operationId: 'private-op',
          novelId: novelId);
      final row = await (db.select(db.characterCards)
            ..where((t) => t.id.equals(card.id)))
          .getSingle();
      expect(row.novelId, novelId);
      expect(await api.listCards(includePrivate: false), isEmpty);
      expect(await api.listCards(novelId: novelId), hasLength(1));
    });
  });

  group('单聊创建幂等、原子与开场', () {
    test('同 operationId 双击/重试返回同一会话，不产生第二份', () async {
      final card = await newCard('丹');
      final a = await api.startGameChat(
          operationId: 'double-click',
          cardId: card.id,
          opening: GameChatOpening.firstMes('开场：丹'));
      final b = await api.startGameChat(
          operationId: 'double-click',
          cardId: card.id,
          opening: GameChatOpening.firstMes('开场：丹'));
      expect(b.sessionId, a.sessionId);
      expect(a.reused, isFalse);
      expect(b.reused, isTrue);
      expect(await db.select(db.conversations).get(), hasLength(1));
      expect(await db.select(db.messages).get(), hasLength(1));
    });

    test('同身份但成员或名称已变化显式拒绝，不静默混用', () async {
      final cardA = await newCard('甲');
      final cardB = await newCard('乙');
      await api.startGameChat(
          operationId: 'conflict',
          cardId: cardA.id,
          opening: GameChatOpening.none);
      await expectLater(
        api.startGameChat(
            operationId: 'conflict',
            cardId: cardB.id,
            opening: GameChatOpening.none),
        throwsA(isA<StateError>()),
      );
      await expectLater(
        api.startGameChat(
            operationId: 'conflict',
            cardId: cardA.id,
            opening: GameChatOpening.none,
            name: '另一个名字'),
        throwsA(isA<StateError>()),
      );
      // 显式换新身份 = 新会话，旧会话保持完整。
      final fresh = await api.startGameChat(
          operationId: 'conflict-new',
          cardId: cardB.id,
          opening: GameChatOpening.none);
      expect(await db.select(db.conversations).get(), hasLength(2));
      expect(
          await (db.select(db.messages)
                ..where((t) => t.sessionId.equals(fresh.sessionId)))
              .get(),
          isEmpty);
    });

    test('数据库中途失败回滚：无半个会话，同身份重试成功且只有一份', () async {
      final card = await newCard('戊');
      await db.customStatement(
          "CREATE TRIGGER fail_opening BEFORE INSERT ON messages "
          "BEGIN SELECT RAISE(ABORT, 'injected'); END");
      await expectLater(
        api.startGameChat(
            operationId: 'rollback',
            cardId: card.id,
            opening: GameChatOpening.firstMes('开场：戊')),
        throwsA(anything),
      );
      expect(await db.select(db.conversations).get(), isEmpty);
      expect(await db.select(db.messages).get(), isEmpty);
      await db.customStatement('DROP TRIGGER fail_opening');
      final retry = await api.startGameChat(
          operationId: 'rollback',
          cardId: card.id,
          opening: GameChatOpening.firstMes('开场：戊'));
      expect(await db.select(db.conversations).get(), hasLength(1));
      expect(
          await (db.select(db.messages)
                ..where((t) => t.sessionId.equals(retry.sessionId)))
              .get(),
          hasLength(1));
    });

    test('开场选择：原开场 / 备选开场 / 自定义 / 不使用', () async {
      final preview = await api.previewCardImport(
          utf8.encode(jsonEncode(
              cardJson('己', first: '原开场', alt: ['备选一', '备选二']))),
          'alt.json');
      final card = await api.confirmCardImport(preview,
          operationId: 'alt-import');

      final original = await api.startGameChat(
          operationId: 'alt-original',
          cardId: card.id,
          opening: GameChatOpening.firstMes('原开场'));
      final alternate = await api.startGameChat(
          operationId: 'alt-second',
          cardId: card.id,
          opening: GameChatOpening.alternate(1, '备选二'));
      final custom = await api.startGameChat(
          operationId: 'alt-custom',
          cardId: card.id,
          opening: GameChatOpening.custom('  自定义开局  '));
      final none = await api.startGameChat(
          operationId: 'alt-none',
          cardId: card.id,
          opening: GameChatOpening.none);

      Future<String> contentOf(String sid) async =>
          (await (db.select(db.messages)
                    ..where((t) => t.sessionId.equals(sid)))
                  .get())
              .single
              .content;
      expect(await contentOf(original.sessionId), '原开场');
      expect(await contentOf(alternate.sessionId), '备选二');
      expect(await contentOf(custom.sessionId), '自定义开局');
      expect(
          await (db.select(db.messages)
                ..where((t) => t.sessionId.equals(none.sessionId)))
              .get(),
          isEmpty);
      final altProv = await (db.select(db.messages)
            ..where((t) => t.sessionId.equals(alternate.sessionId)))
          .getSingle();
      expect(jsonDecode(altProv.provenance!)['source'], 'alternate:1');
      // 开场选择只作用于当前新对话，不回写角色卡。
      final cardData = await api.getCard(card.id);
      expect(cardData['first_mes'], '原开场');
      expect(cardData['alternate_greetings'], ['备选一', '备选二']);
    });

    test('空名卡兜底命名；卡不存在明确失败', () async {
      final card = await newCard('无名氏');
      final started = await api.startGameChat(
          operationId: 'named', cardId: card.id, opening: GameChatOpening.none);
      final conv = await (db.select(db.conversations)
            ..where((t) => t.id.equals(started.sessionId)))
          .getSingle();
      expect(conv.name, '无名氏 的会话');
      await expectLater(
        api.startGameChat(
            operationId: 'missing',
            cardId: 'no-such-card',
            opening: GameChatOpening.none),
        throwsA(isA<StateError>()),
      );
    });

    test('非法创建身份格式拒绝', () async {
      await expectLater(
        api.startGameChat(
            operationId: 'bad id with spaces',
            cardId: 'whatever',
            opening: GameChatOpening.none),
        throwsA(isA<FormatException>()),
      );
    });
  });

  // ── 修复复核 F1：创建身份重放必须校验原始请求（持久指纹）──────────────
  group('F1 创建请求指纹：同身份异内容显式拒绝', () {
    test('同身份更换开场文本显式拒绝', () async {
      final card = await newCard('指纹甲');
      await api.startGameChat(
          operationId: 'same',
          cardId: card.id,
          opening: GameChatOpening.custom('FIRST_OPENING'));
      await expectLater(
        api.startGameChat(
            operationId: 'same',
            cardId: card.id,
            opening: GameChatOpening.custom('CHANGED_OPENING')),
        throwsA(isA<StateError>()),
      );
    });

    test('同身份更换开场来源显式拒绝（相同文本不同来源）', () async {
      final card = await newCard('指纹乙');
      await api.startGameChat(
          operationId: 'source',
          cardId: card.id,
          opening: GameChatOpening.firstMes('SAME_TEXT'));
      await expectLater(
        api.startGameChat(
            operationId: 'source',
            cardId: card.id,
            opening: GameChatOpening.custom('SAME_TEXT')),
        throwsA(isA<StateError>()),
      );
    });

    test('同身份更换备选开场索引显式拒绝', () async {
      final card = await newCard('指纹丙');
      await api.startGameChat(
          operationId: 'alt-index',
          cardId: card.id,
          opening: GameChatOpening.alternate(0, '备选文本'));
      await expectLater(
        api.startGameChat(
            operationId: 'alt-index',
            cardId: card.id,
            opening: GameChatOpening.alternate(1, '备选文本')),
        throwsA(isA<StateError>()),
      );
    });

    test('开场文本按规范化比较：纯空白差异仍视为同请求', () async {
      final card = await newCard('指纹丁');
      final first = await api.startGameChat(
          operationId: 'normalized',
          cardId: card.id,
          opening: GameChatOpening.custom('  同 一 段 开 场  '));
      final replay = await api.startGameChat(
          operationId: 'normalized',
          cardId: card.id,
          opening: GameChatOpening.custom('同 一 段 开 场'));
      expect(replay.sessionId, first.sessionId);
      expect(replay.reused, isTrue);
      expect(await db.select(db.messages).get(), hasLength(1));
    });

    test('不使用开场与自定义文本互不混淆', () async {
      final card = await newCard('指纹戊');
      await api.startGameChat(
          operationId: 'none-vs-custom',
          cardId: card.id,
          opening: GameChatOpening.none);
      await expectLater(
        api.startGameChat(
            operationId: 'none-vs-custom',
            cardId: card.id,
            opening: GameChatOpening.custom('后来补的开场')),
        throwsA(isA<StateError>()),
      );
      // 旧会话保持空白，未被重放写入开场。
      expect(await db.select(db.messages).get(), isEmpty);
    });
  });

  // ── 修复复核 F2：档案反查（一次/多次编辑后重导、孤立档案）──────────────
  group('F2 导入档案反查：编辑后重导与孤立档案', () {
    test('一次编辑后重导同文件仍能识别已有条目', () async {
      final bytes = utf8.encode(jsonEncode(cardJson('重导卡', first: 'hi')));
      final preview = await api.previewCardImport(bytes, 'primary.json');
      final imported =
          await api.confirmCardImport(preview, operationId: 'reimport');
      await api.updateCard(imported.id, {'description': 'EDITED'});
      final repeat = await api.previewGameCardImport(bytes, 'primary.json');
      final view = await api.describeCardImport(repeat);
      expect(view.duplicates.map((r) => r.cardId), contains(imported.id));
      expect(view.duplicates.single.cardName, '重导卡');
    });

    test('多次编辑后重导同文件仍能识别已有条目', () async {
      final bytes = utf8.encode(jsonEncode(cardJson('多次编辑卡', first: 'hi')));
      final preview = await api.previewCardImport(bytes, 'multi.json');
      final imported =
          await api.confirmCardImport(preview, operationId: 'multi-edit');
      await api.updateCard(imported.id, {'description': 'EDIT_1'});
      await api.updateCard(imported.id, {'description': 'EDIT_2'});
      await api.updateCard(imported.id, {'description': 'EDIT_3'});
      final repeat = await api.previewGameCardImport(bytes, 'multi.json');
      final view = await api.describeCardImport(repeat);
      expect(view.duplicates.map((r) => r.cardId), contains(imported.id));
    });

    test('删卡后的孤立档案：预览不报错且不产生假条目', () async {
      final bytes = utf8.encode(jsonEncode(cardJson('将删卡', first: 'hi')));
      final preview = await api.previewCardImport(bytes, 'orphan.json');
      final imported =
          await api.confirmCardImport(preview, operationId: 'orphan');
      await api.deleteCard(imported.id);
      final repeat = await api.previewGameCardImport(bytes, 'orphan.json');
      final view = await api.describeCardImport(repeat);
      expect(view.duplicates, isEmpty);
      // 结论未变：仍可在预览中明确另存。
      expect(view.preview.duplicateArchiveIds, isNotEmpty);
    });
  });

  // ── 修复复核 F3：去重条目按目标归属过滤 ────────────────────────────────
  group('F3 去重条目按目标归属过滤', () {
    test('全局预览不暴露作品私有卡', () async {
      final bytes = utf8.encode(jsonEncode(cardJson('私有卡', first: 'hi')));
      final novel =
          await api.createNovel(name: 'PRIVATE_WORK', data: const {'version': 2});
      final preview = await api.previewCardImport(bytes, 'private.json');
      await api.confirmCardImport(preview,
          operationId: 'private', novelId: novel);
      expect(await api.listGameCards(), isEmpty);
      final global = await api.previewGameCardImport(bytes, 'global.json');
      final view = await api.describeCardImport(global); // 全局作用域
      expect(view.duplicates, isEmpty);
    });

    test('作品内预览不暴露全局卡与其它作品卡（反向组合）', () async {
      final bytes = utf8.encode(jsonEncode(cardJson('跨域卡', first: 'hi')));
      final novelA =
          await api.createNovel(name: '作品A', data: const {'version': 2});
      final novelB =
          await api.createNovel(name: '作品B', data: const {'version': 2});
      // 先全局导入。
      final globalImport = await api.previewCardImport(bytes, 'g.json');
      final globalCard = await api.confirmCardImport(globalImport,
          operationId: 'g-import');
      // 作品 A 预览：不应看到全局卡。
      final inA = await api.previewGameCardImport(bytes, 'a.json');
      final viewA = await api.describeCardImport(inA, novelId: novelA);
      expect(viewA.duplicates, isEmpty);
      // 作品 A 明确另存。
      final aCard =
          await api.confirmCardImport(inA, operationId: 'a-copy', novelId: novelA);
      // 作品 B 预览：不应看到全局卡或作品 A 的卡。
      final inB = await api.previewGameCardImport(bytes, 'b.json');
      final viewB = await api.describeCardImport(inB, novelId: novelB);
      expect(viewB.duplicates, isEmpty);
      // 作品 A 再次预览：能看到自己作用域的卡。
      final viewA2 = await api.describeCardImport(
          await api.previewGameCardImport(bytes, 'a2.json'),
          novelId: novelA);
      expect(viewA2.duplicates.map((r) => r.cardId), contains(aCard.id));
      expect(viewA2.duplicates.map((r) => r.cardId),
          isNot(contains(globalCard.id)));
    });
  });

  // ── 修复复核 F1：备份往返保留创建指纹 ──────────────────────────────────
  group('F1 备份往返保留创建指纹', () {
    test('导出导入后：同请求重放确认、异内容拒绝', () async {
      final card = await newCard('备份卡');
      final started = await api.startGameChat(
          operationId: 'bp-op',
          cardId: card.id,
          opening: GameChatOpening.custom('原始开场'));
      final exported = await api.exportAll();
      expect(exported, contains('creation_record'));
      // 模拟恢复：整库导入导出快照（完整替换）。
      await api.importAll(exported);
      final restored = await (db.select(db.conversations)
            ..where((t) => t.id.equals(started.sessionId)))
          .getSingle();
      expect(restored.creationRecord, isNotNull);
      final replay = await api.startGameChat(
          operationId: 'bp-op',
          cardId: card.id,
          opening: GameChatOpening.custom('原始开场'));
      expect(replay.sessionId, started.sessionId);
      expect(replay.reused, isTrue);
      await expectLater(
        api.startGameChat(
            operationId: 'bp-op',
            cardId: card.id,
            opening: GameChatOpening.custom('不同开场')),
        throwsA(isA<StateError>()),
      );
    });

    test('旧备份（无 creation_record 字段）导入后重放按记录缺失拒绝', () async {
      final card = await newCard('旧备份卡');
      final started = await api.startGameChat(
          operationId: 'legacy-op',
          cardId: card.id,
          opening: GameChatOpening.none);
      final decoded = jsonDecode(await api.exportAll()) as Map<String, dynamic>;
      // 构造批次2修复前的备份形状：conversations 无 creation_record。
      for (final c in (decoded['conversations'] as List)) {
        (c as Map<String, dynamic>).remove('creation_record');
      }
      await api.importAll(jsonEncode(decoded));
      final row = await (db.select(db.conversations)
            ..where((t) => t.id.equals(started.sessionId)))
          .getSingle();
      expect(row.creationRecord, isNull);
      await expectLater(
        api.startGameChat(
            operationId: 'legacy-op',
            cardId: card.id,
            opening: GameChatOpening.none),
        throwsA(isA<StateError>()),
      );
    });
  });

  group('ensureDefaultNovel 收编边界', () {
    test('新单聊经过刷新、切工作区、清空单例重载后仍 novelId=null', () async {
      final card = await newCard('庚');
      final started = await api.startGameChat(
          operationId: 'independence',
          cardId: card.id,
          opening: GameChatOpening.firstMes('独立开场'));
      Future<void> assertIndependent() async {
        final row = await (db.select(db.conversations)
              ..where((t) => t.id.equals(started.sessionId)))
            .getSingle();
        expect(row.novelId, isNull);
        expect(
            await (db.select(db.scenarios)
                  ..where((t) => t.name.equals('已有对话')))
                .get(),
            isEmpty);
      }

      // 刷新/切工作区路径复刻：HomeScreen 现在只做 listNovels + listSessions，
      // 不再调用 ensureDefaultNovel；浏览动作本身零收编。
      await api.listNovels();
      await api.listGameSessions();
      await assertIndependent();
      await api.listSessions();
      await assertIndependent();

      // 重启：同一物理 SQLite 文件重新打开（非同一进程内复用实例），
      // 验证经过真实重载后新单聊仍独立。
      final file =
          File('${temp.path}${Platform.pathSeparator}muse_reopen.sqlite');
      final first = AppDatabase.forTesting(NativeDatabase(file));
      final firstApi = ApiClient.forDatabase(first,
          cardArtStore: CardArtStore(temp.path));
      final preview = await firstApi.previewCardImport(
          utf8.encode(jsonEncode(cardJson('重启卡', first: '重启后仍在'))),
          'reopen.json');
      final reopenedCard = await firstApi.confirmCardImport(preview,
          operationId: 'reopen-import');
      final reopenedSession = await firstApi.startGameChat(
          operationId: 'reopen',
          cardId: reopenedCard.id,
          opening: GameChatOpening.firstMes('重启后仍在'));
      final firstRow = await (first.select(first.conversations)
            ..where((t) => t.id.equals(reopenedSession.sessionId)))
          .getSingle();
      expect(firstRow.novelId, isNull);
      await first.close();

      final second = AppDatabase.forTesting(NativeDatabase(file));
      final secondApi = ApiClient.forDatabase(second,
          cardArtStore: CardArtStore(temp.path));
      try {
        final reopened = await (second.select(second.conversations)
              ..where((t) => t.id.equals(reopenedSession.sessionId)))
            .getSingle();
        expect(reopened.novelId, isNull);
        expect(
            await (second.select(second.scenarios)
                  ..where((t) => t.name.equals('已有对话')))
                .get(),
            isEmpty);
        expect(await secondApi.latestGameChatForCard(reopenedCard.id),
            isNotNull);
        // 重放同一创建身份仍返回同一会话（不产生第二份）。
        final replay = await secondApi.startGameChat(
            operationId: 'reopen',
            cardId: reopenedCard.id,
            opening: GameChatOpening.firstMes('重启后仍在'));
        expect(replay.sessionId, reopenedSession.sessionId);
        expect(replay.reused, isTrue);
        expect(await second.select(second.conversations).get(), hasLength(1));
        // 创建指纹随物理库保留：重启后同身份异内容仍显式拒绝。
        await expectLater(
          secondApi.startGameChat(
              operationId: 'reopen',
              cardId: reopenedCard.id,
              opening: GameChatOpening.firstMes('换过的开场')),
          throwsA(isA<StateError>()),
        );
      } finally {
        await second.close();
      }
    });

    test('ensureDefaultNovel 只在显式调用时收编，且不批量改写已有归属', () async {
      final card = await newCard('辛');
      final game = await api.startGameChat(
          operationId: 'orphan', cardId: card.id, opening: GameChatOpening.none);
      final novelId = await api.createNovel(name: '旧作品', data: const {'version': 2});
      final bound = await api.createSession(
          mode: 'single', memberIds: [card.id], novelId: novelId, name: '旧会话');

      await api.ensureDefaultNovel();
      final defaultNovel = await (db.select(db.scenarios)
            ..where((t) => t.name.equals('已有对话')))
          .getSingle();
      Future<String?> novelOf(String sid) async =>
          (await (db.select(db.conversations)..where((t) => t.id.equals(sid)))
                  .getSingle())
              .novelId;
      // 显式迁移入口按既有语义收编——这是它被调用时的效果；
      // 普通浏览路径已不再调用（见上个用例与 HomeScreen 回归）。
      expect(await novelOf(game.sessionId), defaultNovel.id);
      // 已有归属不受影响。
      expect(await novelOf(bound.id), novelId);
    });

    test('旧作品 / 旧单聊 / 旧群聊数据在批次2路径下不被改写', () async {
      final novelId = await api.createNovel(name: '剧场', data: const {'version': 2});
      final cardA = await importCard(cardJson('壬', first: 'a'),
          fileName: 'ren.json',
          operationId: 'ren-op',
          novelId: novelId);
      final cardB = await importCard(cardJson('癸', first: 'b'),
          fileName: 'gui.json',
          operationId: 'gui-op',
          novelId: novelId);
      final single = await api.createSession(
          mode: 'single',
          memberIds: [cardA.id],
          novelId: novelId,
          name: '旧单聊');
      await db.into(db.messages).insert(MessagesCompanion.insert(
            id: 'm1',
            sessionId: single.id,
            role: 'user',
            content: const Value('旧消息'),
          ));
      final group = await api.createSession(
          mode: 'group',
          memberIds: [cardA.id, cardB.id],
          novelId: novelId,
          name: '旧群聊');
      await db.into(db.messages).insert(MessagesCompanion.insert(
            id: 'm2',
            sessionId: group.id,
            role: 'assistant',
            characterId: Value(cardB.id),
            content: const Value('群消息'),
          ));

      final beforeNovels = await api.listNovels();
      final beforeSessions = await api.listSessions();
      final listed = await api.listGameSessions();
      expect(listed, hasLength(2));
      final singleSummary =
          listed.firstWhere((s) => s.id == single.id);
      expect(singleSummary.sourceNovelId, novelId);
      expect(singleSummary.sourceNovelName, '剧场');
      expect(singleSummary.lastMessage, '旧消息');
      expect(singleSummary.memberSummary, '壬');
      final groupSummary = listed.firstWhere((s) => s.id == group.id);
      expect(groupSummary.memberSummary, '壬、癸');
      final afterNovels = await api.listNovels();
      final afterSessions = await api.listSessions();
      expect(afterNovels, beforeNovels);
      expect(afterSessions, beforeSessions);

      final novel = await api.listNovelSessions(novelId);
      expect(novel.map((c) => c.id).toSet(), {single.id, group.id});
    });
  });

  group('对话列表预览的有效版本、故事线与同秒顺序', () {
    test('有 group 只预览选中版；variant 旁路与其他故事线不进入预览', () async {
      final card = await newCard('子');
      final started = await api.startGameChat(
          operationId: 'preview', cardId: card.id, opening: GameChatOpening.none);
      final sid = started.sessionId;
      await db.into(db.messages).insert(MessagesCompanion.insert(
            id: 'v1',
            sessionId: sid,
            role: 'assistant',
            characterId: Value(card.id),
            content: const Value('未选旧版'),
            groupId: const Value('g1'),
            version: const Value(0),
            isSelected: const Value(false),
          ));
      await db.into(db.messages).insert(MessagesCompanion.insert(
            id: 'v2',
            sessionId: sid,
            role: 'assistant',
            characterId: Value(card.id),
            content: const Value('选中版本'),
            groupId: const Value('g1'),
            version: const Value(1),
          ));
      await db.into(db.messages).insert(MessagesCompanion.insert(
            id: 'bypass',
            sessionId: sid,
            role: 'assistant',
            content: const Value('旁路检定'),
            variant: const Value('dice_check'),
          ));
      await db.into(db.messages).insert(MessagesCompanion.insert(
            id: 'otherline',
            sessionId: sid,
            role: 'assistant',
            content: const Value('另一条线'),
            storyLineId: const Value('alt'),
          ));
      await (db.update(db.conversations)
            ..where((t) => t.id.equals(sid)))
          .write(ConversationsCompanion(
        storyLines: Value(jsonEncode({
          'current_id': 'main',
          'lines': [
            {'id': 'main', 'name': '主线', 'created_at': ''},
            {'id': 'alt', 'name': '支线', 'created_at': ''},
          ],
        })),
      ));

      final summary =
          (await api.listGameSessions()).firstWhere((s) => s.id == sid);
      expect(summary.lastMessage, '选中版本');

      // 切换活跃线到 alt 后，预览跟随 alt；主线内容不再参与预览。
      await (db.update(db.conversations)..where((t) => t.id.equals(sid)))
          .write(ConversationsCompanion(
        storyLines: Value(jsonEncode({
          'current_id': 'alt',
          'lines': [
            {'id': 'main', 'name': '主线', 'created_at': ''},
            {'id': 'alt', 'name': '支线', 'created_at': ''},
          ],
        })),
      ));
      final switched =
          (await api.listGameSessions()).firstWhere((s) => s.id == sid);
      expect(switched.lastMessage, '另一条线');
      expect(switched.lastMessage, isNot('旁路检定'));
    });

    test('同秒排序沿用插入顺序（rowid），不用随机 ID 词典序', () async {
      final card = await newCard('丑');
      final a = await api.startGameChat(
          operationId: 'same-sec-a', cardId: card.id, opening: GameChatOpening.none);
      final b = await api.startGameChat(
          operationId: 'same-sec-b', cardId: card.id, opening: GameChatOpening.none);
      final stamp = DateTime.now();
      // 反词典序 ID + 同秒：rowid 插入序（后插者更新）必须胜出。
      await db.into(db.messages).insert(MessagesCompanion.insert(
            id: 'zzzz-last',
            sessionId: a.sessionId,
            role: 'user',
            content: const Value('第一条'),
            createdAt: Value(stamp),
          ));
      await db.into(db.messages).insert(MessagesCompanion.insert(
            id: 'aaaa-later',
            sessionId: a.sessionId,
            role: 'assistant',
            characterId: Value(card.id),
            content: const Value('第二条'),
            createdAt: Value(stamp),
          ));
      final summary =
          (await api.listGameSessions()).firstWhere((s) => s.id == a.sessionId);
      expect(summary.lastMessage, '第二条');
      // 空会话按创建时间次之，不压过有历史会话。
      final ordered = await api.listGameSessions();
      expect(ordered.first.id, a.sessionId);
      expect(ordered.map((s) => s.id).contains(b.sessionId), isTrue);
    });
  });

  group('直开单聊恢复', () {
    test('点击角色恢复最近单聊；新对话创建独立会话', () async {
      final card = await newCard('寅');
      expect(await api.latestGameChatForCard(card.id), isNull);
      final first = await api.startGameChat(
          operationId: 'first-chat',
          cardId: card.id,
          opening: GameChatOpening.none);
      await db.into(db.messages).insert(MessagesCompanion.insert(
            id: 'm3',
            sessionId: first.sessionId,
            role: 'user',
            content: const Value('你好'),
            createdAt: Value(DateTime.now().add(const Duration(minutes: 5))),
          ));
      final resume = await api.latestGameChatForCard(card.id);
      expect(resume!.id, first.sessionId);

      final second = await api.startGameChat(
          operationId: 'second-chat',
          cardId: card.id,
          opening: GameChatOpening.none);
      expect(second.sessionId, isNot(first.sessionId));
      // 有历史的会话优先于无消息的新空白会话（“继续最近单聊”语义）。
      final latest = await api.latestGameChatForCard(card.id);
      expect(latest!.id, first.sessionId);
      expect(latest.hasHistory, isTrue);
      expect(await api.gameChatsForCard(card.id), hasLength(2));
      // 原会话完整保留。
      expect(
          (await (db.select(db.messages)
                    ..where((t) => t.sessionId.equals(first.sessionId)))
                  .get())
              .single
              .content,
          '你好');
    });
  });
}
