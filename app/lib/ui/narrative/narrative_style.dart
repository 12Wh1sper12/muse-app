/// NarrativeStyle：叙事渲染的主题 token（色板为 2026-10-24 用户定稿值）。
///
/// P0-b 自 experiments/narrative_text_lab 迁入；字体默认指向随包分发的
/// NotoSansSC / NotoSansMono（SIL OFL 1.1，见 assets/fonts/OFL-*.txt）。
library;

import 'package:flutter/material.dart';

import 'package:muse_app/core/chat/narrative_parser.dart';

import '../theme/muse_tokens.dart';

@immutable
class NarrativeStyle {
  /// 正文（暖白 = D2 `--ink`）
  final Color bodyColor;

  /// 旁白/动作 *斜体*（灰）
  final Color narrationColor;

  /// 对白默认色（暖金 = D2 `--accent`），可被 [quoteColorOverrides] 按引号类别覆盖
  final Color dialogueColor;

  /// 六类引号可配置着色（null 项回退 [dialogueColor]）
  final Map<QuoteKind, Color>? quoteColorOverrides;

  /// 行内代码文字色
  final Color codeColor;

  /// 行内/块代码背景
  final Color codeBackground;

  /// 引用块左线与底色
  final Color blockquoteBarColor;
  final Color blockquoteBackground;

  /// 对白段左金线色（仅"整段皆为对白"的独立对白段绘制，混合段落不画）
  final Color dialogueBarColor;

  /// 是否绘制对白段金线。
  /// **沉浸角色扮演模式默认关闭**（2026-10-24 视觉精修：金线造成分块感，
  /// 破坏连续阅读；即使一条回复出现二十段对白也不应满屏金线）。
  /// 通过样式策略管理而非删除绘制代码，用户可手动开启（opt-in）。
  /// 引用块（blockquote）的装饰线独立于本开关，始终可用以区分特殊引用。
  final bool showDialogueBar;

  /// 对白（成对引号识别）默认加粗（FontWeight.w600）。
  /// 视觉规范（2026-10-24）：对白被引号识别后即自动金色+加粗，无需模型输出 `**`；
  /// 可配置关闭（关闭后对白仅着色不加粗，对白内显式 `**粗体**` 仍保持加粗）。
  final bool dialogueBold;

  final bool cjkNoItalic;
  final FontWeight dialogueWeight;
  final TextHeightBehavior? textHeightBehavior;
  final Locale? locale;

  final double fontSize;

  /// 行高（D2 默认 1.8）
  final double height;

  /// 段间距（em 倍数，基于 fontSize）
  final double paragraphSpacingEm;

  final String? fontFamily;
  final String? monoFontFamily;

  /// 段落两端对齐（D2 中文排版复核结论）
  final bool justify;

  /// 页面/阅读区背景色（主题级，供承载页与 Golden 使用，保证主题自洽）
  final Color backgroundColor;

  /// 次级容器色（工具行、分隔、面板底色的协调基准）
  final Color surfaceColor;

  const NarrativeStyle({
    required this.bodyColor,
    required this.narrationColor,
    required this.dialogueColor,
    this.quoteColorOverrides,
    required this.codeColor,
    required this.codeBackground,
    required this.blockquoteBarColor,
    required this.blockquoteBackground,
    required this.dialogueBarColor,
    this.showDialogueBar = false,
    this.dialogueBold = true,
    this.cjkNoItalic = false,
    this.dialogueWeight = FontWeight.w600,
    this.textHeightBehavior,
    this.locale,
    required this.fontSize,
    this.height = 1.8,
    this.paragraphSpacingEm = 1.05,
    this.fontFamily,
    this.monoFontFamily,
    this.justify = true,
    required this.backgroundColor,
    required this.surfaceColor,
  });

  Color quoteColorFor(QuoteKind kind) =>
      quoteColorOverrides?[kind] ?? dialogueColor;

  double get paragraphSpacing => fontSize * paragraphSpacingEm;

  /// 夜页（2026-10-24 用户定稿：正文 #ECE9DD / 旁白 #AAB4BC / 对白 #D9B97F / 背景 #0F1D2A）
  factory NarrativeStyle.night(
      {double fontSize = 16,
      String? fontFamily = 'NotoSansSC',
      String? monoFontFamily = 'NotoSansMono'}) {
    return NarrativeStyle(
      bodyColor: const Color(0xFFECE9DD),
      narrationColor: const Color(0xFFAAB4BC),
      dialogueColor: const Color(0xFFD9B97F),
      // 六种引号默认统一对白色（quoteColorOverrides 传 null 即全部回退 dialogueColor）
      codeColor: const Color(0xFF93B7BD),
      codeBackground: const Color(0xFF172A3A),
      blockquoteBarColor: const Color(0xFF93B7BD),
      blockquoteBackground: const Color(0x14223849),
      dialogueBarColor: const Color(0xFFD9B97F),
      backgroundColor: const Color(0xFF0F1D2A),
      surfaceColor: const Color(0xFF172A3A),
      fontSize: fontSize,
      fontFamily: fontFamily,
      monoFontFamily: monoFontFamily,
    );
  }

  /// 日间（2026-10-24 用户定稿：正文 #22333D / 旁白 #53666E / 对白 #7A5C26 / 背景 #EFF1EC）
  factory NarrativeStyle.daylight(
      {double fontSize = 16,
      String? fontFamily = 'NotoSansSC',
      String? monoFontFamily = 'NotoSansMono'}) {
    return NarrativeStyle(
      bodyColor: const Color(0xFF22333D),
      narrationColor: const Color(0xFF53666E),
      dialogueColor: const Color(0xFF7A5C26),
      codeColor: const Color(0xFF4A747A),
      codeBackground: const Color(0xFFE2E9E2),
      blockquoteBarColor: const Color(0xFF4A747A),
      blockquoteBackground: const Color(0x0FE2E9E2),
      dialogueBarColor: const Color(0xFF7A5C26),
      backgroundColor: const Color(0xFFEFF1EC),
      surfaceColor: const Color(0xFFFBFCF9),
      fontSize: fontSize,
      fontFamily: fontFamily,
      monoFontFamily: monoFontFamily,
    );
  }

  /// B. 中性炭黑（2026-10-24 深色对照候选）：
  /// 接近酒馆的中性深灰阅读感，零色相倾向，长时间阅读最中性。
  factory NarrativeStyle.charcoal(
      {double fontSize = 16,
      String? fontFamily = 'NotoSansSC',
      String? monoFontFamily = 'NotoSansMono'}) {
    return NarrativeStyle(
      bodyColor: const Color(0xFFE5E3DE),
      narrationColor: const Color(0xFFA6A6A6),
      dialogueColor: const Color(0xFFE0A04A),
      codeColor: const Color(0xFFA8A296),
      codeBackground: const Color(0xFF202020),
      blockquoteBarColor: const Color(0xFF8A8A80),
      blockquoteBackground: const Color(0x0DFFFFFF),
      dialogueBarColor: const Color(0xFFE0A04A),
      backgroundColor: const Color(0xFF141414),
      surfaceColor: const Color(0xFF202020),
      fontSize: fontSize,
      fontFamily: fontFamily,
      monoFontFamily: monoFontFamily,
    );
  }

  /// C. 克制夜页（2026-10-24 深色对照候选）：
  /// 保留一点 muse 的冷灰气质但大幅去蓝，介于 A 与 B 之间。
  factory NarrativeStyle.restrainedNight(
      {double fontSize = 16,
      String? fontFamily = 'NotoSansSC',
      String? monoFontFamily = 'NotoSansMono'}) {
    return NarrativeStyle(
      bodyColor: const Color(0xFFEAE6DE),
      narrationColor: const Color(0xFFAAB0B4),
      dialogueColor: const Color(0xFFD9B97F),
      codeColor: const Color(0xFF8FA39B),
      codeBackground: const Color(0xFF222528),
      blockquoteBarColor: const Color(0xFF7E938D),
      blockquoteBackground: const Color(0x0AFFFFFF),
      dialogueBarColor: const Color(0xFFD9B97F),
      backgroundColor: const Color(0xFF17191B),
      surfaceColor: const Color(0xFF222528),
      fontSize: fontSize,
      fontFamily: fontFamily,
      monoFontFamily: monoFontFamily,
    );
  }

  /// [palette] overrides the stock palette for [brightness], for pages that
  /// draw the reader in their own colours (the book chat page).
  factory NarrativeStyle.reading(Brightness brightness,
      {double fontSize = 17, MusePaletteTheme? palette}) {
    palette ??= brightness == Brightness.dark
        ? MusePaletteTheme.dark
        : MusePaletteTheme.light;
    return NarrativeStyle(
      bodyColor: palette.narration,
      narrationColor: palette.ink2,
      dialogueColor: palette.dialogue,
      dialogueWeight: FontWeight.w500,
      cjkNoItalic: true,
      textHeightBehavior: museTextHeightBehavior,
      locale: MuseTypography.locale,
      codeColor: palette.ink2,
      codeBackground: palette.surface2,
      blockquoteBarColor: palette.ink2,
      blockquoteBackground: palette.surface,
      dialogueBarColor: palette.dialogue,
      backgroundColor: palette.canvas,
      surfaceColor: palette.surface,
      fontSize: fontSize,
      height: 1.7,
      fontFamily: MuseTypography.fontFamily,
      monoFontFamily: 'NotoSansMono',
      justify: false,
    );
  }

  /// **沉浸角色扮演模式的正式默认主题（2026-10-24 用户定稿 = C 克制夜页）。**
  ///
  /// 色板固定：背景 #17191B / 次级容器 #222528 / 正文 #EAE6DE /
  /// 斜体旁白 #AAB0B4 / 对白 #D9B97F（默认 FontWeight.w600）；
  /// 对白金线默认关闭（showDialogueBar=false，用户可手动开启）。
  /// A 夜页 / B 中性炭黑保留为备选（night() / charcoal()），日间不变。
  /// 正式 Chat 页面应通过本工厂取默认样式。
  factory NarrativeStyle.immersiveDefault(
      {double fontSize = 16,
      String? fontFamily = 'NotoSansSC',
      String? monoFontFamily = 'NotoSansMono'}) {
    return NarrativeStyle.restrainedNight(
      fontSize: fontSize,
      fontFamily: fontFamily,
      monoFontFamily: monoFontFamily,
    );
  }

  NarrativeStyle copyWith({
    Color? bodyColor,
    Color? narrationColor,
    Color? dialogueColor,
    Map<QuoteKind, Color>? quoteColorOverrides,
    Color? codeColor,
    Color? codeBackground,
    Color? blockquoteBarColor,
    Color? blockquoteBackground,
    Color? dialogueBarColor,
    bool? showDialogueBar,
    bool? dialogueBold,
    bool? cjkNoItalic,
    FontWeight? dialogueWeight,
    TextHeightBehavior? textHeightBehavior,
    Locale? locale,
    double? fontSize,
    double? height,
    double? paragraphSpacingEm,
    String? fontFamily,
    String? monoFontFamily,
    bool? justify,
    Color? backgroundColor,
    Color? surfaceColor,
  }) {
    return NarrativeStyle(
      bodyColor: bodyColor ?? this.bodyColor,
      narrationColor: narrationColor ?? this.narrationColor,
      dialogueColor: dialogueColor ?? this.dialogueColor,
      quoteColorOverrides: quoteColorOverrides ?? this.quoteColorOverrides,
      codeColor: codeColor ?? this.codeColor,
      codeBackground: codeBackground ?? this.codeBackground,
      blockquoteBarColor: blockquoteBarColor ?? this.blockquoteBarColor,
      blockquoteBackground: blockquoteBackground ?? this.blockquoteBackground,
      dialogueBarColor: dialogueBarColor ?? this.dialogueBarColor,
      showDialogueBar: showDialogueBar ?? this.showDialogueBar,
      dialogueBold: dialogueBold ?? this.dialogueBold,
      cjkNoItalic: cjkNoItalic ?? this.cjkNoItalic,
      dialogueWeight: dialogueWeight ?? this.dialogueWeight,
      textHeightBehavior: textHeightBehavior ?? this.textHeightBehavior,
      locale: locale ?? this.locale,
      fontSize: fontSize ?? this.fontSize,
      height: height ?? this.height,
      paragraphSpacingEm: paragraphSpacingEm ?? this.paragraphSpacingEm,
      fontFamily: fontFamily ?? this.fontFamily,
      monoFontFamily: monoFontFamily ?? this.monoFontFamily,
      justify: justify ?? this.justify,
      backgroundColor: backgroundColor ?? this.backgroundColor,
      surfaceColor: surfaceColor ?? this.surfaceColor,
    );
  }
}
