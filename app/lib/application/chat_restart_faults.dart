// Acceptance-only injection. Production main.dart never imports this file.
import 'dart:async';
import 'dart:io';

import '../api.dart';
import '../models.dart';
import 'greeting_start.dart';
import 'chat_workspace.dart';

/// A private marker file selects a bounded crash window. All actual writes
/// still use ApiClient/ApiChatGateway and the private persistent SQLite DB.
class ChatRestartFaults extends ApiChatGateway {
  final File marker;
  ChatRestartFaults(super.api, String directory)
      : marker = File('$directory/m23_fault.txt');

  Future<void> _hold(String point) async {
    if (!await marker.exists()) return;
    final value = (await marker.readAsString()).trim();
    if (value != point &&
        !(value == 'auto-send-after' && point == 'send-after')) {
      return;
    }
    // ignore: avoid_print -- acceptance process boundary marker, no user data
    print('M23_FAULT reached=$point');
    while (await marker.exists()) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }

  Future<void> onOpen(ChatWorkspace workspace) async {
    if (workspace.chat != null) {
      final state = workspace.chat!.state;
      // ignore: avoid_print -- acceptance-only state evidence, no user text
      print(
          'M23_RECOVERY phase=${state.phase.name} auto=${state.autoMode} ticks=${state.autoTicks}');
    }
    if (!await marker.exists()) return;
    final value = (await marker.readAsString()).trim();
    if (value == 'branch-once' && workspace.chat != null) {
      final id = workspace.chat!.sessionId;
      final lines = await api.getStoryLineState(id);
      final existing =
          lines.lines.where((l) => l.name == 'M23恢复支线').firstOrNull;
      final line =
          existing?.id ?? await api.createStoryLineInSession(id, 'M23恢复支线');
      await api.switchStoryLineInSession(id, line);
      await workspace.chat!.refresh();
      await marker.delete(); // only the explicit one-shot test marker
    }
    if (value == 'auto-send-after' && workspace.chat != null) {
      workspace.chat!.toggleAutoMode();
      // ignore: avoid_print -- acceptance-only explicit injection
      print('M23_FAULT autoEnabled=${workspace.chat!.state.autoMode}');
      unawaited(workspace.chat!.autoTick());
    }
  }

  Future<GreetingStartReceipt> start(
      {required String operationId,
      required String cardId,
      required GameChatOpening opening,
      required String initialUserMessage}) async {
    await _hold('creation-before');
    final receipt = await api.startGameChat(
        operationId: operationId,
        cardId: cardId,
        opening: opening,
        initialUserMessage: initialUserMessage);
    await _hold('creation-after');
    return receipt;
  }

  @override
  Future<ChatTurnResult> generate(ChatTurnRequest request,
      ChatCancellation cancellation, void Function(ChatEvent) onEvent) async {
    await _hold('send-before');
    final result = await super.generate(request, cancellation, onEvent);
    await _hold('send-after');
    return result;
  }
}
