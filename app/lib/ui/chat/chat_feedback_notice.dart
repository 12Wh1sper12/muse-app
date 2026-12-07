import 'package:flutter/material.dart';
import '../../application/chat_workspace.dart';
import '../theme/muse_tokens.dart';
import 'workspace_selector.dart';

/// Operational status and recovery/repair actions hosted in the reader's footer.
/// Legacy isolation upgrade prompts are intentionally omitted from the reading stream.
class ChatFeedbackNotice extends StatelessWidget {
  final ChatWorkspace workspace;
  final VoidCallback? onInspectWorldbooks;
  final VoidCallback? onConfigureBindings, onProviderSettings, onUpgrade;
  final VoidCallback? onRetainLegacy;
  const ChatFeedbackNotice({
    super.key,
    required this.workspace,
    this.onInspectWorldbooks,
    this.onConfigureBindings,
    this.onProviderSettings,
    this.onUpgrade,
    this.onRetainLegacy,
  });

  @override
  Widget build(BuildContext context) => WorkspaceSelector(
        workspace: workspace,
        select: (w) => w.feedbackState,
        builder: (context, state) {
          if (!state.visible) return const SizedBox.shrink();
          final w = workspace;
          final repair = switch (state.repairDestination) {
            ChatRepairDestination.worldbookSources => (
                onInspectWorldbooks,
                '检查世界书来源',
                'inspect-worldbook-sources'
              ),
            ChatRepairDestination.agentBindings => (
                onConfigureBindings,
                '核对角色绑定与验源',
                'repair-agent-binding'
              ),
            ChatRepairDestination.providerSettings => (
                onProviderSettings,
                '模型服务设置',
                'repair-provider-settings'
              ),
            ChatRepairDestination.storyLineUpgrade => (
                onUpgrade,
                '预览本线独立记忆升级',
                'upgrade-story-line'
              ),
            ChatRepairDestination.none => (null, '', ''),
          };
          final palette = MusePaletteTheme.of(context);
          final failure = w.error != null || w.chat?.state.feedback?.error == true;
          final tone = failure ? palette.danger : palette.warn;
          final button = TextButton.styleFrom(
            minimumSize: const Size(44, 44),
            foregroundColor: tone.fg,
            textStyle: MuseTypography.label,
            visualDensity: VisualDensity.standard,
            animationDuration: MuseMotion.resolve(context, MuseMotion.state),
            splashFactory: NoSplash.splashFactory,
          );
          return Padding(
            key: const Key('chat-feedback-notice'),
            padding: const EdgeInsets.only(top: 6),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Color.alphaBlend(tone.tint, palette.surface),
                borderRadius: MuseRadii.fieldBorder,
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (state.message case final message?)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Icon(
                              failure ? Icons.error_outline : Icons.info_outline,
                              size: 16,
                              color: tone.mark,
                            ),
                          ),
                          const SizedBox(width: MuseSpacing.s8),
                          Expanded(
                            child: Text(
                              message,
                              key: const Key('chat-feedback-message'),
                              textHeightBehavior: museTextHeightBehavior,
                              style: MuseTypography.caption.copyWith(
                                height: 1.45,
                                color: tone.fg,
                              ),
                            ),
                          ),
                        ],
                      ),
                    if (repair.$1 != null)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          style: button,
                          key: Key(repair.$3),
                          onPressed: state.canRunRepair ? repair.$1 : null,
                          child: Text(repair.$2),
                        ),
                      ),
                    if (state.showGenerateSavedFirstReply)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          style: button,
                          key: const Key('generate-saved-first-reply'),
                          onPressed: state.canGenerateSavedFirstReply ? w.send : null,
                          child: const Text('为已保存首句生成'),
                        ),
                      ),
                    if (state.recoveryInput.isNotEmpty)
                      SelectableText(
                        '待核对输入：${state.recoveryInput}',
                        key: const Key('recovery-input'),
                        style: MuseTypography.caption.copyWith(
                          color: palette.ink2,
                          height: 1.6,
                        ),
                      ),
                    if (state.canRecheckLine)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          style: button,
                          key: const Key('recheck-story-line'),
                          onPressed: w.retry,
                          child: const Text('重新核实故事线与草稿'),
                        ),
                      ),
                    if (state.showRetry)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            style: button,
                            key: const Key('chat-feedback-action'),
                            onPressed: w.retry,
                            child: Text(state.retryLabel),
                          ),
                        ),
                      ),
                    if (state.showAcknowledgeRecovery)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: TextButton(
                          style: button,
                          key: const Key('acknowledge-recovery'),
                          onPressed: w.acknowledgeRecovery,
                          child: const Text('核对上次结果后继续编辑'),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      );
}
