// 剧场模式阶段 3（C11/C12/C13）纯函数测试：
// - C11 旧史回响检索：归一化 / 2-gram 覆盖度 / 类型加权 / 尾窗跳过 / 预算裁剪 / 定位符
// - C12 导演梗概检查点：触发判断 / 规则兜底 / 注入截断 / 水位夹紧
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/core/chat/director.dart';
import 'package:muse_app/core/chat/director_memory.dart';
import 'package:muse_app/core/chat/game_engine_structure.dart';
import 'package:muse_app/core/chat/history_search.dart';

List<Map<String, dynamic>> _msgs(List<(String role, String content)> items) => [
      for (final (i, (role, content)) in items.indexed)
        {
          'role': role,
          'content': content,
          if (role != 'user') 'character_id': 'c$i',
        },
    ];

void main() {
  group('C11 normalizeForSearch', () {
    test('全角折叠 + 小写 + 剥标点空白（汉字保留）', () {
      expect(normalizeForSearch('Ｈｅｌｌｏ， 世界！'), 'hello世界');
      expect(normalizeForSearch('“引号”与——破折号'), '引号与破折号');
      expect(normalizeForSearch('ABC abc'), 'abcabc');
    });

    test('保留字母数字汉字假名谚文', () {
      expect(normalizeForSearch('カグヤ'), 'カグヤ');
      expect(normalizeForSearch('테스트123'), '테스트123');
    });
  });

  group('C11 searchHistory', () {
    test('命中尾窗之外的旧条目，定位符 = 列表下标', () {
      final msgs = _msgs([
        ('user', '我们把宝物埋在了老橡树下，约好明年再来。'),
        ('assistant', '好，一言为定。'),
        ...List.generate(10, (i) => ('assistant', '填充消息$i')),
        ('user', '老橡树下的约定你还记得吗'), // 尾窗内（tailWindow=6）
      ]);
      final hits = searchHistory(msgs, '老橡树下的约定',
          opts: const HistorySearchOpts());
      expect(hits, isNotEmpty);
      expect(hits.first.index, lessThan(msgs.length - 6));
      final echo = formatHistoryEcho(hits);
      expect(echo, contains('[来源: 公开流 #0'));
      expect(echo, contains('埋在了老橡树下'));
      expect(echo, contains('不是当前场面正在发生的'));
    });

    test('尾窗内的条目不参与检索（不重复注入）', () {
      final msgs = _msgs([
        ...List.generate(10, (i) => ('assistant', '旧事$i')),
        ('user', '宝物埋在老橡树下'), // 尾窗内
        ('assistant', '嗯'),
        ('user', '老橡树下有什么'),
      ]);
      final hits = searchHistory(msgs, '老橡树下', opts: const HistorySearchOpts());
      for (final h in hits) {
        expect(h.index, lessThan(msgs.length - 3)); // tailWindow=6 之外
      }
    });

    test('退化查询（归一化后不足 2 字）返回空', () {
      final msgs = _msgs([('user', '是啊')]);
      expect(searchHistory(msgs, '。'), isEmpty);
      expect(searchHistory(msgs, ''), isEmpty);
    });

    test('类型加权：玩家输入（user×5）优先于角色言行（×4）', () {
      final msgs = _msgs([
        ('user', '我在酒馆立下了必胜的誓言'),
        ('assistant', '酒馆里大家都在谈论誓言的事'),
        ...List.generate(8, (i) => ('assistant', '填充$i')),
        ('user', '誓言的内容你还记得吗'),
      ]);
      final hits = searchHistory(msgs, '酒馆的誓言', opts: const HistorySearchOpts());
      expect(hits.first.role, 'user');
    });

    test('预算裁剪：超出 budgetChars 的候选被截断', () {
      final msgs = _msgs([
        for (var i = 0; i < 10; i++)
          ('assistant', '共同关键词点${'长' * 200}内容$i'),
        ('user', '共同关键词'),
      ]);
      final hits = searchHistory(msgs, '共同关键词点',
          opts: const HistorySearchOpts(budgetChars: 400));
      expect(hits.length, lessThan(10));
      var total = 0;
      for (final h in hits) {
        total += h.content.length + 16;
      }
      expect(total, lessThanOrEqualTo(400));
    });

    test('同分新的优先（排序稳定）', () {
      final msgs = _msgs([
        ('assistant', '我们把宝物藏在山洞里'),
        ('assistant', '另一伙人也把宝物藏在山洞'),
        ...List.generate(8, (i) => ('assistant', '填充$i')),
        ('user', '宝物藏在山洞里吗'),
      ]);
      final hits = searchHistory(msgs, '宝物藏在山洞',
          opts: const HistorySearchOpts());
      expect(hits.length, greaterThanOrEqualTo(2));
      // 覆盖度相同 → 新条目（下标大）排前
      expect(hits[0].score, greaterThanOrEqualTo(hits[1].score));
      expect(hits[0].index, greaterThan(hits[1].index));
    });

    test('perEntryChars 单条摘录截断', () {
      final msgs = _msgs([
        ('assistant', '重${'点' * 200}关键词'),
        ...List.generate(8, (i) => ('assistant', '填充$i')),
        ('user', '关键词'),
      ]);
      final hits = searchHistory(msgs, '重点关键词',
          opts: const HistorySearchOpts(perEntryChars: 50));
      expect(hits.first.content.length, lessThanOrEqualTo(51)); // 50 + '…'
      expect(hits.first.content.endsWith('…'), isTrue);
    });
  });

  group('C12 导演梗概检查点', () {
    test('触发判断：新增条数 ≥ 阈值才压缩', () {
      const config = DirectorConfig(enabled: true, directorMemoryWatermark: 0);
      expect(
          shouldCompactDirectorMemory(config: config, messageCount: 9), isFalse);
      expect(
          shouldCompactDirectorMemory(config: config, messageCount: 10), isTrue);
      // 快照恢复后水位大于当前消息数 → 夹紧后按当前数判断
      const restored =
          DirectorConfig(enabled: true, directorMemoryWatermark: 50);
      expect(
          shouldCompactDirectorMemory(config: restored, messageCount: 12),
          isFalse); // 夹紧到 12，0 新增
    });

    test('clampWatermark 防御跨故事线快照恢复', () {
      expect(clampWatermark(50, 12), 12);
      expect(clampWatermark(5, 12), 5);
    });

    test('规则兜底：新增在前、旧梗概随后、封顶截断', () {
      final merged = buildDirectorCheckpointRuleBased(
        oldCheckpoint: '旧梗概要点',
        streamText: '新发生的事情',
      );
      expect(merged, startsWith('（新增段落）新发生的事情'));
      expect(merged, contains('（此前梗概）旧梗概要点'));

      final overflow = buildDirectorCheckpointRuleBased(
        oldCheckpoint: '旧' * 700,
        streamText: '新' * 300,
      );
      expect(overflow.length, lessThanOrEqualTo(directorMemoryMaxChars));
      expect(overflow, startsWith('（新增段落）新')); // 新增段保证留存（F3）
    });

    test('注入段：非空渲染 + 600 字截断，空串整段省略', () {
      final block = formatDirectorCheckpoint('梗概要点');
      expect(block, contains('【更早剧情梗概（旧史检查点，重建自公开剧情）】'));
      expect(block, contains('梗概要点'));
      expect(block, contains('（这是压缩摘要：细节以公开剧情流为准。）'));

      final long = formatDirectorCheckpoint('长' * 700);
      expect(long.contains('长' * 601), isFalse);

      expect(formatDirectorCheckpoint(''), '');
      expect(formatDirectorCheckpoint('  '), '');
    });

    test('压缩 prompt 文案形状（既有梗概有/无两态）', () {
      final withOld = buildDirectorCheckpointPrompt(
          oldCheckpoint: '旧梗概', streamText: '新剧情');
      expect(withOld, contains('【公开剧情（较早段落）】'));
      expect(withOld, contains('【既有剧情梗概】\n旧梗概'));
      final withoutOld =
          buildDirectorCheckpointPrompt(oldCheckpoint: '', streamText: '新剧情');
      expect(withoutOld, contains('（暂无）'));
      expect(directorCheckpointSystemPrompt, contains('剧情档案员'));
    });

    test('压缩段文本拼接：用户/角色标注', () {
      final text = directorCheckpointStreamText([
        {'role': 'user', 'content': '你好'},
        {'role': 'assistant', 'content': '你也好', 'character_id': 'c1'},
      ]);
      expect(text, '【用户】你好\n【c1】你也好');
    });
  });

  group('C12 runtime 持久化（缺省键不产生）', () {
    test('directorRuntimeJson：梗概/水位非空才落键，往返一致', () {
      final empty = directorRuntimeJson(const DirectorConfig(enabled: true));
      expect(empty.containsKey('director_memory'), isFalse);
      expect(empty.containsKey('director_memory_watermark'), isFalse);

      const filled = DirectorConfig(
        enabled: true,
        directorMemory: '梗概',
        directorMemoryWatermark: 12,
      );
      final json = directorRuntimeJson(filled);
      expect(json['director_memory'], '梗概');
      expect(json['director_memory_watermark'], 12);

      final restored = DirectorConfig.fromJson(filled.toJson());
      expect(restored.directorMemory, '梗概');
      expect(restored.directorMemoryWatermark, 12);
    });

    test('normalizeGameEngineConfig 从用户配置剥离梗概键', () {
      final cleaned = normalizeGameEngineConfig({
        'director': {
          'enabled': true,
          'director_memory': '不该在配置层',
          'director_memory_watermark': 5,
        },
      });
      final director = cleaned['director'] as Map<String, dynamic>;
      expect(director.containsKey('director_memory'), isFalse);
      expect(director.containsKey('director_memory_watermark'), isFalse);
    });

    test('parseDirectorRuntimeJson 接受梗概键的快照', () {
      final parsed = parseDirectorRuntimeJson(
          '{"plan_status":"running","director_memory":"梗概","director_memory_watermark":8}');
      expect(parsed['director_memory'], '梗概');
      expect(parsed['director_memory_watermark'], 8);
    });
  });
}
