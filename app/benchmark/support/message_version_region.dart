// Frozen copy of the drag region that lib/ui/chat/message_version_bar.dart
// used to provide. The M27 probes in benchmark/m27r3–m27r6 replay older
// reading views and still need it; the app itself now uses
// lib/ui/chat/chat_version_swipe.dart.
import 'package:flutter/material.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/models.dart';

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
