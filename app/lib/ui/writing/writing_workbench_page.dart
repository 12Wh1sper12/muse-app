import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../api.dart';
import '../../application/writing_agent_session.dart';
import '../../application/writing_session.dart';
import '../../application/writing_workbench.dart';
import '../../core/writing_agent.dart';
import '../characters/character_library_page.dart';
import '../components/muse_components.dart';
import '../muse_theme.dart';
import '../settings/appearance_preferences.dart';
import '../worldbooks/worldbook_management_page.dart';
import 'writing_conflict_compare_page.dart';
import 'writing_editor_bars.dart';
import 'writing_proposal_review.dart';

const _touchSize = Size(44, 44);
const _touchConstraints = BoxConstraints(minWidth: 44, minHeight: 44);
const _manuscriptDecoration = InputDecoration(
  border: InputBorder.none,
  enabledBorder: InputBorder.none,
  focusedBorder: InputBorder.none,
  filled: false,
  contentPadding: EdgeInsets.zero,
);

const _quickWritingPrompts = [
  '下一组细纲',
  '按细纲写下一章',
  '梳理思路',
  '去 AI 味',
  '风格对齐',
  '审阅当前章节',
];

const _narrativeStyleOptions = [
  '默认',
  '克制写实',
  '细腻抒情',
  '紧凑悬疑',
  '古典雅致',
];

/// Formats Chinese novel paragraphs with standard 2-character full-width
/// first-line indentation (`\u3000\u3000`) while preserving blank paragraph gaps.
String formatChineseParagraphIndent(String raw) {
  final lines = raw.split('\n');
  final formatted = <String>[];
  for (final line in lines) {
    final trimmed = line.replaceFirst(RegExp(r'^[\s\u3000]+'), '');
    if (trimmed.isEmpty) {
      formatted.add('');
    } else {
      formatted.add('\u3000\u3000$trimmed');
    }
  }
  return formatted.join('\n');
}

/// Custom [TextEditingController] that highlights quoted novel dialogue
/// (`“...”`, `「...」`, `『...』`, `"..."`) live in warm gold ([museDialogueGold])
/// without altering text indices so cursor movement and Chinese IME stay exact.
class NovelManuscriptController extends TextEditingController {
  NovelManuscriptController({super.text});

  static final RegExp _dialoguePattern = RegExp(
    r'“[^”\n]*”?|「[^」\n]*」?|『[^』\n]*』?|"[^"\n]*"?',
  );

  TextRange? _inkHighlightRange;
  TextRange? get inkHighlightRange => _inkHighlightRange;
  double _inkHighlightOpacity = 0;
  double get inkHighlightOpacity => _inkHighlightOpacity;

  void setInkHighlight(TextRange? range, double opacity) {
    if (range == _inkHighlightRange && opacity == _inkHighlightOpacity) return;
    _inkHighlightRange = range;
    _inkHighlightOpacity = opacity;
    notifyListeners();
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final palette = MusePaletteTheme.of(context);
    final baseStyle =
        style ?? MuseTypography.reading.copyWith(color: palette.narration);
    final raw = text;
    if (raw.isEmpty) return TextSpan(style: baseStyle, text: '');

    final composing = withComposing &&
            value.isComposingRangeValid &&
            !value.composing.isCollapsed
        ? value.composing
        : null;

    final dialogueStyle = baseStyle.copyWith(
      color: palette.dialogue,
      fontWeight: FontWeight.w500,
      fontVariations: const [FontVariation('wght', 500)],
    );
    final highlight = _inkHighlightOpacity > 0 ? _inkHighlightRange : null;
    final background =
        palette.dialogue.withValues(alpha: 0.22 * _inkHighlightOpacity);
    final spans = <InlineSpan>[];

    void addSegment(int start, int end, TextStyle segmentStyle) {
      if (highlight == null && composing == null) {
        spans.add(TextSpan(text: raw.substring(start, end), style: segmentStyle));
        return;
      }
      final boundaries = <int>{start, end};
      for (final range in [composing, highlight].nonNulls) {
        if (range.start > start && range.start < end) boundaries.add(range.start);
        if (range.end > start && range.end < end) boundaries.add(range.end);
      }
      final sorted = boundaries.toList()..sort();
      for (var index = 0; index < sorted.length - 1; index++) {
        final from = sorted[index];
        final to = sorted[index + 1];
        var spanStyle = segmentStyle;
        if (composing != null && from >= composing.start && to <= composing.end) {
          spanStyle = spanStyle.merge(
            const TextStyle(decoration: TextDecoration.underline),
          );
        }
        if (highlight != null && from >= highlight.start && to <= highlight.end) {
          spanStyle = spanStyle.copyWith(backgroundColor: background);
        }
        spans.add(TextSpan(text: raw.substring(from, to), style: spanStyle));
      }
    }

    var cursor = 0;
    for (final match in _dialoguePattern.allMatches(raw)) {
      if (match.start > cursor) {
        addSegment(cursor, match.start, baseStyle);
      }
      addSegment(match.start, match.end, dialogueStyle);
      cursor = match.end;
    }
    if (cursor < raw.length) {
      addSegment(cursor, raw.length, baseStyle);
    }

    return TextSpan(style: baseStyle, children: spans);
  }
}

/// Manuscript editor with a full-width writing assistant and chapter picker.
class WritingWorkbenchPage extends StatefulWidget {
  final ApiClient api;
  final String novelId;
  final String? novelName;
  final int initialTab;
  final String? initialChapterId;
  const WritingWorkbenchPage({
    super.key,
    required this.api,
    required this.novelId,
    this.novelName,
    this.initialTab = 0,
    this.initialChapterId,
  });

  @override
  State<WritingWorkbenchPage> createState() => _WritingWorkbenchPageState();
}

class _WritingWorkbenchPageState extends State<WritingWorkbenchPage>
    with TickerProviderStateMixin {
  final _bodyScroll = ScrollController();
  final _bodyFocusNode = FocusNode();
  final _titleFocusNode = FocusNode();
  final _agentFocusNode = FocusNode();
  late final AnimationController _inkHighlightController;
  late final AnimationController _savedStatusController;
  TextRange? _inkTargetRange;
  int? _lastObservedRevision;
  String? _lastObservedChapterId;
  int? _recentSavedRevision;
  bool _reduceMotion = false;
  bool _comparingConflict = false;
  String? _commandNotice;

  bool get _editorReadOnly =>
      _writer?.hasLoadedBody != true ||
      _workbench.openingChapter ||
      _writer?.conflict == true;
  bool _showPunctuation = false;
  double? _editorAnchor;
  String? _excerpt;
  String? _excerptChapter;
  int? _excerptRevision;

  bool get _isComposing =>
      _bodyController.value.isComposingRangeValid &&
      !_bodyController.value.composing.isCollapsed;

  void _notice(String message) => setState(() => _commandNotice = message);

  AnimationStyle get _dialogAnimation {
    final duration = MuseMotion.resolve(context, MuseMotion.enter);
    return AnimationStyle(duration: duration, reverseDuration: duration);
  }

  void _showAssistant({String? excerpt}) {
    if (_bodyScroll.hasClients) _editorAnchor = _bodyScroll.offset;
    FocusManager.instance.primaryFocus?.unfocus();
    _agent?.excerpt = null;
    setState(() {
      _excerpt = excerpt;
      _excerptChapter = excerpt == null ? null : _activeChapterId;
      _excerptRevision = null;
      _tab = 1;
      _commandNotice = null;
    });
    unawaited(_ensureAgentSession());
  }

  void _returnToEditor({bool restoreAnchor = true}) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _tab = 0;
      _commandNotice = null;
    });
    final anchor = _editorAnchor;
    _editorAnchor = null;
    if (anchor == null || !restoreAnchor) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _tab != 0 || !_bodyScroll.hasClients) return;
      final position = _bodyScroll.position;
      _bodyScroll.jumpTo(
          anchor.clamp(position.minScrollExtent, position.maxScrollExtent));
    });
  }

  void _insertText(String text) {
    if (_isComposing || _editorReadOnly) return;
    final current = _bodyController.value;
    final selection = current.selection;
    final end = selection.isValid
        ? selection.end.clamp(0, current.text.length)
        : current.text.length;
    var start = end;
    var inserted = text;
    var caret = end + text.length;
    if (text == '“”' || text == '「」') {
      if (selection.isValid && !selection.isCollapsed) {
        start = selection.start.clamp(0, end);
        inserted = '${text[0]}${current.text.substring(start, end)}${text[1]}';
        caret = start + inserted.length;
      } else {
        caret = start + 1;
      }
    }
    _bodyController.value = current.copyWith(
      text: current.text.replaceRange(start, end, inserted),
      selection: TextSelection.collapsed(offset: caret),
      composing: TextRange.empty,
    );
    _onEditorEdited();
  }

  Future<void> _insertSuggestion(String text) async {
    final writer = _writer;
    if (_isComposing || _editorReadOnly) return;
    final confirmed = await showDialog<bool>(
        context: context,
        animationStyle: _dialogAnimation,
        builder: (context) => AlertDialog(
              title: const Text('插入当前草稿'),
              content: Text('建议会插入《${_titleController.text}》的当前光标处。'),
              actions: [
                TextButton(
                    style: TextButton.styleFrom(minimumSize: _touchSize),
                    onPressed: () => Navigator.pop(context),
                    child: const Text('取消')),
                FilledButton(
                    style: FilledButton.styleFrom(minimumSize: _touchSize),
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('确认插入')),
              ],
            ));
    if (!mounted ||
        confirmed != true ||
        !identical(_writer, writer) ||
        _editorReadOnly ||
        _isComposing) {
      return;
    }
    _insertText(text);
    _returnToEditor();
  }

  Future<void> _openChapters() async {
    FocusManager.instance.primaryFocus?.unfocus();
    await showMuseBottomSheet<void>(
      context: context,
      title: _novelTitle.isEmpty ? '作品目录' : _novelTitle,
      maxHeightFactor: 0.78,
      builder: _buildChapterPanel,
    );
  }

  Future<void> _chooseReferences() async {
    final agent = _agent;
    if (agent == null || agent.busy || agent.liveOwnerActive) return;
    try {
      final choices = await _workbench.loadReferenceChoices();
      if (!mounted || !identical(_agent, agent)) return;
      final chapters = agent.selection.chapterIds.toSet();
      final revisions = {
        for (final card in agent.selection.cards) card.cardId: card
      };
      final worldbooks = agent.selection.worldbookIds.toSet()
        ..retainAll(choices.worldbooks.map((book) => book.id));
      FocusManager.instance.primaryFocus?.unfocus();
      final selection = await showMuseBottomSheet<WritingAgentSelection>(
        context: context,
        title: '选择参考资料',
        maxHeightFactor: 0.78,
        builder: (context) => StatefulBuilder(
          builder: (context, update) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              MuseSectionGroup(
                title: '参考章节',
                children: [
                  for (final chapter in choices.chapters)
                    Material(
                      type: MaterialType.transparency,
                      child: CheckboxListTile(
                        title: Text(chapter.title),
                        value: chapters.contains(chapter.id),
                        onChanged: (checked) => update(() {
                          if (checked == true) {
                            chapters.add(chapter.id);
                          } else {
                            chapters.remove(chapter.id);
                          }
                        }),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: MuseSpacing.s12),
              MuseSectionGroup(
                title: '角色与固定修订',
                children: [
                  for (final card in choices.cards)
                    if (card.revisionId case final revisionId?)
                      Material(
                        type: MaterialType.transparency,
                        child: CheckboxListTile(
                          title: Text(card.name),
                          value: revisions.containsKey(card.id),
                          onChanged: (checked) => update(() {
                            if (checked == true) {
                              revisions[card.id] =
                                  WritingAgentCardSelection(card.id, revisionId);
                            } else {
                              revisions.remove(card.id);
                            }
                          }),
                        ),
                      ),
                ],
              ),
              const SizedBox(height: MuseSpacing.s12),
              MuseSectionGroup(
                title: '世界书',
                children: [
                  for (final book in choices.worldbooks)
                    Material(
                      type: MaterialType.transparency,
                      child: CheckboxListTile(
                        title: Text(book.name),
                        value: worldbooks.contains(book.id),
                        onChanged: (checked) => update(() {
                          if (checked == true) {
                            worldbooks.add(book.id);
                          } else {
                            worldbooks.remove(book.id);
                          }
                        }),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: MuseSpacing.s12),
              FilledButton(
                style: FilledButton.styleFrom(minimumSize: _touchSize),
                onPressed: () => Navigator.pop(
                  context,
                  WritingAgentSelection(
                    chapterIds: chapters.toList(),
                    cards: revisions.values.toList(),
                    worldbookIds: worldbooks.toList(),
                  ),
                ),
                child: const Text('确认参考资料'),
              ),
            ],
          ),
        ),
      );
      if (mounted && identical(_agent, agent) && selection != null) {
        _workbench.setReferenceSelection(selection);
      }
    } catch (_) {
      if (mounted) _notice('参考资料读取失败，请重试。');
    }
  }

  Future<void> _reviewProposal(WritingProposalView proposal) async {
    if (_agent?.busy != false) return;
    final cursor = _bodyController.selection;
    final review = _workbench.openProposalReview(
      proposal.id,
      isComposing: () => _isComposing,
      onTargetChapterReloaded: (_) async {
        if (mounted && cursor.isValid && !_isComposing) {
          _bodyController.selection = TextSelection.collapsed(
              offset: cursor.end.clamp(0, _bodyController.text.length));
        }
      },
    );
    FocusManager.instance.primaryFocus?.unfocus();
    final highlight = await Navigator.of(context).push(
      _WritingPageRoute<WritingProposalAppliedHighlight>(
        duration: MuseMotion.resolve(context, MuseMotion.route),
        builder: (_) => WritingProposalReview.controlled(controller: review),
      ),
    );
    if (!mounted || highlight == null) return;
    final chapterId = highlight.chapterId;
    if (chapterId != null && chapterId != _activeChapterId) {
      final opened = await _workbench.openChapter(chapterId);
      if (!mounted) return;
      if (!opened) {
        _showChapterCommandNotice();
        return;
      }
    }
    _returnToEditor(restoreAnchor: false);
    final appliedWriter = _writer;
    final appliedText = _bodyController.text;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          _tab != 0 ||
          !identical(_writer, appliedWriter) ||
          _bodyController.text != appliedText ||
          !_bodyScroll.hasClients) {
        return;
      }
      final start = highlight.start.clamp(0, appliedText.length);
      final end = highlight.end.clamp(start, appliedText.length);
      final position = _bodyScroll.position;
      final offset =
          position.maxScrollExtent * (start / math.max(1, appliedText.length));
      final duration = MuseMotion.resolve(context, MuseMotion.enter);
      if (duration == Duration.zero) {
        _bodyScroll.jumpTo(offset);
      } else {
        unawaited(_bodyScroll.animateTo(
          offset,
          duration: duration,
          curve: MuseMotion.emphasizedDecelerate,
        ));
      }
      _triggerInkHighlight(TextRange(start: start, end: end));
    });
  }

  void _triggerInkHighlight(TextRange range) {
    _clearInkHighlight();
    if (_reduceMotion || range.isCollapsed) return;
    _inkTargetRange = range;
    _inkHighlightController.forward(from: 0);
  }

  void _updateInkHighlight() {
    final opacity =
        Curves.easeOutCubic.transform(1 - _inkHighlightController.value);
    _bodyController.setInkHighlight(_inkTargetRange, opacity);
  }

  void _clearInkHighlight() {
    _inkHighlightController.stop();
    _inkTargetRange = null;
    _bodyController.setInkHighlight(null, 0);
  }

  late int _tab = widget.initialTab.clamp(0, 1);

  late final _workbench =
      WritingWorkbenchController(api: widget.api, novelId: widget.novelId);
  String get _novelTitle => _workbench.novelTitle;
  List<WritingChapterSummary> get _chapters => _workbench.chapters;
  String? get _activeChapterId => _workbench.activeChapterId;
  WritingController? get _writer => _workbench.writer;
  WritingController? _shownWriter;
  bool _shownWriterHydrated = false;
  WritingAgentController? get _agent => _workbench.agent;
  WritingAgentController? _shownAgent;

  final _titleController = TextEditingController();
  final _bodyController = NovelManuscriptController();
  bool _syncingEditor = false, _previousComposing = false;
  void _onBodyValueChanged() {
    final composing = _isComposing;
    final finished = _previousComposing && !composing;
    _previousComposing = composing;
    if (finished && !_syncingEditor && _bodyController.text != _lastBodyText) {
      _onEditorEdited();
    }
  }

  final bool _autoIndent = true;
  String _lastBodyText = '';

  final _agentInput = TextEditingController();
  bool _agentAllowDraft = true;
  String _narrativeStyle = '默认';
  String? _overrideModel;

  @override
  void initState() {
    super.initState();
    _inkHighlightController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    )
      ..addListener(_updateInkHighlight)
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed) _clearInkHighlight();
      });
    _savedStatusController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    );
    _bodyController.addListener(_onBodyValueChanged);
    _workbench.addListener(_onWorkbenchChanged);
    unawaited(_loadInitial());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MuseMotion.resolve(context, MuseMotion.enter) == Duration.zero;
    if (_reduceMotion && _inkTargetRange != null) _clearInkHighlight();
    if (_reduceMotion && _savedStatusController.isAnimating) {
      _savedStatusController.reset();
    }
  }

  Future<void> _loadInitial() async {
    await _workbench.loadInitial(
      initialChapterId: widget.initialChapterId,
      initialNovelName: widget.novelName,
    );
    if (mounted && _tab == 1) await _ensureAgentSession();
  }

  Future<void> _openChapter(String chapterId) async {
    if (_isComposing) return;
    _editorAnchor = null;
    _commandNotice = null;
    await _workbench.openChapter(chapterId);
    final error = _workbench.chapterOpenError;
    if (mounted && error != null) _notice(error);
  }

  void _onWorkbenchChanged() {
    if (!mounted) return;
    final writer = _writer;
    final writerChanged = !identical(_shownWriter, writer);
    final hydrated = writer?.hasLoadedBody == true;
    _observeRevision(writer);
    if (!_syncingEditor && !_isComposing &&
        (writerChanged ||
            (hydrated && (!_shownWriterHydrated || !writer!.hasInput)))) {
      _shownWriter = writer;
      _shownWriterHydrated = hydrated;
      _syncingEditor = true;
      final title = writer?.title ?? '';
      final content = writer?.content ?? '';
      if (_titleController.text != title) _titleController.text = title;
      if (_bodyController.text != content) {
        if (_inkTargetRange != null) _clearInkHighlight();
        _bodyController.text = content;
      }
      _lastBodyText = content;
      _syncingEditor = false;
    }
    final agent = _agent;
    if (!identical(_shownAgent, agent)) {
      _shownAgent = agent;
      _agentInput.text = agent?.task ?? '';
    } else if (agent != null && agent.task.isEmpty && agent.busy &&
        _agentInput.text.isNotEmpty && _agentInput.value.composing.isCollapsed) {
      _agentInput.clear();
    }
    setState(() {});
  }

  void _observeRevision(WritingController? writer) {
    if (writer == null || !writer.hasLoadedBody) return;
    final revision = writer.revision;
    if (_lastObservedChapterId != writer.chapterId || !writer.bodySaved) {
      _recentSavedRevision = null;
      _savedStatusController.stop();
    } else if (_lastObservedRevision case final previous? when revision > previous) {
      _recentSavedRevision = revision;
      if (_reduceMotion) {
        _savedStatusController.reset();
      } else {
        _savedStatusController.forward(from: 0);
      }
    }
    if (_lastObservedChapterId != writer.chapterId || writer.bodySaved) {
      _lastObservedChapterId = writer.chapterId;
      _lastObservedRevision = revision;
    }
  }

  void _onEditorEdited() {
    if (_syncingEditor || _isComposing || _editorReadOnly) return;
    final w = _writer!;
    var current = _bodyController.text;
    // Smart Chinese paragraph auto-indent on single Enter keystroke
    if (_autoIndent &&
        current.length == _lastBodyText.length + 1 &&
        _bodyController.selection.isCollapsed &&
        !_isComposing) {
      final pos = _bodyController.selection.baseOffset;
      if (pos > 0 &&
          pos <= current.length &&
          current[pos - 1] == '\n' &&
          !current.substring(pos).startsWith('\u3000')) {
        const indent = '\u3000\u3000';
        current =
            '${current.substring(0, pos)}$indent${current.substring(pos)}';
        _syncingEditor = true;
        _bodyController.value = TextEditingValue(
          text: current,
          selection: TextSelection.collapsed(offset: pos + indent.length),
        );
        _syncingEditor = false;
      }
    }
    _lastBodyText = current;
    if (w.title == _titleController.text && w.content == current) return;
    if (_inkTargetRange != null) _clearInkHighlight();
    _commandNotice = null;
    w.edit(_titleController.text, current);
  }

  void _applyParagraphIndentFormat() {
    if (_editorReadOnly || _isComposing) return;
    final formatted = formatChineseParagraphIndent(_bodyController.text);
    if (formatted == _bodyController.text) return;
    if (_inkTargetRange != null) _clearInkHighlight();
    _syncingEditor = true;
    _bodyController.value = TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
    _lastBodyText = formatted;
    _syncingEditor = false;
    _commandNotice = null;
    _writer!.edit(_titleController.text, formatted);
  }

  Future<void> _createChapter() async {
    var draft = '第${_chapters.length + 1}章';
    final title = await showDialog<String>(
      context: context,
      animationStyle: _dialogAnimation,
      builder: (dialog) => AlertDialog(
        title: const Text('新建章节'),
        content: TextFormField(
          key: const Key('writing-chapter-title-field'),
          initialValue: draft,
          autofocus: true,
          onChanged: (v) => draft = v,
          decoration: const InputDecoration(labelText: '章节标题'),
        ),
        actions: [
          TextButton(
            style: TextButton.styleFrom(minimumSize: _touchSize),
            onPressed: () => Navigator.pop(dialog),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const Key('writing-chapter-create-confirm'),
            style: FilledButton.styleFrom(minimumSize: _touchSize),
            onPressed: () {
              final text = draft.trim();
              if (text.isNotEmpty) Navigator.pop(dialog, text);
            },
            child: const Text('创建'),
          ),
        ],
      ),
    );
    if (title == null || !mounted) return;
    try {
      await _workbench.createChapter(title: title);
      if (mounted) _showChapterCommandNotice();
    } catch (e) {
      if (mounted) {
        _notice('创建章节失败：$e');
      }
    }
  }

  Future<void> _renameChapter(WritingChapterSummary chapter) async {
    final id = chapter.id;
    var draft = chapter.title;
    final next = await showDialog<String>(
      context: context,
      animationStyle: _dialogAnimation,
      builder: (dialog) => AlertDialog(
        title: const Text('重命名章节'),
        content: TextFormField(
          initialValue: draft,
          autofocus: true,
          onChanged: (v) => draft = v,
          decoration: const InputDecoration(labelText: '章节标题'),
        ),
        actions: [
          TextButton(
            style: TextButton.styleFrom(minimumSize: _touchSize),
            onPressed: () => Navigator.pop(dialog),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: _touchSize),
            onPressed: () {
              final text = draft.trim();
              if (text.isNotEmpty) Navigator.pop(dialog, text);
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (next == null || !mounted) return;
    try {
      await _workbench.renameChapter(id, next);
      if (mounted) _showChapterCommandNotice();
    } catch (e) {
      if (mounted) {
        _notice('重命名失败：$e');
      }
    }
  }

  Future<void> _deleteChapter(WritingChapterSummary chapter) async {
    final id = chapter.id;
    final title = chapter.title.isEmpty ? '未命名章节' : chapter.title;
    final confirmed = await showDialog<bool>(
      context: context,
      animationStyle: _dialogAnimation,
      builder: (dialog) => AlertDialog(
        title: const Text('删除章节？'),
        content: Text('确定删除「$title」吗？此操作无法撤销。'),
        actions: [
          TextButton(
            style: TextButton.styleFrom(minimumSize: _touchSize),
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: destructiveFilledButtonStyle().copyWith(
              minimumSize: const WidgetStatePropertyAll(_touchSize),
            ),
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('确认删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await _workbench.deleteChapter(id);
      if (mounted) _showChapterCommandNotice();
    } catch (e) {
      if (mounted) {
        _notice('删除章节失败：$e');
      }
    }
  }

  void _showChapterCommandNotice() {
    final error = _workbench.chapterOpenError ?? _workbench.chapterRefreshError;
    if (error != null) _notice(error);
  }

  Future<void> _ensureAgentSession() => _workbench.ensureAgentSession();

  Future<void> _sendAgentPrompt([String? prompt]) async {
    if (!_agentInput.value.composing.isCollapsed) return;
    final task = (prompt ?? _agentInput.text).trim();
    if (task.isEmpty) return;
    if (_isComposing) {
      _notice('请先保存当前章节，再发送给助手。');
      return;
    }
    if (_commandNotice != null) setState(() => _commandNotice = null);
    FocusManager.instance.primaryFocus?.unfocus();
    final error = await _workbench.sendToAgent(
      task: task,
      allowDraft: _agentAllowDraft,
      narrativeStyle: _narrativeStyle,
      modelOverride: _overrideModel,
      excerpt: _excerpt,
      excerptChapterId: _excerptChapter,
      excerptRevision: _excerptRevision,
      isComposing: () => _isComposing,
    );
    if (mounted && error != null) _notice(error);
  }

  Future<void> _showRecoverableRequests() async {
    final requests = _workbench.recoverableRequests;
    FocusManager.instance.primaryFocus?.unfocus();
    final chosen = await showMuseBottomSheet<WritingAgentRequestSummary>(
      context: context,
      title: '恢复未完成任务',
      maxHeightFactor: 0.6,
      builder: (context) => MuseSectionGroup(
        children: [
          for (final request in requests)
            Material(
              type: MaterialType.transparency,
              child: ListTile(
                title: Text(
                  request.task.isEmpty ? request.response : request.task,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(switch (request.status) {
                  'interrupted' => '已中断',
                  'stopped' => '已停止',
                  'invalid' => '输出无效',
                  _ => '生成失败',
                }),
                minTileHeight: 56,
                onTap: () => Navigator.pop(context, request),
              ),
            ),
        ],
      ),
    );
    if (!mounted || chosen == null ||
        !_workbench.restoreRequestDraft(chosen.id)) {
      return;
    }
    final excerpt = chosen.excerpt;
    setState(() {
      _agentInput.text = chosen.task;
      _agentAllowDraft = chosen.allowDraft;
      _excerpt = excerpt?['text'] as String?;
      _excerptChapter = excerpt?['chapterId'] as String?;
      _excerptRevision = excerpt?['revision'] as int?;
    });
  }

  Future<void> _showConflictRecovery() async {
    final writer = _writer;
    if (writer == null || _isComposing || _comparingConflict) return;
    _comparingConflict = true;
    FocusManager.instance.primaryFocus?.unfocus();
    try {
      final remote = await _workbench.readConflictTarget();
      if (!mounted || !identical(_writer, writer) || !writer.conflict) return;
      final title = _titleController.text.trim();
      final overwrite = await Navigator.of(context).push(
        _WritingPageRoute<bool>(
          duration: MuseMotion.resolve(context, MuseMotion.route),
          builder: (_) => WritingConflictComparePage(
            chapterTitle: title.isEmpty ? '当前章节' : title,
            remote: remote,
            draftContent: writer.content,
          ),
        ),
      );
      if (!mounted ||
          overwrite == null ||
          !identical(_writer, writer) ||
          _isComposing) {
        return;
      }
      final saved = overwrite
          ? await _workbench.resolveConflictKeepDraft(
              comparedRevision: remote!.revision,
            )
          : await _workbench.saveConflictDraftAsNewChapter() != null;
      if (!mounted) return;
      if (!saved) {
        _notice(writer.error ?? '保存失败，请重新对照后重试。');
      } else {
        setState(() => _commandNotice = null);
        _showChapterCommandNotice();
      }
    } finally {
      _comparingConflict = false;
    }
  }

  Future<void> _resetAgentSession() async {
    final confirmed = await showDialog<bool>(
      context: context,
      animationStyle: _dialogAnimation,
      builder: (dialog) => AlertDialog(
        title: const Text('清空当前写作协作记录？'),
        content: const Text('将开启一段新的空白协作会话，当前章节正文不受影响。'),
        actions: [
          TextButton(
            style: TextButton.styleFrom(minimumSize: _touchSize),
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: destructiveFilledButtonStyle().copyWith(
              minimumSize: const WidgetStatePropertyAll(_touchSize),
            ),
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('新建空白协作'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await _workbench.resetAgentSession();
      final error = _workbench.agentError;
      if (mounted && error != null) _notice(error);
    } catch (e) {
      if (mounted) {
        _notice('重置协作记录失败：$e');
      }
    }
  }

  Future<void> _openAgentMoreSheet() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final models = _workbench.loadAvailableModels().catchError(
          (Object _) => const <String>[],
        );
    await showMuseBottomSheet<void>(
      context: context,
      title: '写作助手设置',
      maxHeightFactor: 0.8,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheet) {
          final palette = MusePaletteTheme.of(context);
          final currentModel = _overrideModel ?? _agent?.model ?? '';
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              MuseSectionGroup(
                title: 'Agent 权限',
                children: [
                  Padding(
                    padding: const EdgeInsets.all(MuseSpacing.s12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _agentAllowDraft
                              ? '允许起草正文、润色片段并给出修改稿'
                              : '仅提供结构建议与审阅意见，不输出替换正文',
                          style: MuseTypography.caption.copyWith(
                            color: palette.ink2,
                          ),
                        ),
                        const SizedBox(height: MuseSpacing.s8),
                        Wrap(
                          spacing: MuseSpacing.s8,
                          runSpacing: MuseSpacing.s8,
                          children: [
                            _agentSettingChoice(
                              context,
                              key: const Key('agent-perm-readonly'),
                              label: '只读建议',
                              selected: !_agentAllowDraft,
                              onPressed: () {
                                setState(() => _agentAllowDraft = false);
                                setSheet(() {});
                              },
                            ),
                            _agentSettingChoice(
                              context,
                              key: const Key('agent-perm-draft'),
                              label: '允许起草',
                              selected: _agentAllowDraft,
                              onPressed: () {
                                setState(() => _agentAllowDraft = true);
                                setSheet(() {});
                              },
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: MuseSpacing.s12),
              MuseSectionGroup(
                title: '叙事风格',
                children: [
                  Padding(
                    padding: const EdgeInsets.all(MuseSpacing.s12),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Wrap(
                        spacing: MuseSpacing.s8,
                        runSpacing: MuseSpacing.s8,
                        children: [
                          for (final style in _narrativeStyleOptions)
                            _agentSettingChoice(
                              context,
                              key: Key('agent-style-$style'),
                              label: style,
                              selected: _narrativeStyle == style,
                              onPressed: () {
                                setState(() => _narrativeStyle = style);
                                setSheet(() {});
                              },
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: MuseSpacing.s12),
              MuseSectionGroup(
                children: [
                  Material(
                    type: MaterialType.transparency,
                    child: ExpansionTile(
                      leading: const Icon(Icons.layers_outlined),
                      title: const Text('写作模型'),
                      subtitle: Text(
                        currentModel.isEmpty ? '跟随全局默认' : currentModel,
                        style: MuseTypography.caption.copyWith(
                          color: palette.ink2,
                        ),
                      ),
                      shape: const Border(),
                      collapsedShape: const Border(),
                      expansionAnimationStyle: AnimationStyle(
                        duration: MuseMotion.resolve(context, MuseMotion.state),
                      ),
                      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        FutureBuilder<List<String>>(
                          future: models,
                          builder: (context, snapshot) {
                            final available = snapshot.data ?? const <String>[];
                            if (available.isEmpty) {
                              return Padding(
                                padding: const EdgeInsets.all(MuseSpacing.s16),
                                child: Text(
                                  '当前使用全局默认模型，可在「设置 → 模型列表」添加更多模型。',
                                  style: MuseTypography.caption.copyWith(
                                    color: palette.ink2,
                                  ),
                                ),
                              );
                            }
                            return Column(
                              children: [
                                for (final model in available)
                                  MuseListTileRow(
                                    title: model,
                                    trailingValue:
                                        model == currentModel ? '当前' : null,
                                    leading: Icon(
                                      model == currentModel
                                          ? Icons.check
                                          : Icons.layers_outlined,
                                      size: 16,
                                      color: model == currentModel
                                          ? palette.ink
                                          : palette.ink3,
                                    ),
                                    showChevron: false,
                                    onTap: () {
                                      setState(() => _overrideModel = model);
                                      setSheet(() {});
                                    },
                                  ),
                              ],
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: MuseSpacing.s12),
              MuseSectionGroup(
                children: [
                  MuseListTileRow(
                    key: const Key('writing-agent-clear'),
                    leading: Icon(
                      Icons.cleaning_services_outlined,
                      color: palette.danger.mark,
                    ),
                    title: '清空当前协作记录',
                    showChevron: false,
                    onTap: () {
                      Navigator.pop(sheetContext);
                      unawaited(_resetAgentSession());
                    },
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _agentSettingChoice(
    BuildContext context, {
    required Key key,
    required String label,
    required bool selected,
    required VoidCallback onPressed,
  }) {
    final palette = MusePaletteTheme.of(context);
    return Semantics(
      selected: selected,
      child: TextButton(
        key: key,
        style: TextButton.styleFrom(
          minimumSize: _touchSize,
          visualDensity: VisualDensity.standard,
          backgroundColor: selected ? palette.ink : palette.surface2,
          foregroundColor: selected ? palette.canvas : palette.ink2,
          animationDuration: MuseMotion.resolve(context, MuseMotion.press),
          textStyle: MuseTypography.label,
        ),
        onPressed: onPressed,
        child: Text(label),
      ),
    );
  }

  int _wordCount(String text) =>
      text.replaceAll(RegExp(r'\s+'), '').characters.length;

  @override
  void dispose() {
    _workbench.removeListener(_onWorkbenchChanged);
    _workbench.dispose();
    _inkHighlightController.dispose();
    _savedStatusController.dispose();
    _bodyFocusNode.dispose();
    _titleFocusNode.dispose();
    _agentFocusNode.dispose();
    _bodyController.removeListener(_onBodyValueChanged);
    _bodyScroll.dispose();
    _titleController.dispose();
    _bodyController.dispose();
    _agentInput.dispose();
    super.dispose();
  }

  void _handleBack() {
    final insets = context.getInheritedWidgetOfExactType<MediaQuery>()
        ?.data.viewInsets;
    if (_bodyFocusNode.hasFocus ||
        _titleFocusNode.hasFocus ||
        _agentFocusNode.hasFocus ||
        (insets?.bottom ?? 0) > 0) {
      FocusManager.instance.primaryFocus?.unfocus();
    } else if (_tab == 1) {
      _returnToEditor();
    } else {
      Navigator.maybePop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final title = _titleController.text.trim();
    final palette = MusePaletteTheme.of(context);
    return Scaffold(
      backgroundColor: palette.canvas,
      // Keep the original insets available to the keyboard accessory. The
      // body wrapper applies the inset without rebuilding these panes.
      resizeToAvoidBottomInset: false,
      appBar: AppBar(
        backgroundColor: palette.canvas,
        foregroundColor: palette.ink,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        leadingWidth: 48,
        titleSpacing: 0,
        leading: BackButton(onPressed: _handleBack),
        title: InkWell(
          key: const Key('writing-chapters-drawer'),
          borderRadius: MuseRadii.fieldBorder,
          splashFactory: NoSplash.splashFactory,
          highlightColor: palette.surfaceHover,
          onTap: _openChapters,
          child: ConstrainedBox(
            constraints: _touchConstraints,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: MuseSpacing.s8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      title.isEmpty ? '章节目录' : title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MuseTypography.cardTitle.copyWith(
                        color: palette.ink,
                      ),
                    ),
                  ),
                  Icon(Icons.expand_more, size: 18, color: palette.ink2),
                ],
              ),
            ),
          ),
        ),
        actions: [
          IconButton(
            key: Key(_tab == 0 ? 'writing-tab-agent' : 'writing-tab-editor'),
            tooltip: _tab == 0 ? '助手' : '回到正文',
            constraints: _touchConstraints,
            icon: Icon(_tab == 0 ? Icons.auto_awesome_outlined : Icons.edit_note),
            onPressed: () => _tab == 0 ? _showAssistant() : _returnToEditor(),
          ),
          PopupMenuButton<String>(
            tooltip: '写作操作',
            splashRadius: 22,
            style: const ButtonStyle(
              minimumSize: WidgetStatePropertyAll(_touchSize),
            ),
            popUpAnimationStyle: AnimationStyle(
              duration: MuseMotion.resolve(context, MuseMotion.state),
            ),
            onSelected: (choice) {
              switch (choice) {
                case 'format':
                  _applyParagraphIndentFormat();
                case 'punctuation':
                  setState(() => _showPunctuation = !_showPunctuation);
                case 'assistant':
                  unawaited(_openAgentMoreSheet());
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'format',
                enabled: !_editorReadOnly,
                child: const Text('段前空两格排版'),
              ),
              PopupMenuItem(
                value: 'punctuation',
                child: Text(_showPunctuation ? '收起标点' : '展开标点'),
              ),
              const PopupMenuItem(value: 'assistant', child: Text('写作助手设置')),
            ],
          ),
        ],
      ),
      body: _WritingKeyboardInset(
        child: SafeArea(
          top: false,
          child: IndexedStack(
            index: _tab,
            children: [
              TickerMode(enabled: _tab == 0, child: _buildEditorPane()),
              TickerMode(enabled: _tab == 1, child: _buildAgentPane()),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEditorPane() {
    final palette = MusePaletteTheme.of(context);
    final w = _writer;
    if (_workbench.loading || (_workbench.openingChapter && w == null)) {
      return const Center(child: MuseAmbientStatusText('正在打开正文…'));
    }
    if (w == null) {
      final error = _workbench.loadError ?? _commandNotice;
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: MuseSpacing.maxReadingWidth),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(MuseSpacing.s20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (error != null)
                  MuseInlineStatusBanner(
                    tone: MuseStatusTone.danger,
                    message: error,
                    actionLabel: '重试',
                    onAction: _workbench.loadError == null ? _createChapter : _loadInitial,
                  )
                else
                  MuseSurfaceBox(
                    padding: const EdgeInsets.all(MuseSpacing.s24),
                    child: Column(
                      children: [
                        Icon(Icons.edit_note_outlined, size: 28, color: palette.ink2),
                        const SizedBox(height: MuseSpacing.s12),
                        Text(
                          _novelTitle.isEmpty ? '开始写作' : _novelTitle,
                          style: MuseTypography.sectionTitle.copyWith(color: palette.ink),
                        ),
                        const SizedBox(height: MuseSpacing.s8),
                        Text(
                          '还没有章节，新建第一章开始正文创作。',
                          textAlign: TextAlign.center,
                          style: MuseTypography.body.copyWith(color: palette.ink2),
                        ),
                        const SizedBox(height: MuseSpacing.s16),
                        FilledButton.icon(
                          key: const Key('writing-create-first-chapter'),
                          style: FilledButton.styleFrom(minimumSize: _touchSize),
                          onPressed: _createChapter,
                          icon: const Icon(Icons.add, size: 18),
                          label: const Text('新建章节'),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    }
    final words = _wordCount(_bodyController.text);
    final readOnly = _editorReadOnly;
    final fontSize = math.max(
      12.0,
      17.0 * (MuseAppearanceScope.maybeOf(context)?.writingScale ?? 1.0),
    );
    final error = w.error ?? _commandNotice;
    final inset = MuseSpacing.pageHorizontal(MediaQuery.sizeOf(context).width);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: MuseSpacing.maxReadingWidth,
              ),
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: inset),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _WritingBodyHeader(
                      bodyFocusNode: _bodyFocusNode,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ConstrainedBox(
                            constraints: _touchConstraints,
                            child: TextField(
                              key: const Key('writing-chapter-title'),
                              controller: _titleController,
                              focusNode: _titleFocusNode,
                              readOnly: readOnly,
                              onChanged: (_) => _onEditorEdited(),
                              style: MuseTypography.sectionTitle
                                  .copyWith(color: palette.ink),
                              decoration: _manuscriptDecoration.copyWith(
                                hintText: '输入章节标题',
                              ),
                            ),
                          ),
                          Row(
                            children: [
                              Expanded(child: _buildEditorStatus(w, words)),
                              IconButton(
                                tooltip: '保存正文',
                                constraints: _touchConstraints,
                                onPressed: readOnly || w.saving ? null : w.flush,
                                icon: Icon(
                                  w.bodySaved ? Icons.check : Icons.save_outlined,
                                  size: 18,
                                ),
                              ),
                              IconButton(
                                key: const Key('writing-format-indent'),
                                tooltip: '段前空两格排版',
                                constraints: _touchConstraints,
                                onPressed: readOnly
                                    ? null
                                    : _applyParagraphIndentFormat,
                                icon: const Icon(
                                  Icons.format_indent_increase,
                                  size: 18,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    if (w.conflict)
                      MuseInlineStatusBanner(
                        tone: MuseStatusTone.warn,
                        message: '章节修订冲突，本地草稿已保留',
                        actionLabel: '处理冲突',
                        onAction: _showConflictRecovery,
                      )
                    else if (error != null)
                      MuseInlineStatusBanner(
                        tone: MuseStatusTone.danger,
                        message: error,
                        actionLabel: w.error == null ? null : '重试',
                        onAction: w.error == null ? null : w.retry,
                      ),
                    if (_commandNotice case final notice? when w.conflict)
                      Padding(
                        padding: const EdgeInsets.only(top: MuseSpacing.s8),
                        child: Text(
                          notice,
                          style: MuseTypography.caption.copyWith(
                            color: palette.warn.fg,
                          ),
                        ),
                      ),
                    Expanded(
                      child: TextField(
                        key: const Key('writing-chapter-body'),
                        controller: _bodyController,
                        focusNode: _bodyFocusNode,
                        readOnly: readOnly,
                        scrollController: _bodyScroll,
                        scrollPadding: const EdgeInsets.fromLTRB(0, 24, 0, 48),
                        contextMenuBuilder: (context, editable) {
                          final selection = _bodyController.selection;
                          return AdaptiveTextSelectionToolbar.buttonItems(
                            anchors: editable.contextMenuAnchors,
                            buttonItems: [
                              ...editable.contextMenuButtonItems,
                              if (selection.isValid &&
                                  !selection.isCollapsed &&
                                  !_isComposing)
                                ContextMenuButtonItem(
                                  label: '请助手修改所选片段',
                                  onPressed: () {
                                    final excerpt = selection.textInside(
                                      _bodyController.text,
                                    );
                                    ContextMenuController.removeAny();
                                    _showAssistant(excerpt: excerpt);
                                  },
                                ),
                            ],
                          );
                        },
                        onChanged: (_) => _onEditorEdited(),
                        expands: true,
                        maxLines: null,
                        minLines: null,
                        textAlignVertical: TextAlignVertical.top,
                        style: MuseTypography.reading.copyWith(
                          fontSize: fontSize,
                          color: palette.narration,
                        ),
                        strutStyle: StrutStyle(
                          fontFamily: MuseTypography.fontFamily,
                          fontSize: fontSize,
                          height: 1.7,
                          leadingDistribution: TextLeadingDistribution.even,
                        ),
                        decoration: _manuscriptDecoration.copyWith(
                          contentPadding: const EdgeInsets.only(
                            top: MuseSpacing.s12,
                            bottom: MuseSpacing.s24,
                          ),
                          hintText: '开始书写本章正文…',
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        WritingKeyboardAccessoryBar(
          editorFocusNode: _bodyFocusNode,
          forceVisible: _showPunctuation,
          onInsertPunctuation: readOnly ? null : _insertText,
          onFormatIndent: readOnly ? null : _applyParagraphIndentFormat,
          onOpenAssistant: _showAssistant,
        ),
      ],
    );
  }

  Widget _buildEditorStatus(WritingController writer, int words) {
    if (!writer.hasLoadedBody) {
      return const MuseAmbientStatusText('正文尚未打开');
    }
    if (!writer.bodySaved && !writer.conflict && writer.error == null) {
      return MuseAmbientStatusText(writer.durable ? '待保存' : '草稿待暂存');
    }
    final wordCount = MuseAmbientStatusText('$words 字');
    final revision = _recentSavedRevision;
    if (revision == null) return wordCount;
    return AnimatedBuilder(
      animation: _savedStatusController,
      child: wordCount,
      builder: (context, child) {
        final elapsed = _savedStatusController.value;
        if (elapsed == 1) return child!;
        final fade = const Interval(0.82, 1).transform(elapsed);
        return Stack(
          alignment: AlignmentDirectional.centerStart,
          children: [
            if (fade > 0) Opacity(opacity: fade, child: child),
            Opacity(
              opacity: 1 - fade,
              child: MuseAmbientStatusText('已保存 r$revision'),
            ),
          ],
        );
      },
    );
  }

  Widget _buildAgentPane() {
    final palette = MusePaletteTheme.of(context);
    if (_workbench.loadingAgent) {
      return const Center(child: MuseAmbientStatusText('正在打开写作助手…'));
    }
    if (_workbench.agentError case final error?) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(MuseSpacing.s20),
          child: MuseInlineStatusBanner(
            tone: MuseStatusTone.danger,
            message: error,
            actionLabel: '重试',
            onAction: _ensureAgentSession,
          ),
        ),
      );
    }
    final agent = _agent;
    if (agent == null) return const SizedBox.shrink();
    final references = agent.selection.chapterIds.length +
        agent.selection.cards.length +
        agent.selection.worldbookIds.length;
    final horizontal = MuseSpacing.pageHorizontal(MediaQuery.sizeOf(context).width);
    final header = Row(
      children: [
        Expanded(
          child: Text(
            _excerpt == null ? '参考本章' : '原文摘录',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: MuseTypography.label.copyWith(color: palette.ink2),
          ),
        ),
        TextButton(
          style: TextButton.styleFrom(minimumSize: _touchSize),
          onPressed: agent.busy || agent.liveOwnerActive ? null : _chooseReferences,
          child: Text('参考资料 · $references'),
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) => Column(
        children: [
          if (constraints.maxHeight >= 200)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: horizontal),
              child: header,
            ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                horizontal, MuseSpacing.s8, horizontal, MuseSpacing.s16,
              ),
              children: [
                if (constraints.maxHeight < 200) header,
                if (agent.liveOwnerActive)
                  MuseInlineStatusBanner(
                    tone: MuseStatusTone.warn,
                    message: '会话正在另一页面生成',
                    actionLabel: '重新读取',
                    onAction: agent.retry,
                  )
                else if (_workbench.recoverableRequests.isNotEmpty)
                  MuseInlineStatusBanner(
                    tone: MuseStatusTone.warn,
                    message: '有未完成的写作任务',
                    actionLabel: '恢复未完成任务',
                    onAction: agent.busy ? null : _showRecoverableRequests,
                  ),
                if ((_commandNotice ?? agent.error) case final error?)
                  Padding(
                    padding: const EdgeInsets.only(bottom: MuseSpacing.s12),
                    child: MuseInlineStatusBanner(
                      tone: MuseStatusTone.danger,
                      message: error,
                    ),
                  ),
                if (_excerpt case final excerpt?)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: MuseSpacing.s8),
                    child: MuseSurfaceBox(
                      child: MuseListTileRow(
                        title: excerpt,
                        onTap: () => showDialog<void>(
                          context: context,
                          animationStyle: _dialogAnimation,
                          builder: (context) => AlertDialog(
                            scrollable: true,
                            title: const Text('原文摘录'),
                            content: WritingComparisonText(text: excerpt),
                            actions: [
                              TextButton(
                                style: TextButton.styleFrom(minimumSize: _touchSize),
                                onPressed: () => Navigator.pop(context),
                                child: const Text('关闭'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                for (final proposal in _workbench.pendingProposals)
                  Padding(
                    padding: const EdgeInsets.only(bottom: MuseSpacing.s8),
                    child: MuseSurfaceBox(
                      child: MuseListTileRow(
                        leading: Icon(
                          proposal.isChapter
                              ? Icons.difference_outlined
                              : Icons.person_add_outlined,
                          size: 18,
                          color: palette.ink2,
                        ),
                        title: proposal.isChapter ? '查看整章改动' : '审阅并创建作品角色',
                        subtitle: proposal.summary.trim().isEmpty
                            ? null
                            : proposal.summary.trim(),
                        showChevron: true,
                        onTap: agent.busy ? null : () => _reviewProposal(proposal),
                      ),
                    ),
                  ),
                const SizedBox(height: MuseSpacing.s8),
                Text(
                  '快捷创作',
                  style: MuseTypography.label.copyWith(color: palette.ink2),
                ),
                const SizedBox(height: MuseSpacing.s8),
                _buildQuickPrompts(agent, palette),
                const SizedBox(height: MuseSpacing.s16),
                for (final message in agent.messages)
                  Padding(
                    padding: const EdgeInsets.only(bottom: MuseSpacing.s12),
                    child: _agentBubble(
                      message.content,
                      palette,
                      isUser: message.role == 'user',
                    ),
                  ),
                if (agent.messages
                        .where((message) => message.role == 'assistant')
                        .lastOrNull
                    case final suggestion?)
                  Wrap(
                    spacing: MuseSpacing.s8,
                    children: [
                      TextButton(
                        style: TextButton.styleFrom(minimumSize: _touchSize),
                        onPressed: () => Clipboard.setData(
                          ClipboardData(text: suggestion.content),
                        ),
                        child: const Text('复制建议'),
                      ),
                      TextButton(
                        style: TextButton.styleFrom(minimumSize: _touchSize),
                        onPressed: _editorReadOnly
                            ? null
                            : () => _insertSuggestion(suggestion.content),
                        child: const Text('插入当前草稿'),
                      ),
                    ],
                  ),
                if (agent.partial.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: MuseSpacing.s8),
                    child: _agentBubble(agent.partial, palette, selectable: false),
                  ),
              ],
            ),
          ),
          _buildAgentComposer(
            agent,
            palette,
            maxLines: switch (constraints.maxHeight) {
              < 240 => 1,
              < 340 => 2,
              _ => 4,
            },
          ),
        ],
      ),
    );
  }

  Widget _buildQuickPrompts(WritingAgentController agent, MusePaletteTheme palette) {
    return LayoutBuilder(
      builder: (context, constraints) => Wrap(
        spacing: MuseSpacing.s8,
        runSpacing: MuseSpacing.s8,
        children: [
          for (final label in _quickWritingPrompts)
            SizedBox(
              width: (constraints.maxWidth - MuseSpacing.s8) / 2,
              child: Material(
                color: palette.surface,
                borderRadius: MuseRadii.fieldBorder,
                child: InkWell(
                  borderRadius: MuseRadii.fieldBorder,
                  splashFactory: NoSplash.splashFactory,
                  highlightColor: palette.surfaceHover,
                  onTap: agent.busy || agent.liveOwnerActive
                      ? null
                      : () => _sendAgentPrompt(label),
                  child: ConstrainedBox(
                    constraints: _touchConstraints,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: MuseSpacing.s12,
                        vertical: MuseSpacing.s8,
                      ),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: Text(
                          label,
                          style: MuseTypography.label.copyWith(color: palette.ink),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _agentBubble(
    String content,
    MusePaletteTheme palette, {
    bool isUser = false,
    bool selectable = true,
  }) {
    final style = MuseTypography.body.copyWith(height: 1.7, color: palette.ink);
    final bubble = MuseSurfaceBox(
      color: isUser ? palette.surface2 : palette.surface,
      padding: const EdgeInsets.all(MuseSpacing.s12),
      child: isUser || !selectable
          ? Text(content, style: style)
          : SelectableText(content, style: style),
    );
    return isUser
        ? Align(
            alignment: AlignmentDirectional.centerEnd,
            child: FractionallySizedBox(widthFactor: 0.82, child: bubble),
          )
        : bubble;
  }

  Widget _buildAgentComposer(
    WritingAgentController agent,
    MusePaletteTheme palette, {
    required int maxLines,
  }) {
    final model = _overrideModel ?? agent.model;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      child: MuseSurfaceBox(
        radius: MuseRadii.sheet,
        padding: const EdgeInsets.all(MuseSpacing.s8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: MuseSpacing.s8),
              child: ConstrainedBox(
                constraints: _touchConstraints,
                child: TextField(
                  key: const Key('writing-agent-input'),
                  controller: _agentInput,
                  focusNode: _agentFocusNode,
                  readOnly: agent.liveOwnerActive,
                  minLines: 1,
                  maxLines: maxLines,
                  onChanged: agent.edit,
                  style: MuseTypography.body.copyWith(color: palette.ink),
                  decoration: _manuscriptDecoration.copyWith(
                    hintText: '输入创作要求或修改意见…',
                  ),
                ),
              ),
            ),
            Row(
              children: [
                IconButton(
                  key: const Key('writing-agent-more'),
                  tooltip: '更多写作设置',
                  onPressed: _openAgentMoreSheet,
                  constraints: _touchConstraints,
                  icon: Icon(Icons.tune, size: 18, color: palette.ink2),
                ),
                const SizedBox(width: MuseSpacing.s4),
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: _modelBadge(
                          model.isEmpty ? '默认模型' : formatCompactModelName(model),
                          palette,
                        ),
                      ),
                      if (_narrativeStyle != '默认' || !_agentAllowDraft) ...[
                        const SizedBox(width: MuseSpacing.s4),
                        Flexible(
                          child: _modelBadge(
                            !_agentAllowDraft ? '只读' : _narrativeStyle,
                            palette,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: MuseSpacing.s4),
                if (agent.busy)
                  IconButton(
                    tooltip: '停止生成',
                    constraints: _touchConstraints,
                    onPressed: agent.stop,
                    icon: Icon(
                      Icons.stop_circle_outlined,
                      size: 22,
                      color: palette.danger.mark,
                    ),
                  )
                else
                  ValueListenableBuilder(
                    valueListenable: _agentInput,
                    builder: (context, value, _) {
                      final enabled = value.text.trim().isNotEmpty &&
                          !agent.liveOwnerActive;
                      return IconButton.filled(
                        key: const Key('writing-agent-send'),
                        tooltip: '发送',
                        constraints: _touchConstraints,
                        style: IconButton.styleFrom(
                          backgroundColor: palette.ink,
                          foregroundColor: palette.canvas,
                          disabledBackgroundColor: palette.surface2,
                          disabledForegroundColor: palette.ink2,
                        ),
                        onPressed: enabled ? () => _sendAgentPrompt() : null,
                        icon: const Icon(Icons.arrow_upward, size: 18),
                      );
                    },
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _modelBadge(String value, MusePaletteTheme palette) => DecoratedBox(
        decoration: BoxDecoration(
          color: palette.surface2,
          borderRadius: MuseRadii.pillBorder,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: MuseSpacing.s8,
            vertical: MuseSpacing.s4,
          ),
          child: Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: MuseTypography.caption.copyWith(color: palette.ink2),
          ),
        ),
      );

  Widget _buildChapterPanel(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: _DrawerShortcutChip(
                icon: Icons.people_outline,
                label: '角色',
                onTap: () {
                  final navigator = Navigator.of(context);
                  navigator.pop();
                  navigator.push<void>(
                    MaterialPageRoute(
                      builder: (_) => CharacterLibraryPage(
                        api: widget.api,
                        novelId: widget.novelId,
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(width: MuseSpacing.s8),
            Expanded(
              child: _DrawerShortcutChip(
                icon: Icons.public,
                label: '世界书',
                onTap: () {
                  final navigator = Navigator.of(context);
                  navigator.pop();
                  navigator.push<void>(
                    MaterialPageRoute(
                      builder: (_) => WorldbookManagementPage(
                        api: widget.api,
                        scope: WorldbookManagementScope.novel(widget.novelId),
                        novelName: _novelTitle,
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: MuseSpacing.s12),
        Row(
          children: [
            Expanded(
              child: Text(
                '章节目录',
                style: MuseTypography.label.copyWith(color: palette.ink2),
              ),
            ),
            TextButton.icon(
              key: const Key('writing-drawer-add-chapter'),
              onPressed: () {
                Navigator.pop(context);
                unawaited(_createChapter());
              },
              style: TextButton.styleFrom(minimumSize: _touchSize),
              icon: const Icon(Icons.add, size: 16),
              label: const Text('新建章节'),
            ),
          ],
        ),
        if (_chapters.isEmpty)
          const Padding(
            padding: EdgeInsets.all(MuseSpacing.s24),
            child: Center(child: MuseAmbientStatusText('暂无章节')),
          )
        else
          MuseSectionGroup(
            children: [
              for (final chapter in _chapters) _buildChapterRow(context, chapter),
            ],
          ),
      ],
    );
  }

  Widget _buildChapterRow(BuildContext context, WritingChapterSummary chapter) {
    final palette = MusePaletteTheme.of(context);
    final id = chapter.id;
    final activeWriter = id == _activeChapterId ? _writer : null;
    final chapterTitle = activeWriter?.title ?? chapter.title;
    final title = chapterTitle.trim().isEmpty ? '未命名章节' : chapterTitle;
    final words = _wordCount(activeWriter?.content ?? chapter.content);
    return Material(
      type: MaterialType.transparency,
      child: Ink(
        color: activeWriter == null ? null : palette.surface2,
        child: InkWell(
          key: Key('writing-chapter-item-$id'),
          splashFactory: NoSplash.splashFactory,
          highlightColor: palette.surfaceHover,
          onTap: () {
            Navigator.pop(context);
            unawaited(_openChapter(id));
          },
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
              child: Row(
                children: [
                  Icon(Icons.description_outlined, size: 18, color: palette.ink2),
                  const SizedBox(width: MuseSpacing.s8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MuseTypography.body.copyWith(color: palette.ink),
                        ),
                        Text(
                          '$words 字',
                          style: MuseTypography.caption.copyWith(
                            color: activeWriter == null ? palette.ink3 : palette.ink2,
                          ),
                        ),
                      ],
                    ),
                  ),
                  PopupMenuButton<String>(
                    tooltip: '章节操作',
                    icon: Icon(Icons.more_horiz, size: 18, color: palette.ink2),
                    style: const ButtonStyle(
                      minimumSize: WidgetStatePropertyAll(_touchSize),
                    ),
                    popUpAnimationStyle: AnimationStyle(
                      duration: MuseMotion.resolve(context, MuseMotion.state),
                    ),
                    onSelected: (action) {
                      Navigator.pop(context);
                      if (action == 'rename') {
                        unawaited(_renameChapter(chapter));
                      } else if (action == 'delete') {
                        unawaited(_deleteChapter(chapter));
                      }
                    },
                    itemBuilder: (_) => [
                      const PopupMenuItem(value: 'rename', child: Text('重命名')),
                      PopupMenuItem(
                        value: 'delete',
                        child: Text('删除', style: TextStyle(color: palette.danger.fg)),
                      ),
                    ],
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

class _WritingKeyboardInset extends StatelessWidget {
  final Widget child;

  const _WritingKeyboardInset({required this.child});

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: child,
      );
}

class _WritingBodyHeader extends StatelessWidget {
  final FocusNode bodyFocusNode;
  final Widget child;

  const _WritingBodyHeader({
    required this.bodyFocusNode,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    return ListenableBuilder(
      listenable: bodyFocusNode,
      builder: (context, child) =>
          keyboardOpen && bodyFocusNode.hasFocus
              ? const SizedBox.shrink()
              : child!,
      child: child,
    );
  }
}

class _WritingPageRoute<T> extends MaterialPageRoute<T> {
  final Duration duration;

  _WritingPageRoute({required this.duration, required super.builder});

  @override
  Duration get transitionDuration => duration;

  @override
  Duration get reverseTransitionDuration => duration;
}

class _DrawerShortcutChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _DrawerShortcutChip({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    return TextButton.icon(
      style: TextButton.styleFrom(
        minimumSize: _touchSize,
        visualDensity: VisualDensity.standard,
        backgroundColor: palette.surface2,
        foregroundColor: palette.ink,
        animationDuration: MuseMotion.resolve(context, MuseMotion.press),
        textStyle: MuseTypography.label,
      ),
      onPressed: onTap,
      icon: Icon(icon, size: 18),
      label: Text(label),
    );
  }
}
