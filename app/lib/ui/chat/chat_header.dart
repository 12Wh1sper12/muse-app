import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../../application/chat_workspace.dart';
import '../components/muse_components.dart';
import '../theme/muse_tokens.dart';
import 'chat_design.dart';
import 'chat_tail_follow.dart';
import 'workspace_selector.dart';

class ChatAppBar extends StatelessWidget implements PreferredSizeWidget {
  const ChatAppBar({
    super.key,
    required this.workspace,
    required this.textScale,
    required this.onBack,
    required this.onStoryLines,
    required this.onMenu,
    this.activeModelRoute = const ChatActiveModelRoute.empty(),
    this.activeModelRouteListenable,
  });

  final ChatWorkspace workspace;
  final TextScaler textScale;
  final VoidCallback onBack, onStoryLines, onMenu;
  final ChatActiveModelRoute activeModelRoute;
  final ValueListenable<ChatActiveModelRoute>? activeModelRouteListenable;

  @override
  Size get preferredSize => Size.fromHeight(
        ((textScale.scale(15) + textScale.scale(12)) * 1.15 + 8)
            .clamp(52.0, double.infinity)
            .toDouble(),
      );

  Widget _routeSlot(Widget Function(ChatActiveModelRoute route) builder) {
    final listenable = activeModelRouteListenable;
    if (listenable == null) return builder(activeModelRoute);
    return ValueListenableBuilder<ChatActiveModelRoute>(
      valueListenable: listenable,
      builder: (context, route, _) => builder(route),
    );
  }

  @override
  Widget build(BuildContext context) {
    final w = workspace;
    final labels = ChatLabels.of(w);
    final palette = MusePaletteTheme.of(context);
    return AppBar(
      toolbarHeight: preferredSize.height,
      backgroundColor: palette.canvas,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      elevation: 0,
      leadingWidth: 48,
      titleSpacing: 4,
      leading: BackButton(onPressed: onBack),
      title: WorkspaceSelector(
        workspace: w,
        select: (w) => (
          w.isPreview,
          w.title,
          w.chat?.state.storyLineName,
          w.canSwitchStoryLine,
        ),
        builder: (context, _) {
          final title = w.title.trim();
          final state = w.chat?.state;
          final display =
              title.isEmpty || title == '未命名对话' || title == '新对话'
                  ? state?.names.values.firstOrNull ?? labels.title
                  : title;
          final heading = Text(
            display,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: MuseTypography.style(15, 1.3, FontWeight.w500).copyWith(
              color: palette.ink,
            ),
          );
          if (state == null || w.isPreview) {
            return _routeSlot(
              (route) => Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  heading,
                  if (route.showInHeader) _HeaderRouteTag(route: route),
                ],
              ),
            );
          }
          return InkWell(
            key: const Key('chat-story-line-trigger'),
            onTap: w.canSwitchStoryLine ? onStoryLines : null,
            borderRadius: MuseRadii.fieldBorder,
            splashFactory: NoSplash.splashFactory,
            highlightColor: palette.surfaceHover,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 4),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    heading,
                    _routeSlot(
                      (route) => Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              state.storyLineName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: MuseTypography.caption
                                  .copyWith(color: palette.ink2),
                            ),
                          ),
                          Icon(Icons.expand_more,
                              size: 16, color: palette.ink3),
                          if (route.showInHeader) ...[
                            const SizedBox(width: 6),
                            Flexible(child: _HeaderRouteTag(route: route)),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
      actions: [
        IconButton(
          key: const Key('chat-top-config'),
          tooltip: '对话菜单',
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          onPressed: onMenu,
          icon: const Icon(Icons.more_horiz),
        ),
      ],
    );
  }
}

class _HeaderRouteTag extends StatelessWidget {
  const _HeaderRouteTag({required this.route})
      : super(key: const Key('chat-header-route'));

  final ChatActiveModelRoute route;

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final abnormal = route.kind == ChatModelRouteKind.abnormal;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: abnormal ? palette.warn.mark : palette.dialogue,
            shape: BoxShape.circle,
          ),
          child: const SizedBox.square(dimension: 6),
        ),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            route.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: MuseTypography.caption.copyWith(
              color: abnormal ? palette.warn.fg : palette.ink2,
            ),
          ),
        ),
      ],
    );
  }
}

class ChatSceneBookmarkBar extends StatelessWidget {
  const ChatSceneBookmarkBar({super.key, required this.scene});

  final String scene;

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final horizontal = MuseSpacing.pageHorizontal(MediaQuery.sizeOf(context).width);
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: horizontal, vertical: 6),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: palette.surface,
          borderRadius: MuseRadii.fieldBorder,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Icon(Icons.bookmark_border, size: 16, color: palette.ink3),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  scene,
                  key: const Key('chat-scene-bookmark'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: MuseTypography.caption.copyWith(color: palette.ink2),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ChatJumpLatestOverlay extends StatelessWidget {
  const ChatJumpLatestOverlay({
    super.key,
    required this.workspace,
    required this.tailFollow,
    required this.canvas,
  });

  final ChatWorkspace workspace;
  final ChatTailFollow tailFollow;
  final Color canvas;

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: 16,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [canvas.withValues(alpha: 0), canvas],
                ),
              ),
            ),
          ),
        ),
        AnimatedBuilder(
          animation: tailFollow,
          builder: (context, _) {
            if (workspace.isPreview || tailFollow.aligned) {
              return const SizedBox.shrink();
            }
            return Positioned(
              right: 14,
              bottom: 10,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (tailFollow.failed)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: MuseSurfaceBox(
                        radius: MuseRadii.field,
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        child: Text(
                          '末尾尚未确认',
                          key: const Key('chat-tail-unconfirmed'),
                          style: MuseTypography.caption.copyWith(color: palette.ink2),
                        ),
                      ),
                    ),
                  MuseSurfaceBox(
                    radius: MuseRadii.pill,
                    child: Material(
                      type: MaterialType.transparency,
                      child: IconButton(
                        key: const Key('chat-jump-latest'),
                        tooltip: '回到最新 ↓',
                        constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                        padding: EdgeInsets.zero,
                        onPressed: () => tailFollow.request(explicit: true),
                        icon: Icon(Icons.keyboard_arrow_down, size: 20, color: palette.ink),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}
