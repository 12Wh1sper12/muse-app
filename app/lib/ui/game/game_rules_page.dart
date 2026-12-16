import 'package:flutter/material.dart';

import '../../api.dart';
import '../../application/game_rules.dart';
import '../theme/muse_shell_theme_data.dart';
import '../theme/muse_shell_tokens.dart';

/// 副本的玩法设置：导演、角色状态、回合选项、检定和内心独白。每个开关改完
/// 立刻保存；故事线默认跟着副本走。
class GameRulesPage extends StatefulWidget {
  final ApiClient api;
  final String gameId;

  const GameRulesPage({super.key, required this.api, required this.gameId});

  @override
  State<GameRulesPage> createState() => _GameRulesPageState();
}

class _GameRulesPageState extends State<GameRulesPage> {
  late final GameRulesController _controller =
      GameRulesController(api: widget.api, gameId: widget.gameId);
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_changed);
    _controller.load();
  }

  @override
  void dispose() {
    _controller.removeListener(_changed);
    _controller.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _set(GameRules next) async {
    setState(() => _error = null);
    try {
      await _controller.save(next);
    } catch (_) {
      if (mounted) setState(() => _error = '没能保存，请重试。');
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = MuseShellPalette.of(context);
    final rules = _controller.rules;
    final enabled = rules != null && !_controller.busy;
    Widget toggle(String key, String title, String subtitle, bool value,
            GameRules Function(GameRules, bool) apply) =>
        SwitchListTile(
          key: Key('game-rule-$key'),
          contentPadding: const EdgeInsets.symmetric(horizontal: 20),
          title: Text(title,
              style: MuseShellType.body.copyWith(color: palette.ink)),
          subtitle: Text(subtitle,
              style: MuseShellType.caption.copyWith(color: palette.ink3)),
          value: value,
          onChanged: enabled ? (on) => _set(apply(rules, on)) : null,
        );
    return MuseShellScope(
      palette: palette,
      child: Scaffold(
        key: const Key('game-rules'),
        backgroundColor: palette.canvas,
        appBar: AppBar(title: const Text('玩法')),
        body: _controller.loading && rules == null
            ? const Center(
                child: SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2)))
            : rules == null
                ? Center(
                    child: TextButton(
                      onPressed: _controller.load,
                      child: const Text('没能读出玩法设置，点这里重试'),
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.only(bottom: 32),
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                        child: Text(
                          _controller.overriddenStoryLines == 0
                              ? '这个副本里的故事线都按这里的设置。'
                              : '这个副本里的故事线都按这里的设置；有 '
                                  '${_controller.overriddenStoryLines} 条在'
                                  '故事线里单独改过，改过的那几项以故事线为准。',
                          key: const Key('game-rules-note'),
                          style:
                              MuseShellType.label.copyWith(color: palette.ink2),
                        ),
                      ),
                      toggle('director', '导演', '按事件和节奏安排剧情，幕后能看到它的安排',
                          rules.director, (r, on) => r.copyWith(director: on)),
                      toggle(
                          'director-agent',
                          '独立导演',
                          '导演单独想一轮，角色看不到它的安排；用量约多一倍',
                          rules.directorAgent,
                          (r, on) => r.copyWith(directorAgent: on)),
                      toggle(
                          'actor-state',
                          '角色状态',
                          '每轮记下角色的心情、处境等，幕后"角色心事"里能看到',
                          rules.actorState,
                          (r, on) => r.copyWith(actorState: on)),
                      toggle('choices', '回合选项', '每轮给出几个可选的行动', rules.choices,
                          (r, on) => r.copyWith(choices: on)),
                      toggle('dice', '检定', '有风险的行动掷骰决定成败', rules.diceCheck,
                          (r, on) => r.copyWith(diceCheck: on)),
                      toggle(
                          'monologue',
                          '内心独白',
                          '角色在言行之外写下心里话，只给你看',
                          rules.monologue,
                          (r, on) => r.copyWith(monologue: on)),
                      if (_error != null)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                          child: Text(_error!,
                              key: const Key('game-rules-error'),
                              style: MuseShellType.label
                                  .copyWith(color: palette.danger)),
                        ),
                    ],
                  ),
      ),
    );
  }
}
