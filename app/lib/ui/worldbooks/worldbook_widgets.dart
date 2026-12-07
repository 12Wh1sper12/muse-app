import 'package:flutter/material.dart';
import '../../api.dart';
import '../components/muse_form_primitives.dart';
import '../components/muse_status_banner.dart';
import '../theme/muse_tokens.dart';

export '../components/muse_status_banner.dart' show MuseStatusTone;

AppBar worldbookAppBar(
  BuildContext context,
  String title, {
  Widget? leading,
  bool automaticallyImplyLeading = true,
  List<Widget>? actions,
  bool largeTitle = false,
}) {
  final palette = MusePaletteTheme.of(context);
  return AppBar(
    backgroundColor: palette.canvas,
    foregroundColor: palette.ink,
    scrolledUnderElevation: 0,
    surfaceTintColor: Colors.transparent,
    automaticallyImplyLeading: automaticallyImplyLeading,
    leading: leading,
    actions: actions,
    title: Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: (largeTitle ? MuseTypography.sectionTitle : MuseTypography.cardTitle)
          .copyWith(color: palette.ink),
    ),
  );
}

Widget worldbookBody(BuildContext context, {required Widget child}) {
  final palette = MusePaletteTheme.of(context);
  final inset = MuseSpacing.pageHorizontal(MediaQuery.sizeOf(context).width);
  final theme = Theme.of(context);
  return Theme(
    data: theme.copyWith(
      colorScheme: theme.colorScheme.copyWith(
        primary: palette.ink,
        onPrimary: palette.canvas,
        primaryContainer: palette.surfaceHover,
        onPrimaryContainer: palette.ink,
        secondaryContainer: palette.surfaceHover,
        onSecondaryContainer: palette.ink,
        surface: palette.surface,
        onSurface: palette.ink,
        onSurfaceVariant: palette.ink2,
      ),
      visualDensity: VisualDensity.standard,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      splashFactory: NoSplash.splashFactory,
      splashColor: palette.surfaceHover,
      highlightColor: palette.surfaceHover,
      expansionTileTheme: ExpansionTileThemeData(
        shape: const Border(),
        collapsedShape: const Border(),
        textColor: palette.ink,
        collapsedTextColor: palette.ink,
        iconColor: palette.ink2,
        collapsedIconColor: palette.ink2,
        expansionAnimationStyle: AnimationStyle(
          duration: MuseMotion.resolve(context, MuseMotion.state),
        ),
      ),
    ),
    child: SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: inset),
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: MuseSpacing.maxReadingWidth),
            child: child,
          ),
        ),
      ),
    ),
  );
}

Widget worldbookFieldLabel(
  BuildContext context, {
  required String label,
  required Widget child,
}) => museFieldLabel(context, label: label, child: child);

InputDecoration worldbookFieldDecoration(
  BuildContext context, {
  String? hint,
  String? helper,
  Widget? prefixIcon,
  Widget? suffixIcon,
}) => museFieldDecoration(
  context,
  hint: hint,
  helper: helper,
  prefixIcon: prefixIcon,
  suffixIcon: suffixIcon,
);

FormFieldErrorBuilder worldbookFieldError(BuildContext context) =>
    museFieldError(context);

ChipThemeData worldbookChipTheme(BuildContext context) {
  final palette = MusePaletteTheme.of(context);
  return ChipTheme.of(context).copyWith(
    side: BorderSide.none,
    shape: const StadiumBorder(),
    backgroundColor: palette.surface2,
    selectedColor: palette.surfaceHover,
    checkmarkColor: palette.ink,
    labelStyle: MuseTypography.label.copyWith(color: palette.ink),
    padding: const EdgeInsets.all(MuseSpacing.s8),
  );
}

ChipAnimationStyle worldbookChipAnimation(BuildContext context) {
  final duration = MuseMotion.resolve(context, MuseMotion.state);
  final animation = AnimationStyle(duration: duration, reverseDuration: duration);
  return ChipAnimationStyle(
    enableAnimation: animation,
    selectAnimation: animation,
    avatarDrawerAnimation: animation,
    deleteDrawerAnimation: animation,
  );
}

AnimationStyle worldbookDialogAnimation(BuildContext context) =>
    museFormDialogAnimation(context);

ButtonStyle worldbookButtonStyle(
  BuildContext context, {
  bool primary = false,
  bool secondary = false,
  bool destructive = false,
  double height = 44,
}) => museFormButtonStyle(
  context,
  primary: primary,
  secondary: secondary,
  destructive: destructive,
  height: height,
);

ButtonStyle worldbookIconStyle(BuildContext context) =>
    museFormIconButtonStyle(context);

const worldbookIconConstraints = BoxConstraints(minWidth: 44, minHeight: 44);


String worldbookMode(ManagedWorldbookSummary book) => switch (book.loadMode) {
      'auto' => '按需加载',
      'resident' => '常驻加载',
      _ => '加载模式不合法：${book.loadMode}',
    };

String worldbookIssues(ManagedWorldbookSummary book) => [
      if (book.issues.contains(ManagedWorldbookIssue.malformedEntries))
        'entries 无法解析，条目数未知；原始资料已保留。',
      if (book.issues.contains(ManagedWorldbookIssue.invalidLoadMode))
        'loadMode 不合法；不能将它视为按需加载。',
    ].join('\n');

/// Search field kept as its own semantics container.
///
/// A [TextField] inside these worldbook [ListView]s published an accessibility
/// rect hundreds of pixels tall, so a tap at the semantic center hit the
/// buttons under the field. The field stays outside that scrollable, and this
/// container keeps the node on the visible box.
class WorldbookSearchField extends StatelessWidget {
  final Key fieldKey;
  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final String label;
  final Widget? suffixIcon;

  const WorldbookSearchField({
    super.key,
    required this.fieldKey,
    required this.controller,
    required this.onChanged,
    required this.label,
    this.suffixIcon,
  });

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: Semantics(
        label: label,
        child: TextField(
          key: fieldKey,
          controller: controller,
          onChanged: onChanged,
          style: MuseTypography.body.copyWith(color: palette.ink),
          decoration: worldbookFieldDecoration(
            context,
            hint: label,
            prefixIcon: Icon(Icons.search, color: palette.ink2),
            suffixIcon: suffixIcon,
          ),
        ),
      ),
    );
  }
}

class WorldbookNotice extends StatelessWidget {
  final String message;
  final Widget? action;
  final MuseStatusTone tone;

  const WorldbookNotice(
    this.message, {
    super.key,
    this.action,
    this.tone = MuseStatusTone.warn,
  });

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final (colors, icon) = switch (tone) {
      MuseStatusTone.danger => (palette.danger, Icons.error_outline),
      MuseStatusTone.warn => (palette.warn, Icons.warning_amber_rounded),
      MuseStatusTone.ok => (palette.ok, Icons.check_circle_outline),
      MuseStatusTone.accent => (
        MuseSemanticColor(
          fg: palette.ink,
          mark: palette.ink,
          tint: palette.ink.withValues(alpha: 0.10),
        ),
        Icons.info_outline,
      ),
      MuseStatusTone.neutral => (
        MuseSemanticColor(
          fg: palette.ink2,
          mark: palette.ink2,
          tint: palette.ink.withValues(alpha: 0.06),
        ),
        Icons.info_outline,
      ),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: MuseSpacing.s12),
      child: Semantics(
        liveRegion: true,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Color.alphaBlend(colors.tint, palette.surface),
            borderRadius: MuseRadii.fieldBorder,
          ),
          child: Padding(
            padding: const EdgeInsets.all(MuseSpacing.s12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Icon(icon, size: 16, color: colors.mark),
                  const SizedBox(width: MuseSpacing.s8),
                  Expanded(
                    child: Text(message,
                      style: MuseTypography.label.copyWith(color: colors.fg)),
                  ),
                ]),
                if (action != null) action!,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class WorldbookTile extends StatelessWidget {
  final ManagedWorldbookSummary book;
  final VoidCallback? onTap;
  final bool selected;

  const WorldbookTile(
      {super.key, required this.book, this.onTap, this.selected = false});

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: MuseSpacing.s12),
      child: Semantics(
        selected: selected,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: palette.surface,
            borderRadius: MuseRadii.cardBorder,
            border: selected ? Border.all(color: palette.ink, width: 1.5) : null,
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: onTap,
              borderRadius: MuseRadii.cardBorder,
              splashFactory: NoSplash.splashFactory,
              highlightColor: palette.surfaceHover,
              child: SizedBox(
                width: double.infinity,
                child: Padding(
                  padding: const EdgeInsets.all(MuseSpacing.s16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(book.name,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: MuseTypography.cardTitle.copyWith(color: palette.ink)),
                      const SizedBox(height: MuseSpacing.s8),
                      Text(book.description.isEmpty ? '暂无描述' : book.description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: MuseTypography.body.copyWith(color: palette.ink2)),
                      const SizedBox(height: MuseSpacing.s12),
                      Text('${worldbookMode(book)} · '
                          '${book.entryCount == null ? '条目数未知' : '${book.entryCount} 条'}',
                        style: MuseTypography.label.copyWith(color: palette.ink2)),
                      if (book.issues.isNotEmpty) ...[
                        const SizedBox(height: MuseSpacing.s8),
                        WorldbookNotice(worldbookIssues(book), tone: MuseStatusTone.danger),
                      ],
                      const SizedBox(height: MuseSpacing.s8),
                      Text('ID：${book.id}',
                        style: MuseTypography.caption.copyWith(color: palette.ink3)),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

const worldbookCopyExplanation = '副本独立，不会自动与原件同步。'
    '相同原件允许重复复制，不覆盖同名副本，也不会自动修改游戏会话挂载。';

Future<bool> worldbookConfirm(
  BuildContext context, {
  required String title,
  required String message,
  required String confirm,
  Key? confirmKey,
  bool destructive = false,
}) async =>
    await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      animationStyle: worldbookDialogAnimation(context),
      builder: (context) {
        final palette = MusePaletteTheme.of(context);
        return AlertDialog(
          backgroundColor: palette.surface,
          surfaceTintColor: Colors.transparent,
          shape: const RoundedRectangleBorder(borderRadius: MuseRadii.cardBorder),
          scrollable: true,
          title: Text(title, style: MuseTypography.sectionTitle.copyWith(color: palette.ink)),
          content: SelectableText(message, style: MuseTypography.body.copyWith(color: palette.ink2)),
          actions: [
            TextButton(
              style: worldbookButtonStyle(context),
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              key: confirmKey,
              style: worldbookButtonStyle(context, primary: true, destructive: destructive),
              onPressed: () => Navigator.pop(context, true),
              child: Text(confirm),
            ),
          ],
        );
      },
    ) ?? false;
