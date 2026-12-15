import 'package:flutter/material.dart';

import 'muse_shell_tokens.dart';
import 'muse_tokens.dart';

/// Material theme for a subtree drawn with a [MuseShellPalette], so stock
/// widgets (text fields, switches, dialogs, snack bars, progress) match the
/// redesigned pages instead of the old app theme. Always dark: the shell
/// palettes are dark-only for now. [base] only lends platform behaviour
/// (page transitions, target platform).
ThemeData museShellThemeData(MuseShellPalette palette, {ThemeData? base}) {
  final scheme = ColorScheme(
    brightness: Brightness.dark,
    primary: palette.accent,
    onPrimary: palette.onAccent,
    secondary: palette.accent,
    onSecondary: palette.onAccent,
    error: palette.danger,
    onError: palette.canvas,
    surface: palette.canvas,
    onSurface: palette.ink,
    onSurfaceVariant: palette.ink2,
    surfaceContainerLowest: palette.canvas,
    surfaceContainerLow: palette.glass,
    surfaceContainer: palette.sheet,
    surfaceContainerHigh: palette.sheet,
    surfaceContainerHighest: palette.sheet,
    outline: palette.hairline,
    outlineVariant: palette.hairline,
    scrim: palette.scrim,
  );
  // Start from a fresh dark theme, not the app theme: sub-themes that are not
  // set below must fall back to dark defaults even when the app is light.
  final from = ThemeData(
    colorScheme: scheme,
    fontFamily: MuseShellType.family,
    platform: base?.platform,
    pageTransitionsTheme: base?.pageTransitionsTheme,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    visualDensity: VisualDensity.standard,
  );
  final field = OutlineInputBorder(
    borderRadius: const BorderRadius.all(Radius.circular(6)),
    borderSide: BorderSide(color: palette.hairline),
  );
  return from.copyWith(
    brightness: Brightness.dark,
    colorScheme: scheme,
    scaffoldBackgroundColor: palette.canvas,
    canvasColor: palette.canvas,
    dividerColor: palette.hairline,
    splashFactory: NoSplash.splashFactory,
    highlightColor: palette.accentTint,
    hoverColor: palette.accentTint,
    textTheme: from.textTheme.apply(
      fontFamily: MuseShellType.family,
      bodyColor: palette.ink,
      displayColor: palette.ink,
    ),
    iconTheme: IconThemeData(color: palette.ink2, size: 20),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: palette.accent,
      selectionColor: palette.accentTint,
      selectionHandleColor: palette.accent,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: palette.glass,
      hintStyle: MuseShellType.body.copyWith(color: palette.ink3),
      labelStyle: MuseShellType.label.copyWith(color: palette.ink2),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: field,
      enabledBorder: field,
      focusedBorder: field.copyWith(
          borderSide: BorderSide(color: palette.accent, width: 1.2)),
      errorBorder:
          field.copyWith(borderSide: BorderSide(color: palette.danger)),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) =>
          states.contains(WidgetState.selected)
              ? palette.onAccent
              : palette.ink2),
      trackColor: WidgetStateProperty.resolveWith((states) =>
          states.contains(WidgetState.selected)
              ? palette.accent
              : palette.sheet),
      trackOutlineColor: WidgetStateProperty.resolveWith((states) =>
          states.contains(WidgetState.selected)
              ? Colors.transparent
              : palette.hairline),
    ),
    radioTheme: RadioThemeData(
      fillColor: WidgetStateProperty.resolveWith((states) =>
          states.contains(WidgetState.selected)
              ? palette.accent
              : palette.ink3),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: palette.accent,
      linearTrackColor: palette.hairline,
      circularTrackColor: Colors.transparent,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: palette.sheet,
      contentTextStyle: MuseShellType.label.copyWith(color: palette.ink),
      actionTextColor: palette.accent,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.all(Radius.circular(6)),
        side: BorderSide(color: palette.hairline),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: palette.sheet,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.all(Radius.circular(8)),
        side: BorderSide(color: palette.hairline),
      ),
      titleTextStyle: MuseShellType.title.copyWith(color: palette.ink),
      contentTextStyle: MuseShellType.body.copyWith(color: palette.ink2),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: palette.sheet,
      surfaceTintColor: Colors.transparent,
      modalBarrierColor: palette.scrim,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(10)),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: palette.sheet,
      surfaceTintColor: Colors.transparent,
      textStyle: MuseShellType.label.copyWith(color: palette.ink),
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.all(Radius.circular(6)),
        side: BorderSide(color: palette.hairline),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: palette.accent,
        textStyle: MuseShellType.label.copyWith(fontWeight: FontWeight.w600),
        minimumSize: const Size(44, 44),
        shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(6))),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: palette.accent,
        foregroundColor: palette.onAccent,
        disabledBackgroundColor: palette.hairline,
        disabledForegroundColor: palette.ink3,
        textStyle: MuseShellType.label.copyWith(fontWeight: FontWeight.w600),
        minimumSize: const Size(44, 48),
        shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(6))),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: palette.ink,
        side: BorderSide(color: palette.hairline),
        textStyle: MuseShellType.label.copyWith(fontWeight: FontWeight.w600),
        minimumSize: const Size(44, 48),
        shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(6))),
      ),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: palette.canvas,
      foregroundColor: palette.ink,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: MuseShellType.title.copyWith(color: palette.ink),
    ),
  );
}

/// Applies [palette] to a subtree: the shell palette for custom drawing and a
/// matching Material theme for stock widgets.
class MuseShellScope extends StatelessWidget {
  final MuseShellPalette palette;
  final Widget child;

  const MuseShellScope({super.key, required this.palette, required this.child});

  @override
  Widget build(BuildContext context) => MuseShellTheme(
        palette: palette,
        child: Theme(
          data: museShellThemeData(palette, base: Theme.of(context)),
          child: DefaultTextStyle.merge(
            style: MuseShellType.body.copyWith(color: palette.ink),
            child: child,
          ),
        ),
      );
}

/// A page route whose page keeps the palette of the page that opened it.
/// Pushed pages are built under the navigator, outside the opener's
/// [MuseShellScope], so the palette has to be carried over explicitly.
MaterialPageRoute<T> museShellRoute<T>(
    BuildContext context, WidgetBuilder builder) {
  final palette = MuseShellPalette.of(context);
  return MaterialPageRoute<T>(
    builder: (_) =>
        MuseShellScope(palette: palette, child: Builder(builder: builder)),
  );
}

/// The old reader palette in the colours of [palette], for shell pages that
/// reuse the existing chat widgets (reader, composer, sheets). Add it to the
/// page theme's extensions.
MusePaletteTheme museReadingPalette(MuseShellPalette palette) {
  final surface = Color.alphaBlend(palette.sheet, palette.canvas);
  final surface2 = Color.alphaBlend(palette.hairline, surface);
  return MusePaletteTheme.dark.copyWith(
    canvas: palette.canvas,
    surface: surface,
    surface2: surface2,
    surfaceHover: Color.alphaBlend(palette.accentTint, surface),
    backstageCanvas: palette.canvas,
    ink: palette.ink,
    narration: palette.ink,
    ink2: palette.ink2,
    ink3: palette.ink3,
    dialogue: palette.accent,
    playerBar: palette.accent.withValues(alpha: 0.4),
    hairline: palette.hairline,
  );
}
