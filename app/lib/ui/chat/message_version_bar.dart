import 'package:flutter/material.dart';

import '../../application/chat_session.dart';
import '../../models.dart';
import '../narrative/narrative_style.dart';

/// Message-level controls; every capability comes from the controller snapshot.
class MessageVersionBar extends StatelessWidget {
  final ChatController controller;
  final ChatMessage message;
  final VoidCallback? onHistory;
  const MessageVersionBar(
      {super.key,
      required this.controller,
      required this.message,
      this.onHistory});

  @override
  Widget build(BuildContext context) {
    final state = controller.state;
    final info = state.versionOf(message);
    final style = NarrativeStyle.immersiveDefault();
    final target = state.isVersionTarget(message);
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        IconButton(
          tooltip: state.canSwipeLeft(message) ? '上一个版本' : '已到首版或暂不可切换',
          onPressed: state.canSwipeLeft(message)
              ? () => controller.swipeLeft(message)
              : null,
          icon: const Icon(Icons.chevron_left),
        ),
        Semantics(
            liveRegion: true,
            label: '版本 ${info.index + 1} / ${info.count}',
            child: Text('${info.index + 1}/${info.count}',
                style: TextStyle(color: style.dialogueColor))),
        IconButton(
          tooltip: state.canSwipeRight(message) ? '下一个版本' : '已到末版；新版本需点击重写',
          onPressed: state.canSwipeRight(message)
              ? () => controller.swipeRight(message)
              : null,
          icon: const Icon(Icons.chevron_right),
        ),
        if (target)
          TextButton(
              onPressed: state.canSwitchVersion(message)
                  ? () => controller.regenerate(message)
                  : null,
              child: const Text('重写'))
        else
          const Text('历史 · 只读'),
        TextButton(
            onPressed: state.canSend ? onHistory : null,
            child: const Text('查看版本')),
      ],
    );
  }
}

/// Horizontal drag joins Flutter's gesture arena; vertical drags remain owned
/// by the surrounding scrollable. Dragging beyond a boundary gives feedback.
class MessageVersionRegion extends StatefulWidget {
  final ChatController controller;
  final ChatMessage message;
  final VoidCallback? onLongPress;
  final Widget child;
  const MessageVersionRegion(
      {super.key,
      required this.controller,
      required this.message,
      this.onLongPress,
      required this.child});
  @override
  State<MessageVersionRegion> createState() => _MessageVersionRegionState();
}

class _MessageVersionRegionState extends State<MessageVersionRegion> {
  double distance = 0;
  @override
  Widget build(BuildContext context) {
    final enabled = widget.controller.state.canSwitchVersion(widget.message);
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onLongPress: widget.onLongPress,
      onHorizontalDragStart: enabled ? (_) => distance = 0 : null,
      onHorizontalDragUpdate:
          enabled ? (event) => distance += event.delta.dx : null,
      onHorizontalDragEnd: enabled
          ? (_) {
              if (distance >= 64) widget.controller.swipeLeft(widget.message);
              if (distance <= -64) widget.controller.swipeRight(widget.message);
              distance = 0;
            }
          : null,
      child: widget.child,
    );
  }
}
