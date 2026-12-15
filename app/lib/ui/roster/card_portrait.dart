import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../api.dart';
import '../characters/card_image.dart';
import '../components/muse_media.dart';
import '../theme/muse_shell_tokens.dart';

/// Resolves a library card's stored portrait to a file and a version tag, so
/// a replaced image is decoded again.
Future<(File, String)?> resolveCardPortrait(ApiClient api, String? path) async {
  if (path == null || path.isEmpty) return null;
  final file = await api.cardAvatarFile(path);
  if (file == null) return null;
  return (file, await MuseMediaRevisions.resolveVersionTag(file));
}

/// The art of a card, filling its box: the stored portrait, raw image bytes
/// (import preview), or a typographic stand-in built from the name.
class CardArt extends StatefulWidget {
  final ApiClient? api;
  final String name;
  final String? path;
  final Uint8List? bytes;
  final int maxDimension;
  final int mediaVersion;

  const CardArt({
    super.key,
    required this.name,
    this.api,
    this.path,
    this.bytes,
    this.maxDimension = 640,
    this.mediaVersion = 0,
  });

  @override
  State<CardArt> createState() => _CardArtState();
}

class _CardArtState extends State<CardArt> {
  late Future<(File, String)?> _portrait = _resolve();

  Future<(File, String)?> _resolve() => widget.api == null
      ? Future.value(null)
      : resolveCardPortrait(widget.api!, widget.path);

  @override
  void didUpdateWidget(covariant CardArt oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.api != widget.api ||
        oldWidget.path != widget.path ||
        oldWidget.mediaVersion != widget.mediaVersion) {
      _portrait = _resolve();
    }
  }

  @override
  Widget build(BuildContext context) {
    final fallback = NameArt(name: widget.name);
    if (widget.bytes case final bytes?) {
      return DownsampledCardImage(
        bytes: bytes,
        maxDimension: widget.maxDimension,
        errorBuilder: (_) => fallback,
      );
    }
    return FutureBuilder<(File, String)?>(
      future: _portrait,
      builder: (context, snapshot) {
        final resolved = snapshot.data;
        if (resolved == null) return fallback;
        final (file, version) = resolved;
        return DownsampledCardImage(
          file: file,
          cacheKey: version,
          maxDimension: widget.maxDimension,
          errorBuilder: (_) => fallback,
        );
      },
    );
  }
}

/// Stand-in art for a card without an image: a dim two-tone wash whose hue
/// comes from the name, with the first character set large and faint.
class NameArt extends StatelessWidget {
  final String name;

  const NameArt({super.key, required this.name});

  static double _hue(String name) {
    var hash = 0;
    for (final unit in name.codeUnits) {
      hash = (hash * 31 + unit) & 0x7fffffff;
    }
    return (hash % 360).toDouble();
  }

  @override
  Widget build(BuildContext context) {
    final palette = MuseShellPalette.of(context);
    final hue = _hue(name);
    final top = HSLColor.fromAHSL(1, hue, 0.22, 0.20).toColor();
    final bottom = HSLColor.fromAHSL(1, (hue + 40) % 360, 0.18, 0.10).toColor();
    final glyph = name.trim().isEmpty
        ? '?'
        : String.fromCharCode(name.trim().runes.first);
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [top, bottom],
        ),
      ),
      child: LayoutBuilder(builder: (context, constraints) {
        final size = math.min(constraints.maxWidth, constraints.maxHeight);
        return Align(
          alignment: const Alignment(0, -0.25),
          child: ExcludeSemantics(
            child: Text(
              glyph,
              style: MuseShellType.display.copyWith(
                fontSize: size * 0.42,
                height: 1,
                fontWeight: FontWeight.w600,
                color: palette.ink.withValues(alpha: 0.16),
              ),
            ),
          ),
        );
      }),
    );
  }
}

/// A small rectangular label set over art: dark backdrop, hairline edge.
class PortraitLabel extends StatelessWidget {
  final String text;
  final bool accent;

  const PortraitLabel(this.text, {super.key, this.accent = false});

  @override
  Widget build(BuildContext context) {
    final palette = MuseShellPalette.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xB3000000),
        borderRadius: const BorderRadius.all(Radius.circular(3)),
        border: Border.all(
            color: accent
                ? palette.accent.withValues(alpha: 0.55)
                : palette.hairline),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Text(
          text,
          style: MuseShellType.overline.copyWith(
            color: accent ? palette.accent : palette.ink2,
            letterSpacing: 0.6,
          ),
        ),
      ),
    );
  }
}

/// Text for a multi-character mark on a portrait, or null for a plain card.
String? multiCharacterLabel(MultiCharacterMark? mark) {
  if (mark == null || !mark.multiCharacter) return null;
  return switch (mark.seat) {
    CardSeat.member => '多角色 · 普通',
    _ => '多角色 · 主持',
  };
}

/// One card in the library grid: art filling a 3:4 frame, a scrim that
/// carries the name and first line of the description, and labels on top.
class CardPortrait extends StatefulWidget {
  final ApiClient api;
  final GameCardSummary card;
  final VoidCallback? onTap;
  final int mediaVersion;

  const CardPortrait({
    super.key,
    required this.api,
    required this.card,
    this.onTap,
    this.mediaVersion = 0,
  });

  @override
  State<CardPortrait> createState() => _CardPortraitState();
}

class _CardPortraitState extends State<CardPortrait> {
  bool _pressed = false;

  void _press(bool value) {
    if (_pressed != value) setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final palette = MuseShellPalette.of(context);
    final card = widget.card;
    final description = card.description.trim().split('\n').first.trim();
    final label = multiCharacterLabel(card.multiCharacter);
    final duration = MuseShellMotion.resolve(context, MuseShellMotion.beat);
    return Semantics(
      button: true,
      label: [
        card.name,
        if (label != null) label,
        if (description.isNotEmpty) description,
      ].join('，'),
      excludeSemantics: true,
      child: GestureDetector(
        onTap: widget.onTap,
        onTapDown: (_) => _press(true),
        onTapUp: (_) => _press(false),
        onTapCancel: () => _press(false),
        child: AnimatedScale(
          scale: _pressed ? 0.975 : 1,
          duration: duration,
          curve: MuseShellMotion.ease,
          child: AspectRatio(
            aspectRatio: 3 / 4,
            child: ClipRRect(
              borderRadius: const BorderRadius.all(Radius.circular(6)),
              child: Stack(fit: StackFit.expand, children: [
                CardArt(
                  api: widget.api,
                  name: card.name,
                  path: card.avatarPath,
                  mediaVersion: widget.mediaVersion,
                ),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: [0.45, 1],
                      colors: [Color(0x00000000), Color(0xE6000000)],
                    ),
                  ),
                ),
                if (label != null)
                  Positioned(
                      left: 8,
                      top: 8,
                      child: PortraitLabel(label, accent: true)),
                Positioned(
                  left: 10,
                  right: 10,
                  bottom: 10,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        card.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: MuseShellType.title.copyWith(
                          color: const Color(0xFFF4F0E8),
                          fontSize: 16,
                          height: 1.25,
                        ),
                      ),
                      if (description.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          description,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MuseShellType.caption
                              .copyWith(color: const Color(0xB3F4F0E8)),
                        ),
                      ],
                    ],
                  ),
                ),
                AnimatedOpacity(
                  opacity: _pressed ? 1 : 0,
                  duration: duration,
                  child: ColoredBox(color: palette.accentTint),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
