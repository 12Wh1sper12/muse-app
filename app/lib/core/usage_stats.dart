// LLM 用量统计：记录每次生成的 token 用量，汇总缓存命中率。
import 'dart:math';

import 'package:drift/drift.dart';

import 'db/app_database.dart';
import 'llm/llm.dart';
import 'util.dart';

/// 汇总后的用量统计。
class UsageSummary {
  final int totalPromptTokens;
  final int totalCachedTokens;
  final int totalCompletionTokens;
  final int requestCount;
  final int cacheHitRequestCount; // cachedTokens > 0 的请求数

  UsageSummary({
    this.totalPromptTokens = 0,
    this.totalCachedTokens = 0,
    this.totalCompletionTokens = 0,
    this.requestCount = 0,
    this.cacheHitRequestCount = 0,
  });

  /// 缓存命中率（0~1）：cached / prompt。
  double get cacheHitRate =>
      totalPromptTokens == 0 ? 0.0 : totalCachedTokens / totalPromptTokens;

  /// 缓存未命中 token = prompt - cached（provider 语义差异下 cached 可能超 prompt，钳制非负，C5）。
  int get totalMissTokens => max(0, totalPromptTokens - totalCachedTokens);
}

/// 记录一次生成的用量。
Future<void> recordUsage(AppDatabase db, String model, Usage usage) async {
  if (usage.isEmpty) return;
  await db.into(db.usageStats).insert(UsageStatsCompanion.insert(
        id: newId(),
        model: model,
        promptTokens: Value(usage.promptTokens),
        cachedTokens: Value(usage.cachedTokens),
        completionTokens: Value(usage.completionTokens),
      ));
}

/// 汇总全部用量。
Future<UsageSummary> summarizeUsage(AppDatabase db) async {
  final rows = await db.select(db.usageStats).get();
  var prompt = 0, cached = 0, completion = 0, count = 0, hitCount = 0;
  for (final r in rows) {
    prompt += r.promptTokens;
    cached += r.cachedTokens;
    completion += r.completionTokens;
    count++;
    if (r.cachedTokens > 0) hitCount++;
  }
  return UsageSummary(
    totalPromptTokens: prompt,
    totalCachedTokens: cached,
    totalCompletionTokens: completion,
    requestCount: count,
    cacheHitRequestCount: hitCount,
  );
}
