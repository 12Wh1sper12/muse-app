import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'theme/muse_tokens.dart';

export 'theme/muse_tokens.dart';

const museCanvas = Color(0xFF131416);
const museSurface = Color(0xFF1F2126);
const museSurfaceElevated = Color(0xFF272A30);
const museSurfaceInset = museSurfaceElevated;
const museSurfaceHover = Color(0xFF2C3037);
const museHairline = Color(0x16FFFFFF);
const museHairlineStrong = Color(0x28FFFFFF);
const museText = Color(0xFFECEAE4);
const museMuted = Color(0xFFA19F9A);
const museFaint = Color(0xFF828894);
const musePrimaryCta = museText;
const museOnPrimaryCta = museCanvas;
const musePrimaryRim = Color(0x00FFFFFF);
const museAccentAmber = Color(0xFFEAE6DE);
const museOnAccentAmber = Color(0xFF171717);
const museSwitchActive = Color(0xFF405F4C);
const museSwitchActiveBorder = Color(0xFF527660);
const museSwitchThumb = Color(0xFFF4FFF7);
const museDanger = Color(0xFFE3746B);
const museOnDanger = museCanvas;
const museDialogueGold = Color(0xFFE0BD82);

// Legacy aliases preserved for existing callers during transition.
const museInk = museCanvas;
const musePaper = museText;
const museBrass = museDialogueGold;
const museSage = museSwitchActive;

/// Shortens raw provider/model strings like `openai:minimax-code/MiniMax-M3.1-Flash`
/// into a clean, readable display name (`MiniMax-M3.1-Flash`).
String formatCompactModelName(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '';
  final withoutProvider =
      trimmed.contains(':') ? trimmed.split(':').last : trimmed;
  final short = withoutProvider.contains('/')
      ? withoutProvider.split('/').last
      : withoutProvider;
  return short.trim();
}

/// Muted danger button for destructive confirmations (delete dialogs).
ButtonStyle destructiveFilledButtonStyle() => FilledButton.styleFrom(
      backgroundColor: museDanger,
      foregroundColor: museOnDanger,
    );

const museLightCanvas = Color(0xFFF3F0E8);
const museLightText = Color(0xFF1C1B18);
const museLightMuted = Color(0xFF605D57);
const museLightFaint = Color(0xFF6E6A63);
const museLightInset = Color(0xFFEFECE5);
const museLightDialogue = Color(0xFF8A5420);

Color museFaintFor(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
        ? museFaint
        : museLightFaint;

ThemeData museTheme({Brightness brightness = Brightness.dark}) {
  final dark = brightness == Brightness.dark;
  final palette = dark ? MusePaletteTheme.dark : MusePaletteTheme.light;
  final canvas = palette.canvas;
  final surface = palette.surface;
  final raised = dark ? palette.surface2 : palette.surface;
  final inset = palette.surface2;
  final hover = palette.surfaceHover;
  final hairline = palette.hairline;
  final outline = dark ? museHairlineStrong : const Color(0x461E1D1B);
  final ink = palette.ink;
  final muted = palette.ink2;
  final faint = palette.ink3;
  final danger = palette.danger.mark;
  final onDanger = dark ? museOnDanger : Colors.white;
  final iconBrightness = dark ? Brightness.light : Brightness.dark;
  final baseText = (dark
          ? Typography.material2021().white
          : Typography.material2021().black)
      .merge(Typography.material2021().dense)
      .apply(
        fontFamily: MuseTypography.fontFamily,
        bodyColor: ink,
        displayColor: ink,
      );
  TextStyle? textStyle(TextStyle? style) {
    if (style == null) return null;
    final size = style.fontSize;
    return style.copyWith(
      locale: MuseTypography.locale,
      leadingDistribution: museTextHeightBehavior.leadingDistribution,
      fontSize: size != null && size < 12 ? 12 : size,
    );
  }

  OutlineInputBorder fieldBorder([BorderSide side = BorderSide.none]) =>
      OutlineInputBorder(borderRadius: MuseRadii.fieldBorder, borderSide: side);

  final errorBorder = fieldBorder(BorderSide(color: danger, width: 1.5));
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    fontFamily: MuseTypography.fontFamily,
    extensions: [palette],
    scaffoldBackgroundColor: canvas,
    colorScheme: ColorScheme(
      brightness: brightness,
      primary: ink,
      onPrimary: canvas,
      secondary: ink,
      onSecondary: canvas,
      error: danger,
      onError: onDanger,
      surface: surface,
      onSurface: ink,
      onSurfaceVariant: muted,
      surfaceContainerHigh: raised,
      surfaceContainerHighest: inset,
      secondaryContainer: inset,
      onSecondaryContainer: ink,
      outline: outline,
      outlineVariant: hairline,
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: ink,
      linearTrackColor: inset,
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: canvas,
      foregroundColor: ink,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      toolbarHeight: 52,
      centerTitle: true,
      iconTheme: IconThemeData(color: ink, size: 21),
      actionsIconTheme: IconThemeData(color: muted, size: 21),
      titleTextStyle: MuseTypography.style(16, 1.4, FontWeight.w600).copyWith(
        letterSpacing: -0.2,
        color: ink,
      ),
      systemOverlayStyle: SystemUiOverlayStyle(
        statusBarColor: canvas,
        statusBarIconBrightness: iconBrightness,
        systemNavigationBarColor: canvas,
        systemNavigationBarIconBrightness: iconBrightness,
      ),
    ),
    actionIconTheme: ActionIconThemeData(
      backButtonIconBuilder: (_) => const Icon(Icons.chevron_left, size: 22),
    ),
    cardTheme: CardThemeData(
      color: surface,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: MuseRadii.cardBorder,
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: raised,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
      ),
      titleTextStyle: TextStyle(
        fontFamily: 'NotoSansSC',
        fontSize: 17,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.2,
        color: ink,
      ),
      contentTextStyle: TextStyle(
        fontFamily: 'NotoSansSC',
        fontSize: 14,
        height: 1.6,
        color: muted,
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: surface,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      dragHandleColor: outline,
      dragHandleSize: const Size(36, 4),
      shape: const RoundedRectangleBorder(
        borderRadius: MuseRadii.sheetTop,
      ),
    ),
    drawerTheme: DrawerThemeData(
      backgroundColor: canvas,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.horizontal(right: Radius.circular(24)),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: raised,
      surfaceTintColor: Colors.transparent,
      elevation: 6,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: hairline, width: 0.5),
      ),
      textStyle: TextStyle(
        fontFamily: 'NotoSansSC',
        fontSize: 14,
        color: ink,
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: inset,
      contentTextStyle: TextStyle(
        fontFamily: 'NotoSansSC',
        fontSize: 13,
        height: 1.45,
        color: ink,
      ),
      actionTextColor: ink,
      behavior: SnackBarBehavior.floating,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
      ),
    ),
    dividerColor: hairline,
    dividerTheme: DividerThemeData(
      color: hairline,
      thickness: 0.5,
      space: 0.5,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return museSwitchThumb;
        return muted;
      }),
      trackColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return museSwitchActive;
        return hover;
      }),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
    expansionTileTheme: ExpansionTileThemeData(
      shape: const Border(),
      collapsedShape: const Border(),
      iconColor: muted,
      collapsedIconColor: faint,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: inset,
      labelStyle: TextStyle(color: muted, fontSize: 14),
      hintStyle: TextStyle(color: palette.mutedOnSurface2, fontSize: 14),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      border: fieldBorder(),
      enabledBorder: fieldBorder(),
      focusedBorder: fieldBorder(BorderSide(color: muted, width: 1.5)),
      disabledBorder: fieldBorder(),
      errorBorder: errorBorder,
      focusedErrorBorder: errorBorder,
      errorStyle: MuseTypography.caption.copyWith(
        color: palette.danger.fg,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: ink,
        foregroundColor: canvas,
        disabledBackgroundColor: raised,
        disabledForegroundColor: faint,
        elevation: 0,
        minimumSize: const Size(44, 44),
        side: const BorderSide(color: musePrimaryRim, width: 0.8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: const TextStyle(
          fontFamily: 'NotoSansSC',
          fontSize: 14.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        backgroundColor: raised,
        foregroundColor: ink,
        minimumSize: const Size(44, 44),
        side: BorderSide(color: outline, width: 0.8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: const TextStyle(
          fontFamily: 'NotoSansSC',
          fontSize: 14,
          fontWeight: FontWeight.w500,
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: muted,
        minimumSize: const Size(44, 44),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: const TextStyle(
          fontFamily: 'NotoSansSC',
          fontSize: 14,
          fontWeight: FontWeight.w500,
        ),
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return ink;
          }
          return surface;
        }),
        foregroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return faint;
          }
          if (states.contains(WidgetState.selected)) {
            return canvas;
          }
          return ink;
        }),
        iconColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) return faint;
          if (states.contains(WidgetState.selected)) return canvas;
          return muted;
        }),
        side: WidgetStatePropertyAll(
          BorderSide(color: outline, width: 1),
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        textStyle: const WidgetStatePropertyAll(TextStyle(
          fontFamily: 'NotoSansSC',
          fontWeight: FontWeight.w500,
        )),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: surface,
      selectedColor: hover,
      side: BorderSide(color: outline, width: 1),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      labelStyle: TextStyle(
        fontFamily: 'NotoSansSC',
        fontSize: 13,
        color: ink,
      ),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: ink,
      selectionColor: ink.withValues(alpha: .24),
      selectionHandleColor: ink,
    ),
    textTheme: baseText.copyWith(
      displayLarge: textStyle(baseText.displayLarge),
      displayMedium: textStyle(baseText.displayMedium),
      displaySmall: textStyle(baseText.displaySmall),
      headlineLarge: textStyle(baseText.headlineLarge),
      headlineMedium: textStyle(baseText.headlineMedium),
      headlineSmall: textStyle(baseText.headlineSmall),
      titleLarge: textStyle(baseText.titleLarge),
      titleMedium: textStyle(baseText.titleMedium),
      titleSmall: textStyle(baseText.titleSmall),
      bodyLarge: textStyle(baseText.bodyLarge),
      bodyMedium: textStyle(baseText.bodyMedium),
      bodySmall: textStyle(baseText.bodySmall),
      labelLarge: textStyle(baseText.labelLarge),
      labelMedium: textStyle(baseText.labelMedium),
      labelSmall: textStyle(baseText.labelSmall),
    ),
  );
}

/// Quiet Denova section label placed above grouped cards.
class DenovaSectionLabel extends StatelessWidget {
  final String text;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;
  const DenovaSectionLabel(
    this.text, {
    super.key,
    this.trailing,
    this.padding = const EdgeInsets.fromLTRB(12, 18, 4, 8),
  });

  @override
  Widget build(BuildContext context) => Padding(
        padding: padding,
        child: Row(
          children: [
            Expanded(
              child: Text(
                text,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            if (trailing != null) trailing!,
          ],
        ),
      );
}

/// Denova mobile grouped rounded card (16px radius, #141416 tonal lift,
/// ZERO harsh wireframe border, crisp 0.5px translucent inner dividers).
class DenovaGroupedCard extends StatelessWidget {
  final List<Widget> children;
  final double dividerIndent;
  final EdgeInsetsGeometry? margin;
  final Color? color;
  final Color? borderColor;
  const DenovaGroupedCard({
    super.key,
    required this.children,
    this.dividerIndent = 16,
    this.margin,
    this.color,
    this.borderColor,
  });

  @override
  Widget build(BuildContext context) {
    final items = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) {
        items.add(Divider(
          height: 0.5,
          thickness: 0.5,
          indent: dividerIndent,
          color: Theme.of(context).colorScheme.outlineVariant,
        ));
      }
      items.add(children[i]);
    }
    return Padding(
      padding: margin ?? EdgeInsets.zero,
      child: Material(
        color: color ?? Theme.of(context).colorScheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: borderColor ?? Theme.of(context).colorScheme.outlineVariant,
            width: 0.6,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: items,
        ),
      ),
    );
  }
}

/// Standard row inside a [DenovaGroupedCard].
class DenovaGroupedRow extends StatelessWidget {
  final IconData? icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool selected;
  final bool destructive;
  final bool enabled;
  const DenovaGroupedRow({
    super.key,
    this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.selected = false,
    this.destructive = false,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    final fg = selected
        ? Theme.of(context).colorScheme.onSurface
        : !enabled
            ? museFaintFor(context)
            : destructive
                ? Theme.of(context).colorScheme.error
                : Theme.of(context).colorScheme.onSurface;
    final iconColor = selected
        ? Theme.of(context).colorScheme.onSurface
        : !enabled
            ? museFaintFor(context)
            : destructive
                ? Theme.of(context).colorScheme.error
                : Theme.of(context).colorScheme.onSurfaceVariant;
    return Material(
      color: selected
          ? Theme.of(context).colorScheme.surfaceContainerHighest
          : Colors.transparent,
      child: InkWell(
        onTap: enabled ? onTap : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                if (icon != null) ...[
                  SizedBox(
                    width: 24,
                    child: Icon(icon, size: 19, color: iconColor),
                  ),
                  const SizedBox(width: 12),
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
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight:
                              selected ? FontWeight.w600 : FontWeight.w400,
                          color: fg,
                        ),
                      ),
                      if (subtitle != null && subtitle!.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: museFaintFor(context),
                            height: 1.35,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (trailing != null) ...[
                  const SizedBox(width: 8),
                  trailing!,
                ] else if (onTap != null) ...[
                  const SizedBox(width: 8),
                  Icon(Icons.chevron_right,
                      size: 16, color: museFaintFor(context)),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Denova compact segmented pill bar (borderless #1F1F24 track, elevated active pill).
class DenovaSegmentedTabs extends StatelessWidget {
  final List<String> labels;
  final int index;
  final ValueChanged<int> onChanged;
  final List<Key?>? keys;
  const DenovaSegmentedTabs({
    super.key,
    required this.labels,
    required this.index,
    required this.onChanged,
    this.keys,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: MuseSpacing.minTouchTarget + 6,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(11),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < labels.length; i++)
            GestureDetector(
              key: keys != null && i < keys!.length ? keys![i] : null,
              behavior: HitTestBehavior.opaque,
              onTap: () => onChanged(i),
              child: AnimatedContainer(
                duration: MuseMotion.resolve(
                  context,
                  const Duration(milliseconds: 140),
                ),
                constraints: const BoxConstraints(
                  minWidth: MuseSpacing.minTouchTarget,
                ),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: i == index
                      ? Theme.of(context).colorScheme.surfaceContainerHigh
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  labels[i],
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: i == index ? FontWeight.w600 : FontWeight.w400,
                    color: i == index
                        ? Theme.of(context).colorScheme.onSurface
                        : Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Borderless expandable disclosure card (can also sit directly inside a
/// [DenovaGroupedCard] by passing `embedded: true`).
class DenovaDisclosureCard extends StatefulWidget {
  final IconData? icon;
  final String title;
  final String? subtitle;
  final String? badge;
  final bool initiallyExpanded;
  final bool embedded;
  final Widget? trailing;
  final Widget child;
  final Key? headerKey;
  const DenovaDisclosureCard({
    super.key,
    this.icon,
    required this.title,
    this.subtitle,
    this.badge,
    this.initiallyExpanded = false,
    this.embedded = false,
    this.trailing,
    required this.child,
    this.headerKey,
  });

  @override
  State<DenovaDisclosureCard> createState() => _DenovaDisclosureCardState();
}

class _DenovaDisclosureCardState extends State<DenovaDisclosureCard> {
  late bool expanded = widget.initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: Colors.transparent,
          child: InkWell(
            key: widget.headerKey,
            onTap: () => setState(() => expanded = !expanded),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 52),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                child: Row(
                  children: [
                    if (widget.icon != null) ...[
                      SizedBox(
                        width: 24,
                        child: Icon(widget.icon,
                            size: 19,
                            color:
                                Theme.of(context).colorScheme.onSurfaceVariant),
                      ),
                      const SizedBox(width: 12),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w500,
                              color: Theme.of(context).colorScheme.onSurface,
                            ),
                          ),
                          if (widget.subtitle != null &&
                              widget.subtitle!.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              widget.subtitle!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: museFaintFor(context),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (widget.badge != null && widget.badge!.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      Text(
                        widget.badge!,
                        style: TextStyle(
                          fontSize: 13,
                          color: museFaintFor(context),
                        ),
                      ),
                    ],
                    if (widget.trailing != null) ...[
                      const SizedBox(width: 6),
                      widget.trailing!,
                    ],
                    const SizedBox(width: 4),
                    AnimatedRotation(
                      turns: expanded ? 0.25 : 0,
                      duration: MuseMotion.resolve(
                        context,
                        const Duration(milliseconds: 140),
                      ),
                      child: Icon(Icons.chevron_right,
                          size: 17, color: museFaintFor(context)),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (expanded) ...[
          Divider(
              height: 0.5,
              thickness: 0.5,
              color: Theme.of(context).colorScheme.outlineVariant),
          Container(
            color: widget.embedded
                ? Theme.of(context).scaffoldBackgroundColor
                : Theme.of(context).colorScheme.surfaceContainerHigh,
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
            child: widget.child,
          ),
        ],
      ],
    );
    if (widget.embedded) return content;
    return Material(
      color: Theme.of(context).colorScheme.surface,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: content,
    );
  }
}
