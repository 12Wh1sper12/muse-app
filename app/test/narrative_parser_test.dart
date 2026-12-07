import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/core/chat/narrative_parser.dart';

import 'narrative_parser_samples.dart';

void main() {
  group('基础段落', () {
    test('纯文本：无语义、无对白', () {
      final r = narrativeParser.parse('今天天气很好。');
      expect(r.blocks, hasLength(1));
      final b = r.blocks.single;
      expect(b.kind, BlockKind.paragraph);
      expect(b.dialogueLed, isFalse);
      expect(b.segments.single.text, '今天天气很好。');
      expect(b.segments.single.semantics, isEmpty);
      expect(b.segments.single.quote, isNull);
    });

    test('空行分段', () {
      final r = narrativeParser.parse('第一段\n\n第二段');
      expect(r.blocks.map((b) => b.plainOf()), ['第一段', '第二段']);
    });

    test('simpleLineBreaks：单换行保留为换行；关闭时折叠为空格', () {
      final keep = narrativeParser.parse('行一\n行二');
      expect(keep.blocks.single.plainOf(), '行一\n行二');
      final fold = narrativeParser.parse('行一\n行二',
          options: const NarrativeParseOptions(simpleLineBreaks: false));
      expect(fold.blocks.single.plainOf(), '行一 行二');
    });
  });

  group('Markdown 行内语义', () {
    test('斜体 *x*', () {
      final segs = NarrativeParser.parseInline('*雨夜。*', options: const NarrativeParseOptions());
      expect(segs.where((s) => s.semantics.contains(InlineSem.emphasis)).map((s) => s.text), contains('雨夜。'));
    });

    test('斜体 _x_（词边界规则）', () {
      final ok = NarrativeParser.parseInline('开场 _低语_ 收尾', options: const NarrativeParseOptions());
      expect(ok.any((s) => s.semantics.contains(InlineSem.emphasis) && s.text == '低语'), isTrue);
    });

    test('snake_case 不触发斜体（literalMidWordUnderscores 语义）', () {
      final segs = NarrativeParser.parseInline('配置项 some_var_name 保持原样', options: const NarrativeParseOptions());
      expect(segs.any((s) => s.semantics.contains(InlineSem.emphasis)), isFalse);
    });

    test('粗体 **x**；粗斜体 ***x***', () {
      final b = NarrativeParser.parseInline('**红灯**亮了', options: const NarrativeParseOptions());
      expect(b.any((s) => s.semantics.contains(InlineSem.strong) && s.text == '红灯'), isTrue);

      final be = NarrativeParser.parseInline('***核心***记忆', options: const NarrativeParseOptions());
      final core = be.where((s) => s.text == '核心').toList();
      expect(core, hasLength(1));
      expect(core.single.semantics, containsAll([InlineSem.strong, InlineSem.emphasis]));
    });

    test('强调的留白规则：星号后接空格不构成强调', () {
      final segs = NarrativeParser.parseInline('a * b * c', options: const NarrativeParseOptions());
      expect(segs.any((s) => s.semantics.contains(InlineSem.emphasis)), isFalse);
    });

    test('反斜杠转义：\\* 不构成强调', () {
      final segs = NarrativeParser.parseInline(r'\*不是斜体\*', options: const NarrativeParseOptions());
      expect(segs.any((s) => s.semantics.contains(InlineSem.emphasis)), isFalse);
      expect(segs.map((s) => s.text).join(), '*不是斜体*');
    });

    test('行内代码', () {
      final segs = NarrativeParser.parseInline('屏幕上滚着`冰冷的日志`', options: const NarrativeParseOptions());
      expect(segs.any((s) => s.semantics.contains(InlineSem.code) && s.text == '冰冷的日志'), isTrue);
    });
  });

  group('六类对白引号', () {
    const cases = {
      '"走"': QuoteKind.straight,
      '“走”': QuoteKind.curly,
      '«走»': QuoteKind.guillemet,
      '「走」': QuoteKind.corner,
      '『走』': QuoteKind.whiteCorner,
      '＂走＂': QuoteKind.fullwidth,
    };
    cases.forEach((text, kind) {
      test('识别 $text → $kind', () {
        final segs = NarrativeParser.parseInline('她说$text然后', options: const NarrativeParseOptions());
        final quoted = segs.where((s) => s.quote == kind).toList();
        expect(quoted.map((s) => s.text).join(), text);
        expect(quoted.first.text, text[0]); // 开引号字形也属于对白段
      });
    });

    test('可配置禁用某类引号', () {
      final segs = NarrativeParser.parseInline('她说“走”',
          options: const NarrativeParseOptions(enabledQuotes: {QuoteKind.corner}));
      expect(segs.any((s) => s.quote != null), isFalse);
      expect(segs.map((s) => s.text).join(), '她说“走”');
    });

    test('对白不跨行（与酒馆行内匹配一致）', () {
      final segs = NarrativeParser.parseInline('“第一行\n还是第二行”', options: const NarrativeParseOptions());
      expect(segs.any((s) => s.isQuote), isFalse);
    });

    test('未配对引号（终稿）按字面渲染', () {
      final segs = NarrativeParser.parseInline('管径 3" 的水管', options: const NarrativeParseOptions());
      expect(segs.any((s) => s.isQuote), isFalse);
    });

    test('对白内容含中文标点', () {
      final segs = NarrativeParser.parseInline('“好。明天见。”', options: const NarrativeParseOptions());
      expect(segs.where((s) => s.isQuote).map((s) => s.text).join(), '“好。明天见。”');
    });

    test('引号邻接强调与标点：*动作*，然后“对白”。', () {
      final segs = NarrativeParser.parseInline('*动作*，然后“对白”。', options: const NarrativeParseOptions());
      expect(segs.any((s) => s.semantics.contains(InlineSem.emphasis) && s.text == '动作'), isTrue);
      expect(segs.any((s) => s.isQuote && s.text == '对白'), isTrue);
      expect(segs.last.text, '。');
    });
  });

  group('嵌套', () {
    test('斜体包含对白（em > quote）', () {
      final segs = NarrativeParser.parseInline('*她说“走”*', options: const NarrativeParseOptions());
      expect(segs.any((s) => s.semantics.contains(InlineSem.emphasis) && !s.isQuote && s.text == '她说'), isTrue);
      expect(segs.any((s) => s.isQuote && s.text == '走'), isTrue);
    });

    test('对白包含斜体（quote > em，渲染时对白色优先）', () {
      final segs = NarrativeParser.parseInline('“*低声*说”', options: const NarrativeParseOptions());
      final em = segs.where((s) => s.text == '低声').single;
      expect(em.semantics, contains(InlineSem.emphasis));
      expect(em.quote, QuoteKind.curly);
    });

    test('对白嵌套对白（弯引号包直角引号）', () {
      final segs = NarrativeParser.parseInline('“他说『抹掉』了”', options: const NarrativeParseOptions());
      expect(segs.any((s) => s.quote == QuoteKind.whiteCorner && s.text == '抹掉'), isTrue);
      expect(segs.any((s) => s.quote == QuoteKind.curly && s.text == '他说'), isTrue);
    });

    test('粗体包含对白', () {
      final segs = NarrativeParser.parseInline('**喊道：“站住！”**', options: const NarrativeParseOptions());
      expect(segs.any((s) => s.isQuote && s.text == '站住！'), isTrue);
      expect(segs.any((s) => s.semantics.contains(InlineSem.strong) && !s.isQuote && s.text == '喊道：'), isTrue);
    });
  });

  group('代码优先级', () {
    test('行内代码内的引号与星号不被识别', () {
      final segs = NarrativeParser.parseInline(r'日志：`他说"你好" *跑了*`', options: const NarrativeParseOptions());
      final code = segs.where((s) => s.semantics.contains(InlineSem.code)).toList();
      expect(code, hasLength(1));
      expect(code.single.text, r'他说"你好" *跑了*');
      expect(segs.any((s) => s.isQuote), isFalse);
      expect(segs.any((s) => s.semantics.contains(InlineSem.emphasis)), isFalse);
    });

    test('代码块整块保护（引号/星号原样保留）', () {
      final r = narrativeParser.parse(r'''
前置段。

```terminal
[23:41] LINK — "subject: 闻笛" *signal lost*
「坐标丢失」
```

后置段。
''');
      expect(r.blocks, hasLength(3));
      final code = r.blocks[1];
      expect(code.kind, BlockKind.codeBlock);
      expect(code.codeLanguage, 'terminal');
      expect(code.codeText, contains('"subject: 闻笛"'));
      expect(code.codeText, contains('*signal lost*'));
      expect(code.codeText, contains('「坐标丢失」'));
      expect(code.segments, isEmpty);
    });

    test('代码块内的行不会被引用块/段落误吞', () {
      final r = narrativeParser.parse('> 引用\n```\ncode > not quote\n```\n正文');
      expect(r.blocks.map((b) => b.kind).toList(),
          [BlockKind.blockquote, BlockKind.codeBlock, BlockKind.paragraph]);
    });
  });

  group('块级结构', () {
    test('引用块（多行）', () {
      final r = narrativeParser.parse('> 她留下的字条——\n> *别等我。*');
      final b = r.blocks.single;
      expect(b.kind, BlockKind.blockquote);
      expect(b.plainOf(), '她留下的字条——\n别等我。');
      expect(b.segments.any((s) => s.semantics.contains(InlineSem.emphasis) && s.text == '别等我。'), isTrue);
    });

    test('对白段识别（以引号开头 → dialogueLed）', () {
      expect(narrativeParser.parse('“你迟到了。”').blocks.single.dialogueLed, isTrue);
      expect(narrativeParser.parse('「进来吧。」').blocks.single.dialogueLed, isTrue);
      expect(narrativeParser.parse('*旁白开头。*').blocks.single.dialogueLed, isFalse);
    });

    test('围栏打断段落', () {
      final r = narrativeParser.parse('前文\n```\ncode\n```\n后文');
      expect(r.blocks.map((b) => b.kind).toList(),
          [BlockKind.paragraph, BlockKind.codeBlock, BlockKind.paragraph]);
    });
  });

  group('流式容错', () {
    NarrativeParseResult parse(String s, {bool streaming = false}) =>
        narrativeParser.parse(s, options: NarrativeParseOptions(streaming: streaming));

    test('未闭合斜体：流式虚拟闭合；终稿字面', () {
      final stream = NarrativeParser.parseInline('*她在写字', options: const NarrativeParseOptions(streaming: true));
      expect(stream.any((s) => s.semantics.contains(InlineSem.emphasis) && s.text == '她在写字'), isTrue);

      final finalSegs = NarrativeParser.parseInline('*她在写字', options: const NarrativeParseOptions());
      expect(finalSegs.any((s) => s.semantics.contains(InlineSem.emphasis)), isFalse);
      expect(finalSegs.map((s) => s.text).join(), '*她在写字');
    });

    test('未闭合对白：流式虚拟闭合到串尾', () {
      final segs = NarrativeParser.parseInline('“他说到一半', options: const NarrativeParseOptions(streaming: true));
      expect(segs.any((s) => s.quote == QuoteKind.curly && s.text == '他说到一半'), isTrue);
    });

    test('未闭合行内代码：流式虚拟闭合', () {
      final segs = NarrativeParser.parseInline(r'密钥`A7X-9', options: const NarrativeParseOptions(streaming: true));
      expect(segs.any((s) => s.semantics.contains(InlineSem.code) && s.text == 'A7X-9'), isTrue);
    });

    test('未闭合围栏：代码块开放到结尾并标记 streamOpen', () {
      final r = parse('正文\n```log\n>> decrypting 43%');
      final code = r.blocks.last;
      expect(code.kind, BlockKind.codeBlock);
      expect(code.streamOpen, isTrue);
    });

    test('流式→完成：前缀渲染语义稳定', () {
      final partial = NarrativeParser.parseInline('*雨声*大了',
          options: const NarrativeParseOptions(streaming: true));
      final partialTail = NarrativeParser.parseInline('*雨声*大了，*灯灭',
          options: const NarrativeParseOptions(streaming: true));
      final done = NarrativeParser.parseInline('*雨声*大了，*灯灭了*',
          options: const NarrativeParseOptions());
      // 既有部分：'雨声' 与 '大了' 语义一致
      String sig(List<NarrativeSegment> segs, String t) =>
          segs.where((s) => s.text == t).map((s) => '${s.semantics.join('+')}${s.quote ?? ''}').join();
      expect(sig(partial, '雨声'), sig(done, '雨声'));
      expect(sig(partial, '大了'), sig(done, '大了'));
      // 流式中间态：未闭合尾段 '灯灭' 呈斜体（虚拟闭合）
      expect(partialTail.any((s) => s.text == '灯灭' && s.semantics.contains(InlineSem.emphasis)), isTrue);
      // 完成后同一段文本语义不变
      expect(done.any((s) => s.text == '灯灭了' && s.semantics.contains(InlineSem.emphasis)), isTrue);
    });
  });

  group('样例与长文', () {
    test('主样例解析：结构完整、非代码正文无语法标记', () {
      final r = narrativeParser.parse(sampleRpText);
      expect(r.blocks.length, greaterThan(8));
      expect(r.blocks.any((b) => b.kind == BlockKind.codeBlock), isTrue);
      expect(r.blocks.any((b) => b.kind == BlockKind.blockquote), isTrue);
      expect(r.blocks.any((b) => b.dialogueLed), isTrue);
      final prose = r.blocks
          .where((b) => b.kind != BlockKind.codeBlock)
          .map((b) => b.segments.map((s) => s.text).join())
          .join('\n');
      expect(prose.contains('*'), isFalse, reason: '样例正文中的星号都应被解析为语义（代码块原文除外）');
      expect(prose.contains('坐标丢失'), isTrue);
    });

    test('长篇 60 段压力解析', () {
      final text = buildLongRpText(paragraphs: 60);
      final r = narrativeParser.parse(text);
      // 每组：旁白段 + 对白段 = 120；每 5 组一个引用块 = 12
      expect(r.blocks.length, 132);
      expect(r.blocks.where((b) => b.kind == BlockKind.blockquote).length, 12);
    });
  });
}

extension on NarrativeBlock {
  String plainOf() => segments.map((s) => s.text).join();
}
