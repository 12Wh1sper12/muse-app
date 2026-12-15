import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../application/chat_session.dart';
import '../../models.dart';
import '../components/muse_swipe_switcher.dart';

/// Swipes between the saved versions of one reply, for both mode shells.
///
/// Every capability comes from the controller snapshot: the swipe is enabled
/// only for the reply that can still switch ([ChatViewState.canSwitchVersion]),
/// and the body changes only after [ChatController.switchVersion] has re-read
/// the saved history. Swiping past either end never generates a new version;
/// the controller explains instead (first version, or "click 重写").
///
/// Key the enclosing list item by the reply's group id, not its message id:
/// each version has its own message id, and the slide-in needs this widget's
/// state to survive the switch.
class ChatVersionSwipe extends StatelessWidget {
  final ChatController controller;
  final ChatMessage message;

  /// Share with arrow buttons and a [MuseVersionCounter] near the reply.
  final MuseSwipeController? swipe;
  final Widget child;

  const ChatVersionSwipe({
    super.key,
    required this.controller,
    required this.message,
    required this.child,
    this.swipe,
  });

  @override
  Widget build(BuildContext context) {
    final state = controller.state;
    final version = state.versionOf(message);
    return MuseSwipeSwitcher(
      index: version.index,
      count: version.count,
      enabled: state.canSwitchVersion(message),
      controller: swipe,
      onSwipe: (direction) => switchChatVersion(controller, message, direction),
      // The controller refuses and publishes why; the host shows it.
      onBoundary: (direction) =>
          unawaited(controller.switchVersion(message, direction)),
      child: child,
    );
  }
}

/// Moves [message]'s group by [direction] and reports whether the saved
/// selection actually changed.
Future<bool> switchChatVersion(
    ChatController controller, ChatMessage message, int direction) async {
  final before = controller.state.versionOf(message).index;
  await controller.switchVersion(message, direction);
  final after = controller.state.groups[message.groupId]?.index;
  return after != null && after != before;
}
