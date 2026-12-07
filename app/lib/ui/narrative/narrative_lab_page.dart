/// NarrativeText Debug 验证页（P0-b 视觉验收 + 深色主题 A/B/C 对照承载）。
///
/// 仅通过独立入口 `main_narrative_lab.dart` 启动；不接入正式导航、
/// 不依赖业务层。顶部大标题与选择 chip 均为调试控件，不代表 muse 正式聊天页。
///
/// 主题：A=夜页(D2 基准) / B=中性炭黑 / C=克制夜页 / 日间。
/// 对白金线：**默认关闭**（沉浸模式策略），chip 仅用于手动 opt-in 对照。
library;

import 'package:flutter/material.dart';

import 'narrative_samples.dart';
import 'narrative_style.dart';
import 'narrative_text.dart';

/// 深色对照主题标识
enum LabTheme { d2night, charcoal, restrainedNight, daylight }

class NarrativeLabPage extends StatefulWidget {
  const NarrativeLabPage({super.key});

  @override
  State<NarrativeLabPage> createState() => _NarrativeLabPageState();
}

class _NarrativeLabPageState extends State<NarrativeLabPage> {
  /// 默认主题 = C 克制夜页（2026-10-24 用户定稿：沉浸 RP 模式正式默认）
  LabTheme theme = LabTheme.restrainedNight;
  bool richMode = true;
  bool dialogueBold = true;

  /// 金线：默认关闭（沉浸模式策略），chip 手动开启对照
  bool showBar = false;
  bool streaming = false;
  bool font150 = false;

  @override
  Widget build(BuildContext context) {
    final fontSize = font150 ? 24.0 : 16.0;
    final style = _styleFor(theme).copyWith(
      fontSize: fontSize,
      dialogueBold: dialogueBold,
      showDialogueBar: showBar,
    );

    return Scaffold(
      backgroundColor: style.backgroundColor,
      appBar: AppBar(
        backgroundColor: style.backgroundColor,
        foregroundColor: style.bodyColor,
        title: const Text('NarrativeText · 主题对照'),
      ),
      body: Column(
        children: [
          _controls(),
          Divider(height: 1, color: style.surfaceColor),
          Expanded(
            child: SelectionArea(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
                children: [
                  if (streaming)
                    NarrativeText(
                      data: streamingPartialText,
                      style: style,
                      streaming: true,
                      selectable: true,
                    )
                  else if (richMode) ...[
                    if (showBar) ...[
                      const _SectionLabel('— 金线 opt-in 对照（独立对白段） —'),
                      const SizedBox(height: 8),
                      NarrativeText(data: pureDialogueText, style: style, selectable: true),
                      const SizedBox(height: 16),
                    ],
                    NarrativeText(data: themeCompareText, style: style, selectable: true),
                  ] else
                    Text(
                      themeCompareText,
                      style: TextStyle(
                        fontSize: fontSize,
                        height: 1.8,
                        color: style.bodyColor,
                        fontFamily: 'NotoSansSC',
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  NarrativeStyle _styleFor(LabTheme t) {
    switch (t) {
      case LabTheme.d2night:
        return NarrativeStyle.night();
      case LabTheme.charcoal:
        return NarrativeStyle.charcoal();
      case LabTheme.restrainedNight:
        return NarrativeStyle.restrainedNight();
      case LabTheme.daylight:
        return NarrativeStyle.daylight();
    }
  }

  Widget _controls() {
    Widget themeChip(LabTheme value, String label) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: ChoiceChip(
            label: Text(label, style: const TextStyle(fontSize: 12)),
            selected: theme == value,
            onSelected: (_) => setState(() => theme = value),
            visualDensity: VisualDensity.compact,
          ),
        );

    Widget toggle(String label, bool value, ValueChanged<bool> onChanged) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: FilterChip(
            label: Text(label, style: const TextStyle(fontSize: 12)),
            selected: value,
            onSelected: onChanged,
            visualDensity: VisualDensity.compact,
          ),
        );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Wrap(
        runSpacing: 4,
        children: [
          themeChip(LabTheme.d2night, 'A 夜页'),
          themeChip(LabTheme.charcoal, 'B 炭黑'),
          themeChip(LabTheme.restrainedNight, 'C 克制夜页'),
          themeChip(LabTheme.daylight, '日间'),
          toggle('150%', font150, (v) => setState(() => font150 = v)),
          toggle(richMode ? '富文本' : '纯文本', richMode, (v) => setState(() => richMode = v)),
          toggle('流式', streaming, (v) => setState(() => streaming = v)),
          toggle('对白加粗', dialogueBold, (v) => setState(() => dialogueBold = v)),
          toggle('对白金线(开)', showBar, (v) => setState(() => showBar = v)),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  final String text;
  const _SectionLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(fontSize: 11, letterSpacing: 1, color: Colors.white38),
    );
  }
}
