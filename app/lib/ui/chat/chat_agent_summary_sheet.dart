import 'package:flutter/material.dart';

import '../../api.dart';
import '../components/muse_components.dart';
import '../theme/muse_tokens.dart';
import 'chat_design.dart';

class ChatAgentSummarySheet extends StatefulWidget {
  const ChatAgentSummarySheet({
    super.key,
    required this.api,
    required this.sessionId,
    required this.storyLineId,
    required this.storyLineName,
    this.avatars = const {},
  });

  final ApiClient api;
  final String sessionId;
  final String storyLineId;
  final String storyLineName;
  final Map<String, String> avatars;

  @override
  State<ChatAgentSummarySheet> createState() => _ChatAgentSummarySheetState();
}

class _ChatAgentSummarySheetState extends State<ChatAgentSummarySheet> {
  late Future<SessionSummarySnapshot> _snapshot = _load();

  Future<SessionSummarySnapshot> _load() =>
      widget.api.inspectSessionSummaries(widget.sessionId, widget.storyLineId);

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final inset = MuseSpacing.pageHorizontal(MediaQuery.sizeOf(context).width);
    final duration = MuseMotion.resolve(context, MuseMotion.state);
    final expansion = AnimationStyle(duration: duration, reverseDuration: duration);
    return ClipRRect(
      borderRadius: MuseRadii.sheetTop,
      child: ColoredBox(
        color: palette.backstageCanvas,
        child: SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * .82),
            child: FutureBuilder<SessionSummarySnapshot>(
              future: _snapshot,
              builder: (context, result) {
                final snapshot = result.data;
                final muted = MuseTypography.label.copyWith(color: palette.ink2);
                final summary = MuseTypography.body.copyWith(color: palette.ink, height: 1.7);
                final scope = MuseTypography.caption.copyWith(color: palette.ink2);
                final isStrict = snapshot?.isolationMode == 'strict';
                return ListView(
                  shrinkWrap: true,
                  padding: EdgeInsets.fromLTRB(inset, 0, inset, MuseSpacing.s24),
                  children: [
                    MuseBackstageHeaderBar(scopeLabel: '故事线 · ${widget.storyLineName}'),
                    Text('角色记忆与摘要',
                        style: MuseTypography.sectionTitle.copyWith(color: palette.ink)),
                    const SizedBox(height: MuseSpacing.s8),
                    Text('当前故事线 · ${widget.storyLineName}', style: muted),
                    const SizedBox(height: MuseSpacing.s16),
                    if (result.connectionState != ConnectionState.done)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: MuseSpacing.s24),
                        child: Center(child: CircularProgressIndicator(color: palette.ink)),
                      )
                    else if (snapshot == null)
                      MuseInlineStatusBanner(
                        tone: MuseStatusTone.danger,
                        message: '无法读取本故事线的摘要。',
                        actionLabel: '重试',
                        onAction: () => setState(() => _snapshot = _load()),
                      )
                    else ...[
                      _modePill(snapshot, isStrict, palette),
                      const SizedBox(height: MuseSpacing.s20),
                      Text('公共剧情摘要',
                          style: MuseTypography.cardTitle.copyWith(color: palette.ink)),
                      const SizedBox(height: MuseSpacing.s8),
                      MuseSurfaceBox(
                        padding: const EdgeInsets.all(MuseSpacing.s16),
                        child: snapshot.publicSummary.isEmpty
                            ? Text('暂无公共摘要。', style: muted)
                            : SelectableText(snapshot.publicSummary, style: summary),
                      ),
                      const SizedBox(height: MuseSpacing.s20),
                      Text('各角色私有摘要',
                          style: MuseTypography.cardTitle.copyWith(color: palette.ink)),
                      const SizedBox(height: MuseSpacing.s8),
                      for (final agent in snapshot.agents) ...[
                        MuseSurfaceBox(
                          child: Theme(
                            data: Theme.of(context).copyWith(
                              highlightColor: palette.surfaceHover,
                              splashColor: palette.surfaceHover,
                            ),
                            child: Material(
                              type: MaterialType.transparency,
                              child: ExpansionTile(
                                key: Key('agent-summary-${agent.characterId}'),
                                shape: const Border(),
                                collapsedShape: const Border(),
                                expansionAnimationStyle: expansion,
                                minTileHeight: 72,
                                iconColor: palette.ink2,
                                collapsedIconColor: palette.ink2,
                                tilePadding: const EdgeInsets.symmetric(horizontal: MuseSpacing.s16),
                                childrenPadding: const EdgeInsets.fromLTRB(
                                    MuseSpacing.s16, 0, MuseSpacing.s16, MuseSpacing.s16),
                                leading: ChatAvatar(
                                  agent.name,
                                  key: ValueKey(agent.characterId),
                                  cardId: agent.characterId,
                                  size: 32,
                                  avatarPath: widget.avatars[agent.characterId],
                                ),
                                title: Text(agent.name,
                                    style: MuseTypography.cardTitle.copyWith(color: palette.ink)),
                                subtitle: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Icon(Icons.lock_outline, size: 13, color: palette.ink2),
                                    const SizedBox(width: MuseSpacing.s4),
                                    Expanded(
                                      child: Wrap(
                                        spacing: MuseSpacing.s8,
                                        children: [
                                          if (agent.modelId case final model?)
                                            Text(model, style: scope),
                                          Text('仅本人可见', style: scope),
                                          if (agent.privateSummary.isEmpty)
                                            Text('暂无', style: scope),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  const SizedBox(height: MuseSpacing.s8),
                                  SelectableText(
                                    agent.privateSummary.isEmpty
                                        ? '尚未生成私有摘要。'
                                        : agent.privateSummary,
                                    style: summary,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: MuseSpacing.s12),
                      ],
                    ],
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _modePill(SessionSummarySnapshot snapshot, bool isStrict, MusePaletteTheme palette) {
    final modeLabel = switch (snapshot.isolationMode) {
      'strict' => '独立角色代理 · Strict',
      _ when snapshot.isolationDecision == 'pending' => '待升级旧会话',
      _ => '旧兼容模式',
    };
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: isStrict
              ? Color.alphaBlend(palette.ok.tint, palette.surface)
              : palette.surface2,
          borderRadius: MuseRadii.pillBorder,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(
              horizontal: MuseSpacing.s12, vertical: MuseSpacing.s8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                isStrict ? Icons.verified_user_outlined : Icons.history_toggle_off,
                size: 15,
                color: isStrict ? palette.ok.mark : palette.ink2,
              ),
              const SizedBox(width: MuseSpacing.s8),
              Flexible(
                child: Text(modeLabel,
                    style: MuseTypography.caption.copyWith(
                        color: isStrict ? palette.ok.fg : palette.ink2)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
