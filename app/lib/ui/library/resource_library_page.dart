import 'package:flutter/material.dart';

import '../../api.dart';
import '../characters/character_library_page.dart';
import '../components/muse_form_primitives.dart';
import '../muse_theme.dart' show DenovaGroupedRow;
import '../theme/muse_tokens.dart';
import '../worldbooks/worldbook_management_page.dart';
import 'global_workspace_navigation.dart';

class ResourceLibraryPage extends StatelessWidget {
  final ApiClient api;
  const ResourceLibraryPage({super.key, required this.api});

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final inset = MuseSpacing.pageHorizontal(MediaQuery.sizeOf(context).width);
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: palette.canvas,
      drawer: GlobalWorkspaceDrawer(api: api, inLibrary: true),
      appBar: AppBar(
        backgroundColor: palette.canvas,
        foregroundColor: palette.ink,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        title: Text(
          '资料库',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: MuseTypography.cardTitle.copyWith(color: palette.ink),
        ),
        leading: Builder(
          builder: (context) => IconButton(
            tooltip: '全局导航',
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            style: museFormIconButtonStyle(context),
            icon: const Icon(Icons.menu, size: 21),
            onPressed: () => Scaffold.of(context).openDrawer(),
          ),
        ),
        actions: [
          IconButton(
            tooltip: '关闭',
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            style: museFormIconButtonStyle(context),
            icon: const Icon(Icons.close, size: 20),
            onPressed: () => Navigator.pop(context),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: inset),
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: MuseSpacing.maxReadingWidth),
              child: Theme(
                data: theme.copyWith(
                  splashFactory: NoSplash.splashFactory,
                  highlightColor: palette.surfaceHover,
                  visualDensity: VisualDensity.standard,
                  colorScheme: theme.colorScheme.copyWith(
                    onSurface: palette.ink,
                    onSurfaceVariant: palette.ink2,
                  ),
                ),
                child: ListView(
                  padding: const EdgeInsets.symmetric(vertical: MuseSpacing.s16),
                  children: [
                    MuseSectionGroup(
                      showDividers: false,
                      children: [
                        DenovaGroupedRow(
                          key: const Key('resources-characters'),
                          icon: Icons.people_outline,
                          title: '角色库',
                          subtitle: '浏览、新建与导入角色卡',
                          onTap: () => Navigator.push<void>(
                            context,
                            MaterialPageRoute(
                              builder: (_) => CharacterLibraryPage(api: api),
                            ),
                          ),
                        ),
                        DenovaGroupedRow(
                          key: const Key('resources-worldbooks'),
                          icon: Icons.public,
                          title: '世界书',
                          subtitle: '检索、新建、复制与管理',
                          onTap: () => Navigator.push<void>(
                            context,
                            MaterialPageRoute(
                              builder: (_) => WorldbookManagementPage(
                                api: api,
                                scope: const WorldbookManagementScope.global(),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
