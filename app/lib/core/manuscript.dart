// 手稿章节（写作面 W1/W3）纯函数层：卷分组 + 乐观锁错误类型 + 改稿对话协议。
//
// 改动原因：WB2 为章节流 UI（WB3）与改稿（WB5）提供与存储无关的纯逻辑；
// WB5 追加改稿对话的 system prompt / 上下文组装 / 回复解析（复用编剧台
// extractJsonBlock 的 JSON 提取与降级口径），保持 core/ 不 import Flutter UI。
library;

import 'chat/author_desk.dart' show extractJsonBlock;

/// 章节乐观锁冲突（仿 denova revision_conflict）。
///
/// saveChapter 时客户端必须带上打开编辑器时读到的 revision；
/// 若该行已被其他入口写过的（revision 已前进），UPDATE 影响行数为 0，
/// api 层抛出本错误，UI 应提示用户刷新后重试而不是静默覆盖。
class ChapterConflictException implements Exception {
  ChapterConflictException({
    required this.chapterId,
    required this.expectedRevision,
    required this.actualRevision,
  });

  final String chapterId;
  final int expectedRevision;
  final int actualRevision;

  @override
  String toString() =>
      'ChapterConflictException(chapter=$chapterId, expected=$expectedRevision, actual=$actualRevision)';
}

/// 卷分组：一本小说下的章节按 volume 字段聚合成卷，供章节列表 UI 渲染。
class ManuscriptVolumeGroup<T> {
  ManuscriptVolumeGroup(this.volume, List<T> chapters)
      : chapters = List.unmodifiable(chapters);

  /// 卷名；'' 表示未分卷（展示层可换成「正文」等友好名）。
  final String volume;
  final List<T> chapters;

  int get count => chapters.length;
}

/// 按卷分组（保序）。
///
/// [sorted] 必须已按 (volume, sort) 排好序（api.listChapters 的排序口径）。
/// 卷顺序 = 首次出现顺序：空串卷（未分卷）天然排最前（'' 字典序最小），
/// 其余按排序后首个章节所属卷依次展开。
List<ManuscriptVolumeGroup<T>> groupChaptersByVolume<T>(
  List<T> sorted,
  String Function(T) volumeOf,
) {
  final buffers = <String, List<T>>{};
  final order = <String>[];
  for (final item in sorted) {
    final v = volumeOf(item);
    final buf = buffers.putIfAbsent(v, () {
      order.add(v);
      return <T>[];
    });
    buf.add(item);
  }
  return [for (final v in order) ManuscriptVolumeGroup(v, buffers[v]!)];
}

// ─── 改稿对话（W3）────────────────────────────────────────────────────────

/// AI 改稿助手 system prompt：章节内的编辑助手，只管打磨文字，不碰剧情走向。
const reviseSystemPrompt =
    '''你是稿件编辑助手，服务对象是一位小说作者。你的任务是帮助打磨当前章节——文字润色、节奏调整、对话优化、错漏修复、风格统一。你绝不替作者决定剧情走向、不新增主线情节、不改动关键设定；这些是作者的权力，你只能建议。

你的一次回复 = 一个 JSON 对象：
{"reply": "给作者的说明", "revision": "（可选）完整的新章节正文"}

- reply（必填）：说明你对这一稿做了什么、或你的修改建议。
- revision（可选）：你改写后的【完整新正文】（整行被引号包裹视为对话，与章节编辑器同一口径）。省略本字段 = 只是讨论，不改稿；空串 = 不改稿。

铁律：
- 必须遵守【创作宪法】，违者作废。
- revision 必须是完整正文，绝不输出 diff、省略号截断或片段。
- 全程用中文。''';

/// 改稿上下文：创作宪法 + 本章正文 + 本书其他章节摘要（前情口径）。
String buildReviseContext({
  String novelName = '',
  required String chapterTitle,
  required String chapterContent,
  String creatorBrief = '',
  List<Map<String, dynamic>> otherChapters = const [],
}) {
  final lines = <String>[];
  lines.add(novelName.isNotEmpty ? '【书名】《$novelName》' : '【书名】（未命名）');
  lines.add(creatorBrief.trim().isEmpty
      ? '【创作宪法】（未填写——请在资料页补全，改稿须遵守。）'
      : '【创作宪法】\n${creatorBrief.trim()}');

  final others = otherChapters
      .map((c) =>
          '◦ ${c['title']?.toString() ?? ''}：${(c['summary']?.toString() ?? '').trim()}')
      .join('\n');
  lines.add('【本书其他章节摘要】\n${others.isEmpty ? '（无）' : others}');

  lines.add('【本章】《$chapterTitle》当前正文\n$chapterContent');
  return lines.join('\n\n');
}

/// 组装改稿消息：system（助手说明 + 上下文）+ 对话历史（最多 10 条）+ 本条。
/// 历史为内存 turns（不落库），角色口径 user/assistant。
List<Map<String, dynamic>> buildReviseMessages({
  required String context,
  required List<Map<String, dynamic>> history,
  required String userMessage,
}) {
  final trimmed = history.length > 10 ? history.sublist(history.length - 10) : history;
  return [
    {'role': 'system', 'content': '$reviseSystemPrompt\n\n─────\n\n$context'},
    ...trimmed,
    {'role': 'user', 'content': userMessage},
  ];
}

/// 解析后的改稿回复。
class ReviseReply {
  /// 给作者的文字说明。
  final String reply;

  /// 完整新正文；null = 本次不改稿。
  final String? revision;

  const ReviseReply({required this.reply, this.revision});
}

/// 解析改稿回复：约定 JSON {reply, revision}，非 JSON 降级为纯 reply。
/// revision 给空串视为不改稿（null）；reply 缺失但有 revision 时给占位文案，
/// 绝不把 JSON 原文当回复展示（对齐编剧台 parseAuthorReply 口径）。
ReviseReply parseReviseReply(String raw) {
  final text = raw.trim();
  final obj = extractJsonBlock(text);
  if (obj != null) {
    final revisionRaw = obj['revision'];
    final revision = revisionRaw is String && revisionRaw.trim().isNotEmpty
        ? revisionRaw.trim()
        : null;
    final replyRaw = obj['reply'];
    final reply = replyRaw is String && replyRaw.trim().isNotEmpty
        ? replyRaw.trim()
        : revision != null
            ? '（已给出改稿，见下方修订预览。）'
            : text;
    return ReviseReply(reply: reply, revision: revision);
  }
  return ReviseReply(reply: text);
}
