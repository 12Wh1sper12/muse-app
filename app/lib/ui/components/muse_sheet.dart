import 'package:flutter/material.dart';

import '../theme/muse_tokens.dart';

Future<T?> showMuseBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  String? title,
  String? subtitle,
  Widget? trailing,
  Widget? footer,
  double maxHeightFactor = 0.85,
  bool isDismissible = true,
  bool enableDrag = true,
}) {
  assert(maxHeightFactor > 0 && maxHeightFactor <= 1);
  final duration = MuseMotion.resolve(context, MuseMotion.sheet);
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    // Flutter's native handle can dismiss the sheet even when enableDrag is
    // false. In that mode the handle below is decorative.
    showDragHandle: enableDrag,
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    backgroundColor: MusePaletteTheme.of(context).surface,
    elevation: 0,
    shape: const RoundedRectangleBorder(borderRadius: MuseRadii.sheetTop),
    clipBehavior: Clip.antiAlias,
    sheetAnimationStyle: AnimationStyle(
      duration: duration,
      reverseDuration: duration,
    ),
    builder: (context) {
      final palette = MusePaletteTheme.of(context);
      return PopScope<T>(
        canPop: isDismissible || enableDrag,
        child: Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * maxHeightFactor,
            ),
            child: DefaultTextHeightBehavior(
              textHeightBehavior: museTextHeightBehavior,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!enableDrag) const _StaticDragHandle(),
                  if (title != null || subtitle != null || trailing != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (title != null)
                                  Text(
                                    title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: MuseTypography.sectionTitle
                                        .copyWith(color: palette.ink),
                                  ),
                                if (subtitle != null)
                                  Text(
                                    subtitle,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: MuseTypography.caption
                                        .copyWith(color: palette.ink2),
                                  ),
                              ],
                            ),
                          ),
                          if (trailing != null) ...[
                            const SizedBox(width: MuseSpacing.s8),
                            Flexible(child: trailing),
                          ],
                        ],
                      ),
                    ),
                  Flexible(
                    child: SingleChildScrollView(
                      primary: false,
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Builder(builder: builder),
                    ),
                  ),
                  SafeArea(
                    top: false,
                    child: footer == null
                        ? const SizedBox(height: MuseSpacing.s12)
                        : Padding(
                            padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                            child: MediaQuery.removeViewInsets(
                              context: context,
                              removeBottom: true,
                              child: footer,
                            ),
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _StaticDragHandle extends StatelessWidget {
  const _StaticDragHandle();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).bottomSheetTheme;
    final size = theme.dragHandleSize ?? const Size(36, 4);
    return SizedBox(
      height: kMinInteractiveDimension,
      child: Center(
        child: SizedBox.fromSize(
          size: size,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: theme.dragHandleColor ?? MusePaletteTheme.of(context).ink3,
              borderRadius: MuseRadii.pillBorder,
            ),
          ),
        ),
      ),
    );
  }
}
