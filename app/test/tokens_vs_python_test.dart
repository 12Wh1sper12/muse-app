// tokens.dart 与 Python 版自动对照：50 个随机样例逐条比对。
//
// fixture 生成：python3 跑 app.tokens.count_tokens 实测（seed=42）。
// 若 Python 版逻辑变更，重新生成 fixture 即可。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/core/tokens.dart';

void main() {
  test('countTokens 与 Python 版一致（50 个随机样例）', () {
    final raw = File('test/fixtures/token_baseline.json').readAsStringSync();
    final baseline = jsonDecode(raw) as Map<String, dynamic>;

    var checked = 0;
    baseline.forEach((sample, expected) {
      if (sample == '_msg_你好') return; // 单独验证
      expect(countTokens(sample), expected, reason: 'sample: $sample');
      checked++;
    });
    expect(checked, 50);
  });

  test('countMessageTokens 与 Python 版一致', () {
    final raw = File('test/fixtures/token_baseline.json').readAsStringSync();
    final baseline = jsonDecode(raw) as Map<String, dynamic>;
    expect(countMessageTokens({'content': '你好'}), baseline['_msg_你好']);
  });
}
