/// muse 聊天富文本叙事解析器（纯 Dart）。
///
/// **纯 Dart 层**：本文件不 import Flutter / dart:ui（core 架构边界）。
/// 输出为语义段数据（text + 语义标记 + 引号类别），上色由 UI 层的
/// NarrativeStyle token 决定（Widget 于 P0-b 迁入）。
///
/// 来源：P0-a 自 `experiments/narrative_text_lab/lib/parser/` 原样迁入
/// （2026-10-24，验收基线见该实验工程与
/// `handoff/frontend-rebuild/NARRATIVETEXT_TECH_VALIDATION_2026-10-24.md`）。
///
/// 设计来源：对 SillyTavern 渲染管线的行为研究（思想级 clean-room 重实现，
/// 未复制任何酒馆源码）：
/// - 六类引号 → 对白段（对应酒馆核心 `<q>` 包装的识别清单，含中文引号）；
/// - markdown-lite：*斜体* / _斜体_ / **粗体** / `行内代码` / ``` 代码块 / > 引用块；
///   单换行视为段内换行（对应 showdown simpleLineBreaks 语义）；
///   `_` 遵循 literalMidWordUnderscores：词中下划线不触发斜体；
/// - 流式容错：未闭合语法在流式期间"虚拟闭合"（渲染稳定），终稿模式按字面渲染；
/// - 代码块 / 行内代码 / 反斜杠转义内容不参与对白与强调识别；
/// - 对白引号不跨行（与酒馆正则的行内匹配一致）。
library;

import '../web/web_block.dart';
import 'html_panel.dart';

/// 六类引号（对白识别）
enum QuoteKind {
  /// 直角英文引号 "..."
  straight,

  /// 弯引号 “...”
  curly,

  /// 书名号式 «...»
  guillemet,

  /// 直角引号 「...」
  corner,

  /// 双直角引号 『...』
  whiteCorner,

  /// 全角引号 ＂...＂（开闭同字符）
  fullwidth,
}

/// 行内语义
enum InlineSem { emphasis, strong, code }

/// 块级类型；panel 是消息里的 HTML 面板（见 html_panel.dart）；web 是前端卡的
/// 网页：代码围栏里的整页 HTML（见 `core/web/web_block.dart`），原文在
/// [NarrativeBlock.codeText] 和 [NarrativeBlock.source]。
enum BlockKind { paragraph, blockquote, codeBlock, panel, web }

class QuotePair {
  final QuoteKind kind;
  final String opener;
  final String closer;
  const QuotePair(this.kind, this.opener, this.closer);

  static const List<QuotePair> all = [
    QuotePair(QuoteKind.straight, '"', '"'),
    QuotePair(QuoteKind.curly, '\u201C', '\u201D'),
    QuotePair(QuoteKind.guillemet, '\u00AB', '\u00BB'),
    QuotePair(QuoteKind.corner, '\u300C', '\u300D'),
    QuotePair(QuoteKind.whiteCorner, '\u300E', '\u300F'),
    QuotePair(QuoteKind.fullwidth, '\uFF02', '\uFF02'),
  ];

  static QuotePair? byOpener(String ch, Set<QuoteKind> enabled) {
    for (final p in all) {
      if (p.opener == ch && enabled.contains(p.kind)) return p;
    }
    return null;
  }
}

/// 一个连续的同语义文本段
class NarrativeSegment {
  final String text;
  final Set<InlineSem> semantics;

  /// 非空 = 处于对白引号内（Widget 层据此上对白色；对白内其它语义仍叠加，
  /// 颜色优先级：对白 > 语义色，对应酒馆 `.mes_text q` / `q em { color: inherit }`）
  final QuoteKind? quote;
  const NarrativeSegment(this.text, {this.semantics = const {}, this.quote});

  bool get isQuote => quote != null;

  @override
  String toString() => 'Seg(${quote ?? ''}${semantics.join(',')}:"$text")';
}

/// 一个块（段落 / 引用块 / 代码块）
class NarrativeBlock {
  final BlockKind kind;

  /// paragraph / blockquote 的行内段
  final List<NarrativeSegment> segments;

  /// codeBlock / web 的原文（未做行内解析）
  final String codeText;
  final String codeLanguage;

  /// codeBlock：流式期间围栏未闭合
  final bool streamOpen;

  /// paragraph：以对白引号开头（对白段，可触发 D2 的左金线 + 悬挂样式）
  final bool dialogueLed;

  /// panel：转好的面板项。
  final List<PanelNode> panel;

  /// panel / web：这段 HTML 的原文，"查看源码"用。
  final String source;
  const NarrativeBlock({
    required this.kind,
    this.segments = const [],
    this.codeText = '',
    this.codeLanguage = '',
    this.streamOpen = false,
    this.dialogueLed = false,
    this.panel = const [],
    this.source = '',
  });
}

class NarrativeParseResult {
  final List<NarrativeBlock> blocks;
  final String raw;
  const NarrativeParseResult({required this.blocks, required this.raw});

  /// 全部可见纯文本（不含语法标记，用于快速校验/无障碍）
  String get plainText => blocks
      .map((b) => switch (b.kind) {
            BlockKind.codeBlock || BlockKind.web => b.codeText,
            BlockKind.panel => _panelText(b.panel),
            _ => b.segments.map((s) => s.text).join(),
          })
      .join('\n');

  static String _panelText(List<PanelNode> nodes) => nodes
      .map((n) => switch (n.kind) {
            PanelNodeKind.details => [n.text, _panelText(n.children)].join('\n'),
            _ => n.text,
          })
      .join('\n');
}

class NarrativeParseOptions {
  /// 流式容错：未闭合语法虚拟闭合
  final bool streaming;

  /// 启用哪些引号类别（六类可配置）
  final Set<QuoteKind> enabledQuotes;

  /// 单换行保留为段内换行（showdown simpleLineBreaks 语义）；false 时折叠为空格
  final bool simpleLineBreaks;
  const NarrativeParseOptions({
    this.streaming = false,
    this.enabledQuotes = const {
      QuoteKind.straight,
      QuoteKind.curly,
      QuoteKind.guillemet,
      QuoteKind.corner,
      QuoteKind.whiteCorner,
      QuoteKind.fullwidth,
    },
    this.simpleLineBreaks = true,
  });

  NarrativeParseOptions copyWith({bool? streaming}) => NarrativeParseOptions(
        streaming: streaming ?? this.streaming,
        enabledQuotes: enabledQuotes,
        simpleLineBreaks: simpleLineBreaks,
      );
}

const NarrativeParser narrativeParser = NarrativeParser();

class NarrativeParser {
  const NarrativeParser();

  NarrativeParseResult parse(String raw, {NarrativeParseOptions options = const NarrativeParseOptions()}) {
    final blocks = <NarrativeBlock>[];
    final lines = raw.split('\n');
    var i = 0;
    while (i < lines.length) {
      final fence = _Fence.match(lines[i]);
      if (fence != null) {
        i++;
        final buf = <String>[];
        var closed = false;
        while (i < lines.length) {
          final closing = _Fence.match(lines[i]);
          if (closing != null && closing.char == fence.char && closing.count >= fence.count) {
            closed = true;
            i++;
            break;
          }
          buf.add(lines[i]);
          i++;
        }
        final code = buf.join('\n');
        // 流式中围栏还没闭合时先按代码显示，定稿后才可能是网页。
        final web = closed && isWebPageSource(code);
        blocks.add(NarrativeBlock(
          kind: web ? BlockKind.web : BlockKind.codeBlock,
          codeText: code,
          codeLanguage: fence.info,
          streamOpen: !closed,
          source: web ? code : '',
        ));
        continue;
      }
      // 卡片常让模型输出的 HTML 面板：整块转成面板；样式和脚本整块丢掉。
      // 和块写在同一行、块结束之后的正文还给后面的解析。
      if (startsDroppedBlock(lines[i])) {
        final span = panelBlockSpan(lines, i);
        i = _resumeAfter(lines, span.end, span.rest);
        continue;
      }
      if (startsPanelBlock(lines[i])) {
        final span = panelBlockSpan(lines, i);
        final last = lines[span.end - 1];
        final source = [
          ...lines.sublist(i, span.end - 1),
          last.substring(0, last.length - span.rest.length),
        ].join('\n');
        final panel = parseHtmlPanel(source);
        if (panel.isNotEmpty) {
          blocks.add(NarrativeBlock(
              kind: BlockKind.panel, panel: panel, source: source));
        }
        i = _resumeAfter(lines, span.end, span.rest);
        continue;
      }
      if (lines[i].trimLeft().startsWith('>')) {
        final buf = <String>[];
        while (i < lines.length && lines[i].trimLeft().startsWith('>')) {
          var l = lines[i].trimLeft().substring(1);
          if (l.startsWith(' ')) l = l.substring(1);
          buf.add(l);
          i++;
        }
        blocks.add(_textBlock(buf.join(options.simpleLineBreaks ? '\n' : ' '), BlockKind.blockquote, options));
        continue;
      }
      if (lines[i].trim().isEmpty) {
        i++;
        continue;
      }
      // 段落：空行 / 围栏 / 引用行 终止（围栏与引用可打断段落，贴近 CommonMark 直觉）
      final buf = <String>[lines[i]];
      i++;
      while (i < lines.length &&
          lines[i].trim().isNotEmpty &&
          _Fence.match(lines[i]) == null &&
          !lines[i].trimLeft().startsWith('>') &&
          !startsPanelBlock(lines[i]) &&
          !startsDroppedBlock(lines[i])) {
        buf.add(lines[i]);
        i++;
      }
      blocks.add(_textBlock(buf.join(options.simpleLineBreaks ? '\n' : ' '), BlockKind.paragraph, options));
    }
    return NarrativeParseResult(blocks: blocks, raw: raw);
  }

  /// Where parsing continues after an HTML block ending at line [end]
  /// (exclusive). Text after the block on its last line becomes that line.
  static int _resumeAfter(List<String> lines, int end, String rest) {
    if (rest.trim().isEmpty) return end;
    lines[end - 1] = rest;
    return end - 1;
  }

  NarrativeBlock _textBlock(String rawText, BlockKind kind, NarrativeParseOptions options) {
    // 段落里零散的 <br>、<b>、<span> 之类：换行、加粗、斜体保留，其余去掉标签。
    final text = stripInlineHtml(rawText);
    final segments = parseInline(text, options: options);
    final trimmed = text.trimLeft();
    final dialogueLed =
        trimmed.isNotEmpty && QuotePair.byOpener(trimmed[0], options.enabledQuotes) != null;
    return NarrativeBlock(kind: kind, segments: segments, dialogueLed: dialogueLed);
  }

  /// 行内解析：反斜杠转义 > 代码 > 粗体/斜体 > 六类引号 > 普通字符
  static List<NarrativeSegment> parseInline(String s, {required NarrativeParseOptions options}) {
    return _InlineScanner(s, options, const {}).run();
  }
}

/// 行内扫描器（单遍 + 定界符递归）
class _InlineScanner {
  final String s;
  final NarrativeParseOptions o;
  final Set<InlineSem> baseSem;
  int i = 0;
  final out = <NarrativeSegment>[];
  final buf = StringBuffer();

  _InlineScanner(this.s, this.o, this.baseSem);

  void _flush() {
    if (buf.isNotEmpty) {
      out.add(NarrativeSegment(buf.toString(), semantics: baseSem));
      buf.clear();
    }
  }

  void _emit(String text, {Set<InlineSem>? sems, QuoteKind? quote}) {
    if (text.isEmpty) return;
    out.add(NarrativeSegment(text, semantics: sems ?? baseSem, quote: quote));
  }

  List<NarrativeSegment> run() {
    while (i < s.length) {
      final c = s[i];
      // 1. 反斜杠转义：下一字符按字面输出，不参与任何语法
      if (c == r'\' && i + 1 < s.length) {
        buf.write(s[i + 1]);
        i += 2;
        continue;
      }
      // 2. 行内代码（不参与引号/强调识别）
      if (c == '`') {
        final n = _runLength(c);
        final close = _findCodeClose(i + n, n);
        if (close != -1) {
          _flush();
          var content = s.substring(i + n, close);
          if (content.length >= 2 && content.startsWith(' ') && content.endsWith(' ') &&
              content.trim().isNotEmpty) {
            content = content.substring(1, content.length - 1);
          }
          _emit(content, sems: {...baseSem, InlineSem.code});
          i = close + n;
          continue;
        }
        if (o.streaming) {
          // 流式：未闭合代码虚拟闭合到串尾
          _flush();
          _emit(s.substring(i + n), sems: {...baseSem, InlineSem.code});
          i = s.length;
          continue;
        }
        buf.write(c * n);
        i += n;
        continue;
      }
      // 3. 粗体 / 斜体
      if (c == '*' || c == '_') {
        final n = _runLength(c);
        final handled = _tryEmphasis(c, n);
        if (handled) continue;
        buf.write(c);
        i++;
        continue;
      }
      // 4. 六类对白引号（不跨行；不与代码冲突）
      final pair = QuotePair.byOpener(c, o.enabledQuotes);
      if (pair != null) {
        final close = _findQuoteClose(i + 1, pair.closer);
        if (close != -1) {
          _flush();
          _emit(c, quote: pair.kind); // 开引号字形属于对白段（酒馆：引号在 <q> 内一起着色）
          _recurse(s.substring(i + 1, close), pair.kind);
          _emit(pair.closer, quote: pair.kind);
          i = close + pair.closer.length;
          continue;
        }
        if (o.streaming) {
          // 流式：未闭合对白虚拟闭合到串尾
          _flush();
          _emit(c, quote: pair.kind);
          _recurse(s.substring(i + 1), pair.kind);
          i = s.length;
          continue;
        }
        buf.write(c);
        i++;
        continue;
      }
      buf.write(c);
      i++;
    }
    _flush();
    return out;
  }

  void _recurse(String content, QuoteKind? quote) {
    final inner = _InlineScanner(content, o, baseSem);
    // 引号内的内容：继承语义基（如斜体包对白），内层已有引号标记（嵌套引号）时保留内层
    for (final seg in inner.run()) {
      out.add(NarrativeSegment(
        seg.text,
        semantics: seg.semantics,
        quote: seg.quote ?? quote,
      ));
    }
  }

  /// 返回 true 表示已消费（包括流式虚拟闭合与字面回退）
  bool _tryEmphasis(String c, int n) {
    if (c == '_' && !_underscoreOpenerAllowed(i)) return false;
    if (n >= 3) {
      // 三连定界符 → 粗斜体（***x***）
      final close = _findEmphasisClose(i + 3, c, 3);
      if (close != -1 && close > i + 3) {
        _flush();
        _recurseStyled(s.substring(i + 3, close), {InlineSem.strong, InlineSem.emphasis});
        i = close + 3;
        return true;
      }
    }
    if (n >= 2) {
      final close = _findEmphasisClose(i + 2, c, 2);
      if (close != -1 && close > i + 2) {
        _flush();
        _recurseStyled(s.substring(i + 2, close), {InlineSem.strong});
        i = close + 2;
        return true;
      }
      if (o.streaming && i + 2 < s.length && !isWhitespace(s[i + 2])) {
        _flush();
        _recurseStyled(s.substring(i + 2), {InlineSem.strong});
        i = s.length;
        return true;
      }
      // 未闭合或空内容（终稿）→ 前两个字符按字面输出，剩余字符继续按单星规则扫描
      buf.write(c);
      buf.write(c);
      i += 2;
      return true;
    }
    // 单字符强调
    final openOk = i + 1 < s.length && !isWhitespace(s[i + 1]);
    if (!openOk) return false;
    final close = _findEmphasisClose(i + 1, c, 1);
    if (close != -1) {
      _flush();
      _recurseStyled(s.substring(i + 1, close), {InlineSem.emphasis});
      i = close + 1;
      return true;
    }
    if (o.streaming) {
      _flush();
      _recurseStyled(s.substring(i + 1), {InlineSem.emphasis});
      i = s.length;
      return true;
    }
    return false; // 字面输出单个字符
  }

  void _recurseStyled(String content, Set<InlineSem> add) {
    final inner = _InlineScanner(content, o, {...baseSem, ...add});
    for (final seg in inner.run()) {
      out.add(seg);
    }
  }

  int _runLength(String c) {
    var n = 0;
    while (i + n < s.length && s[i + n] == c) {
      n++;
    }
    return n;
  }

  /// 行内代码闭合：n 连反引号；转义不适用于围栏内（与 markdown 一致简化）
  int _findCodeClose(int from, int n) {
    final needle = '`' * n;
    var j = from;
    while (j <= s.length - n) {
      if (s.startsWith(needle, j)) return j;
      j++;
    }
    return -1;
  }

  /// 强调闭合：不要求配对字符跳过代码（markdown 语义：代码内不解析），
  /// 简化：扫描时跳过代码 span 与转义。
  int _findEmphasisClose(int from, String c, int n) {
    var j = from;
    while (j < s.length) {
      final ch = s[j];
      if (ch == r'\' && j + 1 < s.length) {
        j += 2;
        continue;
      }
      if (ch == '`') {
        final m = _runLengthAt(j, '`');
        final codeClose = _findCodeClose(j + m, m);
        j = codeClose == -1 ? j + m : codeClose + m;
        continue;
      }
      if (ch == c) {
        final run = _runLengthAt(j, c);
        if (run >= n) {
          final prevOk = j > 0 && !isWhitespace(s[j - 1]);
          if (c == '_') {
            final nextOk = j + n >= s.length || !isWordChar(s[j + n]);
            if (prevOk && nextOk) return j;
          } else if (prevOk) {
            return j;
          }
        }
        j += run;
        continue;
      }
      j++;
    }
    return -1;
  }

  /// 对白引号闭合：不跨行；跳过行内代码与转义字符
  int _findQuoteClose(int from, String closer) {
    var j = from;
    while (j < s.length) {
      final ch = s[j];
      if (ch == '\n') return -1; // 引号不跨行（与酒馆正则一致）
      if (ch == r'\' && j + 1 < s.length) {
        j += 2;
        continue;
      }
      if (ch == '`') {
        final m = _runLengthAt(j, '`');
        final codeClose = _findCodeClose(j + m, m);
        j = codeClose == -1 ? j + m : codeClose + m;
        continue;
      }
      if (s.startsWith(closer, j)) return j;
      j++;
    }
    return -1;
  }

  int _runLengthAt(int at, String c) {
    var n = 0;
    while (at + n < s.length && s[at + n] == c) {
      n++;
    }
    return n;
  }

  bool _underscoreOpenerAllowed(int at) {
    if (at + 1 >= s.length) return false;
    if (isWhitespace(s[at + 1])) return false;
    if (s[at + 1] == '_') return false;
    final prevOk = at == 0 || !isWordChar(s[at - 1]);
    return prevOk;
  }
}

bool isWhitespace(String ch) => ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r';

bool isWordChar(String ch) =>
    (ch.codeUnitAt(0) >= 0x30 && ch.codeUnitAt(0) <= 0x39) || // 0-9
    (ch.codeUnitAt(0) >= 0x41 && ch.codeUnitAt(0) <= 0x5A) || // A-Z
    (ch.codeUnitAt(0) >= 0x61 && ch.codeUnitAt(0) <= 0x7A) || // a-z
    ch == '_';

class _Fence {
  final String char;
  final int count;
  final String info;
  const _Fence(this.char, this.count, this.info);

  static _Fence? match(String line) {
    final trimmed = line.trimLeft();
    if (trimmed.length < 3) return null;
    final c = trimmed[0];
    if (c != '`' && c != '~') return null;
    var n = 0;
    while (n < trimmed.length && trimmed[n] == c) {
      n++;
    }
    if (n < 3) return null;
    final info = trimmed.substring(n).trim();
    if (c == '`' && info.contains('`')) return null;
    return _Fence(c, n, info);
  }
}
