import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../theme/muse_shell_tokens.dart';

/// One destination of [MuseTabBar]. Each tab brings its own palette, so the
/// bar takes on the accent of the mode that is showing.
class MuseTabItem {
  final IconData icon, activeIcon;
  final String label;
  final MuseShellPalette palette;
  final Key? key;

  const MuseTabItem({
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.palette,
    this.key,
  });
}

/// Bottom navigation for the home shell: a blurred glass strip, icon over
/// label, and a short accent rule above the active tab that slides between
/// tabs. Text-led rather than pill-shaped.
class MuseTabBar extends StatelessWidget {
  final List<MuseTabItem> items;
  final int index;
  final ValueChanged<int> onSelected;

  const MuseTabBar({
    super.key,
    required this.items,
    required this.index,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final palette = items[index].palette;
    final duration = MuseShellMotion.resolve(context, MuseShellMotion.state);
    final bottom = MediaQuery.paddingOf(context).bottom;
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(
            sigmaX: palette.glassBlur, sigmaY: palette.glassBlur),
        child: AnimatedContainer(
          duration: duration,
          curve: MuseShellMotion.ease,
          decoration: BoxDecoration(
            color: palette.glass,
            border: Border(top: BorderSide(color: palette.hairline)),
          ),
          padding: EdgeInsets.only(bottom: bottom),
          child: SizedBox(
            height: 58,
            child: LayoutBuilder(builder: (context, constraints) {
              final slot = constraints.maxWidth / items.length;
              const rule = 18.0;
              return Stack(children: [
                AnimatedPositioned(
                  duration: duration,
                  curve: MuseShellMotion.ease,
                  top: 0,
                  left: slot * index + (slot - rule) / 2,
                  width: rule,
                  height: 2,
                  child: AnimatedContainer(
                    duration: duration,
                    color: palette.accent,
                  ),
                ),
                Row(children: [
                  for (final (i, item) in items.indexed)
                    Expanded(
                      child: _Tab(
                        item: item,
                        selected: i == index,
                        accent: palette.accent,
                        idle: palette.ink3,
                        onTap: () => onSelected(i),
                      ),
                    ),
                ]),
              ]);
            }),
          ),
        ),
      ),
    );
  }
}

class _Tab extends StatelessWidget {
  final MuseTabItem item;
  final bool selected;
  final Color accent, idle;
  final VoidCallback onTap;

  const _Tab({
    required this.item,
    required this.selected,
    required this.accent,
    required this.idle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final duration = MuseShellMotion.resolve(context, MuseShellMotion.quick);
    final color = selected ? accent : idle;
    return Semantics(
      key: item.key,
      button: true,
      selected: selected,
      label: item.label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            TweenAnimationBuilder<Color?>(
              duration: duration,
              tween: ColorTween(end: color),
              builder: (context, value, _) => Icon(
                selected ? item.activeIcon : item.icon,
                size: 22,
                color: value,
              ),
            ),
            const SizedBox(height: 3),
            AnimatedDefaultTextStyle(
              duration: duration,
              style: MuseShellType.caption.copyWith(
                color: color,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                letterSpacing: 0.6,
              ),
              child: Text(item.label),
            ),
          ],
        ),
      ),
    );
  }
}
