import 'package:flutter/material.dart';

import '../../api.dart';
import '../../application/chapter_collect.dart';
import '../../models.dart';
import '../theme/muse_shell_tokens.dart';

/// What the sheet wrote.
typedef CollectedChapter = ({String chapterId, String title});

/// 收进章节: choose a new or an existing chapter and whether the player's
/// lines go in, see what will be written, then write it. Pops with the
/// chapter it wrote to.
class CollectChapterSheet extends StatefulWidget {
  final ApiClient api;
  final String bookId;
  final String conversationName;

  /// The conversation and story line to collect. The whole line is read
  /// from the database: the chat only keeps its latest messages loaded.
  final String sessionId, storyLineId;

  const CollectChapterSheet({
    super.key,
    required this.api,
    required this.bookId,
    required this.conversationName,
    required this.sessionId,
    required this.storyLineId,
  });

  @override
  State<CollectChapterSheet> createState() => _CollectChapterSheetState();
}

class _CollectChapterSheetState extends State<CollectChapterSheet> {
  late final _title = TextEditingController(text: widget.conversationName);
  late Future<List<NovelChapterListItem>> _chapters =
      widget.api.listChapterMetadata(widget.bookId);
  bool _includePlayer = false, _append = false, _saving = false;
  String? _chapterId, _error;
  List<ChatMessage>? _messages;
  bool _messagesFailed = false;

  @override
  void initState() {
    super.initState();
    _loadMessages();
  }

  Future<void> _loadMessages() async {
    setState(() => _messagesFailed = false);
    try {
      final messages = await widget.api
          .getMessages(widget.sessionId, storyLineId: widget.storyLineId);
      if (mounted) setState(() => _messages = messages);
    } catch (_) {
      if (mounted) setState(() => _messagesFailed = true);
    }
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  final _texts = <bool, String>{};
  String get _text => _texts[_includePlayer] ??=
      collectedChapterText(_messages!, includePlayer: _includePlayer);

  Future<void> _save(List<NovelChapterListItem> chapters) async {
    if (_saving) return;
    final text = _text;
    final ChapterTarget target;
    final String title;
    if (_append) {
      final chapter = chapters.where((c) => c.id == _chapterId).firstOrNull;
      if (chapter == null) {
        setState(() => _error = '请选一章。');
        return;
      }
      target = AppendChapterTarget(chapter.id);
      title = chapter.title;
    } else {
      title = _title.text.trim().isEmpty ? '未命名章节' : _title.text.trim();
      target = NewChapterTarget(title);
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final id = await collectIntoChapter(widget.api,
          bookId: widget.bookId, target: target, text: text);
      if (mounted) {
        Navigator.of(context).pop<CollectedChapter>((chapterId: id, title: title));
      }
    } on ChapterChangedWhileCollecting catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = error.toString();
          _chapters = widget.api.listChapterMetadata(widget.bookId);
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '没能写进章节，请重试。';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = MuseShellPalette.of(context);
    if (_messages == null) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: _messagesFailed
            ? Column(mainAxisSize: MainAxisSize.min, children: [
                Text('对话没能读出来。',
                    style: MuseShellType.label.copyWith(color: palette.danger)),
                TextButton(onPressed: _loadMessages, child: const Text('重试')),
              ])
            : const LinearProgressIndicator(minHeight: 2),
      );
    }
    final text = _text;
    final preview =
        text.length > 600 ? '${text.substring(0, 600)}…' : text;
    return Padding(
      padding: EdgeInsets.fromLTRB(
          20, 20, 20, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: FutureBuilder<List<NovelChapterListItem>>(
        future: _chapters,
        builder: (context, snapshot) {
          final chapters = snapshot.data ?? const <NovelChapterListItem>[];
          return SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('收进章节',
                    style: MuseShellType.title.copyWith(color: palette.ink)),
                const SizedBox(height: 4),
                Text('把这段对话整理成正文。原对话不会变。',
                    style: MuseShellType.label.copyWith(color: palette.ink2)),
                const SizedBox(height: 16),
                SegmentedButton<bool>(
                  key: const Key('collect-target'),
                  segments: const [
                    ButtonSegment(value: false, label: Text('新的一章')),
                    ButtonSegment(value: true, label: Text('接在已有章节后')),
                  ],
                  selected: {_append},
                  showSelectedIcon: false,
                  onSelectionChanged: _saving
                      ? null
                      : (value) => setState(() {
                            _append = value.first;
                            _error = null;
                          }),
                ),
                const SizedBox(height: 12),
                if (!_append)
                  TextField(
                    key: const Key('collect-title'),
                    controller: _title,
                    enabled: !_saving,
                    maxLength: 120,
                    decoration: const InputDecoration(
                        hintText: '章节标题', counterText: ''),
                  )
                else if (snapshot.hasError)
                  Text('章节列表没能读出来。',
                      style: MuseShellType.label.copyWith(color: palette.danger))
                else if (!snapshot.hasData)
                  const LinearProgressIndicator(minHeight: 2)
                else if (chapters.isEmpty)
                  Text('这本书还没有章节，先收成新的一章吧。',
                      key: const Key('collect-no-chapters'),
                      style: MuseShellType.label.copyWith(color: palette.ink2))
                else
                  DropdownButtonFormField<String>(
                    key: const Key('collect-chapter'),
                    initialValue: _chapterId,
                    isExpanded: true,
                    hint: const Text('选一章'),
                    items: [
                      for (final chapter in chapters)
                        DropdownMenuItem(
                          value: chapter.id,
                          child: Text(
                            [
                              if (chapter.volume.isNotEmpty) chapter.volume,
                              chapter.title,
                            ].join(' · '),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: _saving
                        ? null
                        : (id) => setState(() {
                              _chapterId = id;
                              _error = null;
                            }),
                  ),
                SwitchListTile(
                  key: const Key('collect-include-player'),
                  contentPadding: EdgeInsets.zero,
                  title: Text('收进我说的话',
                      style: MuseShellType.body.copyWith(color: palette.ink)),
                  subtitle: Text('不收时只留角色写的正文',
                      style:
                          MuseShellType.caption.copyWith(color: palette.ink3)),
                  value: _includePlayer,
                  onChanged: _saving
                      ? null
                      : (value) => setState(() => _includePlayer = value),
                ),
                const SizedBox(height: 4),
                Text(
                  text.isEmpty ? '没有可以收的内容' : '约 ${text.length} 字',
                  key: const Key('collect-count'),
                  style: MuseShellType.caption.copyWith(color: palette.ink3),
                ),
                const SizedBox(height: 6),
                if (text.isNotEmpty)
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 180),
                    child: SingleChildScrollView(
                      child: Text(
                        preview,
                        key: const Key('collect-preview'),
                        style: MuseShellType.label
                            .copyWith(color: palette.ink2, height: 1.7),
                      ),
                    ),
                  ),
                if (_error != null) ...[
                  const SizedBox(height: 10),
                  Text(_error!,
                      key: const Key('collect-error'),
                      style: MuseShellType.label.copyWith(color: palette.danger)),
                ],
                const SizedBox(height: 16),
                FilledButton(
                  key: const Key('collect-confirm'),
                  onPressed: _saving ||
                          text.isEmpty ||
                          (_append && _chapterId == null)
                      ? null
                      : () => _save(chapters),
                  child: Text(_saving ? '正在写入…' : '收进章节'),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
