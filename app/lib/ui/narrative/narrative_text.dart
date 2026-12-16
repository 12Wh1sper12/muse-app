/// NarrativeText：叙事富文本 Widget（原生 Flutter Widgets，不用 WebView）。
///
/// 消息里的 HTML 面板画成原生面板卡片（[NarrativePanelCard]），不执行网页。
///
/// P0-b 自 experiments/narrative_text_lab 迁入，并按 2026-10-24 视觉规范细化：
/// - 颜色优先级与酒馆默认一致：对白 > 语义色 > 正文；
/// - 对白（成对引号识别）默认 FontWeight.w600（style.dialogueBold 可关）；
/// - 对白内斜体保持斜体字形但继承对白色（对应 `.mes_text q em { color: inherit }`）；
/// - **对白金线只画在"整段皆为对白"的独立对白段**：混合段落（旁白+对白同段）不画，
///   避免满屏金线破坏文本连续性（用户 2026-10-24 初步偏好，待真机对照定稿）；
///   可经 style.showDialogueBar 全局关闭。
library;

import 'package:flutter/material.dart';

import 'package:muse_app/core/chat/narrative_parser.dart';
import 'narrative_panel.dart';
import 'narrative_style.dart';

/// 富文本叙事正文。
///
/// 整文构造器的 [data] 为模型原始输出，可通过 [rawText] 取回用于复制。
/// [NarrativeText.block] 仅绘制已解析块；宿主须保留并复制原始消息内容。
/// [streaming] 为 true 时启用未闭合语法容错（虚拟闭合，渲染稳定）。
class NarrativeText extends StatelessWidget {
  final String data;
  final NarrativeStyle style;
  final bool streaming;
  final NarrativeParseOptions? parseOptions;
  final TextScaler textScaler;

  /// 是否包一层 SelectionArea（渲染文本可选中复制）
  final bool selectable;

  /// Optional already-parsed block for lazy chat slivers. The original parser,
  /// span styling and whole-document constructor remain the same.
  final NarrativeBlock? block;

  const NarrativeText({
    super.key,
    required this.data,
    required this.style,
    this.streaming = false,
    this.parseOptions,
    this.textScaler = TextScaler.noScaling,
    this.selectable = false,
  }) : block = null;

  const NarrativeText.block({
    super.key,
    required NarrativeBlock this.block,
    required this.style,
    this.textScaler = TextScaler.noScaling,
    this.selectable = false,
  }) : data = '', streaming = false, parseOptions = null;

  /// 整文构造器的原始文本；block 构造器返回空字符串，复制由宿主管理。
  String get rawText => data;

  @override
  Widget build(BuildContext context) {
    if (block case final parsed?) {
      final child = _buildBlock(parsed);
      return selectable ? SelectionArea(child: child) : child;
    }
    final options = (parseOptions ?? const NarrativeParseOptions()).copyWith(streaming: streaming);
    final result = narrativeParser.parse(data, options: options);

    final children = <Widget>[];
    for (final block in result.blocks) {
      if (children.isNotEmpty) {
        children.add(SizedBox(height: style.paragraphSpacing));
      }
      children.add(_buildBlock(block));
    }
    if (children.isEmpty) {
      children.add(const SizedBox.shrink());
    }

    final column = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
    return selectable ? SelectionArea(child: column) : column;
  }

  Widget _buildBlock(NarrativeBlock block) {
    switch (block.kind) {
      // 网页块在网页框接上之前照旧按代码块显示。
      case BlockKind.codeBlock:
      case BlockKind.web:
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: style.codeBackground,
            borderRadius: BorderRadius.circular(6),
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Text(
              block.codeText,
              textScaler: textScaler,
              textHeightBehavior: style.textHeightBehavior,
              style: TextStyle(
                fontSize: style.fontSize * 0.92,
                height: style.height,
                color: style.codeColor,
                fontFamily: style.monoFontFamily,
                fontFamilyFallback: [
                  if (style.fontFamily != null) style.fontFamily!,
                ],
                locale: style.locale,
                leadingDistribution: style.textHeightBehavior?.leadingDistribution,
              ),
            ),
          ),
        );
      case BlockKind.blockquote:
        return Container(
          decoration: BoxDecoration(
            border: Border(left: BorderSide(color: style.blockquoteBarColor, width: 3)),
            color: style.blockquoteBackground,
          ),
          padding: const EdgeInsets.only(left: 10),
          child: _segmentsText(block.segments, indent: 0),
        );
      case BlockKind.panel:
        return NarrativePanelCard(
          block: block,
          style: style,
          textScaler: textScaler,
          line: _segmentsText,
        );
      case BlockKind.paragraph:
        if (style.showDialogueBar && _isPureDialogueBlock(block)) {
          // 独立对白段：左 2px 金线（混合段落不画，见类文档）
          return Container(
            decoration: BoxDecoration(
              border: Border(left: BorderSide(color: style.dialogueBarColor, width: 2)),
            ),
            padding: const EdgeInsets.only(left: 10),
            child: _segmentsText(block.segments),
          );
        }
        return _segmentsText(block.segments);
    }
  }

  /// "独立对白段"：所有非空白内容都处于对白引号内。
  /// 混合段落（旁白+对白同段）返回 false，不绘制金线。
  static bool _isPureDialogueBlock(NarrativeBlock block) {
    var hasQuote = false;
    for (final seg in block.segments) {
      if (seg.text.trim().isEmpty) continue;
      if (seg.quote == null) return false;
      hasQuote = true;
    }
    return hasQuote;
  }

  Widget _segmentsText(List<NarrativeSegment> segments, {double indent = 0}) {
    return Text.rich(
      TextSpan(children: [for (final s in segments) _spanFor(s)]),
      textScaler: textScaler,
      textHeightBehavior: style.textHeightBehavior,
      textAlign: style.justify ? TextAlign.justify : TextAlign.start,
      style: TextStyle(
        fontSize: style.fontSize,
        height: style.height,
        color: style.bodyColor,
        fontFamily: style.fontFamily,
        locale: style.locale,
        leadingDistribution: style.textHeightBehavior?.leadingDistribution,
      ),
    );
  }

  static final _cjkPattern = RegExp(
    r'[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Hangul}]',
    unicode: true,
  );

  TextSpan _spanFor(NarrativeSegment seg) {
    final sems = seg.semantics;
    final isCode = sems.contains(InlineSem.code);
    final isEm = sems.contains(InlineSem.emphasis);
    final isStrong = sems.contains(InlineSem.strong);

    // 颜色优先级：对白 > 代码 > 斜体(旁白) > 正文（酒馆同构）
    Color color;
    if (seg.quote != null) {
      color = style.quoteColorFor(seg.quote!);
    } else if (isCode) {
      color = style.codeColor;
    } else if (isEm) {
      color = style.narrationColor;
    } else {
      color = style.bodyColor;
    }

    final italic =
        isEm && (!style.cjkNoItalic || !_cjkPattern.hasMatch(seg.text));
    final weight = isStrong
        ? FontWeight.w600
        : seg.quote != null && style.dialogueBold
            ? style.dialogueWeight
            : null;

    return TextSpan(
      text: seg.text,
      style: TextStyle(
        color: color,
        fontWeight: weight,
        fontStyle: italic ? FontStyle.italic : (isEm ? FontStyle.normal : null),
        fontVariations: style.textHeightBehavior != null && weight != null
            ? [FontVariation('wght', weight.value.toDouble())]
            : null,
        backgroundColor: isCode ? style.codeBackground : null,
        fontFamily: isCode ? style.monoFontFamily : style.fontFamily,
        fontFamilyFallback: isCode && style.fontFamily != null ? [style.fontFamily!] : null,
        fontSize: isCode ? style.fontSize * 0.92 : null,
      ),
    );
  }
}
