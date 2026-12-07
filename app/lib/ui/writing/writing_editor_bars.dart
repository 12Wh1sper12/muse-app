import 'package:flutter/material.dart';

import '../theme/muse_tokens.dart';

class WritingKeyboardAccessoryBar extends StatelessWidget {
  final FocusNode editorFocusNode;
  final bool forceVisible;
  final ValueChanged<String>? onInsertPunctuation;
  final VoidCallback? onFormatIndent;
  final VoidCallback onOpenAssistant;

  const WritingKeyboardAccessoryBar({
    super.key,
    required this.editorFocusNode,
    required this.forceVisible,
    required this.onInsertPunctuation,
    required this.onFormatIndent,
    required this.onOpenAssistant,
  });

  @override
  Widget build(BuildContext context) {
    final keyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;
    final palette = MusePaletteTheme.of(context);
    final duration = MuseMotion.resolve(context, MuseMotion.press);
    return ListenableBuilder(
      listenable: editorFocusNode,
      builder: (context, child) =>
          forceVisible || editorFocusNode.hasFocus || keyboardVisible
              ? child!
              : const SizedBox.shrink(),
      child: TextFieldTapRegion(
        child: Material(
          key: const Key('writing-keyboard-accessory'),
          type: MaterialType.transparency,
          child: Ink(
            decoration: BoxDecoration(
              color: palette.surface.withValues(alpha: 0.96),
              border: Border(
                top: BorderSide(color: palette.ink.withValues(alpha: 0.08)),
              ),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.only(left: MuseSpacing.s8),
                      child: Row(
                        children: [
                          for (final mark in const ['“”', '「」', '——', '……', '　　'])
                            TextButton(
                              style: TextButton.styleFrom(
                                minimumSize: const Size(44, 44),
                                visualDensity: VisualDensity.standard,
                                padding: const EdgeInsets.symmetric(horizontal: 12),
                                foregroundColor: palette.ink,
                                textStyle: MuseTypography.label,
                                animationDuration: duration,
                                splashFactory: duration == Duration.zero
                                    ? NoSplash.splashFactory
                                    : null,
                              ),
                              onPressed: onInsertPunctuation == null
                                  ? null
                                  : () => onInsertPunctuation!(mark),
                              child: Text(mark == '　　' ? '段前缩进' : mark),
                            ),
                          IconButton(
                            tooltip: '段前空两格排版',
                            constraints:
                                const BoxConstraints(minWidth: 44, minHeight: 44),
                            color: palette.ink,
                            onPressed: onFormatIndent,
                            icon: const Icon(Icons.format_indent_increase),
                          ),
                          TextButton.icon(
                            style: TextButton.styleFrom(
                              minimumSize: const Size(44, 44),
                              visualDensity: VisualDensity.standard,
                              foregroundColor: palette.ink,
                              textStyle: MuseTypography.label,
                              animationDuration: duration,
                              splashFactory: duration == Duration.zero
                                  ? NoSplash.splashFactory
                                  : null,
                            ),
                            onPressed: onOpenAssistant,
                            icon: const Icon(Icons.auto_awesome_outlined, size: 18),
                            label: const Text('助手'),
                          ),
                        ],
                      ),
                    ),
                  ),
                  SizedBox(
                    height: 24,
                    child: VerticalDivider(
                      width: 1,
                      thickness: 0.5,
                      color: palette.hairline,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(right: MuseSpacing.s4),
                    child: IconButton(
                      tooltip: '收起键盘',
                      constraints:
                          const BoxConstraints(minWidth: 44, minHeight: 44),
                      color: palette.ink,
                      onPressed: () =>
                          FocusManager.instance.primaryFocus?.unfocus(),
                      icon: const Icon(Icons.keyboard_hide_outlined),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Returns UTF-16 offsets in the revised manuscript.
TextRange? computeProposalHighlightRange(String before, String after) {
  if (before == after || after.isEmpty) return null;

  var start = 0;
  while (start < before.length &&
      start < after.length &&
      before.codeUnitAt(start) == after.codeUnitAt(start)) {
    start++;
  }
  var beforeEnd = before.length;
  var end = after.length;
  while (beforeEnd > start &&
      end > start &&
      before.codeUnitAt(beforeEnd - 1) == after.codeUnitAt(end - 1)) {
    beforeEnd--;
    end--;
  }

  if (start == end) {
    // A deletion has no new glyphs. Show the rest of that paragraph, or
    // the last remaining paragraph when the deleted text was at the end.
    if (start == after.length) {
      end = after.trimRight().length;
      if (end == 0) end = after.length;
      start = after.lastIndexOf('\n', end - 1) + 1;
      if (start == end) start = end - 1;
    } else {
      final newline = after.indexOf('\n', start + 1);
      end = newline == -1 ? after.length : newline;
    }
  }

  // Two different supplementary characters can share one UTF-16 code unit.
  bool splitsSurrogate(int offset) =>
      offset > 0 &&
      offset < after.length &&
      (after.codeUnitAt(offset) & 0xFC00) == 0xDC00 &&
      (after.codeUnitAt(offset - 1) & 0xFC00) == 0xD800;

  if (splitsSurrogate(start)) start--;
  if (splitsSurrogate(end)) end++;
  return TextRange(start: start, end: end);
}
