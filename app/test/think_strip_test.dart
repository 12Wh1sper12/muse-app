// 思考内容剥离测试（denova polyfill 思路）。
import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/core/llm/sse.dart';

void main() {
  test('剥离配对 think 标签', () {
    expect(
      stripThinkTags('正文<think>这是思考</think>继续正文'),
      '正文继续正文',
    );
  });

  test('剥离多行 think', () {
    expect(
      stripThinkTags('开头\n<think>第一行\n第二行</think>\n结尾'),
      '开头\n\n结尾',
    );
  });

  test('剥离未闭合 think', () {
    expect(stripThinkTags('正文<think>没闭合'), '正文');
  });

  test('剥离孤儿 think 结束标签', () {
    expect(stripThinkTags('正文</think>尾巴'), '正文尾巴');
  });

  test('无 think 原样返回', () {
    expect(stripThinkTags('正常内容'), '正常内容');
  });

  test('openaiDelta 返回剥离后的内容', () {
    expect(
      openaiDelta({
        'choices': [
          {'delta': {'content': '你好<think>内心</think>世界'}}
        ]
      }),
      '你好世界',
    );
  });
}
