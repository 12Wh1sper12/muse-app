// 发言人策略规划（翻译自 Python app/routers/chat.py _plan_speakers）。
//
// 纯逻辑，不依赖 DB：卡数据通过 [cards] 传入（characterId → 卡 JSON）。
// 策略：manual / all / round_robin / natural / pooled。
library;

import 'dart:math';

/// 计算本轮发言序列。
///
/// [members] 会话成员（characterId 列表）
/// [speakerOverride] manual 策略下指定发言者
/// [userContent] 用户最新消息（natural 名字提及检测用）
/// [lastSpeaker] 上一轮发言者（natural/pooled 防连续发言）
/// [cards] characterId → 卡 JSON（拿 name/talkativeness）
/// [rotationIndex] round_robin 起点
/// [autoContinue] round_robin 是否一口气走完整轮
/// [spokenSinceUser] pooled 策略：最近用户消息后已发言的成员集合
/// [hostId] 坐主持席位的成员（阶段 5）：natural 下没人被点名时主持先说，
/// 其余成员照常掷骰；manual 没有指定时默认主持
/// [random] 可注入（测试固定种子）
/// 返回 (speakers, newRotationIndex)
({List<String> speakers, int newRotationIndex}) planSpeakers({
  required String strategy,
  required List<String> members,
  String? speakerOverride,
  String userContent = '',
  String? lastSpeaker,
  Map<String, Map<String, dynamic>> cards = const {},
  int rotationIndex = 0,
  bool autoContinue = false,
  Set<String> spokenSinceUser = const {},
  String? hostId,
  Random? random,
}) {
  final rng = random ?? Random();
  final n = members.length;
  if (n == 0) return (speakers: [], newRotationIndex: rotationIndex);

  switch (strategy) {
    case 'manual':
      final host = hostId != null && members.contains(hostId) ? hostId : null;
      final sid = speakerOverride ?? host ?? members[0];
      return (speakers: [sid], newRotationIndex: rotationIndex);

    case 'all':
      return (speakers: List.of(members), newRotationIndex: rotationIndex);

    case 'round_robin':
      final start = rotationIndex;
      if (start >= n) {
        return (speakers: [members[0]], newRotationIndex: 0);
      }
      if (autoContinue) {
        final seq = members.sublist(start) + members.sublist(0, start);
        return (speakers: seq, newRotationIndex: (start + 1) % n);
      }
      return (speakers: [members[start]], newRotationIndex: (start + 1) % n);

    case 'natural':
      // 1) 名字提及检测
      final mentioned = <String>[];
      for (final mid in members) {
        final name = (cards[mid]?['name']?.toString() ?? '').toLowerCase();
        if (name.isNotEmpty && userContent.toLowerCase().contains(name)) {
          mentioned.add(mid);
        }
      }
      if (mentioned.isNotEmpty) {
        return (speakers: mentioned, newRotationIndex: rotationIndex);
      }

      // 1b) 主持：没人被点名时主持先说（旁白、环境、配角），其余成员掷骰
      // 决定要不要接话；不兜底，主持已经开口。
      if (hostId != null && members.contains(hostId)) {
        final others = members
            .where((m) => m != hostId && m != lastSpeaker)
            .toList()
          ..shuffle(rng);
        return (
          speakers: [
            hostId,
            for (final mid in others)
              if (rng.nextDouble() < _talkativenessOf(cards[mid])) mid,
          ],
          newRotationIndex: rotationIndex
        );
      }

      // 2) 禁止上一个发言者连续发言
      var candidates = members.where((m) => m != lastSpeaker).toList();
      if (candidates.isEmpty) candidates = List.of(members);

      // 3) talkativeness 掷骰
      final shuffled = List.of(candidates)..shuffle(rng);
      final activated = <String>[];
      for (final mid in shuffled) {
        final talk = _talkativenessOf(cards[mid]);
        if (rng.nextDouble() < talk) activated.add(mid);
      }

      // 4) 兜底：从 talkativeness > 0 的角色中随机选
      if (activated.isEmpty) {
        final chatty = candidates
            .where((m) => _talkativenessOf(cards[m]) > 0)
            .toList();
        final pool = chatty.isNotEmpty ? chatty : candidates;
        activated.add(pool[rng.nextInt(pool.length)]);
      }
      return (speakers: activated, newRotationIndex: rotationIndex);

    case 'pooled':
      // 公平策略：最近用户消息后未发言者优先
      final unspoken =
          members.where((m) => !spokenSinceUser.contains(m)).toList();
      if (unspoken.isNotEmpty) {
        return (
          speakers: [unspoken[rng.nextInt(unspoken.length)]],
          newRotationIndex: rotationIndex
        );
      }
      final pool = members.where((m) => m != lastSpeaker).toList();
      final pickPool = pool.isNotEmpty ? pool : members;
      return (
        speakers: [pickPool[rng.nextInt(pickPool.length)]],
        newRotationIndex: rotationIndex
      );

    default:
      return (speakers: [members[0]], newRotationIndex: rotationIndex);
  }
}

/// SillyTavern keeps talkativeness in `extensions`, often as text such as
/// "0.5"; older Muse cards had it at the top level. Default 0.5, kept in 0–1.
double _talkativenessOf(Map<String, dynamic>? card) {
  final extensions = card?['extensions'];
  for (final v in [
    if (extensions is Map) extensions['talkativeness'],
    card?['talkativeness'],
  ]) {
    final value = v is num
        ? v.toDouble()
        : (v is String ? double.tryParse(v.trim()) : null);
    if (value != null && value.isFinite) return value.clamp(0.0, 1.0);
  }
  return 0.5;
}
