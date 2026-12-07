import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../theme/muse_tokens.dart';
import 'muse_touch_target.dart';

Widget museFieldLabel(
  BuildContext context, {
  required String label,
  required Widget child,
}) {
  final palette = MusePaletteTheme.of(context);
  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ExcludeSemantics(
        child: Text(label, style: MuseTypography.label.copyWith(color: palette.ink2)),
      ),
      const SizedBox(height: MuseSpacing.s8),
      Semantics(label: label, child: child),
    ],
  );
}

InputDecoration museFieldDecoration(
  BuildContext context, {
  String? hint,
  String? helper,
  Widget? prefixIcon,
  Widget? suffixIcon,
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
    contentPadding: const EdgeInsets.symmetric(
      horizontal: MuseSpacing.s16,
      vertical: MuseSpacing.s12,
    ),
    filled: true,
    fillColor: palette.surface2,
    hintText: hint,
    hintStyle: MuseTypography.body.copyWith(color: palette.mutedOnSurface2),
    helperText: helper,
    helperMaxLines: 4,
    helperStyle: MuseTypography.caption.copyWith(color: palette.ink3),
    errorStyle: MuseTypography.caption.copyWith(color: palette.danger.fg),
    prefixIcon: prefixIcon,
    suffixIcon: suffixIcon,
    border: border,
    enabledBorder: border,
    disabledBorder: border,
    focusedBorder: border.copyWith(
      borderSide: BorderSide(color: palette.ink2, width: 1.5),
    ),
    errorBorder: error,
    focusedErrorBorder: error,
  );
}

FormFieldErrorBuilder museFieldError(BuildContext context) {
  final palette = MusePaletteTheme.of(context);
  return (_, message) => Semantics(
    liveRegion: true,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: Color.alphaBlend(palette.danger.tint, palette.surface),
        borderRadius: MuseRadii.fieldBorder,
      ),
      child: Padding(
        padding: const EdgeInsets.all(MuseSpacing.s8),
        child: Row(
          children: [
            Icon(Icons.error_outline, color: palette.danger.mark, size: 16),
            const SizedBox(width: MuseSpacing.s4),
            Expanded(
              child: Text(message,
                style: MuseTypography.caption.copyWith(color: palette.danger.fg)),
            ),
          ],
        ),
      ),
    ),
  );
}

AnimationStyle museFormDialogAnimation(BuildContext context) {
  final duration = MuseMotion.resolve(context, MuseMotion.enter);
  return AnimationStyle(duration: duration, reverseDuration: duration);
}

ButtonStyle museFormButtonStyle(
  BuildContext context, {
  bool primary = false,
  bool secondary = false,
  bool destructive = false,
  double height = 44,
}) {
  final palette = MusePaletteTheme.of(context);
  final background = primary
      ? (destructive ? palette.danger.mark : palette.ink)
      : (secondary ? palette.surface2 : null);
  final foreground = primary
      ? (destructive && Theme.of(context).brightness == Brightness.light
          ? palette.surface
          : palette.canvas)
      : (destructive ? palette.danger.fg : palette.ink);
  return TextButton.styleFrom(
    minimumSize: Size(44, height),
    backgroundColor: background,
    foregroundColor: foreground,
    disabledForegroundColor: palette.ink2,
    disabledBackgroundColor: background == null ? null : palette.surface2,
    padding: const EdgeInsets.symmetric(
      horizontal: MuseSpacing.s12,
      vertical: MuseSpacing.s8,
    ),
    side: BorderSide.none,
    textStyle: MuseTypography.label,
    visualDensity: VisualDensity.standard,
    tapTargetSize: MaterialTapTargetSize.padded,
    animationDuration: MuseMotion.resolve(context, MuseMotion.state),
    splashFactory: NoSplash.splashFactory,
  );
}

ButtonStyle museFormIconButtonStyle(BuildContext context) => IconButton.styleFrom(
      minimumSize: const Size.square(MuseSpacing.minTouchTarget),
      visualDensity: VisualDensity.standard,
      animationDuration: MuseMotion.resolve(context, MuseMotion.state),
      splashFactory: NoSplash.splashFactory,
    );

class MuseLabeledField extends StatelessWidget {
  final String label;
  final String? hintText;
  final String? helperText;
  final String? errorText;
  final TextEditingController? controller;
  final FocusNode? focusNode;
  final TextInputType? keyboardType;
  final ValueChanged<String>? onChanged;
  final bool enabled;
  final bool readOnly;
  final int maxLines;

  const MuseLabeledField({
    super.key,
    required this.label,
    this.hintText,
    this.helperText,
    this.errorText,
    this.controller,
    this.focusNode,
    this.keyboardType,
    this.onChanged,
    this.enabled = true,
    this.readOnly = false,
    this.maxLines = 1,
  });

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final hasError = errorText != null;
    const border = OutlineInputBorder(
      borderRadius: MuseRadii.fieldBorder,
      borderSide: BorderSide.none,
    );
    final errorBorder = border.copyWith(
      borderSide: BorderSide(color: palette.danger.mark, width: 1.5),
    );
    final focusRingColor = Theme.of(context).brightness == Brightness.dark
        ? palette.dialogue.withValues(alpha: 0.70)
        : palette.ink;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExcludeSemantics(
          child: Text(
            label,
            style: MuseTypography.label.copyWith(color: palette.ink2),
          ),
        ),
        const SizedBox(height: MuseSpacing.s8),
        Semantics(
          label: label,
          child: TextField(
            controller: controller,
            focusNode: focusNode,
            keyboardType: keyboardType,
            onChanged: onChanged,
            enabled: enabled,
            readOnly: readOnly,
            maxLines: maxLines,
            style: MuseTypography.body.copyWith(color: palette.ink),
            decoration: InputDecoration(
              constraints: const BoxConstraints(minHeight: 52),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: MuseSpacing.s16,
                vertical: MuseSpacing.s12,
              ),
              filled: true,
              fillColor: palette.surface2,
              hintText: hintText,
              hintStyle: MuseTypography.body.copyWith(
                color: palette.mutedOnSurface2,
              ),
              border: border,
              enabledBorder: hasError ? errorBorder : border,
              disabledBorder: hasError ? errorBorder : border,
              focusedBorder: hasError
                  ? errorBorder
                  : border.copyWith(
                      borderSide: BorderSide(color: focusRingColor, width: 1.5),
                    ),
            ),
          ),
        ),
        if (hasError) ...[
          const SizedBox(height: MuseSpacing.s4),
          Semantics(
            liveRegion: true,
            child: Row(
              children: [
                Icon(Icons.error_outline, size: 16, color: palette.danger.mark),
                const SizedBox(width: MuseSpacing.s4),
                Expanded(
                  child: Text(
                    errorText!,
                    style: MuseTypography.caption.copyWith(
                      color: palette.danger.fg,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ] else if (helperText != null) ...[
          const SizedBox(height: MuseSpacing.s4),
          Text(
            helperText!,
            style: MuseTypography.caption.copyWith(color: palette.ink3),
          ),
        ],
      ],
    );
  }
}

class MuseSectionGroup extends StatelessWidget {
  final String? title;
  final List<Widget> children;
  final bool showDividers;
  final double dividerIndent;

  const MuseSectionGroup({
    super.key,
    this.title,
    required this.children,
    this.showDividers = true,
    this.dividerIndent = MuseSpacing.s16,
  });

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title != null) ...[
          Text(
            title!,
            style: MuseTypography.label.copyWith(color: palette.ink2),
          ),
          const SizedBox(height: MuseSpacing.s8),
        ],
        MuseSurfaceBox(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var index = 0; index < children.length; index++) ...[
                if (showDividers && index > 0)
                  Divider(
                    color: palette.hairline,
                    indent: dividerIndent,
                    endIndent: dividerIndent,
                    height: 1,
                    thickness: 0.5,
                  ),
                children[index],
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class MuseListTileRow extends StatelessWidget {
  final String title;
  final String? subtitle;
  final String? trailingValue;
  final Widget? leading;
  final bool showChevron;
  final VoidCallback? onTap;

  const MuseListTileRow({
    super.key,
    required this.title,
    this.subtitle,
    this.trailingValue,
    this.leading,
    this.showChevron = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        splashFactory: NoSplash.splashFactory,
        highlightColor: palette.surfaceHover,
        borderRadius: MuseRadii.cardBorder,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minWidth: MuseSpacing.minTouchTarget,
            minHeight: subtitle == null ? 56 : 72,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: MuseSpacing.s16,
              vertical: MuseSpacing.s12,
            ),
            child: Row(
              children: [
                if (leading != null) ...[
                  leading!,
                  const SizedBox(width: MuseSpacing.s12),
                ],
                Expanded(
                  flex: 2,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MuseTypography.body.copyWith(color: palette.ink),
                      ),
                      if (subtitle != null)
                        Text(
                          subtitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MuseTypography.caption.copyWith(
                            color: palette.ink2,
                          ),
                        ),
                    ],
                  ),
                ),
                if (trailingValue != null) ...[
                  const SizedBox(width: MuseSpacing.s8),
                  Flexible(
                    child: Text(
                      trailingValue!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MuseTypography.label.copyWith(color: palette.ink2),
                    ),
                  ),
                ],
                if (showChevron)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(
                      start: MuseSpacing.s4,
                    ),
                    child: Icon(
                      Icons.chevron_right,
                      size: 16,
                      color: palette.ink3,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Place at the bottom of a scaffold or outside the form's scrollable body.
class MuseBottomActionBar extends StatelessWidget {
  final String primaryLabel;
  final VoidCallback? onPrimary;
  final String? secondaryLabel;
  final VoidCallback? onSecondary;

  const MuseBottomActionBar({
    super.key,
    required this.primaryLabel,
    required this.onPrimary,
    this.secondaryLabel,
    this.onSecondary,
  }) : assert(onSecondary == null || secondaryLabel != null);

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final duration = MuseMotion.resolve(context, MuseMotion.state);
    const minimumSize = Size(MuseSpacing.minTouchTarget, 48);
    final splashFactory =
        duration == Duration.zero ? NoSplash.splashFactory : null;
    return AnimatedPadding(
      duration: duration,
      curve: MuseMotion.emphasizedDecelerate,
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ColoredBox(
        color: palette.surface,
        child: SafeArea(
          top: false,
          minimum: const EdgeInsets.symmetric(
            horizontal: MuseSpacing.s16,
            vertical: MuseSpacing.s8,
          ),
          child: Row(
            children: [
              if (secondaryLabel != null) ...[
                Expanded(
                  child: TextButton(
                    onPressed: onSecondary,
                    style: TextButton.styleFrom(
                      minimumSize: minimumSize,
                      foregroundColor: palette.ink2,
                      visualDensity: VisualDensity.standard,
                      animationDuration: duration,
                      splashFactory: splashFactory,
                      textStyle: MuseTypography.label,
                    ),
                    child: Text(
                      secondaryLabel!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
                const SizedBox(width: MuseSpacing.s8),
              ],
              Expanded(
                child: FilledButton(
                  onPressed: onPrimary,
                  style: FilledButton.styleFrom(
                    minimumSize: minimumSize,
                    backgroundColor: palette.ink,
                    foregroundColor: palette.canvas,
                    visualDensity: VisualDensity.standard,
                    animationDuration: duration,
                    splashFactory: splashFactory,
                    textStyle: MuseTypography.label,
                  ),
                  child: Text(
                    primaryLabel,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class MuseSegmentedPill<T> extends StatefulWidget {
  final Map<T, String> segments;
  final Map<T, Key>? segmentKeys;
  final T value;
  final ValueChanged<T> onChanged;

  const MuseSegmentedPill({
    super.key,
    required this.segments,
    this.segmentKeys,
    required this.value,
    required this.onChanged,
  });

  @override
  State<MuseSegmentedPill<T>> createState() => _MuseSegmentedPillState<T>();
}

class _MuseSegmentedPillState<T> extends State<MuseSegmentedPill<T>> {
  double? _dragIndex;

  void _select(T value) {
    if (value != widget.value) widget.onChanged(value);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.segments.isEmpty) return const SizedBox.shrink();
    final palette = MusePaletteTheme.of(context);
    final values = widget.segments.keys.toList(growable: false);
    final selected = values.indexOf(widget.value);
    final direction = Directionality.of(context);
    final directionSign = direction == TextDirection.ltr ? 1 : -1;
    final duration = MuseMotion.resolve(context, MuseMotion.state);
    const inset = MuseSpacing.s4;
    return LayoutBuilder(
      builder: (context, constraints) {
        final availableWidth = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        final minTrackWidth = values.length * MuseSpacing.minTouchTarget;
        final needsScroll = availableWidth < minTrackWidth + inset * 2;
        final trackWidth =
            needsScroll ? minTrackWidth : availableWidth - inset * 2;
        final segmentWidth = trackWidth / values.length;
        final segmentInset = segmentWidth < 96 ? MuseSpacing.s4 : MuseSpacing.s8;
        final canDrag = !needsScroll && selected >= 0 && values.length > 1;
        final dragIndex = canDrag ? _dragIndex : null;
        final thumbIndex = (dragIndex ?? selected.toDouble())
            .clamp(0.0, values.length - 1.0)
            .toDouble();

        final dark = Theme.of(context).brightness == Brightness.dark;
        final trackColor = dark ? palette.surface : palette.surface2;
        final thumbColor = dark ? palette.surface2 : palette.surface;
        final track = DecoratedBox(
          decoration: BoxDecoration(
            color: trackColor,
            borderRadius: MuseRadii.pillBorder,
          ),
          child: Padding(
            padding: const EdgeInsets.all(inset),
            child: SizedBox(
              width: trackWidth,
              child: Stack(
                alignment: AlignmentDirectional.centerStart,
                children: [
                  if (selected >= 0)
                    AnimatedPositionedDirectional(
                      key: const ValueKey('segmented-thumb'),
                      duration: dragIndex == null ? duration : Duration.zero,
                      curve: _segmentedSettle,
                      start: thumbIndex * segmentWidth,
                      width: segmentWidth,
                      top: 0,
                      bottom: 0,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: thumbColor,
                          borderRadius: MuseRadii.pillBorder,
                        ),
                      ),
                    ),
                  Row(
                    children: [
                      for (final value in values)
                        Expanded(
                          child: Semantics(
                            selected: value == widget.value,
                            child: Tooltip(
                              message: widget.segments[value]!,
                              excludeFromSemantics: true,
                              child: TextButton(
                                key: widget.segmentKeys?[value],
                                onPressed: () => _select(value),
                                style: TextButton.styleFrom(
                                  foregroundColor: value == widget.value
                                      ? palette.ink
                                      : palette.mutedOnSurface2,
                                  padding: EdgeInsets.symmetric(
                                    horizontal: segmentInset,
                                  ),
                                  minimumSize: const Size.square(
                                    MuseSpacing.minTouchTarget,
                                  ),
                                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                  visualDensity: VisualDensity.standard,
                                  shape: const StadiumBorder(),
                                  animationDuration: duration,
                                  splashFactory: duration == Duration.zero
                                      ? NoSplash.splashFactory
                                      : null,
                                  textStyle: MuseTypography.label,
                                ),
                                child: Text(
                                  widget.segments[value]!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
        if (needsScroll) {
          return SingleChildScrollView(
            primary: false,
            scrollDirection: Axis.horizontal,
            child: track,
          );
        }
        if (!canDrag) return track;
        return GestureDetector(
          excludeFromSemantics: true,
          onHorizontalDragStart: (_) =>
              setState(() => _dragIndex = selected.toDouble()),
          onHorizontalDragUpdate: (details) => setState(() {
            final offset = details.delta.dx * directionSign / segmentWidth;
            _dragIndex = ((_dragIndex ?? selected) + offset)
                .clamp(0.0, values.length - 1.0)
                .toDouble();
          }),
          onHorizontalDragEnd: (_) {
            final index =
                _dragIndex?.round().clamp(0, values.length - 1).toInt();
            setState(() => _dragIndex = null);
            if (index != null) _select(values[index]);
          },
          onHorizontalDragCancel: () => setState(() => _dragIndex = null),
          child: track,
        );
      },
    );
  }
}

final Curve _segmentedSettle = _SegmentedSettle();

class _SegmentedSettle extends Curve {
  final _simulation = SpringSimulation(MuseMotion.segmentedSpring, 0, 1, 0);

  @override
  double transformInternal(double t) => _simulation
      .x(t * MuseMotion.sheet.inMilliseconds / 1000)
      .clamp(0.0, 1.0)
      .toDouble();
}
