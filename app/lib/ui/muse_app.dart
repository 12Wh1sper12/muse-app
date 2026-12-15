import 'dart:async';

import 'package:flutter/material.dart';

import '../api.dart';
import '../application/chat_draft_store.dart';
import '../application/chat_recovery_store.dart';
import '../application/chat_session.dart';
import '../application/theme_preferences.dart';
import '../application/workspace_queries.dart';
import 'home/muse_home.dart';
import 'library/global_workspace_navigation.dart';
import 'library/library_navigation.dart';
import 'library/workspace_tabs.dart';
import 'muse_theme.dart';
import 'settings/appearance_preferences.dart';

/// Production shell. Chat acceptance entrypoints retain their own MuseChatApp.
class MuseApp extends StatefulWidget {
  final ApiClient api;
  final WorkspaceQueries? workspaceQueries;
  final MessageVersionHistory versionHistory;
  final ChatDraftStore? draftStore;
  final ChatRecoveryStore? recoveryStore;
  final String? environmentLabel;
  final bool autoResume;

  /// Shows the old home (对话 | 作品 | 资料库) instead of [MuseHome]. Only
  /// tests of the old pages use it; it goes with them in phase 7.
  final bool legacyHome;
  const MuseApp({
    super.key,
    required this.api,
    required this.versionHistory,
    this.workspaceQueries,
    this.draftStore,
    this.recoveryStore,
    this.environmentLabel,
    this.autoResume = true,
    this.legacyHome = false,
  });

  @override
  State<MuseApp> createState() => _MuseAppState();
}

class _MuseAppState extends State<MuseApp> {
  final _workspaceController = GlobalWorkspaceController();
  late LibraryNavigation _navigation;
  late WorkspaceQueries _queries;
  ThemeModePreference _mode = ThemeModePreference.dark;
  double _writingScale = 1;

  @override
  void initState() {
    super.initState();
    _navigation = _buildNavigation();
    _queries = widget.workspaceQueries ?? ApiWorkspaceQueries(widget.api);
    unawaited(_loadTheme());
  }

  Future<void> _loadTheme() async {
    try {
      final mode = await KeyStoreTheme.readMode();
      final scale = await KeyStoreTheme.readTextScale();
      if (mounted) {
        setState(() {
          _mode = mode;
          _writingScale = scale.isFinite && scale > 0 ? scale : 1.0;
        });
      }
    } catch (_) {
      // Keep the default theme when preferences are unavailable.
    }
  }

  Future<void> _changeTheme(ThemeModePreference mode) async {
    await KeyStoreTheme.writeMode(mode);
    if (mounted) setState(() => _mode = mode);
  }

  Future<void> _changeWritingScale(double scale) async {
    await KeyStoreTheme.writeTextScale(scale);
    if (mounted) setState(() => _writingScale = scale);
  }

  LibraryNavigation _buildNavigation() => LibraryNavigation(
        api: widget.api,
        versionHistory: widget.versionHistory,
        draftStore: widget.draftStore,
        recoveryStore: widget.recoveryStore,
      );

  @override
  void didUpdateWidget(covariant MuseApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.api != widget.api ||
        !identical(oldWidget.workspaceQueries, widget.workspaceQueries)) {
      _queries = widget.workspaceQueries ?? ApiWorkspaceQueries(widget.api);
    }
    if (oldWidget.api != widget.api ||
        oldWidget.versionHistory != widget.versionHistory ||
        oldWidget.draftStore != widget.draftStore ||
        oldWidget.recoveryStore != widget.recoveryStore) {
      _navigation = _buildNavigation();
    }
  }

  @override
  void dispose() {
    _workspaceController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'muse',
      debugShowCheckedModeBanner: false,
      theme: museTheme(brightness: Brightness.light),
      darkTheme: museTheme(),
      themeMode: switch (_mode) {
        ThemeModePreference.dark => ThemeMode.dark,
        ThemeModePreference.light => ThemeMode.light,
        ThemeModePreference.system => ThemeMode.system,
      },
      builder: (context, child) => GlobalWorkspaceScope(
        api: widget.api,
        queries: _queries,
        navigation: _navigation,
        controller: _workspaceController,
        usesTabs: true,
        child: MuseAppearanceScope(
            mode: _mode,
            changeMode: _changeTheme,
            writingScale: _writingScale,
            changeWritingScale: _changeWritingScale,
            child: widget.environmentLabel == null
                ? child!
                : Banner(
                    message: widget.environmentLabel!,
                    location: BannerLocation.topEnd,
                    child: child!,
                  )),
      ),
      home: widget.legacyHome
          ? WorkspaceTabs(
              api: widget.api,
              queries: _queries,
              navigation: _navigation,
              showResume: widget.autoResume)
          : MuseHome(
              api: widget.api,
              queries: _queries,
              navigation: _navigation,
            ),
    );
  }
}
