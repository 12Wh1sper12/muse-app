import 'dart:ui' as ui show FontVariation, Shader;

import 'package:flutter/material.dart';

@immutable
class MuseSemanticColor {
  final Color fg;
  final Color mark;
  final Color tint;

  const MuseSemanticColor({
    required this.fg,
    required this.mark,
    required this.tint,
  });

  static MuseSemanticColor lerp(
    MuseSemanticColor a,
    MuseSemanticColor b,
    double t,
  ) =>
      MuseSemanticColor(
        fg: Color.lerp(a.fg, b.fg, t)!,
        mark: Color.lerp(a.mark, b.mark, t)!,
        tint: Color.lerp(a.tint, b.tint, t)!,
      );

  @override
  bool operator ==(Object other) =>
      other is MuseSemanticColor &&
      fg == other.fg &&
      mark == other.mark &&
      tint == other.tint;

  @override
  int get hashCode => Object.hash(fg, mark, tint);
}

abstract final class MuseRadii {
  static const coverSm = 4.0;
  static const cover = 6.0;
  static const field = 12.0;
  static const card = 16.0;
  static const sheet = 24.0;
  static const pill = 999.0;

  static const coverSmBorder = BorderRadius.all(Radius.circular(coverSm));
  static const coverBorder = BorderRadius.all(Radius.circular(cover));
  static const fieldBorder = BorderRadius.all(Radius.circular(field));
  static const cardBorder = BorderRadius.all(Radius.circular(card));
  static const sheetTop = BorderRadius.vertical(top: Radius.circular(sheet));
  static const pillBorder = BorderRadius.all(Radius.circular(pill));
}

abstract final class MuseSpacing {
  static const s4 = 4.0;
  static const s8 = 8.0;
  static const s12 = 12.0;
  static const s16 = 16.0;
  static const s20 = 20.0;
  static const s24 = 24.0;
  static const s32 = 32.0;
  static const s40 = 40.0;
  static const maxReadingWidth = 680.0;
  static const minTouchTarget = 44.0;

  static double pageHorizontal(double width) => width < 360 ? s20 : s24;
  static double writingHorizontal(double width) => width >= 400 ? 28.0 : s24;
}

abstract final class MuseMotion {
  static const press = Duration(milliseconds: 100);
  static const state = Duration(milliseconds: 180);
  static const enter = Duration(milliseconds: 240);
  static const sheet = Duration(milliseconds: 300);
  static const route = Duration(milliseconds: 350);
  static const emphasizedDecelerate = Cubic(0.05, 0.7, 0.1, 1);
  static const segmentedSpring = SpringDescription(
    mass: 1,
    stiffness: 500,
    damping: 38,
  );

  static Duration resolve(BuildContext context, Duration base) =>
      MediaQuery.disableAnimationsOf(context) ? Duration.zero : base;
}

const museTextHeightBehavior = TextHeightBehavior(
  leadingDistribution: TextLeadingDistribution.even,
);

abstract final class MuseTypography {
  static const fontFamily = 'NotoSansSC';
  static const locale = Locale('zh', 'CN');

  static final pageTitle = style(26, 1.3, FontWeight.w600);
  static final sectionTitle = style(20, 1.35, FontWeight.w600);
  static final cardTitle = style(17, 1.4, FontWeight.w600);
  static final body = style(15, 1.5, FontWeight.w400);
  static final label = style(13, 1.35, FontWeight.w500);
  static final caption = style(12, 1.35, FontWeight.w400);
  static final reading = style(17, 1.7, FontWeight.w400);
  static final dialogue = style(17, 1.7, FontWeight.w500);

  static TextStyle style(double size, double height, FontWeight weight) =>
      TextStyle(
        fontFamily: fontFamily,
        locale: locale,
        fontSize: size,
        height: height,
        leadingDistribution: museTextHeightBehavior.leadingDistribution,
        fontWeight: weight,
        fontVariations: List.unmodifiable([
          ui.FontVariation('wght', weight.value.toDouble()),
        ]),
      );
}

@immutable
class MusePaletteTheme extends ThemeExtension<MusePaletteTheme> {
  final Color canvas;
  final Color surface;
  final Color surface2;
  final Color surfaceHover;
  final Color backstageCanvas;
  final Color ink;
  final Color narration;
  final Color ink2;
  final Color ink3;
  final Color dialogue;
  final Color playerBar;
  final MuseSemanticColor warn;
  final MuseSemanticColor ok;
  final MuseSemanticColor danger;
  final Color specularTop;
  final Color hairline;
  final List<BoxShadow> cardShadows;

  const MusePaletteTheme({
    required this.canvas,
    required this.surface,
    required this.surface2,
    required this.surfaceHover,
    required this.backstageCanvas,
    required this.ink,
    required this.narration,
    required this.ink2,
    required this.ink3,
    required this.dialogue,
    required this.playerBar,
    required this.warn,
    required this.ok,
    required this.danger,
    required this.specularTop,
    required this.hairline,
    required this.cardShadows,
  });

  static const dark = MusePaletteTheme(
    canvas: Color(0xFF131416),
    surface: Color(0xFF1F2126),
    surface2: Color(0xFF272A30),
    surfaceHover: Color(0xFF2C3037),
    backstageCanvas: Color(0xFF17191C),
    ink: Color(0xFFECEAE4),
    narration: Color(0xFFD6D3CC),
    ink2: Color(0xFFA19F9A),
    ink3: Color(0xFF828894),
    dialogue: Color(0xFFE0BD82),
    playerBar: Color(0x66E0BD82),
    warn: MuseSemanticColor(
      fg: Color(0xFFE5AC55),
      mark: Color(0xFFE5AC55),
      tint: Color(0x24E5AC55),
    ),
    ok: MuseSemanticColor(
      fg: Color(0xFF72BC8E),
      mark: Color(0xFF72BC8E),
      tint: Color(0x2172BC8E),
    ),
    danger: MuseSemanticColor(
      fg: Color(0xFFEE867D),
      mark: Color(0xFFE3746B),
      tint: Color(0x26E3746B),
    ),
    specularTop: Color(0x0AFFFFFF),
    hairline: Color(0x0FFFFFFF),
    cardShadows: [],
  );

  static const light = MusePaletteTheme(
    canvas: Color(0xFFF3F0E8),
    surface: Color(0xFFFFFFFF),
    surface2: Color(0xFFEFECE5),
    surfaceHover: Color(0xFFE7E3DA),
    backstageCanvas: Color(0xFFEFEBE3),
    ink: Color(0xFF1C1B18),
    narration: Color(0xFF2E2C28),
    ink2: Color(0xFF605D57),
    ink3: Color(0xFF6E6A63),
    dialogue: Color(0xFF8A5420),
    playerBar: Color(0x598A5420),
    warn: MuseSemanticColor(
      fg: Color(0xFF8A5610),
      mark: Color(0xFFB07218),
      tint: Color(0x1CB07218),
    ),
    ok: MuseSemanticColor(
      fg: Color(0xFF24663F),
      mark: Color(0xFF2D7A4D),
      tint: Color(0x1A2D7A4D),
    ),
    danger: MuseSemanticColor(
      fg: Color(0xFFAE372F),
      mark: Color(0xFFC2433B),
      tint: Color(0x1CC2433B),
    ),
    specularTop: Colors.transparent,
    hairline: Color(0x0F1C1B18),
    cardShadows: [
      BoxShadow(color: Color(0x0F1C1914), offset: Offset(0, 1), blurRadius: 2),
      BoxShadow(color: Color(0x0D1C1914), offset: Offset(0, 6), blurRadius: 20),
    ],
  );

  Color get mutedOnSurface2 => ink2;

  BoxDecoration cardDecoration({double radius = MuseRadii.card, Color? color}) {
    final fill = color ?? surface;
    return BoxDecoration(
      color: fill,
      borderRadius: BorderRadius.circular(radius),
      gradient: specularTop.a == 0
          ? null
          : _TopHighlight(Color.alphaBlend(specularTop, fill), fill),
      boxShadow: cardShadows,
    );
  }

  static MusePaletteTheme of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<MusePaletteTheme>() ??
        (theme.brightness == Brightness.dark ? dark : light);
  }

  @override
  MusePaletteTheme copyWith({
    Color? canvas,
    Color? surface,
    Color? surface2,
    Color? surfaceHover,
    Color? backstageCanvas,
    Color? ink,
    Color? narration,
    Color? ink2,
    Color? ink3,
    Color? dialogue,
    Color? playerBar,
    MuseSemanticColor? warn,
    MuseSemanticColor? ok,
    MuseSemanticColor? danger,
    Color? specularTop,
    Color? hairline,
    List<BoxShadow>? cardShadows,
  }) =>
      MusePaletteTheme(
        canvas: canvas ?? this.canvas,
        surface: surface ?? this.surface,
        surface2: surface2 ?? this.surface2,
        surfaceHover: surfaceHover ?? this.surfaceHover,
        backstageCanvas: backstageCanvas ?? this.backstageCanvas,
        ink: ink ?? this.ink,
        narration: narration ?? this.narration,
        ink2: ink2 ?? this.ink2,
        ink3: ink3 ?? this.ink3,
        dialogue: dialogue ?? this.dialogue,
        playerBar: playerBar ?? this.playerBar,
        warn: warn ?? this.warn,
        ok: ok ?? this.ok,
        danger: danger ?? this.danger,
        specularTop: specularTop ?? this.specularTop,
        hairline: hairline ?? this.hairline,
        cardShadows: cardShadows == null
            ? this.cardShadows
            : List.unmodifiable(cardShadows),
      );

  @override
  MusePaletteTheme lerp(covariant MusePaletteTheme? other, double t) {
    if (other == null || t == 0) return this;
    if (t == 1) return other;
    return MusePaletteTheme(
      canvas: Color.lerp(canvas, other.canvas, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surface2: Color.lerp(surface2, other.surface2, t)!,
      surfaceHover: Color.lerp(surfaceHover, other.surfaceHover, t)!,
      backstageCanvas: Color.lerp(backstageCanvas, other.backstageCanvas, t)!,
      ink: Color.lerp(ink, other.ink, t)!,
      narration: Color.lerp(narration, other.narration, t)!,
      ink2: Color.lerp(ink2, other.ink2, t)!,
      ink3: Color.lerp(ink3, other.ink3, t)!,
      dialogue: Color.lerp(dialogue, other.dialogue, t)!,
      playerBar: Color.lerp(playerBar, other.playerBar, t)!,
      warn: MuseSemanticColor.lerp(warn, other.warn, t),
      ok: MuseSemanticColor.lerp(ok, other.ok, t),
      danger: MuseSemanticColor.lerp(danger, other.danger, t),
      specularTop: Color.lerp(specularTop, other.specularTop, t)!,
      hairline: Color.lerp(hairline, other.hairline, t)!,
      cardShadows: List.unmodifiable(
        BoxShadow.lerpList(cardShadows, other.cardShadows, t)!,
      ),
    );
  }
}

// Keep the gradient one logical pixel high at any card size.
class _TopHighlight extends LinearGradient {
  _TopHighlight(Color highlight, Color fill)
      : super(
          colors: [highlight, fill],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        );

  @override
  ui.Shader createShader(Rect rect, {TextDirection? textDirection}) =>
      super.createShader(
        Rect.fromLTWH(rect.left, rect.top, rect.width, 1),
        textDirection: textDirection,
      );
}
