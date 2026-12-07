import 'dart:async';

import 'package:flutter/material.dart';

import '../../api.dart';
import '../../application/writing_session.dart';
import '../../application/writing_workbench.dart';
import '../components/muse_components.dart';
import '../theme/muse_tokens.dart';
import 'writing_conflict_compare_page.dart';
import 'writing_editor_bars.dart';

@immutable
class WritingProposalAppliedHighlight {
  final String? chapterId;
  final int start;
  final int end;

  const WritingProposalAppliedHighlight({
    required this.chapterId,
    required this.start,
    required this.end,
  });
}

class WritingProposalReview extends StatefulWidget {
  final ApiClient api;
  final String novelId, sessionId, proposalId;
  final Map<String, dynamic> proposal;
  final Map? original;
  final Future<bool> Function() flushActiveTarget;
  final Future<void> Function() onApplied;
  final WritingProposalReviewController? controller;

  const WritingProposalReview({
    super.key,
    required this.api,
    required this.novelId,
    required this.sessionId,
    required this.proposalId,
    required this.proposal,
    required this.original,
    required this.flushActiveTarget,
    required this.onApplied,
  }) : controller = null;

  WritingProposalReview.controlled({
    super.key,
    required WritingProposalReviewController controller,
  })  : controller = controller,
        api = controller.api,
        novelId = controller.novelId,
        sessionId = controller.sessionId,
        proposalId = controller.proposalId,
        proposal = const {},
        original = null,
        flushActiveTarget = _flushFrom(controller),
        onApplied = controller.onApplied ?? _noOp;

  static Future<bool> Function() _flushFrom(
          WritingProposalReviewController controller) =>
      () async {
        final flush = controller.flushActiveTarget;
        return flush == null || await flush() == WritingFlushOutcome.committed;
      };

  static Future<void> _noOp() async {}

  WritingProposalReviewController _createController(
    Future<bool> Function() flushCurrentTarget,
  ) =>
      controller ??
      WritingProposalReviewController(
        api: api,
        novelId: novelId,
        sessionId: sessionId,
        proposalId: proposalId,
        flushActiveTarget: () async => await flushCurrentTarget()
            ? WritingFlushOutcome.committed
            : WritingFlushOutcome.draftUnsaved,
        onApplied: onApplied,
      );

  @override
  State<WritingProposalReview> createState() => _WritingProposalReviewState();
}

class _WritingProposalReviewState extends State<WritingProposalReview> {
  late final _controller = widget._createController(
    () => widget.flushActiveTarget(),
  );
  String? _previousTargetContent;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_changed);
    unawaited(_controller.load());
  }

  void _changed() => setState(() {});

  @override
  void dispose() {
    _controller.removeListener(_changed);
    _controller.dispose();
    super.dispose();
  }

  WritingProposalAppliedHighlight? _highlightFor(
    WritingProposalView? proposal,
    String previous,
  ) {
    if (proposal == null || !proposal.isChapter) return null;
    final range = computeProposalHighlightRange(
      previous,
      proposal.proposedContent ?? '',
    );
    return range == null
        ? null
        : WritingProposalAppliedHighlight(
            chapterId: proposal.targetId,
            start: range.start,
            end: range.end,
          );
  }

  Future<void> _apply() async {
    if (!_controller.canApply) return;
    final proposal = _controller.proposal;
    final previous =
        _controller.currentTargetContent ?? proposal?.originalContent ?? '';
    _previousTargetContent = previous;
    final status = await _controller.apply();
    if (mounted && status == WritingProposalApplyStatus.applied) {
      Navigator.pop(context, _highlightFor(proposal, previous));
    }
  }

  Future<void> _reloadAfterApply() async {
    final proposal = _controller.proposal;
    final previous = _previousTargetContent ?? proposal?.originalContent ?? '';
    if (await _controller.reloadAfterApply() && mounted) {
      Navigator.pop(context, _highlightFor(proposal, previous));
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final proposal = _controller.proposal;
    final isChapter =
        proposal?.isChapter ?? (widget.proposal['kind'] == 'chapter_replace');
    final title =
        _controller.currentTargetTitle ?? proposal?.originalTitle ?? '目标章节';
    final canShowActions = proposal != null && _controller.loadError == null;
    return PopScope(
      canPop: !_controller.applying,
      child: Scaffold(
        backgroundColor: palette.canvas,
        appBar: AppBar(
          backgroundColor: palette.canvas,
          foregroundColor: palette.ink,
          scrolledUnderElevation: 0,
          surfaceTintColor: Colors.transparent,
          title: Text(
            isChapter ? '整章改动' : '审阅作品角色',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: MuseTypography.cardTitle.copyWith(color: palette.ink),
          ),
        ),
        body: SafeArea(
          top: false,
          bottom: false,
          child: _buildReview(context, proposal, title),
        ),
        bottomNavigationBar: WritingComparisonActions(
          secondaryLabel: '保留原文',
          onSecondary:
              _controller.applying ? null : () => Navigator.pop(context),
          primaryLabel: !canShowActions
              ? null
              : _controller.applying
                  ? '正在应用…'
                  : isChapter
                      ? '应用到《$title》'
                      : '创建作品角色',
          onPrimary: _controller.canApply ? _apply : null,
        ),
      ),
    );
  }

  Widget _buildReview(
    BuildContext context,
    WritingProposalView? proposal,
    String title,
  ) {
    final palette = MusePaletteTheme.of(context);
    if (_controller.loading) {
      return const Center(child: MuseAmbientStatusText('正在读取提案…'));
    }

    final loadError = _controller.loadError;
    final refresh = _controller.appliedNeedsRefresh;
    final List<Widget> children;
    if (proposal == null || (loadError != null && !refresh)) {
      children = [
        MuseInlineStatusBanner(
          tone: MuseStatusTone.danger,
          message: loadError ?? '提案读取失败，请重试。',
          actionLabel: '重试读取',
          onAction: _controller.load,
        ),
      ];
    } else {
      final conflict = _controller.revisionConflict &&
          proposal.state == 'pending' &&
          !refresh;
      final original = (conflict
              ? _controller.currentTargetContent
              : proposal.originalContent) ??
          _controller.currentTargetContent ??
          '';
      final message = _controller.errorMessage;
      final unverified =
          _controller.applyStatus == WritingProposalApplyStatus.outcomeUnverified;
      children = [
        if (proposal.isChapter)
          Text(
            '《$title》',
            style: MuseTypography.sectionTitle.copyWith(color: palette.ink),
          ),
        Text(
          proposal.summary,
          style: MuseTypography.body.copyWith(color: palette.ink2),
        ),
        if (_controller.targetReadFailed && !refresh)
          MuseInlineStatusBanner(
            tone: MuseStatusTone.warn,
            message: _controller.targetReadError ?? '当前章节读取失败',
            actionLabel: '重试读取',
            onAction: _controller.retryTargetRead,
          ),
        if (conflict)
          DecoratedBox(
            decoration: BoxDecoration(
              color: Color.alphaBlend(palette.warn.tint, palette.surface),
              borderRadius: MuseRadii.fieldBorder,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const MuseInlineStatusBanner(
                  tone: MuseStatusTone.warn,
                  message: '原文修订已变化',
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(28, 0, 12, 12),
                  child: Text(
                    '已保留建议，请与当前正文重新比对并请求基于新修订的提案。',
                    style: MuseTypography.label.copyWith(color: palette.warn.fg),
                  ),
                ),
              ],
            ),
          ),
        if (refresh || unverified)
          MuseInlineStatusBanner(
            tone: unverified ? MuseStatusTone.danger : MuseStatusTone.warn,
            message: message ?? '正文读取失败，请重新读取。',
            actionLabel: '重新读取',
            onAction: _controller.applying
                ? null
                : refresh
                    ? _reloadAfterApply
                    : _controller.load,
          )
        else if (message != null)
          MuseInlineStatusBanner(tone: MuseStatusTone.danger, message: message),
        if (proposal.isChapter)
          ..._paragraphChanges(context, original, proposal.proposedContent ?? '')
        else
          MuseSurfaceBox(
            padding: const EdgeInsets.all(MuseSpacing.s16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  proposal.characterName ?? '',
                  style: MuseTypography.cardTitle.copyWith(color: palette.ink),
                ),
                const SizedBox(height: MuseSpacing.s8),
                WritingComparisonText(text: proposal.characterDescription ?? ''),
                WritingComparisonText(text: proposal.characterPersonality ?? ''),
              ],
            ),
          ),
      ];
    }
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 860),
        child: ListView.separated(
          padding: EdgeInsets.all(
            MuseSpacing.pageHorizontal(MediaQuery.sizeOf(context).width),
          ),
          itemCount: children.length,
          itemBuilder: (context, index) => children[index],
          separatorBuilder: (context, index) =>
              const SizedBox(height: MuseSpacing.s12),
        ),
      ),
    );
  }

  List<Widget> _paragraphChanges(
    BuildContext context,
    String previous,
    String proposed,
  ) {
    final before = previous.split('\n');
    final after = proposed.split('\n');
    final palette = MusePaletteTheme.of(context);
    return [
      for (var index = 0; index < before.length || index < after.length; index++)
        if (index < before.length &&
            index < after.length &&
            before[index] == after[index])
          if (before[index].trim().isNotEmpty)
            MuseSurfaceBox(
              child: Material(
                type: MaterialType.transparency,
                child: ExpansionTile(
                  title: Text(
                    '未修改段落',
                    style: MuseTypography.label.copyWith(color: palette.ink2),
                  ),
                  shape: const Border(),
                  collapsedShape: const Border(),
                  expansionAnimationStyle: AnimationStyle(
                    duration: MuseMotion.resolve(context, MuseMotion.state),
                  ),
                  childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [WritingComparisonText(text: before[index])],
                ),
              ),
            )
          else
            const SizedBox.shrink()
        else
          WritingParagraphComparison(
            original: WritingComparisonText(
              label: '原文',
              tone: palette.danger,
              text: index < before.length ? before[index] : '新增段落',
            ),
            revised: WritingComparisonText(
              label: '新稿',
              tone: palette.ok,
              text: index < after.length ? after[index] : '删除此段',
            ),
          ),
    ];
  }
}
