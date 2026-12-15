// 作品类型（schema v31）：副本 / 书 的建立、过滤、从角色库复制成员、
// 对话列表，以及 kind 在备份导出 / 导入 / 校验中的往返。
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/db/app_database.dart';

import 'support/pre_v29_fixture.dart' show removeV31SnapshotFields;

void main() {
  late AppDatabase db;
  late ApiClient api;
  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    api = ApiClient.forDatabase(db);
  });
  tearDown(() => db.close());

  Future<String> libraryCard(String name) async =>
      (await api.createCard({'name': name, 'first_mes': '“$name 在。”'}))['id']
          as String;

  Future<int> count(String table) async => (await db
          .customSelect('SELECT COUNT(*) AS c FROM $table')
          .getSingle())
      .read<int>('c');

  group('作品类型', () {
    test('默认建书；副本和书分别可筛选，getNovel 带 kind', () async {
      final book = await api.createNovel(name: '长夜', data: {});
      final game = await api.createNovel(
          name: '港口', data: {}, kind: NovelKind.game);

      expect((await api.getNovel(book))!['kind'], 'book');
      expect((await api.getNovel(game))!['kind'], 'game');
      expect((await api.listNovelSummaries()).map((n) => n.id),
          unorderedEquals([book, game]));
      expect(
          (await api.listNovelSummaries(kind: NovelKind.game))
              .map((n) => (n.id, n.kind)),
          [(game, NovelKind.game)]);
      expect(
          (await api.listNovelSummaries(kind: NovelKind.book))
              .map((n) => (n.id, n.kind)),
          [(book, NovelKind.book)]);
    });

    test('NovelKind.parse 只接受 game / book', () {
      expect(NovelKind.parse('game'), NovelKind.game);
      expect(NovelKind.parse('book'), NovelKind.book);
      for (final bad in [null, '', 'Game', 'scenario', 1]) {
        expect(() => NovelKind.parse(bad), throwsFormatException);
      }
    });
  });

  group('从角色库建立作品', () {
    test('按所选顺序复制当前修订；之后改角色库不影响作品内副本', () async {
      final a = await libraryCard('林灯'), b = await libraryCard('沈岸');
      final created = await api.createNovelFromLibrary(
          kind: NovelKind.game, name: '  雾港  ', sourceCardIds: [b, a]);

      final novel = (await api.getNovel(created.novelId))!;
      expect(novel['name'], '雾港');
      expect(novel['kind'], 'game');
      expect((novel['data'] as Map).containsKey('mode'), isFalse);

      final members = {
        for (final m in await api.listNovelMembers(created.novelId)) m.id: m
      };
      expect(members.keys, unorderedEquals(created.memberIds));
      expect(created.memberIds.map((id) => members[id]!.name), ['沈岸', '林灯']);
      expect(created.memberIds.map((id) => members[id]!.sourceCardId), [b, a]);
      expect(members.values.every((m) => m.copiedFromLibrary), isTrue);
      expect(created.memberIds.toSet().intersection({a, b}), isEmpty);
      final library = {
        for (final row in await api.globalWritingSources())
          row['id'] as String: row['revision_id'] as String,
      };
      expect(created.memberIds.map((id) => members[id]!.sourceRevisionId),
          [library[b], library[a]]);

      final source = await api.getCard(a);
      await api.updateCard(a, {...source, 'name': '林灯（改）'});
      expect((await api.listNovelMembers(created.novelId)).map((m) => m.name),
          unorderedEquals(['沈岸', '林灯']));
      expect((await api.getCard(a))['name'], '林灯（改）');
    });

    test('参数不合法时什么都不写', () async {
      final a = await libraryCard('林灯');
      for (final attempt in <Future<Object?> Function()>[
        () => api.createNovelFromLibrary(
            kind: NovelKind.book, name: '  ', sourceCardIds: [a]),
        () => api.createNovelFromLibrary(
            kind: NovelKind.book, name: '书', sourceCardIds: const []),
        () => api.createNovelFromLibrary(
            kind: NovelKind.book, name: '书', sourceCardIds: [a, a]),
      ]) {
        await expectLater(attempt(), throwsFormatException);
      }
      expect(await count('scenarios'), 0);
    });

    test('任何一张卡不可用时整体回滚', () async {
      final a = await libraryCard('林灯');
      final holder = await api.createNovel(name: '别处', data: {});
      final private =
          (await api.createCard({'name': '私有'}, novelId: holder))['id']
              as String;
      final cardsBefore = await count('character_cards');

      for (final bad in ['missing', private]) {
        await expectLater(
            api.createNovelFromLibrary(
                kind: NovelKind.game, name: '副本', sourceCardIds: [a, bad]),
            throwsStateError);
      }
      expect((await api.listNovelSummaries()).map((n) => n.id), [holder]);
      expect(await count('character_cards'), cardsBefore);
      expect(await count('writing_card_sources'), 0);
    });
  });

  group('作品下的对话', () {
    test('单人建单聊、多人建群聊；只列本作品的对话', () async {
      final a = await libraryCard('林灯'), b = await libraryCard('沈岸');
      final duo = await api.createNovelFromLibrary(
          kind: NovelKind.game, name: '雾港', sourceCardIds: [a, b]);
      final solo = await api.createNovelFromLibrary(
          kind: NovelKind.book, name: '长夜', sourceCardIds: [a]);

      final group = await api.createSessionFromNovel(duo.novelId,
          name: '第一条故事线');
      final single = await api.createSessionFromNovel(duo.novelId,
          memberIds: [duo.memberIds.first], name: '支线');
      final other = await api.createSessionFromNovel(solo.novelId);

      final duoSessions = await api.listNovelConversations(duo.novelId);
      expect(duoSessions.map((s) => s.id),
          unorderedEquals([group.sessionId, single.sessionId]));
      expect(
          {for (final s in duoSessions) s.id: s.mode},
          {group.sessionId: 'group', single.sessionId: 'single'});
      expect(duoSessions.every((s) => s.sourceNovelId == duo.novelId), isTrue);
      expect((await api.listNovelConversations(solo.novelId)).map((s) => s.id),
          [other.sessionId]);
      final soloSession =
          (await api.listNovelConversations(solo.novelId)).single;
      expect(soloSession.memberIds, solo.memberIds);
      expect(soloSession.mode, 'single');
      expect(group.memberIds, duo.memberIds);
      await expectLater(
          api.listNovelConversations('missing'), throwsA(anything));
    });
  });

  group('备份', () {
    Future<Map<String, dynamic>> exportWithBothKinds() async {
      await api.createNovel(name: '港口', data: {}, kind: NovelKind.game);
      await api.createNovel(name: '长夜', data: {});
      return jsonDecode(await api.exportAll()) as Map<String, dynamic>;
    }

    Future<Map<String, String>> kindsIn(AppDatabase target) async => {
          for (final row in await target.select(target.scenarios).get())
            row.name: row.kind,
        };

    test('v31 备份往返保留 kind', () async {
      final raw = await exportWithBothKinds();
      expect(raw['formatVersion'], 7);
      expect(raw['physicalSchemaVersion'], 31);
      expect(raw['v31PhysicalContract'], 1);
      expect((raw['scenarios'] as List).map((r) => (r as Map)['kind']),
          unorderedEquals(['game', 'book']));

      final target = AppDatabase.forValidation();
      addTearDown(target.close);
      await ApiClient.forDatabase(target).importAll(jsonEncode(raw));
      expect(await kindsIn(target), {'港口': 'game', '长夜': 'book'});
    });

    test('v30 备份没有 kind，恢复为书', () async {
      final raw = await exportWithBothKinds();
      removeV31SnapshotFields(raw);
      raw.addAll({
        'formatVersion': 6,
        'physicalSchemaVersion': 30,
        'v30PhysicalContract': 1,
      });

      final target = AppDatabase.forValidation();
      addTearDown(target.close);
      await ApiClient.forDatabase(target).importAll(jsonEncode(raw));
      expect(await kindsIn(target), {'港口': 'book', '长夜': 'book'});
    });

    test('kind 的声明与版本不符时拒绝导入', () async {
      final raw = await exportWithBothKinds();
      Map<String, dynamic> copy() =>
          jsonDecode(jsonEncode(raw)) as Map<String, dynamic>;
      Map firstNovel(Map<String, dynamic> snapshot) =>
          (snapshot['scenarios'] as List).first as Map;

      final missing = copy();
      firstNovel(missing).remove('kind');
      final invalid = copy();
      firstNovel(invalid)['kind'] = 'scenario';
      final nulled = copy();
      firstNovel(nulled)['kind'] = null;
      final v30WithKind = copy()
        ..remove('v31PhysicalContract')
        ..addAll({
          'formatVersion': 6,
          'physicalSchemaVersion': 30,
          'v30PhysicalContract': 1,
        });
      final v30WithContract = copy();
      removeV31SnapshotFields(v30WithContract);
      v30WithContract.addAll({
        'formatVersion': 6,
        'physicalSchemaVersion': 30,
        'v30PhysicalContract': 1,
        'v31PhysicalContract': 1,
      });

      final target = AppDatabase.forValidation();
      addTearDown(target.close);
      final targetApi = ApiClient.forDatabase(target);
      for (final bad in [
        missing,
        invalid,
        nulled,
        v30WithKind,
        v30WithContract
      ]) {
        await expectLater(
            targetApi.importAll(jsonEncode(bad)), throwsFormatException);
      }
      expect(await target.select(target.scenarios).get(), isEmpty);
    });
  });
}
