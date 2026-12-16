import 'package:flutter/material.dart';

import '../../api.dart';
import '../../application/game_workspace.dart';
import '../../application/greeting_preview.dart';
import '../theme/muse_shell_tokens.dart';
import '../worldbooks/managed_source_selection.dart';

/// 新故事线: pick who takes part, how the group takes turns, who opens and
/// with which opening, then create the story line. Pops with the new story
/// line's id and its members.
class GameNewStoryLineSheet extends StatefulWidget {
  final ApiClient api;
  final GameWorkspaceController controller;
  final List<NovelMember> members;

  const GameNewStoryLineSheet({
    super.key,
    required this.api,
    required this.controller,
    required this.members,
  });

  @override
  State<GameNewStoryLineSheet> createState() => _GameNewStoryLineSheetState();
}

typedef GameStoryLineCreated = ({String id, List<String> memberIds});

class _GameNewStoryLineSheetState extends State<GameNewStoryLineSheet> {
  final _name = TextEditingController();

  /// Everyone takes part by default: a 副本 is a group scene.
  late final _selected = <String>[for (final m in widget.members) m.id];

  /// Null: the default for the cast size.
  String? _strategy;
  late String _opener = (widget.members.where((m) => m.isHost).firstOrNull ??
          widget.members.first)
      .id;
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
      // this 副本; the existing chooser handles that.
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
            novelId: widget.controller.gameId,
            sourceId: source,
            cardName: _nameOf(id),
          ),
        );
        if (!mounted) return;
        if (choice == null) {
          setState(() {
            _saving = false;
            _error = '没有选世界书，故事线还没建。';
          });
          return;
        }
        _managed[id] = choice.id;
      }
      final name = _name.text.trim();
      final id = await widget.controller.createStoryLine(
        memberIds: List.of(_selected),
        name: name.isEmpty ? '新故事线' : name,
        speakerStrategy: _selected.length > 1 ? _strategy : null,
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
        Navigator.of(context)
            .pop<GameStoryLineCreated>((id: id, memberIds: List.of(_selected)));
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '故事线没能建好，请重试。';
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
            Text('新故事线',
                style: MuseShellType.title.copyWith(color: palette.ink)),
            const SizedBox(height: 16),
            TextField(
              key: const Key('game-story-line-name'),
              controller: _name,
              enabled: !_saving,
              maxLength: 120,
              decoration:
                  const InputDecoration(hintText: '故事线名（可不填）', counterText: ''),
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
                    key: Key('game-story-line-member-${member.id}'),
                    label: Text(
                        member.isHost ? '${member.name} · 主持' : member.name),
                    selected: _selected.contains(member.id),
                    onSelected: _saving ? null : (on) => _toggle(member.id, on),
                  ),
              ],
            ),
            if (_selected.length > 1) ...[
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                key: const Key('game-story-line-strategy'),
                initialValue:
                    _strategy ?? defaultGameSpeakerStrategy(_selected.length),
                isExpanded: true,
                decoration: const InputDecoration(labelText: '发言方式'),
                items: [
                  for (final entry in gameSpeakerStrategies.entries)
                    DropdownMenuItem(
                        value: entry.key,
                        child: Text(entry.value,
                            maxLines: 1, overflow: TextOverflow.ellipsis)),
                ],
                onChanged: _saving
                    ? null
                    : (value) => setState(() => _strategy = value),
              ),
            ],
            const SizedBox(height: 12),
            SwitchListTile(
              key: const Key('game-story-line-use-opening'),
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
                        key: Key('game-story-line-opener-$id'),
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
                              key: const Key('game-story-line-opening'),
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
                              key: const Key('game-story-line-next-opening'),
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
                  key: const Key('game-story-line-error'),
                  style: MuseShellType.label.copyWith(color: palette.danger)),
            ],
            const SizedBox(height: 16),
            FilledButton(
              key: const Key('game-story-line-create'),
              onPressed: _saving ? null : _create,
              child: Text(_saving ? '正在建立…' : '开始'),
            ),
          ],
        ),
      ),
    );
  }
}
