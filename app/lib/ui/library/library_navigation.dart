import 'dart:async';
import 'package:flutter/material.dart';

import '../../api.dart';
import '../../application/chat_draft_store.dart';
import '../../application/chat_recovery_store.dart';
import '../../application/chat_session.dart';
import '../../application/chat_workspace.dart';
import '../../application/last_activity_store.dart';
import '../chat/chat_page.dart';
import '../chat/chat_isolation_upgrade.dart';
import '../chat/muse_chat_app.dart';

/// Builds the page that takes over an opened workspace. The page owns the
/// workspace from then on: it must flush and dispose it when it leaves, as
/// [ChatPage] does through [ChatHost].
typedef ChatPageBuilder = Widget Function({required ChatWorkspace workspace});

/// Opens the existing workspace and transfers ownership to the existing page.
/// Its leave/flush/dispose sequence remains owned by ChatPage.
class LibraryNavigation {
  final ApiClient api;
  final MessageVersionHistory versionHistory;
  final ChatDraftStore? draftStore;
  final ChatRecoveryStore? recoveryStore;
  bool _opening = false;
  MaterialPageRoute<void>? _conversationsRoute;
  LibraryNavigation(
      {required this.api,
      required this.versionHistory,
      this.draftStore,
      this.recoveryStore});

  /// Retain the existing real-data conversation/card entry for unassigned chats.
  Future<void> openConversations(BuildContext context) async {
    final navigator = Navigator.of(context);
    final existing = _conversationsRoute;
    if (existing != null) {
      if (existing.isActive && identical(existing.navigator, navigator)) {
        navigator.popUntil((route) => identical(route, existing));
      }
      return;
    }
    final route = MaterialPageRoute<void>(
        builder: (_) => ChatEntryPage(
            api: api,
            versionHistory: versionHistory,
            acceptance: false,
            draftStore: draftStore,
            recoveryStore: recoveryStore));
    _conversationsRoute = route;
    try {
      await navigator.push(route);
      await route.completed;
    } finally {
      _conversationsRoute = null;
    }
  }

  Future<void> previewChat(BuildContext context, String cardId) => _open(
      context,
      () => ChatWorkspace.prepare(api, cardId,
          versionHistory: versionHistory,
          draftStore: draftStore,
          recoveryStore: recoveryStore),
      trackPreview: true);

  Future<void> openChat(
    BuildContext context,
    String sessionId,
    List<String> members, {
    String? novelId,
    String? novelName,
    ChatPageBuilder? page,
  }) =>
      _open(context, page: page, () async {
        Future<ChatWorkspace> open() =>
            ChatWorkspace.open(api, sessionId, members,
                versionHistory: versionHistory,
                draftStore: draftStore,
                recoveryStore: recoveryStore);
        ChatWorkspace workspace;
        try {
          workspace = await open();
        } catch (error) {
          if (!context.mounted ||
              !await showChatEntryRepair(context, api, sessionId, error)) {
            return null;
          }
          workspace = await open();
        }
        if (context.mounted) {
          unawaited(LastActivityStore.save(LastActivity.game(
              sessionId: sessionId,
              memberIds: members,
              novelId: novelId,
              novelName: novelName)));
        }
        return workspace;
      });

  Future<void> _open(
      BuildContext context, Future<ChatWorkspace?> Function() acquire,
      {bool trackPreview = false, ChatPageBuilder? page}) async {
    if (_opening) return;
    _opening = true;
    ChatWorkspace? workspace;
    var transferred = false;
    String? trackedSession;
    void track() {
      final chat = workspace?.chat;
      if (chat == null || chat.sessionId == trackedSession) return;
      trackedSession = chat.sessionId;
      unawaited(LastActivityStore.save(LastActivity.game(
          sessionId: chat.sessionId, memberIds: chat.memberIds)));
    }

    try {
      workspace = await acquire();
      if (!context.mounted || workspace == null) return;
      if (trackPreview) {
        workspace.addListener(track);
        track();
      }
      final built = (page ?? ChatPage.new)(workspace: workspace);
      final route = MaterialPageRoute<void>(builder: (_) => built);
      final popped = Navigator.of(context).push(route);
      transferred = true;
      await popped;
      // A pop completes before the outgoing route is disposed. Keep the entry
      // gate until its animation and ChatPage disposal have finished.
      await route.completed;
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('无法打开对话，请重试。')));
      }
    } finally {
      if (trackPreview) workspace?.removeListener(track);
      if (!transferred) workspace?.dispose();
      _opening = false;
    }
  }
}
