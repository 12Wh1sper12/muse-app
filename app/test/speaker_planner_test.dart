// speaker_planner.dart 对照测试：五策略 + round_robin bug 回归。
//
// 确定性策略（manual/all/round_robin）基准由 Python _plan_speakers 实测
// 生成（2026-08-03）；natural/pooled 含随机，验证行为合法而非逐值。
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/core/chat/speaker_planner.dart';

void main() {
  const members = ['A', 'B', 'C'];

  group('确定性策略（与 Python 一致）', () {
    test('manual：override 优先，否则第一个成员', () {
      expect(
        planSpeakers(strategy: 'manual', members: members, speakerOverride: 'B')
            .speakers,
        ['B'],
      );
      expect(
        planSpeakers(strategy: 'manual', members: members).speakers,
        ['A'],
      );
    });

    test('all：全部成员', () {
      expect(
        planSpeakers(strategy: 'all', members: members).speakers,
        ['A', 'B', 'C'],
      );
    });

    test('round_robin 单步：start=0 → A, newRot=1', () {
      final r = planSpeakers(
          strategy: 'round_robin', members: members, rotationIndex: 0);
      expect(r.speakers, ['A']);
      expect(r.newRotationIndex, 1);
    });

    test('round_robin 单步：start=1 → B, newRot=2', () {
      final r = planSpeakers(
          strategy: 'round_robin', members: members, rotationIndex: 1);
      expect(r.speakers, ['B']);
      expect(r.newRotationIndex, 2);
    });

    test('round_robin auto_continue：一口气走完整轮 + 起点前进 1（bug 回归）', () {
      final r = planSpeakers(
          strategy: 'round_robin',
          members: members,
          rotationIndex: 0,
          autoContinue: true);
      expect(r.speakers, ['A', 'B', 'C']);
      expect(r.newRotationIndex, 1); // 修复前恒为 0，永远不前进
    });

    test('空成员返回空', () {
      final r = planSpeakers(strategy: 'manual', members: []);
      expect(r.speakers, isEmpty);
      expect(r.newRotationIndex, 0);
    });
  });

  group('natural（行为验证）', () {
    test('名字提及优先', () {
      final cards = {
        'A': {'name': '艾拉'},
        'B': {'name': '库恩'},
      };
      final r = planSpeakers(
          strategy: 'natural',
          members: ['A', 'B'],
          userContent: '库恩你在哪',
          cards: cards);
      expect(r.speakers, ['B']);
    });

    test('禁止上一位连续发言', () {
      final cards = {
        'A': {'name': '艾拉', 'talkativeness': 1.0},
        'B': {'name': '库恩', 'talkativeness': 1.0},
      };
      // 上一位是 A，talkativeness 全 1.0，应选 B
      final r = planSpeakers(
          strategy: 'natural',
          members: ['A', 'B'],
          lastSpeaker: 'A',
          cards: cards,
          random: Random(1));
      expect(r.speakers, isNot(contains('A')));
    });
  });

  group('pooled（行为验证）', () {
    test('未发言者优先', () {
      final r = planSpeakers(
          strategy: 'pooled',
          members: members,
          spokenSinceUser: {'A', 'B'},
          random: Random(1));
      expect(r.speakers, ['C']);
    });

    test('全部发言过则排除上一位后随机', () {
      final r = planSpeakers(
          strategy: 'pooled',
          members: members,
          spokenSinceUser: {'A', 'B', 'C'},
          lastSpeaker: 'A',
          random: Random(1));
      expect(r.speakers.length, 1);
      expect(r.speakers.single, isNot('A'));
    });
  });
}
