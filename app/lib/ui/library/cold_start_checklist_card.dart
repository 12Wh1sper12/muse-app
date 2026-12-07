import 'package:flutter/material.dart';

import '../../application/cold_start_checklist.dart';
import '../components/muse_components.dart';
import '../theme/muse_tokens.dart';

class ColdStartChecklistCard extends StatelessWidget {
  final ColdStartChecklistStatus status;
  final VoidCallback? onConfigureModel;
  final VoidCallback? onAddMaterial;
  final VoidCallback? onStartConversation;
  final VoidCallback onDismiss;

  const ColdStartChecklistCard({
    super.key,
    required this.status,
    required this.onConfigureModel,
    required this.onAddMaterial,
    required this.onStartConversation,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final modelSubtitle = switch (status) {
      ColdStartChecklistStatus(hasModel: true) => '已配置默认模型，可随时调整',
      ColdStartChecklistStatus(modelReadFailed: true) => '未能读取模型配置，点此检查',
      _ => '连接模型接口并设置默认模型',
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: MuseSpacing.s12),
      child: Column(
        key: const Key('cold-start-checklist'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '开始使用 muse',
                      style: MuseTypography.cardTitle.copyWith(
                        color: palette.ink,
                      ),
                    ),
                    Text(
                      '已完成 ${status.completedCount} / 3 · 按需准备即可开始',
                      style: MuseTypography.caption.copyWith(color: palette.ink2),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: MuseSpacing.s8),
              IconButton(
                key: const Key('cold-start-dismiss'),
                tooltip: '暂不显示新手清单',
                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                visualDensity: VisualDensity.standard,
                onPressed: onDismiss,
                icon: Icon(Icons.close, size: 18, color: palette.ink2),
              ),
            ],
          ),
          const SizedBox(height: MuseSpacing.s8),
          MuseSectionGroup(
            dividerIndent: 52,
            children: [
              _ChecklistStep(
                rowKey: const Key('cold-start-step-model'),
                title: '配置模型服务',
                subtitle: modelSubtitle,
                pendingIcon: Icons.dns_outlined,
                completed: status.hasModel,
                needsCheck: status.modelReadFailed,
                onTap: onConfigureModel,
              ),
              _ChecklistStep(
                rowKey: const Key('cold-start-step-material'),
                title: '新建作品或导入角色',
                subtitle: status.hasCharacterOrNovel
                    ? '已有作品或角色卡，可继续扩充'
                    : '创建一部作品，或在资料库新建与导入角色卡',
                pendingIcon: Icons.auto_stories_outlined,
                completed: status.hasCharacterOrNovel,
                onTap: onAddMaterial,
              ),
              _ChecklistStep(
                rowKey: const Key('cold-start-step-start'),
                title: '开始第一次演绎或写作',
                subtitle: status.hasCharacterOrNovel
                    ? '选择角色预览开场，或打开作品开始写作'
                    : '准备好角色或作品后即可进入对话与写作台',
                pendingIcon: Icons.forum_outlined,
                completed: status.hasSession,
                onTap: onStartConversation,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ChecklistStep extends StatelessWidget {
  final Key rowKey;
  final String title;
  final String subtitle;
  final IconData pendingIcon;
  final bool completed;
  final bool needsCheck;
  final VoidCallback? onTap;

  const _ChecklistStep({
    required this.rowKey,
    required this.title,
    required this.subtitle,
    required this.pendingIcon,
    required this.completed,
    required this.onTap,
    this.needsCheck = false,
  });

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final (statusText, statusColor) = switch ((completed, needsCheck)) {
      (true, _) => ('已完成', palette.ok.fg),
      (false, true) => ('待检查', palette.warn.fg),
      (false, false) => (null, null),
    };
    return Material(
      type: MaterialType.transparency,
      child: MergeSemantics(
        child: Semantics(
          button: true,
          enabled: onTap != null,
          child: InkWell(
            key: rowKey,
            borderRadius: MuseRadii.cardBorder,
            highlightColor: palette.surfaceHover,
            splashFactory: NoSplash.splashFactory,
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 72),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: MuseSpacing.s16,
                  vertical: MuseSpacing.s12,
                ),
                child: Row(
                  children: [
                    Icon(
                      completed ? Icons.check_circle_outline : pendingIcon,
                      size: 20,
                      color: completed ? palette.ok.mark : palette.ink2,
                    ),
                    const SizedBox(width: MuseSpacing.s16),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: MuseTypography.body.copyWith(
                              color: palette.ink,
                            ),
                          ),
                          Text(
                            subtitle,
                            style: MuseTypography.caption.copyWith(
                              color: palette.ink2,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: MuseSpacing.s8),
                    if (statusText != null)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (!completed) ...[
                            Icon(
                              Icons.warning_amber_rounded,
                              size: 18,
                              color: palette.warn.mark,
                            ),
                            const SizedBox(width: MuseSpacing.s4),
                          ],
                          Text(
                            statusText,
                            style: MuseTypography.caption.copyWith(
                              color: statusColor,
                            ),
                          ),
                        ],
                      )
                    else
                      Icon(Icons.chevron_right, size: 18, color: palette.ink3),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
