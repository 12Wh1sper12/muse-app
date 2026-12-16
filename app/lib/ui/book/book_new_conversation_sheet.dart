import 'package:flutter/material.dart';

import '../../api.dart';
import '../../application/book_workspace.dart';
import '../../application/greeting_preview.dart';
import '../theme/muse_shell_tokens.dart';
import '../worldbooks/managed_source_selection.dart';

/// 新对话: pick who takes part, who opens and with which opening, then
/// create the conversation. Pops with the new conversation's id and its
/// members.
class BookNewConversationSheet extends StatefulWidget {
  final ApiClient api;
  final BookWorkspaceController controller;
  final List<NovelMember> members;

  const BookNewConversationSheet({
    super.key,
    required this.api,
    required this.controller,
    required this.members,
  });

  @override
  State<BookNewConversationSheet> createState() =>
      _BookNewConversationSheetState();
}

typedef BookConversationCreated = ({String id, List<String> memberIds});

class _BookNewConversationSheetState extends State<BookNewConversationSheet> {
  final _name = TextEditingController();
  late final _selected = <String>[widget.members.first.id];
  late String _opener = widget.members.first.id;
  late Future<GreetingPreview> _opening = _load(_opener);
  final _managed = <String, String?>{};
  bool _useOpening = true, _saving = false;
  String? _error;

  Future<GreetingPreview> _load(String cardId) =>
      GreetingPreview.load(widget.api, cardId, group: _selected.length > 1);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  String _nameOf(String id) =>
      widget.members.where((m) => m.id == id).firstOrNull?.name ?? '角色';

  void _toggle(String id, bool on) {
    setState(() {
      final wasGroup = _selected.length > 1;
      if (on) {
        if (!_selected.contains(id)) _selected.add(id);
      } else if (_selected.length > 1) {
        _selected.remove(id);
      }
      if (!_selected.contains(_opener)) {
        _setOpener(_selected.first);
      } else if (wasGroup != _selected.length > 1) {
        // Group-only greetings come and go with the second member.
        _opening = _load(_opener);
      }
      _error = null;
    });
  }

  void _setOpener(String id) {
    if (_opener == id) return;
    _opener = id;
    _opening = _load(id);
  }

  Future<void> _create() async {
    if (_saving) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final preview = _useOpening ? await _opening : null;
      final opening = preview?.selected ?? GameChatOpening.none;
      // A character that brought its own worldbook needs a copy private to
      // this book; the existing chooser handles that.
      for (final id in _selected) {
        if (_managed.containsKey(id)) continue;
        final source = await widget.controller.managedWorldbookSourceId(id);
        if (!mounted) return;
        if (source == null) continue;
        final choice = await showDialog<({String id, bool copied})>(
          context: context,
          barrierDismissible: false,
          builder: (_) => ManagedSourceSelection(
            api: widget.api,
            novelId: widget.controller.bookId,
            sourceId: source,
            cardName: _nameOf(id),
          ),
        );
        if (!mounted) return;
        if (choice == null) {
          setState(() {
            _saving = false;
            _error = '没有选世界书，对话还没建。';
          });
          return;
        }
        _managed[id] = choice.id;
      }
      final name = _name.text.trim();
      final id = await widget.controller.createConversation(
        memberIds: List.of(_selected),
        name: name.isEmpty ? '新对话' : name,
        opening: opening,
        openingVersions: preview?.savedVersions ?? const [],
        initialVariables: preview?.selectedVariables ?? const {},
        openingCardId: opening.kind == GameOpeningKind.none ? null : _opener,
        managedBookSelections: {
          for (final id in _selected)
            if (_managed.containsKey(id)) id: _managed[id],
        },
      );
      if (mounted) {
        Navigator.of(context).pop<BookConversationCreated>(
            (id: id, memberIds: List.of(_selected)));
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '对话没能建好，请重试。';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = MuseShellPalette.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
          20, 20, 20, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('新对话',
                style: MuseShellType.title.copyWith(color: palette.ink)),
            const SizedBox(height: 16),
            TextField(
              key: const Key('book-conversation-name'),
              controller: _name,
              enabled: !_saving,
              maxLength: 120,
              decoration:
                  const InputDecoration(hintText: '对话名（可不填）', counterText: ''),
            ),
            const SizedBox(height: 16),
            Text('谁参加',
                style: MuseShellType.caption.copyWith(color: palette.ink3)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final member in widget.members)
                  FilterChip(
                    key: Key('book-conversation-member-${member.id}'),
                    label: Text(member.name),
                    selected: _selected.contains(member.id),
                    onSelected: _saving ? null : (on) => _toggle(member.id, on),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            SwitchListTile(
              key: const Key('book-conversation-use-opening'),
              contentPadding: EdgeInsets.zero,
              title: Text('用角色的开场白',
                  style: MuseShellType.body.copyWith(color: palette.ink)),
              value: _useOpening,
              onChanged:
                  _saving ? null : (on) => setState(() => _useOpening = on),
            ),
            if (_useOpening) ...[
              if (_selected.length > 1) ...[
                Text('谁来开场',
                    style: MuseShellType.caption.copyWith(color: palette.ink3)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final id in _selected)
                      ChoiceChip(
                        key: Key('book-conversation-opener-$id'),
                        label: Text(_nameOf(id)),
                        selected: _opener == id,
                        onSelected: _saving
                            ? null
                            : (_) => setState(() => _setOpener(id)),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
              ],
              FutureBuilder<GreetingPreview>(
                future: _opening,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return Text('开场白没能读出来。',
                        style: MuseShellType.label
                            .copyWith(color: palette.danger));
                  }
                  final preview = snapshot.data;
                  if (preview == null) {
                    return const LinearProgressIndicator(minHeight: 2);
                  }
                  final text = preview.selected.text;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      GestureDetector(
                        // Swipe left or right for the other openings.
                        onHorizontalDragEnd: _saving || !preview.canSwitch
                            ? null
                            : (details) {
                                final v = details.primaryVelocity ?? 0;
                                if (v.abs() < 200) return;
                                setState(
                                    () => preview.switchBy(v < 0 ? 1 : -1));
                              },
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 180),
                          child: SingleChildScrollView(
                            child: Text(
                              text.isEmpty
                                  ? '${preview.name}没有开场白，你来写第一句。'
                                  : preview.displayText(text),
                              key: const Key('book-conversation-opening'),
                              style: MuseShellType.label
                                  .copyWith(color: palette.ink2, height: 1.7),
                            ),
                          ),
                        ),
                      ),
                      if (preview.showSwitcher)
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            IconButton(
                              tooltip: '上一个开场',
                              onPressed: _saving
                                  ? null
                                  : () => setState(() => preview.switchBy(-1)),
                              icon: const Icon(Icons.chevron_left),
                            ),
                            Text(
                                '${preview.index + 1} / ${preview.openings.length}',
                                style: MuseShellType.caption
                                    .copyWith(color: palette.ink3)),
                            IconButton(
                              key: const Key('book-conversation-next-opening'),
                              tooltip: '下一个开场',
                              onPressed: _saving
                                  ? null
                                  : () => setState(() => preview.switchBy(1)),
                              icon: const Icon(Icons.chevron_right),
                            ),
                          ],
                        ),
                    ],
                  );
                },
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!,
                  key: const Key('book-conversation-error'),
                  style: MuseShellType.label.copyWith(color: palette.danger)),
            ],
            const SizedBox(height: 16),
            FilledButton(
              key: const Key('book-conversation-create'),
              onPressed: _saving ? null : _create,
              child: Text(_saving ? '正在建立…' : '开始'),
            ),
          ],
        ),
      ),
    );
  }
}
