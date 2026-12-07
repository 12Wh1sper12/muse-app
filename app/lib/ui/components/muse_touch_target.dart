import 'package:flutter/material.dart';

import '../theme/muse_tokens.dart';

/// Places the callback on the full target around a compact visual.
class MuseTouchTarget extends StatelessWidget {
  final Widget child;
  final VoidCallback? onTap;
  final String? semanticLabel;
  final String? tooltip;

  const MuseTouchTarget({
    super.key,
    required this.child,
    required this.onTap,
    this.semanticLabel,
    this.tooltip,
  });

  @override
  Widget build(BuildContext context) {
    final target = Semantics(
      button: true,
      enabled: onTap != null,
      label: semanticLabel,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: MuseRadii.pillBorder,
          splashFactory: MediaQuery.disableAnimationsOf(context)
              ? NoSplash.splashFactory
              : null,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minWidth: MuseSpacing.minTouchTarget,
              minHeight: MuseSpacing.minTouchTarget,
            ),
            child: Center(widthFactor: 1, heightFactor: 1, child: child),
          ),
        ),
      ),
    );
    return tooltip == null
        ? target
        : Tooltip(
            message: tooltip!,
            excludeFromSemantics: semanticLabel != null,
            child: target,
          );
  }
}

class MuseSurfaceBox extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final Color? color;

  const MuseSurfaceBox({
    super.key,
    required this.child,
    this.padding = EdgeInsets.zero,
    this.radius = MuseRadii.card,
    this.color,
  });

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: MusePaletteTheme.of(context).cardDecoration(
          radius: radius,
          color: color,
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: Padding(padding: padding, child: child),
        ),
      );
}
