import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Colors for the redesigned chat shells. Kept apart from [MusePaletteTheme]
/// so the old pages do not change while the new ones are built.
///
/// [book] (书配色) is used by 写作 (books); [game] (游戏配色) by 游戏 (副本).
/// Visual direction for both follows SillyTavern and Denova: name new
/// palettes by the mode they serve, never by an image or mood. Values are a
/// starting point, not a test contract.
@immutable
class MuseShellPalette {
  /// Page background behind the reader.
  final Color canvas;

  /// Opaque bottom sheets and menus.
  final Color sheet;

  /// Floating bars (composer, toolbars) drawn over a blur of the page.
  final Color glass;
  final double glassBlur;

  /// Body text, secondary text (and `*actions*`), tertiary / disabled text.
  final Color ink, ink2, ink3;

  /// Dialogue quotes, the primary action and the active item.
  final Color accent;
  final Color accentPressed;
  final Color onAccent;

  /// Quiet fill for selected chips and highlighted rows.
  final Color accentTint;

  /// Boundary feedback (overswipe flash) and destructive actions.
  final Color danger;
  final Color hairline;

  /// Modal barrier.
  final Color scrim;

  const MuseShellPalette({
    required this.canvas,
    required this.sheet,
    required this.glass,
    required this.glassBlur,
    required this.ink,
    required this.ink2,
    required this.ink3,
    required this.accent,
    required this.accentPressed,
    required this.onAccent,
    required this.accentTint,
    required this.danger,
    required this.hairline,
    required this.scrim,
  });

  /// 书配色: warm off-white text on near-black, gold quotes.
  static const book = MuseShellPalette(
    canvas: Color(0xFF0D0F13),
    sheet: Color(0xF01A1C22),
    glass: Color(0xDB181A20),
    glassBlur: 20,
    ink: Color(0xFFE7E2D8),
    ink2: Color(0xFFA39C90),
    ink3: Color(0xFF958F85),
    accent: Color(0xFFF0C36A),
    accentPressed: Color(0xFFFFD98F),
    onAccent: Color(0xFF17130A),
    accentTint: Color(0x24F0C36A),
    danger: Color(0xFFE9806B),
    hairline: Color(0x1FE7E2D8),
    scrim: Color(0x66000000),
  );

  /// 游戏配色: warm off-white text on plum-black, amber accent.
  static const game = MuseShellPalette(
    canvas: Color(0xFF120E16),
    sheet: Color(0xF51E1820),
    glass: Color(0xDB140F16),
    glassBlur: 18,
    ink: Color(0xFFE6DED6),
    ink2: Color(0xFFADA298),
    ink3: Color(0xFF9C928A),
    accent: Color(0xFFF0A868),
    accentPressed: Color(0xFFFFC48F),
    onAccent: Color(0xFF24161F),
    accentTint: Color(0x29F0A868),
    danger: Color(0xFFFF8A7A),
    hairline: Color(0x14E6DED6),
    scrim: Color(0x59000000),
  );

  /// The palette of the nearest [MuseShellTheme], or [book].
  static MuseShellPalette of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MuseShellTheme>()?.palette ??
      book;

  MuseShellPalette copyWith({
    Color? canvas,
    Color? sheet,
    Color? glass,
    double? glassBlur,
    Color? ink,
    Color? ink2,
    Color? ink3,
    Color? accent,
    Color? accentPressed,
    Color? onAccent,
    Color? accentTint,
    Color? danger,
    Color? hairline,
    Color? scrim,
  }) =>
      MuseShellPalette(
        canvas: canvas ?? this.canvas,
        sheet: sheet ?? this.sheet,
        glass: glass ?? this.glass,
        glassBlur: glassBlur ?? this.glassBlur,
        ink: ink ?? this.ink,
        ink2: ink2 ?? this.ink2,
        ink3: ink3 ?? this.ink3,
        accent: accent ?? this.accent,
        accentPressed: accentPressed ?? this.accentPressed,
        onAccent: onAccent ?? this.onAccent,
        accentTint: accentTint ?? this.accentTint,
        danger: danger ?? this.danger,
        hairline: hairline ?? this.hairline,
        scrim: scrim ?? this.scrim,
      );

  @override
  bool operator ==(Object other) =>
      other is MuseShellPalette &&
      canvas == other.canvas &&
      sheet == other.sheet &&
      glass == other.glass &&
      glassBlur == other.glassBlur &&
      ink == other.ink &&
      ink2 == other.ink2 &&
      ink3 == other.ink3 &&
      accent == other.accent &&
      accentPressed == other.accentPressed &&
      onAccent == other.onAccent &&
      accentTint == other.accentTint &&
      danger == other.danger &&
      hairline == other.hairline &&
      scrim == other.scrim;

  @override
  int get hashCode => Object.hash(canvas, sheet, glass, glassBlur, ink, ink2,
      ink3, accent, accentPressed, onAccent, accentTint, danger, hairline, scrim);
}

/// Provides a [MuseShellPalette] to a shell subtree.
class MuseShellTheme extends InheritedWidget {
  final MuseShellPalette palette;

  const MuseShellTheme({super.key, required this.palette, required super.child});

  @override
  bool updateShouldNotify(MuseShellTheme oldWidget) =>
      palette != oldWidget.palette;
}

/// Motion for the redesigned shells: one ease-out curve with a long, soft
/// landing, and short durations. Every duration goes through [resolve] so
/// "reduce motion" turns it off.
abstract final class MuseShellMotion {
  /// Fast start, soft landing; used for every enter, slide and expand.
  static const ease = Cubic(0.25, 1, 0.4, 1);

  /// Press and hover feedback.
  static const beat = Duration(milliseconds: 125);

  /// Small state changes: toggles, chips, counters.
  static const quick = Duration(milliseconds: 160);

  /// Panels and sections opening or closing; tab cross-fades.
  static const state = Duration(milliseconds: 200);

  /// New content fading in while rising by [riseOffset].
  static const rise = Duration(milliseconds: 240);
  static const riseOffset = 6.0;

  /// Boundary shake, and how long its warning tint stays on.
  static const shake = Duration(milliseconds: 320);
  static const flash = Duration(milliseconds: 420);

  /// Horizontal drag that starts following the finger, and the distance
  /// that commits a version swipe on release.
  static const swipeSlop = 4.0;
  static const swipeCommit = 60.0;

  /// Swipes in the same direction closer together than this form a streak.
  static const swipeStreakWindow = Duration(milliseconds: 700);

  /// Duration of one slide out (or in) for the [streak]-th swipe of a
  /// streak, counting from 1: about 250 ms at first, falling towards 60 ms
  /// so fast repeated swipes speed up.
  static Duration swipe(int streak) => Duration(
      milliseconds:
          (200 / (1 + math.exp(math.max(streak, 1) - 4)) + 60).round());

  static Duration resolve(BuildContext context, Duration base) =>
      MediaQuery.maybeDisableAnimationsOf(context) == true
          ? Duration.zero
          : base;
}
