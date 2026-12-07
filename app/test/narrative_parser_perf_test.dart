import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/core/chat/narrative_parser.dart';

import 'narrative_parser_samples.dart';

/// 性能基准（Windows 开发机 debug/JIT 实测值；断言预算为 lab 实测的 3 倍，
/// 防 CI 抖动；实测打印保留，不做线性外推）。
void main() {
  /// 拼接生成 ≥ targetKb 的长文（重复多样段落，含旁白/对白/引用块混合）
  String buildKbText(int targetKb) {
    final base = buildLongRpText(paragraphs: 10);
    final buf = StringBuffer();
    while (buf.length < targetKb * 1024) {
      buf.write(base);
    }
    return buf.toString();
  }

  ({T value, int ms}) bestRun<T>(int runs, T Function() body) {
    var best = 1 << 30;
    late T value;
    for (var i = 0; i < runs; i++) {
      final sw = Stopwatch()..start();
      value = body();
      sw.stop();
      if (sw.elapsedMilliseconds < best) best = sw.elapsedMilliseconds;
    }
    return (value: value, ms: best);
  }

  setUpAll(() {
    // JIT 预热：先跑几次完整解析，避免首个测试计入编译/GC 抖动
    final warmup = buildKbText(2);
    for (var i = 0; i < 3; i++) {
      narrativeParser.parse(warmup);
      narrativeParser.parse(sampleRpText);
    }
  });

  test('典型消息（~2KB）解析', () {
    final text = buildKbText(2);
    final res = bestRun(3, () => narrativeParser.parse(text));
    final kb = (text.length / 1024).toStringAsFixed(1);
    // ignore: avoid_print
    print('typical ${kb}KB parse: best=${res.ms}ms, blocks=${res.value.blocks.length}');
    expect(res.value.blocks.length, greaterThan(30));
    expect(res.ms, lessThan(24));
  });

  test('长篇 64KB 实测解析', () {
    final text = buildKbText(64);
    final res = bestRun(2, () => narrativeParser.parse(text));
    final kb = (text.length / 1024).toStringAsFixed(1);
    // ignore: avoid_print
    print('long ${kb}KB parse: best=${res.ms}ms, blocks=${res.value.blocks.length}');
    expect(text.length, greaterThan(64 * 1024));
    expect(res.value.blocks.length, greaterThan(1000));
    expect(res.ms, lessThan(750));
  });

  test('长篇 128KB 实测解析', () {
    final text = buildKbText(128);
    final res = bestRun(2, () => narrativeParser.parse(text));
    final kb = (text.length / 1024).toStringAsFixed(1);
    // ignore: avoid_print
    print('long ${kb}KB parse: best=${res.ms}ms, blocks=${res.value.blocks.length}');
    expect(text.length, greaterThan(128 * 1024));
    expect(res.ms, lessThan(1800));
  });

  test('流式重复解析（20 个快照，模拟逐字回调节流后负载）', () {
    final text = buildKbText(2);
    final step = text.length ~/ 20;
    final res = bestRun(2, () {
      for (var i = 1; i <= 20; i++) {
        narrativeParser.parse(text.substring(0, i * step),
            options: const NarrativeParseOptions(streaming: true));
      }
    });
    // ignore: avoid_print
    print('streaming 20 snapshots of 2KB: best=${res.ms}ms total');
    expect(res.ms, lessThan(450));
  });

  test('主样例（含代码块/引用/嵌套）解析', () {
    final res = bestRun(3, () => narrativeParser.parse(sampleRpText));
    // ignore: avoid_print
    print('sample (${sampleRpText.length} chars): best=${res.ms}ms');
    expect(res.ms, lessThan(9));
  });
}
