// 导演剧情梗概·检查点（剧场模式 C12，移植 thespis server/memory.ts 检索二期）。
//
// 长局下导演只看尾窗（导演轮最近 6 条），更早的故事全貌由「剧情梗概检查点」
// 承载：触发时把水位之后的公开流与既有梗概合并成更新后的梗概（LLM 增量压缩，
// 规则兜底），水位推进到当前末尾——旧史覆盖 = 检查点 ∪ 尾窗无死角。
//
// 隔离不变式（对齐 thespis）：梗概只依据公开流（导演本就不知情/剧场模式同源），
// 只进导演 prompt；绝不依据私密卡或私密蓝图。纯函数零 IO——LLM 调用由
// generation_handler 注入 complete。
library;

import 'director.dart';

/// 公开流（消息条数）超过该水位差时触发梗概压缩（对齐 thespis
/// MEMORY_COMPACTION_THRESHOLD=10）。须大于导演尾窗，压缩段才有意义。
const directorCheckpointThreshold = 10;

/// 导演梗概注入截断上限（生成侧约定 ≤300 字，注入留余量，对齐 thespis
/// DIRECTOR_MEMORY_MAX_CHARS=600）。
const directorMemoryMaxChars = 600;

/// 档案员 system prompt（对齐 thespis DIRECTOR_CHECKPOINT_SYSTEM）。
const directorCheckpointSystemPrompt =
    '你是互动故事的"剧情档案员"。系统会给你一段较早的公开剧情和既有的剧情梗概，'
    '请把它们合并成一份更新后的**剧情梗概**（供导演快速回忆近期窗口之前的故事全貌）。\n'
    '\n'
    '要求：\n'
    '1. 只依据公开剧情——只写公开发生过的事，绝不虚构或脑补。\n'
    '2. 保留：故事主线的阶段推进、重要承诺与约定、埋下的伏笔与未解悬念、'
    '人物关系的转折点、已交代的关键背景设定。\n'
    '3. 删去：不再重要的日常细节、已被后续剧情覆盖或推翻的信息。\n'
    '4. 要点式，控制在 300 字以内。\n'
    '5. 只输出梗概文本本身，不要任何前言、标记或解释。';

/// 构造梗概压缩的 user prompt（纯函数，测试可锁文案形状）。
String buildDirectorCheckpointPrompt({
  required String oldCheckpoint,
  required String streamText,
}) {
  final oldText = oldCheckpoint.trim().isNotEmpty
      ? '【既有剧情梗概】\n${oldCheckpoint.trim()}'
      : '【既有剧情梗概】\n（暂无）';
  return '【公开剧情（较早段落）】\n${streamText.trim()}\n\n$oldText';
}

/// 规则兜底：不做语义压缩，新增段落在前、旧梗概随后（拼接不丢，封顶截断）。
/// 新增在前是刻意的（对齐 thespis 第二十八批 F3）：旧梗概占满上限时截断只吃
/// 旧梗概尾部，本段新事件保证留存（压缩水位照常推进，新增若被挤掉就再无
/// 窗口能捞回）。
String buildDirectorCheckpointRuleBased({
  required String oldCheckpoint,
  required String streamText,
}) {
  final recent = streamText.trim();
  final clipped =
      recent.length > 300 ? '${recent.substring(0, 300)}…' : recent;
  final base = oldCheckpoint.trim();
  final merged = '（新增段落）$clipped'
      '${base.isNotEmpty ? '\n（此前梗概）$base' : ''}';
  return _truncateByCharsSafe(merged, directorMemoryMaxChars);
}

/// 代理对安全截断（与 director.dart truncateByChars 同口径；此处独立成
/// 私有副本避免纯函数模块反向依赖）。
String _truncateByCharsSafe(String s, int maxChars) {
  if (s.length <= maxChars) return s;
  var end = maxChars;
  while (end > 0 &&
      s.codeUnitAt(end - 1) >= 0xD800 &&
      s.codeUnitAt(end - 1) <= 0xDBFF) {
    end--;
  }
  return s.substring(0, end);
}

/// 拼接压缩段原文（消息 → 文本，玩家/角色标注，对齐 thespis 流文本形态）。
String directorCheckpointStreamText(List<Map<String, dynamic>> messages) {
  return messages.map((m) {
    final who = m['role'] == 'user'
        ? '用户'
        : (m['character_id']?.toString() ?? '角色');
    return '【$who】${m['content']?.toString() ?? ''}';
  }).join('\n');
}

/// 渲染【更早剧情梗概】注入段（空梗概返回空串——调用方整段省略）。
/// 文案对齐 thespis：压缩摘要，细节以公开剧情流为准。
String formatDirectorCheckpoint(String directorMemory) {
  final text = directorMemory.trim();
  if (text.isEmpty) return '';
  final clipped = truncateForInjection(text);
  return '【更早剧情梗概（旧史检查点，重建自公开剧情）】\n$clipped\n'
      '（这是压缩摘要：细节以公开剧情流为准。）';
}

/// 注入端截断（生成侧 ≤300 字 + 余量 600 上限双保险）。
String truncateForInjection(String text) {
  if (text.length <= directorMemoryMaxChars) return text;
  return _truncateByCharsSafe(text, directorMemoryMaxChars);
}

/// 水位读取（跨故事线快照恢复的容错：快照水位可能大于当前线消息数——
/// 切线后按当前线末尾夹紧，避免压缩段取空）。
int clampWatermark(int watermark, int messageCount) =>
    watermark > messageCount ? messageCount : watermark;

/// 是否触发压缩（对齐 thespis 触发判断：新增条数 ≥ 阈值）。
bool shouldCompactDirectorMemory({
  required DirectorConfig config,
  required int messageCount,
}) {
  final watermarked = clampWatermark(config.directorMemoryWatermark, messageCount);
  return messageCount - watermarked >= directorCheckpointThreshold;
}
