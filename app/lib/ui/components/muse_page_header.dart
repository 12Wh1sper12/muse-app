import 'package:flutter/material.dart';

import '../theme/muse_shell_tokens.dart';

/// Title block for the home tabs: a large title, an optional quiet line
/// under it (counts, hints), and trailing actions aligned to the title.
class MusePageHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final EdgeInsetsGeometry padding;

  const MusePageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.actions = const [],
    this.padding = const EdgeInsets.fromLTRB(20, 12, 8, 8),
  });

  @override
  Widget build(BuildContext context) {
    final palette = MuseShellPalette.of(context);
    return Padding(
      padding: padding,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MuseShellType.display.copyWith(color: palette.ink),
                  ),
                ),
                if (subtitle case final line?) ...[
                  const SizedBox(height: 4),
                  Text(
                    line,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MuseShellType.label.copyWith(color: palette.ink3),
                  ),
                ],
              ],
            ),
          ),
          ...actions,
        ],
      ),
    );
  }
}

/// A 44-point icon action for [MusePageHeader] and toolbars.
class MuseHeaderAction extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool emphasized;

  const MuseHeaderAction({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.emphasized = false,
  });

  @override
  Widget build(BuildContext context) {
    final palette = MuseShellPalette.of(context);
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
      style: IconButton.styleFrom(
        foregroundColor: emphasized ? palette.accent : palette.ink2,
        disabledForegroundColor: palette.ink3,
        highlightColor: palette.accentTint,
      ),
      icon: Icon(icon, size: emphasized ? 24 : 21),
    );
  }
}

/// Quiet empty state: a title and one line of guidance, with actions below.
/// No illustration box; the page stays text-led.
class MuseEmptyState extends StatelessWidget {
  final String title;
  final String message;
  final List<Widget> actions;

  const MuseEmptyState({
    super.key,
    required this.title,
    required this.message,
    this.actions = const [],
  });

  @override
  Widget build(BuildContext context) {
    final palette = MuseShellPalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 56, 28, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(width: 24, height: 2, color: palette.accent),
          const SizedBox(height: 16),
          Text(title, style: MuseShellType.title.copyWith(color: palette.ink)),
          const SizedBox(height: 8),
          Text(message,
              style: MuseShellType.body.copyWith(color: palette.ink2)),
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 20),
            Wrap(spacing: 10, runSpacing: 10, children: actions),
          ],
        ],
      ),
    );
  }
}
