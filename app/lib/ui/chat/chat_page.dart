import 'package:flutter/material.dart';

import '../../application/chat_author_notes.dart';
import '../../application/chat_configuration.dart';
import '../../application/chat_reading_preferences.dart';
import '../../application/chat_workspace.dart';
import '../../application/provider_settings.dart';
import '../library/global_workspace_navigation.dart';
import '../theme/muse_tokens.dart';
import 'chat_composer.dart';
import 'chat_frame_probe.dart';
import 'chat_header.dart';
import 'chat_host.dart';
import 'chat_message_actions.dart';
import 'chat_reading_view.dart';
import 'workspace_selector.dart';

export 'chat_composer.dart' show draftUnsavedWarning;

/// Production native Chat / Game Mode surface (Denova pure-black mobile layout).
///
/// Layout only: lifecycle, drafts, feedback, tail follow and every sheet live
/// in [ChatHost], which the new mode shells share.
class ChatPage extends StatelessWidget {
  final ChatWorkspace workspace;
  final ChatConfigurationAccess? configurationAccess;
  final ProviderSettingsService? configurationProviders;
  final ChatAuthorNotesAccess? authorNotesAccess;
  final ChatReadingPreferences? readingPreferences;
  const ChatPage({
    super.key,
    required this.workspace,
    this.configurationAccess,
    this.configurationProviders,
    this.authorNotesAccess,
    this.readingPreferences,
  });

  @override
  Widget build(BuildContext context) => ChatHost(
        workspace: workspace,
        configurationAccess: configurationAccess,
        configurationProviders: configurationProviders,
        authorNotesAccess: authorNotesAccess,
        readingPreferences: readingPreferences,
        builder: _layout,
      );

  static Widget _layout(BuildContext context, ChatHostState host) {
    ChatFrameProbe.count('page');
    final w = host.workspace;
    final textScale = MediaQuery.textScalerOf(context);
    final scale = textScale.scale(17) / 17 * host.factor;
    final canvas = MusePaletteTheme.of(context).canvas;
    final globalNavigation = GlobalWorkspaceScope.maybeOf(context);
    final readingFeedback = host.readingFeedback;
    return Scaffold(
      backgroundColor: canvas,
      drawer: globalNavigation != null && !globalNavigation.usesTabs
          ? GlobalWorkspaceDrawer(api: globalNavigation.api, inGame: true)
          : null,
      resizeToAvoidBottomInset: true,
      appBar: ChatAppBar(
        workspace: w,
        activeModelRouteListenable: host.activeModelRoute,
        textScale: textScale,
        onBack: host.leave,
        onStoryLines: () => host.storyLines(expected: host.workspace),
        onMenu: host.showChatMenu,
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            if (!w.isPreview && host.scene.isNotEmpty)
              ChatSceneBookmarkBar(scene: host.scene),
            Expanded(
              child: Stack(
                children: [
                  host.instrumentReader(
                    ChatReadingView(
                      key: ObjectKey(w),
                      viewportKey: host.readerKey,
                      tailEndKey: host.tailEndKey,
                      workspace: w,
                      onInspectWorldbooks: () => host.configure(w, true),
                      onConfigureBindings: () =>
                          host.configure(w, false, focusBindings: true),
                      onProviderSettings: host.providerSettings,
                      onUpgrade: host.upgradeIsolation,
                      onRetainLegacy: host.retainLegacyIsolation,
                      scroll: host.scroll,
                      scale: scale,
                      plain: host.plain,
                      preferenceNotice: readingFeedback == null
                          ? null
                          : Padding(
                              padding:
                                  const EdgeInsets.symmetric(vertical: 10),
                              child: Text(
                                readingFeedback,
                                key: const Key('reading-result'),
                                style: MuseTypography.caption.copyWith(
                                  color: MusePaletteTheme.of(context).ink2,
                                ),
                              ),
                            ),
                      quarantineActions: host.quarantineActions,
                      userActions: host.messageActions,
                      actions: (message) =>
                          ChatReplyActions(workspace: w, message: message),
                    ),
                  ),
                  Positioned.fill(
                    child: ChatJumpLatestOverlay(
                      workspace: w,
                      tailFollow: host.tailFollow,
                      canvas: canvas,
                    ),
                  ),
                ],
              ),
            ),
            WorkspaceSelector(
              workspace: w,
              select: (w) => (
                w.isPreview,
                w.preview?.index,
                w.canChangeOpening,
                w.preview?.frozen
              ),
              builder: (context, _) => w.isPreview
                  ? ChatOpeningNav(workspace: w, onChoose: host.openings)
                  : const SizedBox.shrink(),
            ),
            WorkspaceSelector(
              workspace: w,
              select: (w) => w.composerState,
              builder: (context, composer) => ChatComposer(
                workspace: w,
                composer: composer,
                factor: host.factor,
                activeModelRouteListenable: host.activeModelRoute,
                onCast: host.cast,
                onTools: host.tools,
                onConfigure: () => host.configure(w, false),
                onSending: host.beginExplicitTurn,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
