import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/ui/narrative/narrative_style.dart';
import 'package:muse_app/ui/narrative/narrative_text.dart';

/// 视觉规范（2026-10-24）Widget 测试：
/// 三个文字层级——旁白 #AAB4BC 斜体 / 正文 #ECE9DD 常规 / 对白 #D9B97F 默认 w600，
/// 同段落混排互不污染；dialogueBold 可配置关闭；显式 **粗体** 语义保留。
void main() {
  final night = NarrativeStyle.night();

  List<(String, TextStyle?)> flatten(InlineSpan span, TextStyle? base) {
    final style = base?.merge(span.style) ?? span.style;
    final out = <(String, TextStyle?)>[];
    if (span is TextSpan) {
      final text = span.text;
      if (text != null && text.isNotEmpty) out.add((text, style));
      for (final child in span.children ?? const <InlineSpan>[]) {
        out.addAll(flatten(child, style));
      }
    }
    return out;
  }

  Future<List<(String, TextStyle?)>> pumpSpans(
    WidgetTester tester,
    String data,
    NarrativeStyle style,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: NarrativeText(data: data, style: style)),
      ),
    );
    final rich = tester.widget<RichText>(find.byType(RichText).first);
    return flatten(rich.text, null);
  }

  (String, TextStyle?) spanOf(List<(String, TextStyle?)> spans, String text) =>
      spans.firstWhere((s) => s.$1 == text, orElse: () => throw StateError('span not found: $text\n$spans'));

  testWidgets('三层级混排：旁白灰斜体 / 正文暖白常规 / 对白暖金默认 w600', (tester) async {
    final spans = await pumpSpans(tester, '她*低声*说：“站住。”然后转身离开。', night);

    final narration = spanOf(spans, '低声');
    expect(narration.$2!.color, night.narrationColor, reason: '旁白 = #AAB4BC');
    expect(narration.$2!.fontStyle, FontStyle.italic);
    expect(narration.$2!.fontWeight, isNot(FontWeight.w600), reason: '旁白不默认加粗');

    final dialogue = spanOf(spans, '站住。');
    expect(dialogue.$2!.color, night.dialogueColor, reason: '对白 = #D9B97F');
    expect(dialogue.$2!.fontWeight, FontWeight.w600, reason: '成对引号识别即默认加粗，无需 **');
    // 引号字形本身也随对白样式（着色 + 加粗）
    expect(spanOf(spans, '“').$2!.fontWeight, FontWeight.w600);

    final body = spanOf(spans, '然后转身离开。');
    expect(body.$2!.color, night.bodyColor, reason: '正文 = #ECE9DD');
    expect(body.$2!.fontWeight, isNot(FontWeight.w600),
        reason: '正文不被对白规则加粗（继承主题常规字重 w400）');
  });

  testWidgets('可配置：dialogueBold=false 时对白仅着色不加粗', (tester) async {
    final spans = await pumpSpans(
      tester,
      '她说：“站住。”',
      night.copyWith(dialogueBold: false),
    );
    final dialogue = spanOf(spans, '站住。');
    expect(dialogue.$2!.color, night.dialogueColor);
    expect(dialogue.$2!.fontWeight, isNot(FontWeight.w600));
  });

  testWidgets('Markdown 语义保留：dialogueBold=false 时对白内显式 **粗体** 仍 w600', (tester) async {
    final spans = await pumpSpans(tester, '“**站住！**”', night.copyWith(dialogueBold: false));
    final strongInQuote = spanOf(spans, '站住！');
    expect(strongInQuote.$2!.color, night.dialogueColor, reason: '对白内颜色仍随对白');
    expect(strongInQuote.$2!.fontWeight, FontWeight.w600, reason: '显式粗体语义不受开关影响');
  });

  testWidgets('日间主题同规则：对白默认 w600', (tester) async {
    final day = NarrativeStyle.daylight();
    final spans = await pumpSpans(tester, '“站住。”', day);
    final dialogue = spanOf(spans, '站住。');
    expect(dialogue.$2!.color, day.dialogueColor);
    expect(dialogue.$2!.fontWeight, FontWeight.w600);
  });

  test('沉浸模式默认策略（2026-10-24 精修）：金线默认关、加粗默认开', () {
    // 四套主题的默认值必须一致：金线 opt-in、对白 w600 默认
    for (final s in [
      NarrativeStyle.night(),
      NarrativeStyle.charcoal(),
      NarrativeStyle.restrainedNight(),
      NarrativeStyle.daylight(),
      NarrativeStyle.immersiveDefault(),
    ]) {
      expect(s.showDialogueBar, isFalse, reason: '金线默认关闭（样式策略，非删除代码）');
      expect(s.dialogueBold, isTrue, reason: '对白默认 w600');
      expect(s.justify, isTrue);
      expect(s.height, 1.8);
    }
  });

  test('主题定稿（2026-10-24）：immersiveDefault = C 克制夜页，色板锁定', () {
    final d = NarrativeStyle.immersiveDefault();
    final c = NarrativeStyle.restrainedNight();
    // 默认工厂必须与 C 完全一致
    expect(d.backgroundColor, c.backgroundColor);
    expect(d.surfaceColor, c.surfaceColor);
    expect(d.bodyColor, c.bodyColor);
    expect(d.narrationColor, c.narrationColor);
    expect(d.dialogueColor, c.dialogueColor);
    // 定稿色板逐项锁定（改动需重新走视觉评审）
    expect(d.backgroundColor, const Color(0xFF17191B));
    expect(d.surfaceColor, const Color(0xFF222528));
    expect(d.bodyColor, const Color(0xFFEAE6DE));
    expect(d.narrationColor, const Color(0xFFAAB0B4));
    expect(d.dialogueColor, const Color(0xFFD9B97F));
  });
}
