import 'package:flutter/material.dart';

import '../../api.dart';
import '../theme/muse_shell_tokens.dart';

/// Where one script takes effect, in words.
String describeRegexScript(CardRegexScript script) {
  final layers = <String>[
    if (script.layers.contains(RegexLayer.saved)) '改写保存的原文',
    if (script.layers.contains(RegexLayer.prompt)) '只改发给模型的内容',
    if (script.layers.contains(RegexLayer.display)) '只改显示',
  ];
  final targets = <String>[
    for (final name in script.placementNames)
      switch (name) {
        'user_input' => '玩家的话',
        'ai_output' => '角色的回复',
        'world_info' => '世界书',
        'reasoning' => '思考过程',
        'slash_command' => '指令',
        _ => '旧版显示',
      },
  ];
  final where = targets.isEmpty ? '全部文本' : targets.join('、');
  final hang = script.mayHang ? ' · 查找式可能让界面卡死，不会运行' : '';
  return '$where · ${layers.join('、')}$hang';
}

/// The regex scripts a card carries. On import it only counts them; on the
/// detail page each script has a switch.
class RegexScriptsPanel extends StatelessWidget {
  final List<CardRegexScript> scripts;

  /// Null hides the switches (import preview) or disables them (busy).
  final void Function(CardRegexScript, bool)? onToggle;

  /// Whether switches are shown at all.
  final bool editable;

  const RegexScriptsPanel({
    super.key,
    required this.scripts,
    this.onToggle,
    this.editable = false,
  });

  @override
  Widget build(BuildContext context) {
    final palette = MuseShellPalette.of(context);
    if (scripts.isEmpty) return const SizedBox.shrink();
    final on = scripts.where((s) => s.enabled).length;
    final summary = on == scripts.length
        ? '${scripts.length} 条，都会生效。'
        : '${scripts.length} 条，$on 条生效，${scripts.length - on} 条作者默认关着。';
    final hanging = scripts.where((s) => s.mayHang).length;
    final hangNote =
        hanging == 0 ? '' : '其中 $hanging 条的查找式可能让界面卡死，不会运行。';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('正则脚本', style: MuseShellType.title.copyWith(color: palette.ink)),
        const SizedBox(height: 4),
        Text(
          editable
              ? '卡作者写的文本替换规则，常用来隐藏或整理状态栏。'
                  '不想要的可以关掉。'
              : '$summary$hangNote卡作者写的文本替换规则，常用来隐藏或整理状态栏。'
                  '导入后可以在角色详情里逐条关掉。',
          key: const Key('regex-scripts-summary'),
          style: MuseShellType.label.copyWith(color: palette.ink2),
        ),
        if (editable)
          for (final script in scripts)
            MergeSemantics(
              child: Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(script.name,
                              style: MuseShellType.body
                                  .copyWith(color: palette.ink)),
                          Text(describeRegexScript(script),
                              style: MuseShellType.caption
                                  .copyWith(color: palette.ink3)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Switch(
                      key: Key('regex-script-${script.source}-${script.index}'),
                      value: script.enabled,
                      onChanged: onToggle == null
                          ? null
                          : (value) => onToggle!(script, value),
                    ),
                  ],
                ),
              ),
            ),
      ],
    );
  }
}
