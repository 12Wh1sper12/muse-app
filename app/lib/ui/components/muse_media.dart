import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../theme/muse_tokens.dart';

/// Distinguishes successive revisions written to the same file path.
class VersionedFileImage extends FileImage {
  final String version;

  const VersionedFileImage(super.file, {required this.version, super.scale});

  @override
  ImageStreamCompleter loadImage(FileImage key, ImageDecoderCallback decode) {
    // On Windows, FileImage uses ImmutableBuffer.fromFilePath (mmap), which
    // keeps an OS file lock until GC and blocks same-path cover/portrait
    // replacement or directory cleanup. Reading bytes releases the handle
    // immediately while preserving ResizeImage downsampling.
    if (!Platform.isWindows) return super.loadImage(key, decode);
    return MultiFrameImageStreamCompleter(
      codec: _loadFromBytes(key, decode),
      scale: key.scale,
      debugLabel: key.file.path,
      informationCollector: () => <DiagnosticsNode>[
        ErrorDescription('Path: ${file.path}'),
      ],
    );
  }

  Future<ui.Codec> _loadFromBytes(
    FileImage key,
    ImageDecoderCallback decode,
  ) async {
    assert(key == this);
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty) {
      PaintingBinding.instance.imageCache.evict(key);
      throw StateError('$file is empty and cannot be loaded as an image.');
    }
    return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
  }

  @override
  bool operator ==(Object other) =>
      other is VersionedFileImage &&
      other.runtimeType == runtimeType &&
      other.file.path == file.path &&
      other.version == version &&
      other.scale == scale;

  @override
  int get hashCode => Object.hash(file.path, version, scale);
}

Future<String> resolveFileVersionTag(File file) async {
  try {
    final stat = await file.stat();
    if (stat.type == FileSystemEntityType.notFound) return 'missing';
    return '${stat.modified.microsecondsSinceEpoch}:${stat.size}';
  } on FileSystemException {
    return 'missing';
  }
}

/// Tracks in-process writes whose file path and stat may both stay the same.
abstract final class MuseMediaRevisions {
  static final ValueNotifier<int> changes = ValueNotifier<int>(0);
  static final _revisions = <String, int>{};

  static int revisionForPath(String path) => _revisions[path] ?? 0;

  static int bumpPath(String path) {
    final revision = revisionForPath(path) + 1;
    _revisions[path] = revision;
    changes.value++;
    return revision;
  }

  static String applyRevision(String path, String baseVersion) {
    final rev = revisionForPath(path);
    return rev == 0 || baseVersion == 'missing'
        ? baseVersion
        : '$baseVersion#r$rev';
  }

  static Future<String> resolveVersionTag(File file) async =>
      applyRevision(file.path, await resolveFileVersionTag(file));

  // Replace the suffix of stat tags resolved by this tracker. Callers can
  // also supply arbitrary version strings, which are used as supplied.
  static final _resolvedTag = RegExp(r'^(-?\d+:\d+)#r\d+$');
}

int _stableMediaIndex(String id, int length) {
  var hash = 0;
  for (final unit in id.codeUnits) {
    hash = (hash * 31 + unit) & 0x7fffffff;
  }
  return hash % length;
}

/// Resolves the initial file stat once per path. For a same-path overwrite,
/// callers can pass a freshly resolved version to change the cache key.
class _VersionedMedia extends StatefulWidget {
  final File file;
  final String? version;
  final Widget fallback;
  final Widget Function(BuildContext, VersionedFileImage) builder;

  const _VersionedMedia({
    required this.file,
    required this.version,
    required this.fallback,
    required this.builder,
  });

  @override
  State<_VersionedMedia> createState() => _VersionedMediaState();
}

class _VersionedMediaState extends State<_VersionedMedia> {
  Future<String>? _version;
  late int _lastKnownRevision;

  @override
  void initState() {
    super.initState();
    _lastKnownRevision = MuseMediaRevisions.revisionForPath(widget.file.path);
    MuseMediaRevisions.changes.addListener(_onRevisionChanged);
    _resolveVersion();
  }

  @override
  void didUpdateWidget(covariant _VersionedMedia oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.file.path != widget.file.path ||
        oldWidget.version != widget.version) {
      _lastKnownRevision = MuseMediaRevisions.revisionForPath(widget.file.path);
      _resolveVersion();
    }
  }

  void _onRevisionChanged() {
    final next = MuseMediaRevisions.revisionForPath(widget.file.path);
    if (next == _lastKnownRevision) return;
    _lastKnownRevision = next;
    _resolveVersion();
    setState(() {});
  }

  void _resolveVersion() {
    _version = widget.version == null
        ? MuseMediaRevisions.resolveVersionTag(widget.file)
        : null;
  }

  @override
  void dispose() {
    MuseMediaRevisions.changes.removeListener(_onRevisionChanged);
    super.dispose();
  }

  Widget _buildImage(BuildContext context, String version) => version == 'missing'
      ? widget.fallback
      : widget.builder(
          context,
          VersionedFileImage(widget.file, version: version),
        );

  @override
  Widget build(BuildContext context) {
    final version = widget.version;
    if (version != null) {
      final base = _lastKnownRevision == 0
          ? version
          : MuseMediaRevisions._resolvedTag.firstMatch(version)?.group(1) ??
              version;
      return _buildImage(
        context,
        MuseMediaRevisions.applyRevision(widget.file.path, base),
      );
    }
    return FutureBuilder<String>(
      future: _version,
      builder: (context, snapshot) {
        final version = snapshot.data;
        return snapshot.connectionState == ConnectionState.done &&
                version != null
            ? _buildImage(context, version)
            : widget.fallback;
      },
    );
  }
}

class MuseBookCover extends StatelessWidget {
  final String novelId;
  final String title;
  final String? subtitle;
  final File? file;

  /// Pass a new stat tag to refresh the same path after writing a cover.
  final String? fileVersion;
  final bool compact;
  final bool mediaRetryPending;
  final int? cacheWidth;
  final String? heroTag;

  const MuseBookCover({
    super.key,
    required this.novelId,
    required this.title,
    this.subtitle,
    this.file,
    this.fileVersion,
    this.compact = false,
    this.mediaRetryPending = false,
    this.cacheWidth,
    this.heroTag,
  });

  static int heroCacheWidthFor(BuildContext context) =>
      (220 * MediaQuery.devicePixelRatioOf(context)).ceil().clamp(256, 1024).toInt();

  static Color clothAccentColorFor(String novelId) =>
      _clothColors[clothPaletteIndexFor(novelId)].$1;

  static const _clothColors = [
    (Color(0xFF2E3A40), Color(0xFF1E272C)),
    (Color(0xFF4A3528), Color(0xFF2F221A)),
    (Color(0xFF33402F), Color(0xFF20291E)),
    (Color(0xFF3F3040), Color(0xFF271E29)),
    (Color(0xFF26324A), Color(0xFF18202F)),
    (Color(0xFF3A3A38), Color(0xFF252523)),
  ];

  static int clothPaletteIndexFor(String novelId) =>
      _stableMediaIndex(novelId, _clothColors.length);

  static const _verticalPunctuation = {
    '「': '﹁',
    '」': '﹂',
    '《': '︽',
    '》': '︾',
    '（': '︵',
    '）': '︶',
    '，': '︐',
    '。': '︒',
  };

  /// One grapheme per line, with presentation forms for vertical punctuation.
  static String verticalizeChineseTitle(String title) => title.characters
      .map((character) => _verticalPunctuation[character] ?? character)
      .join('\n');

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final radius = compact ? MuseRadii.coverSmBorder : MuseRadii.coverBorder;
    final source = file;
    final fallback = _ClothCover(
      colors: _clothColors[clothPaletteIndexFor(novelId)],
      title: title,
      subtitle: subtitle,
      compact: compact,
    );
    final cover = Semantics(
      image: true,
      label: title,
      child: AspectRatio(
        aspectRatio: 3 / 4,
        child: ClipRRect(
          borderRadius: radius,
          child: LayoutBuilder(
            builder: (context, constraints) {
              // Keep large displays from requesting unbounded decodes.
              final effectiveCacheWidth = cacheWidth ??
                  (constraints.maxWidth * MediaQuery.devicePixelRatioOf(context))
                      .ceil()
                      .clamp(1, 2048)
                      .toInt();
              return Stack(
                fit: StackFit.expand,
                children: [
                  ExcludeSemantics(
                    child: source == null
                        ? fallback
                        : _VersionedMedia(
                            file: source,
                            version: fileVersion,
                            fallback: fallback,
                            builder: (context, provider) => Image(
                              image: ResizeImage(
                                provider,
                                width: effectiveCacheWidth,
                              ),
                              fit: BoxFit.cover,
                              gaplessPlayback: true,
                              excludeFromSemantics: true,
                              errorBuilder: (_, error, stack) => fallback,
                            ),
                          ),
                  ),
                  if (Theme.of(context).brightness == Brightness.light)
                    IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: radius,
                          border: Border.all(
                            color: const Color(0x14000000),
                            width: 0.5,
                          ),
                        ),
                      ),
                    ),
                  if (mediaRetryPending)
                    PositionedDirectional(
                      bottom: MuseSpacing.s8,
                      end: MuseSpacing.s8,
                      child: Semantics(
                        label: '封面待重传',
                        child: SizedBox.square(
                          dimension: 16,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: palette.warn.mark,
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.refresh,
                              size: 12,
                              color: Color(0xFF131416),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
    final tag = heroTag;
    if (tag == null) return cover;
    return HeroMode(
      enabled: MuseMotion.resolve(context, MuseMotion.route) != Duration.zero,
      child: Hero(tag: tag, child: cover),
    );
  }
}

class _CoverSpine extends StatelessWidget {
  final double widthFactor;
  final BoxDecoration decoration;

  const _CoverSpine({required this.widthFactor, required this.decoration});

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: FractionallySizedBox(
          alignment: Alignment.centerLeft,
          widthFactor: widthFactor,
          child: DecoratedBox(decoration: decoration),
        ),
      );
}

class _ClothCover extends StatelessWidget {
  final (Color, Color) colors;
  final String title;
  final String? subtitle;
  final bool compact;

  const _ClothCover({
    required this.colors,
    required this.title,
    required this.subtitle,
    required this.compact,
  });

  @override
  Widget build(BuildContext context) {
    const ink = Color(0xFFECEAE4);
    final vertical = title.characters.length <= 7;
    final inset = compact ? MuseSpacing.s8 : MuseSpacing.s12;
    final hasSubtitle = subtitle != null && subtitle!.isNotEmpty;
    final subtitleHeight =
        MediaQuery.textScalerOf(context).scale(12) * 1.35 + MuseSpacing.s4;
    final titleStyle = (compact
            ? MuseTypography.label
            : MuseTypography.cardTitle)
        .copyWith(color: ink);
    final titleWidget = Text(
      vertical ? MuseBookCover.verticalizeChineseTitle(title) : title,
      style: titleStyle,
      textHeightBehavior: museTextHeightBehavior,
      maxLines: vertical ? 7 : 2,
      overflow: TextOverflow.ellipsis,
      textAlign: vertical ? TextAlign.right : TextAlign.left,
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [colors.$1, colors.$2],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          const _CoverSpine(
            widthFactor: 0.10,
            decoration: BoxDecoration(color: Color(0x1A000000)),
          ),
          Padding(
            padding: EdgeInsets.all(inset),
            child: LayoutBuilder(
              builder: (context, constraints) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: Align(
                      alignment:
                          vertical ? Alignment.topRight : Alignment.bottomLeft,
                      child: titleWidget,
                    ),
                  ),
                  if (hasSubtitle)
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: math.min(
                          subtitleHeight,
                          constraints.maxHeight * 0.38,
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.only(top: MuseSpacing.s4),
                        child: Text(
                          subtitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MuseTypography.caption.copyWith(color: ink),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class MuseCharacterAvatar extends StatelessWidget {
  final String cardId;
  final String name;
  final File? file;

  /// Pass a new stat tag to refresh the same path after writing a portrait.
  final String? fileVersion;
  final double size;
  final int? maxCacheWidth;

  /// A portrait: a rounded rectangle [size] wide and [height] tall, the
  /// picture anchored at its top (faces), instead of a circle.
  final double? height;
  final double? radius;

  const MuseCharacterAvatar({
    super.key,
    required this.cardId,
    required this.name,
    this.file,
    this.fileVersion,
    this.size = 40,
    this.maxCacheWidth,
    this.height,
    this.radius,
  }) : assert(size > 0 && size < double.infinity);

  static const _darkColors = [
    Color(0xFF364054),
    Color(0xFF30464B),
    Color(0xFF3B4940),
    Color(0xFF414A36),
    Color(0xFF473B50),
    Color(0xFF503B47),
    Color(0xFF513C3C),
    Color(0xFF42444A),
  ];

  static const _lightColors = [
    Color(0xFFDEE4F0),
    Color(0xFFDCE8EB),
    Color(0xFFDDEAE2),
    Color(0xFFE4EAD8),
    Color(0xFFE9E0EF),
    Color(0xFFEEDFE8),
    Color(0xFFEFE0DF),
    Color(0xFFE4E5E8),
  ];

  static final _nameCharacter = RegExp(r'^[\p{L}\p{N}]', unicode: true);
  static final _latin = RegExp(r'^\p{Script=Latin}', unicode: true);
  static final _cjk = RegExp(
    r'^[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Hangul}]',
    unicode: true,
  );

  static int avatarPaletteIndexFor(String cardId) =>
      _stableMediaIndex(cardId, _darkColors.length);

  static String? avatarMonogramFor(String name, {double size = 40}) {
    final characters = name.trim().characters.where(
          (character) =>
              _nameCharacter.hasMatch(character) && !character.contains('\u20e3'),
        );
    if (characters.isEmpty) return null;
    final first = characters.first;
    if (_latin.hasMatch(first)) return first.toUpperCase().characters.first;
    if (!_cjk.hasMatch(first)) return first;
    final cjk = characters.where(_cjk.hasMatch).toList(growable: false);
    if (size <= 32) return cjk.length >= 3 ? cjk.last : first;
    return cjk.length < 2 ? first : cjk.sublist(cjk.length - 2).join();
  }

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final index = avatarPaletteIndexFor(cardId);
    final monogram = avatarMonogramFor(name, size: size);
    final source = file;
    final decodeWidth = (size * MediaQuery.devicePixelRatioOf(context)).ceil();
    final cacheWidth = math.min(decodeWidth, maxCacheWidth ?? decodeWidth);
    final corner = radius;
    final fallback = DecoratedBox(
      decoration: BoxDecoration(
        shape: corner == null ? BoxShape.circle : BoxShape.rectangle,
        color: (dark ? _darkColors : _lightColors)[index],
      ),
      child: Center(
        child: monogram == null
            ? Icon(Icons.person_outline, size: size * 0.55, color: palette.ink)
            : Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Text(
                  monogram,
                  maxLines: 1,
                  overflow: TextOverflow.clip,
                  style: MuseTypography.style(
                    math.max(12.0, size * 0.33),
                    1.3,
                    FontWeight.w600,
                  ).copyWith(color: palette.ink),
                ),
              ),
      ),
    );
    return Semantics(
      image: true,
      excludeSemantics: true,
      label: name.trim(),
      child: SizedBox(
        width: size,
        height: height ?? size,
        child: _AvatarClip(
          radius: corner,
          child: source == null
              ? fallback
              : _VersionedMedia(
                  file: source,
                  version: fileVersion,
                  fallback: fallback,
                  builder: (context, provider) => Image(
                    image: ResizeImage(
                      provider,
                      width: cacheWidth,
                    ),
                    fit: BoxFit.cover,
                    alignment: corner == null
                        ? Alignment.center
                        : Alignment.topCenter,
                    excludeFromSemantics: true,
                    frameBuilder: (context, image, frame, synchronous) {
                      if (frame == null) return fallback;
                      final duration = MuseMotion.resolve(
                        context,
                        const Duration(milliseconds: 150),
                      );
                      if (synchronous || duration == Duration.zero) return image;
                      return TweenAnimationBuilder<double>(
                        tween: Tween(begin: 0, end: 1),
                        duration: duration,
                        child: image,
                        builder: (context, opacity, child) => Stack(
                          fit: StackFit.expand,
                          children: [
                            if (opacity < 1) fallback,
                            Opacity(opacity: opacity, child: child),
                          ],
                        ),
                      );
                    },
                    errorBuilder: (_, error, stack) => fallback,
                  ),
                ),
        ),
      ),
    );
  }
}

class _AvatarClip extends StatelessWidget {
  final double? radius;
  final Widget child;
  const _AvatarClip({required this.radius, required this.child});

  @override
  Widget build(BuildContext context) => switch (radius) {
        null => ClipOval(child: child),
        final r => ClipRRect(borderRadius: BorderRadius.circular(r), child: child),
      };
}

/// A detail-page backdrop that takes its bounds from the parent.
class MuseCoverBackdrop extends StatelessWidget {
  final File? file;
  final String? fileVersion;
  final Color? tintColor;

  const MuseCoverBackdrop({
    super.key,
    this.file,
    this.fileVersion,
    this.tintColor,
  });

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final source = file;
    return IgnorePointer(
      child: ColoredBox(
        color: palette.canvas,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (dark && source != null)
              _VersionedMedia(
                file: source,
                version: fileVersion,
                fallback: const SizedBox.shrink(),
                builder: (context, provider) => Opacity(
                  opacity: 0.35,
                  child: Image(
                    image: ResizeImage(provider, width: 24),
                    fit: BoxFit.cover,
                    filterQuality: FilterQuality.medium,
                    gaplessPlayback: true,
                    excludeFromSemantics: true,
                    errorBuilder: (_, error, stack) => const SizedBox.shrink(),
                  ),
                ),
              ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    dark
                        ? Colors.transparent
                        : (tintColor ?? palette.dialogue).withValues(alpha: 0.14),
                    palette.canvas,
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
