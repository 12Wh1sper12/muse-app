// usage_stats.dart 测试：记录 + 汇总 + 缓存命中率计算。
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/llm/llm.dart';
import 'package:muse_app/core/usage_stats.dart';

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  test('空库汇总全零', () async {
    final s = await summarizeUsage(db);
    expect(s.requestCount, 0);
    expect(s.totalPromptTokens, 0);
    expect(s.cacheHitRate, 0.0);
  });

  test('记录后汇总正确', () async {
    await recordUsage(db, 'openai:gpt', const Usage(
        promptTokens: 100, cachedTokens: 60, completionTokens: 40));
    await recordUsage(db, 'openai:gpt', const Usage(
        promptTokens: 50, cachedTokens: 0, completionTokens: 20));

    final s = await summarizeUsage(db);
    expect(s.requestCount, 2);
    expect(s.totalPromptTokens, 150);
    expect(s.totalCachedTokens, 60);
    expect(s.totalMissTokens, 90); // 150 - 60
    expect(s.totalCompletionTokens, 60);
    expect(s.cacheHitRequestCount, 1); // 仅第一次有缓存
  });

  test('缓存命中率 = cached/prompt', () async {
    await recordUsage(db, 'm', const Usage(
        promptTokens: 200, cachedTokens: 150, completionTokens: 30));
    final s = await summarizeUsage(db);
    expect(s.cacheHitRate, closeTo(0.75, 0.001));
  });

  test('空 Usage 不记录', () async {
    await recordUsage(db, 'm', Usage.empty);
    final s = await summarizeUsage(db);
    expect(s.requestCount, 0);
  });

  test('Usage 缓存命中率方法', () {
    const u = Usage(promptTokens: 200, cachedTokens: 100);
    expect(Usage.empty.isEmpty, isTrue);
    expect(u.isEmpty, isFalse);
  });

  test('C5 totalMissTokens 钳制非负', () {
    // cached 超 prompt（provider 语义差异）时不出现负值
    expect(UsageSummary(totalPromptTokens: 10, totalCachedTokens: 20).totalMissTokens, 0);
    expect(UsageSummary(totalPromptTokens: 20, totalCachedTokens: 5).totalMissTokens, 15);
  });
}
