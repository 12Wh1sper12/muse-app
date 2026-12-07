import 'dart:io';
import 'package:flutter/material.dart';

import '../../api.dart';
import '../components/muse_media.dart';
import '../muse_theme.dart' show museMuted;
import '../theme/muse_tokens.dart';

const libraryMuted = museMuted;

const novelSpeakerStrategies = {
  'manual': '手动选择发言角色',
  'all': '全员依次发言',
  'round_robin': '轮流发言',
  'natural': '自然选择发言',
};

String normalizeSpeakerStrategy(String? raw) =>
    raw != null && novelSpeakerStrategies.containsKey(raw) ? raw : 'manual';

List<DropdownMenuItem<String>> novelSpeakerStrategyItems() => [
      for (final entry in novelSpeakerStrategies.entries)
        DropdownMenuItem(value: entry.key, child: Text(entry.value)),
    ];

InputDecoration librarySearchDecoration(
  BuildContext context, {
  required String hintText,
  Widget? suffixIcon,
}) {
  final palette = MusePaletteTheme.of(context);
  const border = OutlineInputBorder(
    borderRadius: MuseRadii.fieldBorder,
    borderSide: BorderSide.none,
  );
  return InputDecoration(
    filled: true,
    fillColor: palette.surface2,
    constraints: const BoxConstraints(minHeight: 44),
    isDense: true,
    contentPadding: const EdgeInsets.symmetric(
      horizontal: MuseSpacing.s12,
      vertical: MuseSpacing.s8,
    ),
    border: border,
    enabledBorder: border,
    disabledBorder: border,
    focusedBorder: border,
    hintText: hintText,
    hintStyle: MuseTypography.label.copyWith(color: palette.ink2),
    prefixIcon: Icon(Icons.search, size: 19, color: palette.ink2),
    suffixIcon: suffixIcon,
  );
}

class LibraryMessage extends StatelessWidget {
  final IconData icon;
  final String title, message;
  final Widget? action;

  const LibraryMessage({
    super.key,
    this.icon = Icons.menu_book_outlined,
    required this.title,
    required this.message,
    this.action,
  });

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    return Padding(
      padding: EdgeInsets.symmetric(
        vertical: MuseSpacing.s40,
        horizontal: MuseSpacing.pageHorizontal(MediaQuery.sizeOf(context).width),
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        SizedBox.square(
          dimension: 56,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: palette.surface,
              borderRadius: MuseRadii.cardBorder,
            ),
            child: Icon(icon, size: 24, color: palette.ink2),
          ),
        ),
        const SizedBox(height: MuseSpacing.s16),
        Text(
          title,
          textAlign: TextAlign.center,
          style: MuseTypography.cardTitle.copyWith(color: palette.ink),
        ),
        if (message.isNotEmpty) ...[
          const SizedBox(height: MuseSpacing.s8),
          Text(
            message,
            textAlign: TextAlign.center,
            style: MuseTypography.body.copyWith(color: palette.ink2),
          ),
        ],
        if (action != null) ...[const SizedBox(height: MuseSpacing.s20), action!],
      ]),
    );
  }
}

class LibrarySection extends StatelessWidget {
  final String title;
  final String? detail;
  final Widget? action;

  const LibrarySection(this.title, {super.key, this.detail, this.action});

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: MuseSpacing.s20, bottom: MuseSpacing.s8),
      child: Row(children: [
        Expanded(
          child: Text.rich(
            TextSpan(
              text: title,
              children: [
                if (detail != null)
                  TextSpan(
                    text: '  $detail',
                    style: MuseTypography.caption.copyWith(color: palette.ink3),
                  ),
              ],
            ),
            style: MuseTypography.label.copyWith(color: palette.ink2),
          ),
        ),
        if (action != null) action!,
      ]),
    );
  }
}

/// Typographic cover for works without a custom image.
class MinimalistBookCoverArt extends StatelessWidget {
  final String seed;
  final String? title, subtitle, activity;
  final bool compact;

  const MinimalistBookCoverArt({
    super.key,
    required this.seed,
    this.title,
    this.subtitle,
    this.activity,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) => MuseBookCover(
        novelId: seed,
        title: title ?? seed,
        subtitle: subtitle ?? activity,
        compact: compact,
      );
}

typedef ResolvedNovelCover = (File?, String?);

Future<ResolvedNovelCover> resolveNovelCover(ApiClient api, String? path) async {
  final file = await api.novelCoverFile(path);
  return (file, file == null ? null : await MuseMediaRevisions.resolveVersionTag(file));
}

/// Book cover with a real image when available.
class NovelCover extends StatefulWidget {
  final ApiClient api;
  final String title;
  final String? path, novelId, subtitle, heroTag, preResolvedVersion;
  final double width, height;
  final int? cacheWidth;
  final int mediaVersion;
  final File? preResolvedFile;

  const NovelCover({
    super.key,
    required this.api,
    required this.title,
    this.path,
    this.width = 78,
    this.height = 104,
    this.novelId,
    this.subtitle,
    this.heroTag,
    this.cacheWidth,
    this.mediaVersion = 0,
    this.preResolvedFile,
    this.preResolvedVersion,
  });

  @override
  State<NovelCover> createState() => _NovelCoverState();
}

class _NovelCoverState extends State<NovelCover> {
  late Future<ResolvedNovelCover>? _cover = _resolve();

  Future<ResolvedNovelCover>? _resolve() => widget.preResolvedFile != null ||
          widget.preResolvedVersion == 'missing' ||
          (widget.path?.isEmpty ?? true)
      ? null
      : resolveNovelCover(widget.api, widget.path);

  @override
  void didUpdateWidget(covariant NovelCover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.api != widget.api ||
        oldWidget.path != widget.path ||
        oldWidget.mediaVersion != widget.mediaVersion ||
        oldWidget.preResolvedFile != widget.preResolvedFile ||
        oldWidget.preResolvedVersion != widget.preResolvedVersion) {
      _cover = _resolve();
    }
  }

  Widget _buildCover(File? file, String? version) => MuseBookCover(
        novelId: widget.novelId ?? widget.title,
        title: widget.title,
        subtitle: widget.subtitle,
        file: file,
        fileVersion: version,
        heroTag: widget.heroTag,
        cacheWidth: widget.cacheWidth,
      );

  @override
  Widget build(BuildContext context) => SizedBox(
        width: widget.width,
        height: widget.height,
        child: _cover == null
            ? _buildCover(widget.preResolvedFile, widget.preResolvedVersion)
            : FutureBuilder<ResolvedNovelCover>(
                key: ValueKey((widget.api, widget.path)),
                future: _cover,
                builder: (context, snapshot) {
                  final (file, version) = snapshot.data ?? (null, null);
                  return _buildCover(file, version);
                },
              ),
      );
}
