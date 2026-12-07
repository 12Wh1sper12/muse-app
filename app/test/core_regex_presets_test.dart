// regex.dart + presets.dart 对照测试（基准由 Python 版实测生成 2026-08-03）。
import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/core/regex.dart';
import 'package:muse_app/core/presets.dart';

void main() {
  group('runRegexScripts', () {
    test('跳过异常类型和超限脚本，正常中文长段仍可替换', () {
      final text = '中文' * 4000 + '尾';
      expect(runRegexScripts(text, [
        {'findRegex': '中文', 'replaceRegex': 42},
        {'findRegex': '尾' * 4097, 'replaceRegex': ''},
        {'findRegex': '尾', 'replaceRegex': '。'},
      ]), '中文' * 4000 + '。');
      final large = '中' * (128 * 1024 + 1);
      expect(runRegexScripts(large, [{'find': '中', 'replace': '文'}]), large);
    });

    test('基础替换', () {
      expect(
        runRegexScripts('hello 123 world', [
          {'findRegex': r'\d+', 'replaceRegex': '[NUM]'}
        ]),
        'hello [NUM] world',
      );
    });

    test('多行匹配（DOTALL）', () {
      expect(
        runRegexScripts('line1\nline2', [
          {'findRegex': r'line\d+', 'replaceRegex': 'X'}
        ]),
        'X\nX',
      );
      // . 匹配换行
      expect(
        runRegexScripts('a.b', [
          {'findRegex': 'a.b', 'replaceRegex': 'MATCH'}
        ]),
        'MATCH',
      );
    });

    test('disabled 脚本跳过', () {
      expect(
        runRegexScripts('hello', [
          {'findRegex': r'\d+', 'replaceRegex': '[N]', 'disabled': true}
        ]),
        'hello',
      );
    });

    test('无匹配原样返回', () {
      expect(
        runRegexScripts('abc', [
          {'findRegex': 'x', 'replaceRegex': 'y'}
        ]),
        'abc',
      );
    });

    test('SillyTavern 字段兼容（find/replace）', () {
      expect(
        runRegexScripts('text', [
          {'find': 't', 'replace': 'T', 'placement': 'ai_output'}
        ]),
        'TexT',
      );
    });

    test('placement 过滤', () {
      expect(
        runRegexScripts(
          'text',
          [
            {'find': 't', 'replace': 'T', 'placement': 'ai_output'}
          ],
          placement: 'user_input',
        ),
        'text',
      );
    });

    test('SillyTavern literal flags and numeric placements', () {
      final scripts = [
        {'findRegex': '/foo/gi', 'replaceRegex': 'X', 'placement': [2]},
        {'findRegex': '/^b.r/ms', 'replaceRegex': 'Y', 'placement': [1, 2]},
        {'findRegex': r'/\u{1F431}/gu', 'replaceRegex': 'cat', 'placement': [2]},
      ];
      const input = 'FOO foo 🐱\nb\nr\nb\nr';
      expect(runRegexScripts(input, scripts, placement: 'ai_output'),
          'X X cat\nY\nb\nr');
      expect(runRegexScripts(input, scripts, placement: 'user_input'),
          'FOO foo 🐱\nY\nb\nr');
      expect(runRegexScripts(input, scripts, placement: 'reasoning'), input);
      expect(runRegexScripts('a/b a/b', [
        {'findRegex': r'/a\/b/g', 'replaceRegex': 'X'},
      ]), 'X X');
    });

    test('literal dotAll is opt-in and output cap discards the whole script', () {
      const input = 'a\nb';
      expect(runRegexScripts(input, [
        {'findRegex': '/a.b/g', 'replaceRegex': 'X'},
      ]), input);
      expect(runRegexScripts(input, [
        {'findRegex': 'a.b', 'replaceRegex': 'X'},
      ]), 'X');
      final largeReplacement = '中' * 4096;
      final text = 'x' * 65;
      expect(runRegexScripts(text, [
        {'findRegex': '/x/g', 'replaceRegex': largeReplacement},
      ]), text);
    });

    test('非法正则跳过', () {
      expect(
        runRegexScripts('abc', [
          {'findRegex': '[', 'replaceRegex': 'x'}
        ]),
        'abc',
      );
    });

    test('空 scripts 原样返回', () {
      expect(runRegexScripts('abc', null), 'abc');
      expect(runRegexScripts('abc', []), 'abc');
    });

    test('C3 编辑器旧键 pattern/replacement/apply_to 兼容', () {
      expect(
        runRegexScripts('hello 123', [
          {'pattern': r'\d+', 'replacement': '[N]', 'apply_to': 'ai_output'}
        ]),
        'hello [N]',
      );
    });

    test('C3 apply_to 作为 placement 过滤', () {
      expect(
        runRegexScripts('text', [
          {'pattern': 't', 'replacement': 'T', 'apply_to': 'ai_output'}
        ], placement: 'user_input'),
        'text',
      );
    });

    test('C3 编辑器新键 findRegex/replace/placement 生效', () {
      expect(
        runRegexScripts('hello 123', [
          {'findRegex': r'\d+', 'replace': '[N]', 'placement': 'ai_output'}
        ]),
        'hello [N]',
      );
    });
  });

  group('Preset', () {
    test('自定义参数 asParams', () {
      const p = Preset(temperature: 0.5, maxTokens: 200);
      expect(p.asParams(), {
        'temperature': 0.5,
        'top_p': 1.0,
        'max_tokens': 200,
        'frequency_penalty': 0.0,
        'presence_penalty': 0.0,
        'stop': <String>[],
      });
    });

    test('默认预设与 Python DEFAULT_PRESET 一致', () {
      expect(defaultPreset.asParams(), {
        'temperature': 0.8,
        'top_p': 1.0,
        'max_tokens': 800,
        'frequency_penalty': 0.0,
        'presence_penalty': 0.0,
        'stop': <String>[],
      });
    });

    test('fromJson 反序列化', () {
      final p = Preset.fromJson({
        'name': 'custom',
        'temperature': 0.3,
        'max_tokens': 500,
        'stop': ['\n'],
      });
      expect(p.name, 'custom');
      expect(p.temperature, 0.3);
      expect(p.maxTokens, 500);
      expect(p.stop, ['\n']);
    });

    test('copyWith', () {
      const p = Preset();
      final q = p.copyWith(temperature: 0.1, maxTokens: 100);
      expect(q.temperature, 0.1);
      expect(q.maxTokens, 100);
      expect(q.topP, 1.0); // 未改保持默认
    });
  });
}
