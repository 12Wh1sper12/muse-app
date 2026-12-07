// 滞回阶梯截断（对齐 rikkahub limitContext 设计，Python 版无此模块）。
//
// 问题：每轮精确按 token 预算裁剪会导致请求前缀频繁变化，LLM 的 prompt
// 缓存命中率低、费 token。
// 方案：预算放宽时按步长增加保留条数，预算收紧时立即服从硬上限。
library;

import '../tokens.dart';

/// 滞回阶梯截断器。跨轮复用实例以保持指针稳定。
class ContextTruncate {
  final int maxContextTokens;
  final int maxResponseTokens;
  final double step; // 大步前进的步长系数

  /// 当前保留条数（从末尾数），null = 未初始化。
  ///
  /// 附录-4：此前用 0 同时表示「未初始化」与「保留 0 条」——首轮
  /// affordable=0（超短历史/超紧预算）后指针永远停在「未初始化」，
  /// 下轮直接重取 affordable，滞回前缀稳定性退化。可空化分开两态。
  int? _keepCount;

  ContextTruncate({
    this.maxContextTokens = 8192,
    this.maxResponseTokens = 800,
    this.step = 0.25,
  });

  /// 计算应保留的最近 [history.length] 条消息中从末尾数的条数。
  ///
  /// 调用方用返回值 `history.sublist(history.length - keep)` 得到保留部分。
  int keepCount(List<Map<String, dynamic>> systemMessages,
      List<Map<String, dynamic>> history) {
    // 当前实际能装下多少条（精确计算）
    var budget = maxContextTokens - maxResponseTokens;
    for (final m in systemMessages) {
      budget -= countMessageTokens(m);
    }
    if (budget <= 0) return _keepCount = 0;

    var affordable = 0;
    var used = 0;
    for (final m in history.reversed) {
      final cost = countMessageTokens(m);
      if (used + cost > budget) break;
      affordable++;
      used += cost;
    }

    // 预算收紧时立即回退，预算放宽时按步长增长。
    final keep = _keepCount;
    if (keep == null || affordable < keep) {
      _keepCount = affordable;
    } else if (affordable > keep) {
      final growth = (history.length * step).round().clamp(1, history.length);
      _keepCount = keep + growth;
      if (_keepCount! > affordable) _keepCount = affordable;
    }
    return _keepCount!.clamp(0, history.length);
  }

  /// 便捷方法：直接返回裁剪后的 history（保持原序）。
  List<Map<String, dynamic>> truncate(
    List<Map<String, dynamic>> systemMessages,
    List<Map<String, dynamic>> history,
  ) {
    final keep = keepCount(systemMessages, history);
    if (keep <= 0) return [];
    return history.sublist(history.length - keep);
  }

  }
