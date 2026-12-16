import 'package:flutter/material.dart';

import '../../api.dart';
import '../../application/game_backstage.dart';
import '../theme/muse_shell_tokens.dart';

/// Where the backstage sends the player next.
enum BackstageLink {
  /// 编剧台: talk the plot over with the author assistant.
  desk,

  /// Each character's private memory of this story line.
  memories,
}

/// C 幕后（导演视角）：导演指令、导演的安排、角色心事、怀疑和已揭示的真相。
/// 这里的内容角色看不到。Pops with a [BackstageLink] to open a deeper page.
class GameBackstageSheet extends StatefulWidget {
  final ApiClient api;
  final String sessionId;

  const GameBackstageSheet(
      {super.key, required this.api, required this.sessionId});

  @override
  State<GameBackstageSheet> createState() => _GameBackstageSheetState();
}

class _GameBackstageSheetState extends State<GameBackstageSheet> {
  late final GameBackstageController _controller;
  final _directives = TextEditingController();
  bool _seeded = false, _editing = false;

  @override
  void initState() {
    super.initState();
    _controller =
        GameBackstageController(api: widget.api, sessionId: widget.sessionId)
          ..addListener(_changed);
    _controller.refresh();
  }

  void _changed() {
    final snapshot = _controller.snapshot;
    if (!_seeded && snapshot != null) {
      _seeded = true;
      _directives.text = snapshot.directives;
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _controller
      ..removeListener(_changed)
      ..dispose();
    _directives.dispose();
    super.dispose();
  }

  void _say(String text) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _saveDirectives() async {
    FocusManager.instance.primaryFocus?.unfocus();
    try {
      await _controller.saveDirectives(_directives.text);
      if (!mounted) return;
      setState(() => _editing = false);
      _say(_controller.leaks.isEmpty
          ? '导演指令已保存，下一轮起生效。'
          : '已保存。指令里提到了角色的秘密，导演会知道，角色仍看不到。');
    } catch (_) {
      if (mounted) _say('没能保存导演指令，请重试。');
    }
  }

  Future<void> _toggleDirector(bool on) async {
    try {
      await _controller.setDirectorEnabled(on);
    } catch (_) {
      if (mounted) _say('没能切换导演，请重试。');
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = MuseShellPalette.of(context);
    final snapshot = _controller.snapshot;
    final height = MediaQuery.sizeOf(context).height;
    final Widget body;
    if (snapshot == null) {
      body = Center(
        child: _controller.loadError != null
            ? TextButton(
                onPressed: _controller.refresh,
                child: const Text('幕后没能读出来，点这里重试'))
            : const SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2)),
      );
    } else {
      body = ListView(
        key: const Key('game-backstage'),
        padding: EdgeInsets.fromLTRB(
            20, 0, 20, 24 + MediaQuery.viewInsetsOf(context).bottom),
        children: [
          SwitchListTile(
            key: const Key('game-backstage-director'),
            contentPadding: EdgeInsets.zero,
            title: Text('导演',
                style: MuseShellType.body.copyWith(color: palette.ink)),
            subtitle: Text(
                snapshot.directorEnabled ? '每轮之前安排局面和事件' : '关着：角色自己推进',
                style: MuseShellType.caption.copyWith(color: palette.ink3)),
            value: snapshot.directorEnabled,
            onChanged: _controller.busy ? null : _toggleDirector,
          ),
          _Heading('导演指令', trailing: _directivesAction(palette)),
          if (_editing)
            TextField(
              key: const Key('game-backstage-directives'),
              controller: _directives,
              autofocus: true,
              minLines: 3,
              maxLines: 8,
              style: MuseShellType.body.copyWith(color: palette.ink),
              decoration: const InputDecoration(hintText: '比如：让雨下大一点，今晚有人敲门。'),
            )
          else
            _Body(
              snapshot.directives.isEmpty
                  ? '还没有指令。写给导演的话只有导演看得到。'
                  : snapshot.directives,
              key: const Key('game-backstage-directives-text'),
              muted: snapshot.directives.isEmpty,
            ),
          if (snapshot.hasScene) ...[
            const _Heading('导演的安排'),
            if (snapshot.location.isNotEmpty) _Field('地点', snapshot.location),
            if (snapshot.event.isNotEmpty) _Field('当前事件', snapshot.event),
            if (snapshot.worldState.isNotEmpty)
              _Field('局面', snapshot.worldState),
            if (snapshot.plan.isNotEmpty) _Field('计划', snapshot.plan),
          ],
          const _Heading('角色心事'),
          if (snapshot.characters.every((c) => c.isEmpty))
            const _Body('角色还没有秘密、状态或被人怀疑。', muted: true),
          for (final character in snapshot.characters)
            if (!character.isEmpty) _CharacterCard(character: character),
          if (snapshot.variables.isNotEmpty) ...[
            const _Heading('故事变量'),
            for (final entry in snapshot.variables.entries)
              _Field(entry.key, entry.value),
          ],
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  key: const Key('game-backstage-desk'),
                  onPressed: () =>
                      Navigator.of(context).pop(BackstageLink.desk),
                  child: const Text('编剧台'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton(
                  key: const Key('game-backstage-memories'),
                  onPressed: () =>
                      Navigator.of(context).pop(BackstageLink.memories),
                  child: const Text('角色记忆'),
                ),
              ),
            ],
          ),
        ],
      );
    }
    return SizedBox(
      height: height * 0.82,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 2),
            child: Text('幕后',
                style: MuseShellType.title.copyWith(color: palette.ink)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
            child: Text('导演视角。这里的内容角色看不到。',
                style: MuseShellType.caption.copyWith(color: palette.ink3)),
          ),
          Expanded(child: body),
        ],
      ),
    );
  }

  Widget _directivesAction(MuseShellPalette palette) => _editing
      ? Row(mainAxisSize: MainAxisSize.min, children: [
          TextButton(
            onPressed: _controller.busy
                ? null
                : () => setState(() {
                      _editing = false;
                      _directives.text = _controller.snapshot?.directives ?? '';
                    }),
            child: const Text('取消'),
          ),
          TextButton(
            key: const Key('game-backstage-directives-save'),
            onPressed: _controller.busy ? null : _saveDirectives,
            child: const Text('保存'),
          ),
        ])
      : TextButton(
          key: const Key('game-backstage-directives-edit'),
          onPressed: () => setState(() => _editing = true),
          child: const Text('编辑'),
        );
}

class _Heading extends StatelessWidget {
  final String text;
  final Widget? trailing;
  const _Heading(this.text, {this.trailing});

  @override
  Widget build(BuildContext context) {
    final palette = MuseShellPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(text,
                style: MuseShellType.overline.copyWith(color: palette.accent)),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

class _Body extends StatelessWidget {
  final String text;
  final bool muted;
  const _Body(this.text, {super.key, this.muted = false});

  @override
  Widget build(BuildContext context) {
    final palette = MuseShellPalette.of(context);
    return Text(text,
        style: (muted ? MuseShellType.label : MuseShellType.body)
            .copyWith(color: muted ? palette.ink3 : palette.ink2));
  }
}

class _Field extends StatelessWidget {
  final String label, value;
  const _Field(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    final palette = MuseShellPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Text.rich(TextSpan(children: [
        TextSpan(
            text: '$label　',
            style: MuseShellType.caption.copyWith(color: palette.ink3)),
        TextSpan(
            text: value,
            style: MuseShellType.label.copyWith(color: palette.ink2)),
      ])),
    );
  }
}

class _CharacterCard extends StatelessWidget {
  final BackstageCharacter character;
  const _CharacterCard({required this.character});

  @override
  Widget build(BuildContext context) {
    final palette = MuseShellPalette.of(context);
    final c = character;
    return Container(
      key: Key('game-backstage-character-${c.id}'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.fromLTRB(0, 8, 0, 10),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: palette.hairline)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(c.name, style: MuseShellType.body.copyWith(color: palette.ink)),
          if (c.secret.isNotEmpty) _Field('秘密', c.secret),
          for (final entry in c.state.entries)
            _Field(entry.key, '${entry.value}'),
          if (c.suspicion case final value?)
            _Field(
                '被怀疑',
                [
                  '$value / 100',
                  if (c.suspicionStage case final stage?) stage,
                  if (c.suspicionReason case final reason?) reason,
                ].join(' · ')),
          if (c.truth case final truth?) ...[
            _Field('已揭示', truth),
            if (c.knowers.isNotEmpty) _Field('知情者', c.knowers.join('、')),
          ],
        ],
      ),
    );
  }
}
