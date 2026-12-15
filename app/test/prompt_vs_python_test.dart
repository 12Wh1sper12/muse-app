// prompt.dart 对照测试：渲染 + Registry + AuthorsNote + buildMessages。
//
// 基准由 Python backend/app/prompt.py 实测生成（2026-08-03），存于
// test/fixtures/prompt_baseline.json。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/core/llm/llm.dart';
import 'package:muse_app/core/prompt.dart';

Map<String, dynamic> _load() =>
    jsonDecode(File('test/fixtures/prompt_baseline.json').readAsStringSync())
        as Map<String, dynamic>;

void main() {
  final baseline = _load();

  group('renderStoryString', () {
    // 与酒馆一致：卡片的系统提示放在最前，不再顶掉描述、性格、场景
    // （旧基准 story_system 只有系统提示，已不适用）。
    test('有 system_prompt 放在最前，描述/性格/场景照常，再追加 persona', () {
      final card = {
        'name': '艾拉',
        'description': '森林女巫',
        'personality': '冷静',
        'scenario': '黑森林',
        'system_prompt': '你是艾拉，女巫',
      };
      expect(
        renderStoryString(card, persona: '用户是旅人', charName: '艾拉'),
        '你是艾拉，女巫\n\n'
        '${baseline['story_assembled']}\n\n'
        '用户是旅人',
      );
    });

    test('无 system_prompt 组装 description/personality/scenario', () {
      final card = {
        'name': '艾拉',
        'description': '森林女巫',
        'personality': '冷静',
        'scenario': '黑森林',
      };
      expect(
        renderStoryString(card, charName: '艾拉'),
        baseline['story_assembled'],
      );
    });

    test('剧场模式 A1：private 注入隔离段（仅本人可见框架）', () {
      final card = {
        'name': '艾拉',
        'description': '森林女巫',
        'private': '真实身份是森林的守护者',
      };
      final story = renderStoryString(card, charName: '艾拉');
      expect(story, contains('[Private Card · 仅 艾拉 本人可见]'));
      expect(story, contains('真实身份是森林的守护者'));
      expect(story, contains('绝不在言行中直接复述'));
    });

    test('剧场模式 A1：无 private 不产生私密段（缺省键不产生）', () {
      final card = {'name': '艾拉', 'description': '森林女巫'};
      expect(renderStoryString(card, charName: '艾拉'),
          isNot(contains('Private Card')));
    });
  });

  group('buildMessages', () {
    test('基础：system + 历史 + 世界书', () {
      final card = {
        'name': '艾拉',
        'description': '森林女巫',
        'personality': '冷静',
        'scenario': '黑森林',
        'system_prompt': '你是艾拉，女巫',
      };
      final hist = [
        {'role': 'user', 'content': '你好'},
        {'role': 'assistant', 'content': '你好啊'},
      ];
      final wb = [
        {'content': '城堡设定'},
        {'content': ''}, // 空内容应被过滤
      ];
      final r = buildMessages(card, wb, hist,
          maxContextTokens: 8192, maxResponseTokens: 800);
      // 旧基准 basic 只有系统提示；现在描述、性格、场景跟在后面。
      final expected = (baseline['basic'] as List)
          .map((m) => Map<String, dynamic>.from(m as Map))
          .toList();
      expected[0]['content'] = (expected[0]['content'] as String).replaceFirst(
          '你是艾拉，女巫\n\n',
          '你是艾拉，女巫\n\n'
              '${renderStoryString({...card}..remove('system_prompt'), charName: '艾拉')}\n\n');
      expect(r, expected);
    });

    test('registry relative 多片段合并为一个 system 消息', () {
      final reg = PromptRegistry();
      reg.set('session_worldbook', '[Session World Info]\n会话设定', order: 75);
      reg.set('worldbook', '[World Info]\n城堡设定', order: 80);
      reg.set('summary_memory', '[Memory]\n摘要', order: 60);
      reg.set('vector_memories', '[Long-term Memory]\n记忆', order: 70);
      reg.set('global_memories', '[Global Memory]\n角色记忆', order: 72);
      final hist = [
        {'role': 'user', 'content': '你好'},
        {'role': 'assistant', 'content': '你好啊'},
      ];
      final r = buildMessages({'name': '卡'}, [], hist, registry: reg);
      // 与 Python 一致：合并成 1 个 system 消息（不逐条拆开）
      expect(r, baseline['registry_relative']);
    });

    test('in_chat + 多 AuthorsNote（角色级 + 导演级）按深度插入', () {
      final reg = PromptRegistry();
      reg.set('dir', '导演指令', position: 'in_chat', depth: 1, order: 100);
      final hist4 = [
        {'role': 'user', 'content': 'u1'},
        {'role': 'assistant', 'content': 'a1'},
        {'role': 'user', 'content': 'u2'},
      ];
      const an = AuthorsNote(content: '角色note', interval: 2, depth: 1);
      const an2 = AuthorsNote(content: '导演note', interval: 2, depth: 2);
      final r = buildMessages({'name': '卡'}, [], hist4,
          registry: reg, authorsNote: an, authorsNotes: [an2]);
      // Author's Notes carry the provider marker; the Python baseline has none.
      expect(
          r
              .where((m) => m[chatAnchoredKey] == true)
              .map((m) => m['content']),
          ['导演note', '角色note']);
      expect(r.map(withoutChatAnchor).toList(), baseline['inchat_notes']);
    });
  });

  group('AuthorsNote.shouldInject', () {
    test('边界与 Python 一致', () {
      const note = AuthorsNote(content: 'x', interval: 2);
      expect(note.shouldInject(0), baseline['inject']['count0']);
      expect(note.shouldInject(2), baseline['inject']['count2']);
      expect(note.shouldInject(3), baseline['inject']['count3']);

      const empty = AuthorsNote(content: '', interval: 2);
      expect(empty.shouldInject(2), baseline['inject']['empty_content']);

      const disabled = AuthorsNote(content: 'x', interval: 2, enabled: false);
      expect(disabled.shouldInject(2), baseline['inject']['disabled']);

      const zeroInterval = AuthorsNote(content: 'x', interval: 0);
      expect(
          zeroInterval.shouldInject(2), baseline['inject']['zero_interval']);
    });
  });

  group('PromptRegistry 排序', () {
    test('relative 按 order 升序', () {
      final reg = PromptRegistry();
      reg.set('a', 'A', order: 80);
      reg.set('b', 'B', order: 60);
      reg.set('c', 'C', order: 100);
      final segs = reg.collectRelative();
      expect(segs.map((s) => s.content).toList(), ['B', 'A', 'C']);
    });

    test('disabled 和空内容被过滤', () {
      final reg = PromptRegistry();
      reg.set('a', 'A', order: 10);
      reg.set('b', 'B', order: 20, position: 'in_chat');
      final segs = reg.collectRelative();
      expect(segs.length, 1);
      expect(segs.first.content, 'A');
    });
  });
}
