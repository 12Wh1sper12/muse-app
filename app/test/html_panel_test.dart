// HTML panels in messages become native panel cards. The HTML below is
// written for these tests in the shape cards ask models to produce.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/core/chat/html_panel.dart';
import 'package:muse_app/core/chat/narrative_parser.dart';
import 'package:muse_app/ui/narrative/narrative_style.dart';
import 'package:muse_app/ui/narrative/narrative_text.dart';

const _ledger = '''<div style="background: linear-gradient(#fff, #fce); padding: 8px; animation: glow 2s infinite">
  <b>今日小账本</b><br>
  心情：开心 &amp; 有点饿<br>
  <span style="color:red">好感</span>：+3
  <hr>
  <details>
    <summary>收支明细</summary>
    <ul><li>早饭 5 元</li><li>奶茶 <i>12</i> 元</li></ul>
  </details>
  <details open><summary>备注</summary>明天去市场</details>
</div>''';

String _lines(List<PanelNode> nodes) => nodes.join('\n');

void main() {
  group('HTML to panel items', () {
    test('lines, bold, rules, foldable sections and lists', () {
      final nodes = parseHtmlPanel(_ledger);
      expect(nodes.map((n) => n.kind), [
        PanelNodeKind.line,
        PanelNodeKind.line,
        PanelNodeKind.line,
        PanelNodeKind.rule,
        PanelNodeKind.details,
        PanelNodeKind.details,
      ]);
      expect(nodes[0].text, '今日小账本');
      expect(nodes[0].segments.single.semantics, {InlineSem.strong});
      expect(nodes[1].text, '心情：开心 & 有点饿');
      expect(nodes[2].text, '好感：+3');
      final money = nodes[4];
      expect(money.text, '收支明细');
      expect(money.open, isFalse);
      expect(money.children.map((n) => n.text), ['• 早饭 5 元', '• 奶茶 12 元']);
      expect(
          money.children[1].segments
              .firstWhere((s) => s.text == '12')
              .semantics,
          {InlineSem.emphasis});
      expect(nodes[5].open, isTrue);
      expect(nodes[5].children.single.text, '明天去市场');
    });

    test('style, script and comments are dropped with their content', () {
      final nodes = parseHtmlPanel('<div><style>.a{color:red}</style>'
          '<script>steal()</script><!-- note -->可见</div>');
      expect(_lines(nodes), 'line(可见)');
    });

    test('table rows become lines with the cells side by side', () {
      final nodes = parseHtmlPanel('<table><tr><th>名字</th><th>好感</th></tr>'
          '<tr><td>阿肆</td><td>20</td></tr></table>');
      expect(nodes.map((n) => n.text), ['名字  好感', '阿肆  20']);
      expect(nodes.first.segments.first.semantics, {InlineSem.strong});
    });

    test('a section never closed still folds what it has', () {
      final nodes = parseHtmlPanel('<div><details><summary>状态</summary>饿');
      expect(nodes.single.kind, PanelNodeKind.details);
      expect(nodes.single.children.single.text, '饿');
    });

    test('loose inline tags in a paragraph', () {
      expect(stripInlineHtml('他<b>停下</b>了。<br>“走吧。”<span class="x">嗯</span>'),
          '他**停下**了。\n“走吧。”嗯');
      expect(stripInlineHtml('1 < 2 and <unknown>'), '1 < 2 and <unknown>');
    });
  });

  group('messages with a panel', () {
    test('prose, panel, prose; the style block is dropped', () {
      final text = '<style>@keyframes glow { from {opacity: 0} }</style>\n'
          '她把账本递给你。\n'
          '$_ledger\n'
          '“记好了吗？”';
      final blocks = narrativeParser.parse(text).blocks;
      expect(blocks.map((b) => b.kind),
          [BlockKind.paragraph, BlockKind.panel, BlockKind.paragraph]);
      expect(blocks[1].source, _ledger);
      expect(blocks.first.segments.map((s) => s.text).join(), '她把账本递给你。');
    });

    test('a panel still being written closes at the end of the text', () {
      final blocks = narrativeParser
          .parse('开始。\n<div><b>状态</b><br>体力：', options: const NarrativeParseOptions(streaming: true))
          .blocks;
      expect(blocks.map((b) => b.kind), [BlockKind.paragraph, BlockKind.panel]);
      expect(blocks[1].panel.map((n) => n.text), ['状态', '体力：']);
    });

    test('an html code block stays code', () {
      final blocks = narrativeParser.parse('```html\n<div>x</div>\n```').blocks;
      expect(blocks.single.kind, BlockKind.codeBlock);
    });

    test('a summary left open ends with its details, as in a browser', () {
      final nodes =
          parseHtmlPanel('<div><details><summary>状态</details><p>HP 10</p><p>MP 5</p></div>');
      expect(nodes.map((n) => n.kind),
          [PanelNodeKind.details, PanelNodeKind.line, PanelNodeKind.line]);
      expect(nodes.first.text, '状态');
      expect(nodes.skip(1).map((n) => n.text), ['HP 10', 'MP 5']);
      // Also when the text simply ends inside the summary.
      expect(parseHtmlPanel('<details><summary>标题').single.text, '标题');
    });

    test('prose on the same line as a dropped tag is kept', () {
      for (final text in [
        '<style>.hp{color:red}</style>她推开门，走了进去。',
        '<meta charset="utf-8">她推开门，走了进去。',
        '<link rel="stylesheet" href="x.css">她推开门，走了进去。',
      ]) {
        final blocks = narrativeParser.parse(text).blocks;
        expect(blocks.single.kind, BlockKind.paragraph, reason: text);
        expect(blocks.single.segments.map((s) => s.text).join(), '她推开门，走了进去。',
            reason: text);
      }
      // A style block over several lines: the text after it still shows.
      final blocks =
          narrativeParser.parse('<style>\n.a{}\n</style>她笑了。\n后来。').blocks;
      expect(blocks.single.segments.map((s) => s.text).join(), '她笑了。\n后来。');
    });

    test('prose after a panel on its closing line stays outside the panel', () {
      final blocks =
          narrativeParser.parse('<div><b>状态</b><br>体力：9</div>她喘了口气。').blocks;
      expect(blocks.map((b) => b.kind), [BlockKind.panel, BlockKind.paragraph]);
      expect(blocks.first.panel.map((n) => n.text), ['状态', '体力：9']);
      expect(blocks.first.source, '<div><b>状态</b><br>体力：9</div>');
      expect(blocks.last.segments.map((s) => s.text).join(), '她喘了口气。');
      // Two panels on one line are two panels.
      final two = narrativeParser.parse('<div>甲</div><div>乙</div>').blocks;
      expect(two.map((b) => b.panel.single.text), ['甲', '乙']);
    });

    test('plain text of a panel reads its lines', () {
      final result = narrativeParser.parse('<div>甲<br>乙</div>');
      expect(result.plainText, '甲\n乙');
    });
  });

  group('panel card', () {
    Future<void> pump(WidgetTester tester, String text) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: NarrativeText(
              data: text,
              style: NarrativeStyle.reading(Brightness.light),
            ),
          ),
        ),
      ));
    }

    testWidgets('shows lines, folds sections and shows the source on request',
        (tester) async {
      await pump(tester, '她把账本递给你。\n$_ledger');
      expect(find.byKey(const Key('narrative-panel')), findsOneWidget);
      expect(find.textContaining('今日小账本'), findsOneWidget);
      expect(find.textContaining('linear-gradient'), findsNothing);
      // Closed by default; <details open> starts open.
      expect(find.textContaining('早饭'), findsNothing);
      expect(find.textContaining('明天去市场'), findsOneWidget);

      await tester.tap(find.textContaining('收支明细'));
      await tester.pumpAndSettle();
      expect(find.textContaining('早饭'), findsOneWidget);

      await tester.tap(find.byKey(const Key('narrative-panel-source')));
      await tester.pumpAndSettle();
      final source = tester.widget<SelectableText>(
          find.byKey(const Key('narrative-panel-source-text')));
      expect(source.data, _ledger);
      expect(find.text('收起源码'), findsOneWidget);
    });
  });
}
