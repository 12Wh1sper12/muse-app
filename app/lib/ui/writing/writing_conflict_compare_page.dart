import 'package:flutter/material.dart';

import '../../application/writing_workbench.dart';
import '../components/muse_components.dart';
import '../theme/muse_tokens.dart';

class WritingConflictComparePage extends StatelessWidget {
  final String chapterTitle;
  final WritingChapterSummary? remote;
  final String draftContent;

  const WritingConflictComparePage({
    super.key,
    required this.chapterTitle,
    required this.remote,
    required this.draftContent,
  });

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final latest = remote;
    final before = latest?.content.split('\n') ?? const <String>[];
    final after = draftContent.split('\n');
    return Scaffold(
      key: const Key('writing-conflict-page'),
      backgroundColor: palette.canvas,
      appBar: AppBar(
        backgroundColor: palette.canvas,
        foregroundColor: palette.ink,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        title: Text(
          '对照章节修订',
          style: MuseTypography.sectionTitle.copyWith(color: palette.ink),
        ),
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 860),
            child: ListView(
              padding: EdgeInsets.all(
                MuseSpacing.pageHorizontal(MediaQuery.sizeOf(context).width),
              ),
              children: [
                if (latest == null)
                  const MuseInlineStatusBanner(
                    tone: MuseStatusTone.danger,
                    message: '当前章节读取失败',
                  )
                else
                  MuseInlineStatusBanner(
                    tone: MuseStatusTone.warn,
                    message: '章节《$chapterTitle》已有更新的修订（r${latest.revision}），'
                        '请对照后选择保留方式。',
                  ),
                const SizedBox(height: MuseSpacing.s16),
                if (latest == null)
                  WritingParagraphComparison(
                    revised: WritingComparisonText(
                      label: '当前草稿',
                      tone: palette.ok,
                      text: draftContent,
                    ),
                  )
                else
                  for (var index = 0;
                      index < before.length || index < after.length;
                      index++) ...[
                    if (index < before.length &&
                        index < after.length &&
                        before[index] == after[index])
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: MuseSpacing.s16,
                        ),
                        child: WritingComparisonText(text: before[index]),
                      )
                    else
                      WritingParagraphComparison(
                        original: WritingComparisonText(
                          label: '最新正文 · 修订 ${latest.revision}',
                          tone: palette.warn,
                          text: index < before.length ? before[index] : '（空）',
                        ),
                        revised: WritingComparisonText(
                          label: '当前草稿',
                          tone: palette.ok,
                          text: index < after.length ? after[index] : '（空）',
                        ),
                      ),
                    const SizedBox(height: MuseSpacing.s12),
                  ],
              ],
            ),
          ),
        ),
      ),
      bottomNavigationBar: WritingComparisonActions(
        secondaryLabel: '另存为新章节',
        onSecondary: () => Navigator.pop(context, false),
        primaryLabel: latest == null ? null : '以当前草稿覆盖最新修订',
        onPrimary: () => Navigator.pop(context, true),
        destructive: true,
      ),
    );
  }
}

class WritingComparisonText extends StatelessWidget {
  final String text;
  final String? label;
  final MuseSemanticColor? tone;

  const WritingComparisonText({
    super.key,
    required this.text,
    this.label,
    this.tone,
  }) : assert(label == null || tone != null);

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (label case final heading?) ...[
          DecoratedBox(
            decoration: BoxDecoration(
              color: tone!.tint,
              borderRadius: MuseRadii.fieldBorder,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: MuseSpacing.s8,
                vertical: MuseSpacing.s4,
              ),
              child: Text(
                heading,
                style: MuseTypography.label.copyWith(color: tone!.fg),
              ),
            ),
          ),
          const SizedBox(height: MuseSpacing.s8),
        ],
        SelectableText(
          text,
          textHeightBehavior: museTextHeightBehavior,
          style: MuseTypography.reading.copyWith(color: palette.narration),
        ),
      ],
    );
  }
}

class WritingParagraphComparison extends StatelessWidget {
  final WritingComparisonText? original;
  final WritingComparisonText revised;

  const WritingParagraphComparison({
    super.key,
    this.original,
    required this.revised,
  });

  @override
  Widget build(BuildContext context) {
    final before = original;
    return LayoutBuilder(
      builder: (context, constraints) => MuseSurfaceBox(
        padding: const EdgeInsets.all(MuseSpacing.s16),
        child: before == null
            ? revised
            : constraints.maxWidth >= 650
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: before),
                      const SizedBox(width: MuseSpacing.s20),
                      Expanded(child: revised),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      before,
                      const SizedBox(height: MuseSpacing.s16),
                      revised,
                    ],
                  ),
      ),
    );
  }
}

class WritingComparisonActions extends StatelessWidget {
  final String secondaryLabel;
  final VoidCallback? onSecondary;
  final String? primaryLabel;
  final VoidCallback? onPrimary;
  final bool destructive;

  const WritingComparisonActions({
    super.key,
    required this.secondaryLabel,
    required this.onSecondary,
    this.primaryLabel,
    this.onPrimary,
    this.destructive = false,
  });

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final duration = MuseMotion.resolve(context, MuseMotion.state);
    return ColoredBox(
      color: palette.surface,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: MuseSpacing.s16,
            vertical: MuseSpacing.s8,
          ),
          child: Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: MuseSpacing.s8,
            runSpacing: MuseSpacing.s4,
            children: [
              TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: palette.ink,
                  minimumSize: const Size(44, 44),
                  visualDensity: VisualDensity.standard,
                  animationDuration: duration,
                  splashFactory:
                      duration == Duration.zero ? NoSplash.splashFactory : null,
                ),
                onPressed: onSecondary,
                child: Text(secondaryLabel),
              ),
              if (primaryLabel case final label?)
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor:
                        destructive ? palette.danger.mark : palette.ink,
                    foregroundColor: destructive
                        ? (Theme.of(context).brightness == Brightness.dark
                            ? palette.canvas
                            : palette.surface)
                        : palette.canvas,
                    minimumSize: const Size(44, 44),
                    side: BorderSide.none,
                    visualDensity: VisualDensity.standard,
                    animationDuration: duration,
                    splashFactory:
                        duration == Duration.zero ? NoSplash.splashFactory : null,
                  ),
                  onPressed: onPrimary,
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
