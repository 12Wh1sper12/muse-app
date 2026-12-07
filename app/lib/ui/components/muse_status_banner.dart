import 'package:flutter/material.dart';

import '../theme/muse_tokens.dart';

enum MuseStatusTone { neutral, accent, warn, ok, danger }

class MuseAmbientStatusText extends StatelessWidget {
  final String text;

  const MuseAmbientStatusText(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Text(
        text,
        textHeightBehavior: museTextHeightBehavior,
        style: MuseTypography.caption.copyWith(
          color: MusePaletteTheme.of(context).ink3,
        ),
      );
}

class MuseInlineStatusBanner extends StatelessWidget {
  final String message;
  final MuseStatusTone tone;
  final IconData? icon;
  final String? actionLabel;
  final VoidCallback? onAction;

  const MuseInlineStatusBanner({
    super.key,
    required this.message,
    this.tone = MuseStatusTone.neutral,
    this.icon,
    this.actionLabel,
    this.onAction,
  }) : assert(onAction == null || actionLabel != null);

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final colors = switch (tone) {
      MuseStatusTone.neutral => MuseSemanticColor(
          fg: palette.ink2,
          mark: palette.ink2,
          tint: palette.ink.withValues(alpha: 0.06),
        ),
      MuseStatusTone.accent => MuseSemanticColor(
          fg: palette.ink,
          mark: palette.ink,
          tint: palette.ink.withValues(alpha: 0.10),
        ),
      MuseStatusTone.warn => palette.warn,
      MuseStatusTone.ok => palette.ok,
      MuseStatusTone.danger => palette.danger,
    };
    final duration = MuseMotion.resolve(context, MuseMotion.state);
    return AnimatedSize(
      duration: duration,
      curve: MuseMotion.emphasizedDecelerate,
      alignment: Alignment.topCenter,
      child: Semantics(
        container: true,
        liveRegion: true,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Color.alphaBlend(colors.tint, palette.surface),
            borderRadius: MuseRadii.fieldBorder,
          ),
          child: Padding(
            padding: const EdgeInsets.all(MuseSpacing.s12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    if (icon == null)
                      SizedBox.square(
                        dimension: MuseSpacing.s8,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: colors.mark,
                            shape: BoxShape.circle,
                          ),
                        ),
                      )
                    else
                      Icon(icon, size: 16, color: colors.mark),
                    const SizedBox(width: MuseSpacing.s8),
                    Expanded(
                      child: Text(
                        message,
                        textHeightBehavior: museTextHeightBehavior,
                        style: MuseTypography.label.copyWith(color: colors.fg),
                      ),
                    ),
                  ],
                ),
                if (actionLabel != null)
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.square(
                          MuseSpacing.minTouchTarget,
                        ),
                        backgroundColor: palette.ink,
                        foregroundColor: palette.canvas,
                        visualDensity: VisualDensity.standard,
                        animationDuration: duration,
                        textStyle: MuseTypography.label,
                        splashFactory: duration == Duration.zero
                            ? NoSplash.splashFactory
                            : null,
                      ),
                      onPressed: onAction,
                      child: Text(actionLabel!),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class MuseBackstageHeaderBar extends StatelessWidget {
  final String? scopeLabel;

  const MuseBackstageHeaderBar({super.key, this.scopeLabel});

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    return ColoredBox(
      color: palette.backstageCanvas,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Icon(Icons.lock_outline, size: 16, color: palette.ink2),
            const SizedBox(width: MuseSpacing.s8),
            Expanded(
              child: Wrap(
                spacing: MuseSpacing.s12,
                runSpacing: MuseSpacing.s4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '作者视角 · 角色不可见',
                    style: MuseTypography.label.copyWith(color: palette.ink),
                  ),
                  if (scopeLabel != null)
                    Text(
                      scopeLabel!,
                      style: MuseTypography.caption.copyWith(
                        color: palette.ink2,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
