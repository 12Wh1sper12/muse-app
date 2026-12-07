import 'package:flutter/material.dart';

import '../../application/chat_workspace.dart';
import '../components/muse_components.dart';
import '../theme/muse_tokens.dart';
import 'workspace_selector.dart';

/// Displays only the Controller's current immutable generation result.
class ChatChoicesView extends StatelessWidget {
  final ChatWorkspace workspace;
  const ChatChoicesView({super.key, required this.workspace});

  @override
  Widget build(BuildContext context) => WorkspaceSelector(
        workspace: workspace,
        select: (w) => (w.chat?.state.choices, w.canSend, w.chat?.state.canChoose),
        builder: (context, _) {
          final state = workspace.chat?.state;
          if (state == null || state.choices.isEmpty) {
            return const SizedBox.shrink();
          }
          final palette = MusePaletteTheme.of(context);
          final canTap = workspace.canSend && state.canChoose;
          return Padding(
            key: const Key('chat-choices'),
            padding: const EdgeInsets.only(bottom: 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '选择下一步',
                  style: MuseTypography.label.copyWith(color: palette.ink2),
                ),
                const SizedBox(height: MuseSpacing.s8),
                for (final (i, choice) in state.choices.indexed)
                  Padding(
                    padding: const EdgeInsets.only(bottom: MuseSpacing.s8),
                    child: _ChatChoiceButton(
                      key: Key('chat-choice-$i'),
                      onPressed: canTap
                          ? () {
                              if (context.mounted) workspace.choose(choice);
                            }
                          : null,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '发送选择 · ${choice['text']}',
                            style: MuseTypography.style(14, 1.5, FontWeight.w500)
                                .copyWith(color: canTap ? palette.ink : palette.ink2),
                          ),
                          if ((choice['hint'] ?? '').isNotEmpty)
                            Text(
                              choice['hint']!,
                              style: MuseTypography.caption.copyWith(color: palette.ink2),
                            ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      );
}

// The keyed callback is also used directly by the choice delivery regressions.
class _ChatChoiceButton extends OutlinedButton {
  const _ChatChoiceButton({
    super.key,
    required super.onPressed,
    required super.child,
  });

  @override
  State<_ChatChoiceButton> createState() => _ChatChoiceButtonState();
}

class _ChatChoiceButtonState extends State<_ChatChoiceButton> {
  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    return MuseSurfaceBox(
      radius: MuseRadii.field,
      child: Material(
        type: MaterialType.transparency,
        child: Semantics(
          button: true,
          enabled: widget.onPressed != null,
          child: InkWell(
            onTap: widget.onPressed,
            highlightColor: palette.surfaceHover,
            splashFactory: NoSplash.splashFactory,
            borderRadius: MuseRadii.fieldBorder,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: widget.child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
