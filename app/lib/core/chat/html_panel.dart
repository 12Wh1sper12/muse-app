/// 消息里的 HTML 面板 → 原生面板卡片的数据（纯 Dart，不渲染网页）。
///
/// 很多卡让模型在回复里输出一段 HTML 状态栏或小账本。这里只取结构和文字：
/// - 块级标签、`<br>` → 换行；`<li>` 前加圆点；表格一行一行，单元格用空格隔开；
/// - `<b>` `<strong>` `<h1>`…`<h6>` → 加粗，`<i>` `<em>` → 斜体；
/// - `<details>` / `<summary>` → 可折叠的一节，`open` 属性决定初始展开；
/// - `<hr>` → 分隔线；
/// - `<style>` `<script>` 等连同内容丢掉；行内 CSS、颜色、动画一律忽略；
/// - 不认识的标签去掉，保留里面的文字。
///
/// 原文由调用方保留（复制、查看源码都用原文）。
library;

import 'narrative_parser.dart';

/// 面板里的一项。
enum PanelNodeKind {
  /// 一行文字。
  line,

  /// 可折叠的一节：[summary] 是标题，[children] 是内容。
  details,

  /// 分隔线。
  rule,
}

class PanelNode {
  final PanelNodeKind kind;

  /// line：这一行的文字段；details：标题。
  final List<NarrativeSegment> segments;

  /// details 的内容。
  final List<PanelNode> children;

  /// details 是否默认展开（`<details open>`）。
  final bool open;

  const PanelNode.line(this.segments)
      : kind = PanelNodeKind.line,
        children = const [],
        open = false;
  const PanelNode.details(this.segments, this.children, {this.open = false})
      : kind = PanelNodeKind.details;
  const PanelNode.rule()
      : kind = PanelNodeKind.rule,
        segments = const [],
        children = const [],
        open = false;

  /// 这一项的纯文字（details 只取标题）。
  String get text => segments.map((s) => s.text).join();

  @override
  String toString() => switch (kind) {
        PanelNodeKind.line => 'line($text)',
        PanelNodeKind.rule => 'rule',
        PanelNodeKind.details => 'details($text, $children, open: $open)',
      };
}

/// 一段消息开头是这些标签时，整段当作面板。
const panelBlockTags = {
  'div', 'details', 'table', 'section', 'article', 'aside', 'header', //
  'footer', 'center', 'ul', 'ol', 'dl', 'figure', 'nav', 'main', 'fieldset',
};

/// 连同内容一起丢掉的标签。
const _droppedTags = {
  'style', 'script', 'head', 'title', 'template', 'noscript', 'iframe', //
  'svg', 'canvas', 'audio', 'video', 'object', 'button', 'select', 'textarea',
};

/// 只占一行、没有结束标签的标签。
const _voidTags = {
  'br', 'hr', 'img', 'input', 'meta', 'link', 'wbr', 'source', 'col', 'area',
};

const _lineBreakTags = {
  'div', 'p', 'section', 'article', 'aside', 'header', 'footer', 'center',
  'ul', 'ol', 'dl', 'dt', 'dd', 'li', 'table', 'thead', 'tbody', 'tfoot',
  'tr', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'blockquote', 'pre', 'figure',
  'figcaption', 'nav', 'main', 'fieldset', 'legend', 'form', 'caption',
};

const _boldTags = {'b', 'strong', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'th'};
const _italicTags = {'i', 'em', 'cite', 'var'};

/// 行首这些标签（可以是结束标签）说明这是 HTML，不是普通叙事。
final _blockStart = RegExp(r'^\s*<(/?)([a-zA-Z][a-zA-Z0-9-]*)(?=[\s>/])');

final _token = RegExp(
    r'''<!--[\s\S]*?(?:-->|$)|<(/?)([a-zA-Z][a-zA-Z0-9-]*)((?:[^>"']|"[^"]*"|'[^']*')*)>''');

/// 这一行是否开始一个面板块（开头是 [panelBlockTags] 里的标签）。
bool startsPanelBlock(String line) {
  final m = _blockStart.firstMatch(line);
  if (m == null || m.group(1) == '/') return false;
  return panelBlockTags.contains(m.group(2)!.toLowerCase());
}

/// 这一行是否只是要丢掉的样式或脚本块的开头。
bool startsDroppedBlock(String line) {
  final m = _blockStart.firstMatch(line);
  if (m == null || m.group(1) == '/') return false;
  final tag = m.group(2)!.toLowerCase();
  return tag == 'style' || tag == 'script' || tag == 'link' || tag == 'meta';
}

/// 从 [lines] 的 [start] 行起，HTML 块到哪一行结束（不含）。
///
/// 按开始标签的配对数到归零为止；一直没闭合就到末尾（流式时相当于虚拟闭合，
/// 定稿时和浏览器一样自动补齐）。
int panelBlockEnd(List<String> lines, int start) =>
    panelBlockSpan(lines, start).end;

/// 和 [panelBlockEnd] 一样找块的结尾，另外给出最后一行里块结束之后剩下的
/// 文字（[rest]）。块和正文写在同一行时（`</div>她推开门。`），剩下的部分
/// 要还给正文，不能跟着块一起丢掉或吞进面板。
({int end, String rest}) panelBlockSpan(List<String> lines, int start) {
  final first = _blockStart.firstMatch(lines[start])!;
  final tag = first.group(2)!.toLowerCase();
  if (_voidTags.contains(tag)) {
    final line = lines[start];
    final at = line.indexOf('<');
    final token = _token.matchAsPrefix(line, at);
    return (end: start + 1, rest: token == null ? '' : line.substring(token.end));
  }
  final marks = RegExp('<(/?)$tag(?=[\\s>/])[^>]*>?', caseSensitive: false);
  var depth = 0;
  for (var i = start; i < lines.length; i++) {
    final line = lines[i];
    for (final m in marks.allMatches(line)) {
      depth += m.group(1) == '/' ? -1 : 1;
      if (depth <= 0) return (end: i + 1, rest: line.substring(m.end));
    }
  }
  return (end: lines.length, rest: '');
}

/// 把一段 HTML 转成面板项。
List<PanelNode> parseHtmlPanel(String html) => _PanelBuilder(html).build();

/// 段落里零散的行内标签：换行标签变成换行，其它认识的标签去掉、留文字。
/// 粗体、斜体换成 Markdown 记号，交给叙事解析器。
String stripInlineHtml(String text) {
  if (!text.contains('<')) return text;
  return text.replaceAllMapped(_token, (m) {
    final whole = m.group(0)!;
    if (whole.startsWith('<!--')) return '';
    final tag = m.group(2)!.toLowerCase();
    if (!_inlineTags.contains(tag)) return whole;
    if (tag == 'br') return '\n';
    if (_boldTags.contains(tag)) return '**';
    if (_italicTags.contains(tag)) return '*';
    return '';
  });
}

const _inlineTags = {
  'br', 'b', 'strong', 'i', 'em', 'u', 's', 'del', 'span', 'font', 'small',
  'big', 'sup', 'sub', 'mark', 'a', 'p', 'center', 'cite', 'var', 'q', 'ins',
  'abbr', 'code', 'kbd', 'img',
};

String decodeHtmlEntities(String text) {
  if (!text.contains('&')) return text;
  return text.replaceAllMapped(
      RegExp(r'&(#[0-9]+|#[xX][0-9a-fA-F]+|[a-zA-Z]+);'), (m) {
    final body = m.group(1)!;
    if (body.startsWith('#')) {
      final hex = body.length > 1 && (body[1] == 'x' || body[1] == 'X');
      final code = int.tryParse(body.substring(hex ? 2 : 1), radix: hex ? 16 : 10);
      if (code == null || code <= 0 || code > 0x10FFFF) return m.group(0)!;
      return String.fromCharCode(code);
    }
    return switch (body) {
          'nbsp' => ' ',
          'lt' => '<',
          'gt' => '>',
          'amp' => '&',
          'quot' => '"',
          'apos' => "'",
          'middot' => '·',
          'hellip' => '…',
          'mdash' => '—',
          'ndash' => '–',
          'times' => '×',
          'copy' => '©',
          _ => null,
        } ??
        m.group(0)!;
  });
}

class _Container {
  final List<PanelNode> nodes = [];
  final List<NarrativeSegment> summary = [];
  final bool open;
  final bool isDetails;
  _Container({this.open = false, this.isDetails = false});
}

class _PanelBuilder {
  final String html;
  final _stack = <_Container>[_Container()];
  final _line = <NarrativeSegment>[];
  var _bold = 0;
  var _italic = 0;
  var _inSummary = false;
  var _cellCount = 0;

  _PanelBuilder(this.html);

  _Container get _top => _stack.last;

  List<PanelNode> build() {
    var pos = 0;
    String? dropping;
    var dropDepth = 0;
    for (final m in _token.allMatches(html)) {
      if (dropping == null && m.start > pos) {
        _text(html.substring(pos, m.start));
      }
      pos = m.end;
      final whole = m.group(0)!;
      if (whole.startsWith('<!--')) continue;
      final closing = m.group(1) == '/';
      final tag = m.group(2)!.toLowerCase();
      if (dropping != null) {
        if (tag == dropping) dropDepth += closing ? -1 : 1;
        if (dropDepth <= 0) dropping = null;
        continue;
      }
      if (_droppedTags.contains(tag)) {
        if (!closing && !(m.group(3) ?? '').trimRight().endsWith('/')) {
          dropping = tag;
          dropDepth = 1;
        }
        continue;
      }
      if (closing) {
        _close(tag);
      } else {
        final attributes = m.group(3) ?? '';
        _open(tag, attributes);
        // <div/> opens and closes at once.
        if (!_voidTags.contains(tag) && attributes.trimRight().endsWith('/')) {
          _close(tag);
        }
      }
    }
    if (dropping == null && pos < html.length) _text(html.substring(pos));
    _inSummary = false;
    _endLine();
    while (_stack.length > 1) {
      _closeDetails();
    }
    return _stack.single.nodes;
  }

  void _open(String tag, String attributes) {
    switch (tag) {
      case 'br':
        _endLine(force: true);
      case 'hr':
        _endLine();
        _top.nodes.add(const PanelNode.rule());
      case 'details':
        _endLine();
        _stack.add(_Container(
            open: RegExp(r'(^|\s)open(\s|=|$)', caseSensitive: false)
                .hasMatch(attributes),
            isDetails: true));
      case 'summary':
        _endLine();
        _inSummary = true;
      case 'li':
        _endLine();
        _line.add(const NarrativeSegment('• '));
      case 'tr':
        _endLine();
        _cellCount = 0;
      case 'td' || 'th':
        if (_cellCount++ > 0 && _line.isNotEmpty) {
          _line.add(const NarrativeSegment('  '));
        }
        if (tag == 'th') _bold++;
      default:
        if (_lineBreakTags.contains(tag)) _endLine();
        if (_boldTags.contains(tag)) _bold++;
        if (_italicTags.contains(tag)) _italic++;
    }
  }

  void _close(String tag) {
    switch (tag) {
      case 'details':
        // 没闭合的 <summary> 到这里也结束，和浏览器一样。
        _inSummary = false;
        _endLine();
        if (_top.isDetails) _closeDetails();
      case 'summary':
        _inSummary = false;
      case 'th':
        if (_bold > 0) _bold--;
      default:
        if (_lineBreakTags.contains(tag)) _endLine();
        if (_boldTags.contains(tag) && _bold > 0) _bold--;
        if (_italicTags.contains(tag) && _italic > 0) _italic--;
    }
  }

  void _closeDetails() {
    final done = _stack.removeLast();
    _top.nodes.add(PanelNode.details(
        _trimmed(done.summary).isEmpty
            ? const [NarrativeSegment('详情')]
            : _trimmed(done.summary),
        done.nodes,
        open: done.open));
  }

  void _text(String raw) {
    final text = decodeHtmlEntities(raw.replaceAll(RegExp(r'\s+'), ' '));
    if (text.isEmpty) return;
    if (text.trim().isEmpty && _line.isEmpty && !_inSummary) return;
    final sems = <InlineSem>{
      if (_bold > 0) InlineSem.strong,
      if (_italic > 0) InlineSem.emphasis,
    };
    final target = _inSummary ? _top.summary : _line;
    if (target.isNotEmpty &&
        target.last.semantics.length == sems.length &&
        target.last.semantics.containsAll(sems)) {
      target.last = NarrativeSegment(target.last.text + text, semantics: sems);
    } else {
      target.add(NarrativeSegment(text, semantics: sems));
    }
  }

  void _endLine({bool force = false}) {
    if (_inSummary) return;
    final segments = _trimmed(_line);
    _line.clear();
    if (segments.isEmpty) {
      if (force &&
          _top.nodes.isNotEmpty &&
          _top.nodes.last.kind == PanelNodeKind.line &&
          _top.nodes.last.segments.isNotEmpty) {
        // <br><br> leaves one empty line, the way a browser shows it.
        _top.nodes.add(const PanelNode.line([]));
      }
      return;
    }
    _top.nodes.add(PanelNode.line(segments));
  }

  /// 去掉首尾空白，丢掉空段。
  static List<NarrativeSegment> _trimmed(List<NarrativeSegment> segments) {
    final out = [
      for (final s in segments)
        if (s.text.isNotEmpty) s,
    ];
    while (out.isNotEmpty && out.first.text.trim().isEmpty) {
      out.removeAt(0);
    }
    while (out.isNotEmpty && out.last.text.trim().isEmpty) {
      out.removeLast();
    }
    if (out.isEmpty) return const [];
    final first = out.first;
    out[0] = NarrativeSegment(first.text.trimLeft(), semantics: first.semantics);
    final last = out.last;
    out[out.length - 1] =
        NarrativeSegment(last.text.trimRight(), semantics: last.semantics);
    return [
      for (final s in out)
        if (s.text.isNotEmpty) s,
    ];
  }
}
