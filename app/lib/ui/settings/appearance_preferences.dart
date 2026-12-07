import 'package:flutter/material.dart';

import '../../application/theme_preferences.dart';
import '../theme/muse_tokens.dart';

AppBar settingsAppBar(BuildContext context, String title) {
  final palette = MusePaletteTheme.of(context);
  return AppBar(
    backgroundColor: palette.canvas,
    foregroundColor: palette.ink,
    scrolledUnderElevation: 0,
    surfaceTintColor: Colors.transparent,
    title: Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: MuseTypography.cardTitle.copyWith(color: palette.ink),
    ),
  );
}

Color dangerActionForeground(BuildContext context) {
  final palette = MusePaletteTheme.of(context);
  return Theme.of(context).brightness == Brightness.dark
      ? palette.canvas
      : palette.surface;
}

class SettingsBody extends StatelessWidget {
  const SettingsBody({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final inset = MuseSpacing.pageHorizontal(MediaQuery.sizeOf(context).width);
    return Theme(
      data: Theme.of(context).copyWith(
        visualDensity: VisualDensity.standard,
        materialTapTargetSize: MaterialTapTargetSize.padded,
        splashColor: palette.surfaceHover,
        highlightColor: palette.surfaceHover,
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: inset),
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: MuseSpacing.maxReadingWidth,
              ),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

class SettingsActionBar extends StatelessWidget {
  const SettingsActionBar({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ColoredBox(
        color: MusePaletteTheme.of(context).canvas,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: MuseSpacing.s8),
          child: SizedBox(width: double.infinity, child: child),
        ),
      );
}

class SettingsFieldLabel extends StatelessWidget {
  const SettingsFieldLabel({
    super.key,
    required this.label,
    required this.child,
  });

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExcludeSemantics(
          child: Text(
            label,
            style: MuseTypography.label.copyWith(color: palette.ink2),
          ),
        ),
        const SizedBox(height: MuseSpacing.s8),
        Semantics(label: label, child: child),
      ],
    );
  }
}

InputDecoration settingsFieldDecoration(
  BuildContext context, {
  String? helper,
}) {
  final palette = MusePaletteTheme.of(context);
  const border = OutlineInputBorder(
    borderRadius: MuseRadii.fieldBorder,
    borderSide: BorderSide.none,
  );
  final error = border.copyWith(
    borderSide: BorderSide(color: palette.danger.mark, width: 1.5),
  );
  return InputDecoration(
    constraints: const BoxConstraints(minHeight: 52),
    filled: true,
    fillColor: palette.surface2,
    border: border,
    enabledBorder: border,
    disabledBorder: border,
    focusedBorder: border.copyWith(
      borderSide: BorderSide(color: palette.ink2, width: 1.5),
    ),
    errorBorder: error,
    focusedErrorBorder: error,
    helperText: helper,
    helperStyle: MuseTypography.caption.copyWith(color: palette.ink3),
    helperMaxLines: 4,
    errorStyle: MuseTypography.caption.copyWith(color: palette.danger.fg),
  );
}

FormFieldErrorBuilder settingsFieldError(BuildContext context) {
  final palette = MusePaletteTheme.of(context);
  return (_, message) => Row(
        children: [
          Icon(Icons.error_outline, size: 16, color: palette.danger.mark),
          const SizedBox(width: MuseSpacing.s4),
          Expanded(
            child: Text(message,
                style: MuseTypography.caption.copyWith(color: palette.danger.fg)),
          ),
        ],
      );
}

class SettingsStatus extends StatelessWidget {
  const SettingsStatus(
    this.message, {
    super.key,
    this.textKey,
    required this.colors,
  });

  final String message;
  final Key? textKey;
  final MuseSemanticColor colors;

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    return Semantics(
      liveRegion: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Color.alphaBlend(colors.tint, palette.surface),
          borderRadius: MuseRadii.fieldBorder,
        ),
        child: Padding(
          padding: const EdgeInsets.all(MuseSpacing.s12),
          child: Row(
            children: [
              Icon(Icons.info_outline, size: 16, color: colors.mark),
              const SizedBox(width: MuseSpacing.s8),
              Expanded(
                child: Text(message, key: textKey,
                    style: MuseTypography.label.copyWith(color: colors.fg)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

ChipThemeData settingsChipTheme(BuildContext context) {
  final palette = MusePaletteTheme.of(context);
  return ChipTheme.of(context).copyWith(
    side: BorderSide.none,
    shape: const RoundedRectangleBorder(borderRadius: MuseRadii.pillBorder),
    backgroundColor: palette.surface2,
    selectedColor: palette.surfaceHover,
    checkmarkColor: palette.ink,
    labelStyle: MuseTypography.label.copyWith(color: palette.ink),
    padding: const EdgeInsets.all(MuseSpacing.s8),
  );
}



AnimationStyle settingsDialogAnimation(BuildContext context) {
  final duration = MuseMotion.resolve(context, MuseMotion.enter);
  return AnimationStyle(duration: duration, reverseDuration: duration);
}

ChipAnimationStyle settingsChipAnimation(BuildContext context) {
  final duration = MuseMotion.resolve(context, MuseMotion.state);
  final animation = AnimationStyle(duration: duration, reverseDuration: duration);
  return ChipAnimationStyle(
    enableAnimation: animation,
    selectAnimation: animation,
    avatarDrawerAnimation: animation,
  );
}

class MuseAppearanceScope extends InheritedWidget {
  final ThemeModePreference mode;
  final double writingScale;
  final Future<void> Function(double) changeWritingScale;
  final Future<void> Function(ThemeModePreference) changeMode;

  const MuseAppearanceScope({
    super.key,
    required this.mode,
    required this.changeMode,
    required this.writingScale,
    required this.changeWritingScale,
    required super.child,
  });

  static MuseAppearanceScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MuseAppearanceScope>();

  @override
  bool updateShouldNotify(MuseAppearanceScope oldWidget) =>
      mode != oldWidget.mode || writingScale != oldWidget.writingScale;
}

class ThemePreferenceSelector extends StatelessWidget {
  const ThemePreferenceSelector({super.key});

  @override
  Widget build(BuildContext context) {
    final appearance = MuseAppearanceScope.maybeOf(context);
    if (appearance == null) return const SizedBox.shrink();
    return SettingsFieldLabel(
      label: '配色',
      child: DropdownButtonFormField<ThemeModePreference>(
        key: ValueKey(appearance.mode),
        initialValue: appearance.mode,
        isExpanded: true,
        decoration: settingsFieldDecoration(context),
        items: const [
          DropdownMenuItem(value: ThemeModePreference.dark, child: Text('夜读墨色')),
          DropdownMenuItem(value: ThemeModePreference.light, child: Text('晨雾稿纸')),
          DropdownMenuItem(
              value: ThemeModePreference.system, child: Text('跟随系统')),
        ],
        onChanged: (mode) async {
          if (mode == null || mode == appearance.mode) return;
          try {
            await appearance.changeMode(mode);
          } catch (_) {
            if (context.mounted) {
              ScaffoldMessenger.of(context)
                  .showSnackBar(const SnackBar(content: Text('配色未能保存，请重试。')));
            }
          }
        },
      ),
    );
  }
}

class WritingFontScaleSelector extends StatelessWidget {
  const WritingFontScaleSelector({super.key});

  @override
  Widget build(BuildContext context) {
    final appearance = MuseAppearanceScope.maybeOf(context);
    if (appearance == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('手稿字号', style: MuseTypography.label.copyWith(
            color: MusePaletteTheme.of(context).ink2)),
        const SizedBox(height: MuseSpacing.s4),
        ChipTheme(
          data: settingsChipTheme(context),
          child: Wrap(
            spacing: MuseSpacing.s8,
            runSpacing: MuseSpacing.s4,
            children: [
              for (final factor in const [1.0, 1.25, 1.5])
                ChoiceChip(
                  chipAnimationStyle: settingsChipAnimation(context),
                  materialTapTargetSize: MaterialTapTargetSize.padded,
                  label: Text('${(factor * 100).round()}%'),
                  selected: factor == appearance.writingScale,
                  onSelected: (_) async {
                    try {
                      await appearance.changeWritingScale(factor);
                    } catch (_) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('手稿字号未能保存。')));
                      }
                    }
                  },
                ),
            ],
          ),
        ),
      ]),
    );
  }
}
