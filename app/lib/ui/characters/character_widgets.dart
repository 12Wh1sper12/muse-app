import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../api.dart';
import '../components/muse_components.dart';
import '../theme/muse_tokens.dart';

/// A circular character portrait with an optional image picker.
class CharacterAvatar extends StatefulWidget {
  final ApiClient api;
  final String name;
  final String? cardId, path;
  final double size;
  final int maxDimension, mediaVersion;
  final VoidCallback? onTap;
  final bool showEmptyIcon;

  const CharacterAvatar({
    super.key,
    required this.api,
    required this.name,
    this.cardId,
    this.path,
    this.size = 56,
    this.maxDimension = 512,
    this.onTap,
    this.showEmptyIcon = false,
    this.mediaVersion = 0,
  });

  @override
  State<CharacterAvatar> createState() => _CharacterAvatarState();
}

class _CharacterAvatarState extends State<CharacterAvatar> {
  late Future<(File?, String?)>? _image = _resolve();

  Future<(File?, String?)>? _resolve() =>
      (widget.path?.isEmpty ?? true) ? null : _resolveFromApi();

  Future<(File?, String?)> _resolveFromApi() async {
    final file = await widget.api.cardAvatarFile(widget.path);
    final version = file == null
        ? null
        : await MuseMediaRevisions.resolveVersionTag(file);
    return (file, version);
  }

  @override
  void didUpdateWidget(covariant CharacterAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.api != oldWidget.api ||
        widget.path != oldWidget.path ||
        widget.mediaVersion != oldWidget.mediaVersion) {
      _image = _resolve();
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final onTap = widget.onTap;
    final portrait = FutureBuilder<(File?, String?)>(
      key: ValueKey((widget.api, widget.path)),
      future: _image,
      builder: (context, snapshot) {
        final (file, version) = snapshot.data ?? (null, null);
        return MuseCharacterAvatar(
          cardId: widget.cardId ?? widget.name,
          name: widget.name,
          file: file,
          fileVersion: version,
          size: widget.size,
          maxCacheWidth: math.max(1, widget.maxDimension),
        );
      },
    );
    if (onTap == null) return ExcludeSemantics(child: portrait);

    final avatar = Stack(
      children: [
        portrait,
        if (widget.showEmptyIcon)
          PositionedDirectional(
            end: 0,
            bottom: 0,
            child: IgnorePointer(
              child: SizedBox.square(
                dimension: 24,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: palette.surface2,
                    border: Border.all(color: palette.canvas, width: 1.5),
                  ),
                  child: Icon(
                    Icons.photo_camera_outlined,
                    size: 13,
                    color: palette.ink2,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
    return Theme(
      data: Theme.of(context).copyWith(
        highlightColor: palette.surfaceHover,
        splashColor: Colors.transparent,
        splashFactory: NoSplash.splashFactory,
      ),
      child: MuseTouchTarget(
        semanticLabel: '选择或更换角色立绘',
        onTap: onTap,
        child: ExcludeSemantics(child: avatar),
      ),
    );
  }
}
