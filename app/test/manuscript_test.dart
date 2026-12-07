// 手稿章节（写作面 W1/W2/W3）测试：
//   - groupChaptersByVolume 纯函数分组
//   - 章节 CRUD + 排序 + 乐观锁冲突 + 换卷
//   - creatorBrief 读写不触碰 data 其他键
import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/api.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/core/manuscript.dart';

void main() {
  group('groupChaptersByVolume 纯函数', () {
    String vol(Map<String, dynamic> c) => c['volume'] as String;

    test('空输入返回空列表', () {
      expect(groupChaptersByVolume(<Map<String, dynamic>>[], vol), isEmpty);
    });

    test('按首次出现分组，未分卷（空串）天然排最前', () {
      final chapters = [
        {'id': 'a', 'volume': ''},
        {'id': 'b', 'volume': '第二卷'},
        {'id': 'c', 'volume': ''},
        {'id': 'd', 'volume': '第一卷'},
        {'id': 'e', 'volume': '第二卷'},
      ];
      final groups = groupChaptersByVolume(chapters, vol);
      expect(groups.map((g) => g.volume), ['', '第二卷', '第一卷']);
      expect(groups[0].chapters.map((c) => c['id']), ['a', 'c']);
      expect(groups[1].chapters.map((c) => c['id']), ['b', 'e']);
      expect(groups[2].chapters.map((c) => c['id']), ['d']);
    });

    test('单卷归一', () {
      final groups = groupChaptersByVolume([
        {'id': 'a', 'volume': '卷一'},
        {'id': 'b', 'volume': '卷一'},
      ], vol);
      expect(groups.length, 1);
      expect(groups[0].count, 2);
    });
  });

  group('章节 CRUD + 乐观锁', () {
    setUp(() async {
      await Engine.initForTesting();
    });

    tearDown(() async {
      Engine.reset();
    });

    test('建章追加 sort，同卷递增；listChapters 按 (volume, sort) 排序', () async {
      final api = ApiClient();
      final novelId = await api.saveScenario(
          name: '测试小说', data: {'version': 2});
      await api.createChapter(novelId: novelId, title: '序章');
      await api.createChapter(novelId: novelId, title: '第一章');
      final v2a = await api.createChapter(
          novelId: novelId, volume: '第二卷', title: '卷二·一');
      await api.createChapter(
          novelId: novelId, volume: '第二卷', title: '卷二·二');

      final list = await api.listChapters(novelId);
      expect(list.map((c) => c['title']),
          ['序章', '第一章', '卷二·一', '卷二·二']);
      expect(list[0]['sort'], 0);
      expect(list[1]['sort'], 1);
      expect(list[2]['sort'], 0);
      expect(list[3]['sort'], 1);
      expect(list[2]['id'], v2a);
      expect(list.every((c) => c['revision'] == 0), true);
      expect(list.every((c) => c['confirmed'] == false), true);
    });

    test('saveChapter 更新字段并 revision+1', () async {
      final api = ApiClient();
      final novelId = await api.saveScenario(
          name: '测试小说', data: {'version': 2});
      final cid =
          await api.createChapter(novelId: novelId, title: '初稿');

      await api.saveChapter(
          id: cid,
          expectedRevision: 0,
          title: '改后标题',
          content: '正文内容',
          summary: '章节摘要',
          confirmed: true);
      final ch = await api.getChapter(cid);
      expect(ch!['title'], '改后标题');
      expect(ch['content'], '正文内容');
      expect(ch['summary'], '章节摘要');
      expect(ch['confirmed'], true);
      expect(ch['revision'], 1);
    });

    test('乐观锁冲突：旧 revision 保存抛 ChapterConflictException', () async {
      final api = ApiClient();
      final novelId = await api.saveScenario(
          name: '测试小说', data: {'version': 2});
      final cid = await api.createChapter(novelId: novelId, title: '章');

      await api.saveChapter(
          id: cid, expectedRevision: 0, content: '第一版');
      // 模拟另一入口已保存（revision 已前进到 1），旧副本（0）再保存
      Object? caught;
      try {
        await api.saveChapter(
            id: cid, expectedRevision: 0, content: '覆盖版');
      } catch (e) {
        caught = e;
      }
      expect(caught, isA<ChapterConflictException>());
      expect((caught as ChapterConflictException).actualRevision, 1);
      // 内容未被覆盖
      final ch = await api.getChapter(cid);
      expect(ch!['content'], '第一版');
      expect(ch['revision'], 1);
    });

    test('换卷落到目标卷末尾，sort 重算', () async {
      final api = ApiClient();
      final novelId = await api.saveScenario(
          name: '测试小说', data: {'version': 2});
      await api.createChapter(
          novelId: novelId, volume: '第一卷', title: '一-1');
      final moving = await api.createChapter(
          novelId: novelId, volume: '第二卷', title: '二-1');
      await api.createChapter(
          novelId: novelId, volume: '第一卷', title: '一-2');

      // 二-1（原 sort=0）换到第一卷 → 应落到一-2 之后（sort=2）
      await api.saveChapter(
          id: moving, expectedRevision: 0, volume: '第一卷');
      final ch = await api.getChapter(moving);
      expect(ch!['volume'], '第一卷');
      expect(ch['sort'], 2);
      expect(ch['revision'], 1);
    });

    test('保存不存在的章节抛异常', () async {
      final api = ApiClient();
      expect(
        () => api.saveChapter(
            id: 'ghost', expectedRevision: 0, title: 'x'),
        throwsException,
      );
    });

    test('删除章节', () async {
      final api = ApiClient();
      final novelId = await api.saveScenario(
          name: '测试小说', data: {'version': 2});
      final cid = await api.createChapter(novelId: novelId, title: '章');
      await api.deleteChapter(cid);
      expect(await api.getChapter(cid), isNull);
      expect(await api.listChapters(novelId), isEmpty);
    });
  });

  group('creatorBrief', () {
    setUp(() async {
      await Engine.initForTesting();
    });

    tearDown(() async {
      Engine.reset();
    });

    test('读写往返，且不触碰 data 其他键', () async {
      final api = ApiClient();
      final novelId = await api.saveScenario(name: '测试小说', data: {
        'version': 2,
        'mode': 'single',
      });
      expect(await api.getCreatorBrief(novelId), '');

      await api.saveCreatorBrief(novelId, '创作宪法：第三人称限知');
      expect(await api.getCreatorBrief(novelId), '创作宪法：第三人称限知');

      final novel = await api.getNovel(novelId);
      final data = novel!['data'] as Map<String, dynamic>;
      expect(data['creatorBrief'], '创作宪法：第三人称限知');
      expect(data['version'], 2); // 原键保留
      expect(data['mode'], 'single');
    });

    test('小说不存在时保存抛异常，读取返回空串', () async {
      final api = ApiClient();
      expect(await api.getCreatorBrief('ghost'), '');
      expect(() => api.saveCreatorBrief('ghost', 'x'), throwsException);
    });
  });

  group('改稿对话 纯函数（W3）', () {
    test('buildReviseMessages 形状：system+历史+user，历史截断到 10', () {
      final history = List<Map<String, dynamic>>.generate(
          15, (i) => {'role': 'user', 'content': 'h$i'});
      final messages =
          buildReviseMessages(context: 'ctx', history: history, userMessage: '改顺一点');

      expect(messages.length, 12); // 1 system + 10 历史 + 1 user
      expect(messages.first['role'], 'system');
      expect((messages.first['content'] as String).contains(reviseSystemPrompt), true);
      expect((messages.first['content'] as String).contains('ctx'), true);
      // 截断保留最近 10 条（h5..h14）
      expect(messages[1]['content'], 'h5');
      expect(messages[10]['content'], 'h14');
      expect(messages.last, {'role': 'user', 'content': '改顺一点'});
    });

    test('buildReviseContext 含书名/创作宪法/其他章节摘要/本章正文', () {
      final ctx = buildReviseContext(
        novelName: '测试小说',
        chapterTitle: '第一章',
        chapterContent: '正文内容',
        creatorBrief: '宪法：第三人称限知',
        otherChapters: [
          {'title': '序章', 'summary': '开局相遇'},
        ],
      );

      expect(ctx, contains('《测试小说》'));
      expect(ctx, contains('宪法：第三人称限知'));
      expect(ctx, contains('序章：开局相遇'));
      expect(ctx, contains('《第一章》当前正文'));
      expect(ctx, contains('正文内容'));
    });

    test('buildReviseContext 缺省值：无宪法给提示，无其他章节给（无）', () {
      final ctx = buildReviseContext(chapterTitle: '章', chapterContent: 'x');
      expect(ctx, contains('（未填写'));
      expect(ctx, contains('（无）'));
      expect(ctx, contains('（未命名）'));
    });

    test('parseReviseReply 标准 JSON：reply + revision', () {
      final r = parseReviseReply('{"reply":"改好了","revision":"新正文"}');
      expect(r.reply, '改好了');
      expect(r.revision, '新正文');
    });

    test('parseReviseReply 只有 reply：revision 为 null', () {
      final r = parseReviseReply('{"reply":"只是讨论"}');
      expect(r.reply, '只是讨论');
      expect(r.revision, isNull);
    });

    test('parseReviseReply reply 缺失但有 revision：给占位文案', () {
      final r = parseReviseReply('{"revision":"新正文"}');
      expect(r.reply, isNotEmpty);
      expect(r.reply, isNot(contains('{"revision"')));
      expect(r.revision, '新正文');
    });

    test('parseReviseReply 空串 revision 视为不改稿', () {
      final r = parseReviseReply('{"reply":"x","revision":"   "}');
      expect(r.reply, 'x');
      expect(r.revision, isNull);
    });

    test('parseReviseReply 非 JSON 降级为纯 reply', () {
      final r = parseReviseReply('就是一段普通回复');
      expect(r.reply, '就是一段普通回复');
      expect(r.revision, isNull);
    });
  });
}
