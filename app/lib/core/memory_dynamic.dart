// LLM 工具调用驱动的动态记忆管理（翻译自 Python app/memory_dynamic.py）。
//
// 流程：摘要 → 记忆操作（create/delete/pin/done）→ 非工具模型 XML/JSON 兜底。
// run_mode 三态：auto（静默）/ manual（用户触发）/ askFirst（需审批）。
//
// 纯逻辑部分（fallback 解析 / apply 操作 / 衰减）可单测；
// LLM 调用通过 [LlmComplete] 回调注入，便于测试与离线 Mock。
library;

import 'dart:convert';
import 'dart:math';

import 'package:drift/drift.dart';

import 'db/app_database.dart';
import 'session_contract.dart' show legacyGenerationWrite;
import 'embed.dart';
import 'memory_scope.dart';
import 'util.dart';

const List<String> memoryCategories = [
  'character_trait',
  'relationship',
  'plot_event',
  'world_detail',
  'preference',
  'other',
];

const String dynamicMemorySystemPrompt =
    'You are a memory manager for a roleplay conversation. '
    'Review the recent conversation and existing memories below. '
    'Create new memories for important facts, delete outdated ones, and pin '
    'critical ones using the XML operations shown in the user message. '
    'Be selective—only store durable, useful information.';

/// LLM 调用抽象（runDynamicMemory 的依赖，测试时注入假的）。
typedef LlmComplete = Future<String> Function(
  List<Map<String, dynamic>> messages, {
  int maxTokens,
  double temperature,
});

/// 格式化现有记忆（对应 Python _format_existing_memories）。
Future<String> formatExistingMemories(AppDatabase db, String sessionId,
    {int limit = 30, String? storyLineId}) async {
  final line = await resolveMemoryStoryLineId(db, sessionId, storyLineId);
  final rows = await (db.select(db.memories)
        ..where((t) =>
            t.sessionId.equals(sessionId) &
            t.visibility.equals('legacy_unclassified') &
            t.storyLineId.equals(line) &
            t.isSuperseded.equals(false))
        ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
      .get();
  if (rows.isEmpty) return '(no existing memories)';
  final lines = <String>[];
  for (final r in rows.reversed.take(limit).toList().reversed) {
    final pinned = r.importance >= 0.95 ? ' [PINNED]' : '';
    lines.add(
        '[${r.id.length > 6 ? r.id.substring(0, 6) : r.id}] ${r.content} (importance: ${r.importance.toStringAsFixed(3)})$pinned');
  }
  return lines.join('\n');
}

/// 创建记忆（去重 cosine > 0.78 跳过）。
Future<void> applyCreate(AppDatabase db, String sessionId, String text,
    String category, bool important, Embedder embedder,
    {double dedupThreshold = 0.78, String? storyLineId}) async {
  final line = await resolveMemoryStoryLineId(db, sessionId, storyLineId);
  final vec = embedder.embed(text);
  final existing = await (db.select(db.memories)
        ..where((t) =>
            t.sessionId.equals(sessionId) &
            t.visibility.equals('legacy_unclassified') &
            t.storyLineId.equals(line) &
            t.isSuperseded.equals(false)))
      .get();
  for (final ex in existing) {
    final sim = cosine(vec, _decodeVec(ex.embedding));
    if (sim > dedupThreshold) {
      return; // 跳过重复
    }
  }
  final importance = important ? 0.8 : 0.5;
  await db.into(db.memories).insert(MemoriesCompanion.insert(
        id: newId(),
        sessionId: sessionId,
        content: Value(text),
        embedding: Value(jsonEncode(vec)),
        importance: Value(importance),
        importanceDims:
            Value(jsonEncode({'category': category, 'important': important})),
        storyLineId: Value(line),
      ));
}

/// 删除记忆（id 前缀或内容精确匹配；confidence < 0.7 跳过）。
Future<void> applyDelete(AppDatabase db, String sessionId, String text,
    {double confidence = 1.0, String? storyLineId}) async {
  if (confidence < 0.7) return;
  final line = await resolveMemoryStoryLineId(db, sessionId, storyLineId);
  final rows = await (db.select(db.memories)
        ..where((t) =>
            t.sessionId.equals(sessionId) &
            t.visibility.equals('legacy_unclassified') &
            t.storyLineId.equals(line) &
            t.isSuperseded.equals(false)))
      .get();
  for (final r in rows) {
    if (r.id.startsWith(text) || r.content.trim() == text.trim()) {
      await (db.update(db.memories)..where((t) => t.id.equals(r.id)))
          .write(const MemoriesCompanion(isSuperseded: Value(true)));
      return;
    }
  }
}

/// 钉选记忆（id 前缀或内容精确匹配；importance 置 1.0 =
/// [PINNED] 展示 + 衰减豁免；confidence < 0.7 跳过）。
Future<void> applyPin(AppDatabase db, String sessionId, String text,
    {double confidence = 1.0, String? storyLineId}) async {
  if (confidence < 0.7) return;
  final line = await resolveMemoryStoryLineId(db, sessionId, storyLineId);
  final rows = await (db.select(db.memories)
        ..where((t) =>
            t.sessionId.equals(sessionId) &
            t.visibility.equals('legacy_unclassified') &
            t.storyLineId.equals(line) &
            t.isSuperseded.equals(false)))
      .get();
  for (final r in rows) {
    if (r.id.startsWith(text) || r.content.trim() == text.trim()) {
      await (db.update(db.memories)..where((t) => t.id.equals(r.id)))
          .write(const MemoriesCompanion(importance: Value(1.0)));
      return;
    }
  }
}

/// 非工具模型的 XML/JSON 兜底解析。
Future<void> parseStructuredFallback(
    AppDatabase db, String text, String sessionId, Embedder embedder,
    {String? storyLineId}) async {
  final line = await resolveMemoryStoryLineId(db, sessionId, storyLineId);
  // XML: <create_memory>...</create_memory>（标签大小写不敏感，C5）
  final createRe = RegExp(r'<create_memory>(.*?)</create_memory>',
      dotAll: true, caseSensitive: false);
  for (final m in createRe.allMatches(text)) {
    await applyCreate(
        db, sessionId, m.group(1)!.trim(), 'other', false, embedder,
        storyLineId: line);
  }
  final deleteRe = RegExp(r'<delete_memory>(.*?)</delete_memory>',
      dotAll: true, caseSensitive: false);
  for (final m in deleteRe.allMatches(text)) {
    await applyDelete(db, sessionId, m.group(1)!.trim(), storyLineId: line);
  }
  final pinRe = RegExp(r'<pin_memory>(.*?)</pin_memory>',
      dotAll: true, caseSensitive: false);
  for (final m in pinRe.allMatches(text)) {
    await applyPin(db, sessionId, m.group(1)!.trim(), storyLineId: line);
  }
  // JSON: {"operations": [...]}——LLM 常用 ```json 围栏包裹，先剥离围栏再解析（C5）
  var jsonText = text.trim();
  final fence = RegExp(r'^```(?:json)?\s*\n?(.*?)\n?```\s*$', dotAll: true);
  final fm = fence.firstMatch(jsonText);
  if (fm != null) jsonText = fm.group(1)!.trim();
  try {
    final data = jsonDecode(jsonText);
    if (data is Map<String, dynamic>) {
      final ops = data['operations'];
      if (ops is List) {
        for (final op in ops) {
          if (op is! Map) continue;
          final action = op['action'];
          if (action == 'create') {
            await applyCreate(
                db,
                sessionId,
                (op['text'] ?? '').toString(),
                (op['category'] ?? 'other').toString(),
                op['important'] == true,
                embedder,
                storyLineId: line);
          } else if (action == 'delete') {
            await applyDelete(db, sessionId, (op['text'] ?? '').toString(),
                confidence: ((op['confidence'] ?? 1.0) as num).toDouble(),
                storyLineId: line);
          } else if (action == 'pin') {
            await applyPin(db, sessionId, (op['text'] ?? '').toString(),
                confidence: ((op['confidence'] ?? 1.0) as num).toDouble(),
                storyLineId: line);
          }
        }
      }
    }
  } catch (e) {
    // JSON 解析失败忽略（LLM 输出不合规时静默跳过，T2-15 留痕）
    logSwallowed('runDynamicMemory(operations 解析)', e);
  }
}

/// 执行一轮动态记忆管理。
///
/// [isMock] 时跳过 LLM 调用（测试用）。[complete] 为 LLM 调用函数。
Future<void> runDynamicMemory(
  AppDatabase db,
  String sessionId,
  List<Map<String, dynamic>> recentMessages,
  Embedder embedder, {
  required bool isMock,
  LlmComplete? complete,
  String? storyLineId,
  bool fenceLegacyGeneration = false,
}) async {
  if (isMock) return;
  final line = await resolveMemoryStoryLineId(db, sessionId, storyLineId);

  final existing =
      await formatExistingMemories(db, sessionId, storyLineId: line);
  // 取「最近」10 条非空消息（对齐 summarize 的尾部截取语义，glm53 T0-1）：
  // 旧实现 .take(10) 取的是升序列表前 10 条 = 最旧，动态记忆永远看不到最新剧情。
  final recents = recentMessages
      .where((m) => (m['content']?.toString() ?? '').isNotEmpty)
      .toList();
  final convText = recents
      .sublist(recents.length > 10 ? recents.length - 10 : 0)
      .map((m) => '${m['role']}: ${m['content']}')
      .join('\n');

  final userPrompt = '## Existing Memories\n$existing\n\n'
      '## Recent Conversation\n$convText\n\n'
      'Manage memories now. Create new ones for important facts, delete outdated ones, pin critical ones.';

  final fallbackPrompt = '$userPrompt\n\n'
      'Respond with XML operations:\n'
      '<create_memory>fact to remember</create_memory>\n'
      '<delete_memory>outdated fact text</delete_memory>\n'
      '<pin_memory>existing fact text to pin</pin_memory>\n'
      'Or respond with nothing if no changes needed.';

  final messages = [
    {'role': 'system', 'content': dynamicMemorySystemPrompt},
    {'role': 'user', 'content': fallbackPrompt},
  ];

  final completer = complete;
  final response = completer == null
      ? ''
      : await completer(messages, maxTokens: 500, temperature: 0.2);
  Future<void> persist() async {
    if (response.isNotEmpty) {
      await parseStructuredFallback(db, response, sessionId, embedder,
          storyLineId: line);
    }
    await applyDecay(db, sessionId, storyLineId: line);
  }

  if (fenceLegacyGeneration) {
    await legacyGenerationWrite(db, sessionId, persist);
  } else {
    await persist();
  }
}

/// 自适应衰减：access_count 越高衰减越慢。低于 cold_threshold 降级为冷记忆。
Future<void> applyDecay(AppDatabase db, String sessionId,
    {double decayRate = 0.02,
    double coldThreshold = 0.3,
    int maxHot = 50,
    String? storyLineId}) async {
  final line = await resolveMemoryStoryLineId(db, sessionId, storyLineId);
  final rows = await (db.select(db.memories)
        ..where((t) =>
            t.sessionId.equals(sessionId) &
            t.visibility.equals('legacy_unclassified') &
            t.storyLineId.equals(line) &
            t.isSuperseded.equals(false)))
      .get();
  for (final r in rows) {
    if (r.importance >= 1.0) continue; // pinned
    var dims = _decodeDims(r.importanceDims);
    final accessCount = (dims['access_count'] as num?)?.toInt() ?? 0;
    final adaptiveRate = decayRate / (1 + sqrt(accessCount.toDouble()));
    final newImportance = max(0.0, r.importance - adaptiveRate);
    final rounded = (newImportance * 10000).round() / 10000;
    var write = MemoriesCompanion(importance: Value(rounded));
    if (rounded < coldThreshold) {
      dims['cold'] = true;
      write = write.copyWith(importanceDims: Value(jsonEncode(dims)));
    }
    await (db.update(db.memories)..where((t) => t.id.equals(r.id)))
        .write(write);
  }

  // 热记忆条目数限制（重新读取，避免用衰减前的陈旧快照，C5）
  final freshRows = await (db.select(db.memories)
        ..where((t) =>
            t.sessionId.equals(sessionId) &
            t.visibility.equals('legacy_unclassified') &
            t.storyLineId.equals(line) &
            t.isSuperseded.equals(false)))
      .get();
  final hot = freshRows
      .where((r) => r.importance >= coldThreshold && r.importance < 1.0)
      .toList();
  if (hot.length > maxHot) {
    hot.sort((a, b) => a.importance.compareTo(b.importance));
    for (final r in hot.take(hot.length - maxHot)) {
      var dims = _decodeDims(r.importanceDims);
      dims['cold'] = true;
      await (db.update(db.memories)..where((t) => t.id.equals(r.id)))
          .write(MemoriesCompanion(
        importance: Value(coldThreshold - 0.01),
        importanceDims: Value(jsonEncode(dims)),
      ));
    }
  }
}

List<double> _decodeVec(String embedding) {
  try {
    final list = jsonDecode(embedding) as List;
    return list.map((e) => (e as num).toDouble()).toList();
  } catch (_) {
    return const [];
  }
}

Map<String, dynamic> _decodeDims(String dims) {
  try {
    final d = jsonDecode(dims);
    return d is Map<String, dynamic> ? d : {};
  } catch (_) {
    return {};
  }
}
