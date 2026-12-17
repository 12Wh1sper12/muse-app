import 'dart:io';

import 'package:flutter/material.dart';
import '../../application/chat_workspace.dart';
import '../components/muse_components.dart';
import '../muse_theme.dart';
import '../narrative/narrative_style.dart';

/// Default dark reading style for chat.
final immersiveChatStyle = NarrativeStyle.reading(Brightness.dark);
const chatLine = museHairline;
const chatBotSurface = Color(0xFF1F1F21);
const chatUserSurface = Color(0xFF262528);

/// Spacing rhythm between messages and their bylines.
abstract final class ChatSpacing {
  static const compact = bool.fromEnvironment('CHAT_COMPACT_SPACING');
  static const messageGap = compact ? 8.0 : 12.0;
  static const formalBylineGap = compact ? 8.0 : 10.0;
}

/// Optional display metadata in the card's existing extensible map.
class ChatLabels {
  final String title, subtitle, caption;
  final List<String> openingTitles;
  const ChatLabels(this.title, this.subtitle, this.caption, this.openingTitles);
  factory ChatLabels.of(ChatWorkspace workspace) {
    final extensions = workspace.card['extensions'];
    final extra = extensions is Map ? extensions['muse_chat'] : null;
    final data = extra is Map ? extra : const {};
    final titles = data['opening_titles'];
    return ChatLabels(
      data['title']?.toString() ?? workspace.title,
      data['subtitle']?.toString() ?? '',
      data['caption']?.toString() ?? '',
      titles is List ? titles.map((e) => e.toString()).toList() : const [],
    );
  }
  String openingTitle(int index) => index < openingTitles.length
      ? openingTitles[index]
      : index == 0
          ? '开场'
          : '备选开场 ${index + 1}';
}

/// Character portrait or a card-specific monogram.
class ChatAvatar extends StatelessWidget {
  final String name;
  final bool secondary;
  final String? cardId, avatarPath;
  final double size;

  /// A rounded-rectangle portrait [size] wide and [height] tall.
  final double? height, radius;
  const ChatAvatar(
    this.name, {
    super.key,
    this.secondary = false,
    this.cardId,
    this.avatarPath,
    this.size = 36,
    this.height,
    this.radius,
  });

  @override
  Widget build(BuildContext context) {
    final path = avatarPath;
    return MuseCharacterAvatar(
      cardId: cardId ?? name,
      name: name,
      file: path != null && path.isNotEmpty ? File(path) : null,
      size: size,
      height: height,
      radius: radius,
    );
  }
}

/// Minimal character byline for AI replies (never renders user "旅人" header).
class ChatByline extends StatelessWidget {
  final String name, caption;
  final bool user;
  final String? cardId, avatarPath;
  final Widget? trailing;
  final double bottom;
  const ChatByline({
    super.key,
    required this.name,
    this.caption = '',
    this.user = false,
    this.cardId,
    this.avatarPath,
    this.bottom = 10,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: Row(
        mainAxisAlignment:
            user ? MainAxisAlignment.end : MainAxisAlignment.start,
        children: [
          if (!user) ...[
            ChatAvatar(
              name,
              cardId: cardId,
              avatarPath: avatarPath,
              size: 24,
            ),
            const SizedBox(width: 8),
          ],
          Flexible(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textHeightBehavior: museTextHeightBehavior,
              style: MuseTypography.label.copyWith(color: palette.ink2),
            ),
          ),
          if (caption.isNotEmpty) ...[
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                caption,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textHeightBehavior: museTextHeightBehavior,
                style: MuseTypography.caption.copyWith(color: palette.ink3),
              ),
            ),
          ],
          if (trailing != null) ...[
            const Spacer(),
            trailing!,
          ],
        ],
      ),
    );
  }
}

/// A chat sheet row that retains the existing keyed action interface.
class ChatSheetRow extends DenovaGroupedRow {
  const ChatSheetRow({
    super.key,
    super.icon,
    required super.title,
    super.subtitle,
    super.trailing,
    super.onTap,
    super.selected,
    super.enabled,
  });

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final ink = enabled || selected ? palette.ink : palette.ink2;
    return Material(
      color: selected ? palette.surfaceHover : Colors.transparent,
      child: InkWell(
        onTap: enabled ? onTap : null,
        highlightColor: palette.surfaceHover,
        splashFactory: NoSplash.splashFactory,
        borderRadius: MuseRadii.fieldBorder,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52, minWidth: 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Row(
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 20, color: selected ? palette.ink : palette.ink2),
                  const SizedBox(width: MuseSpacing.s12),
                ],
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MuseTypography.body.copyWith(color: ink),
                      ),
                      if (subtitle case final description? when description.isNotEmpty)
                        Text(
                          description,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: MuseTypography.caption.copyWith(color: palette.ink2),
                        ),
                    ],
                  ),
                ),
                if (trailing != null) ...[
                  const SizedBox(width: MuseSpacing.s8),
                  trailing!,
                ] else if (onTap != null) ...[
                  const SizedBox(width: MuseSpacing.s8),
                  Icon(Icons.chevron_right, size: 16, color: palette.ink2),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
