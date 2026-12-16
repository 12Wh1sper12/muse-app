import 'package:flutter/material.dart';

import '../../api.dart';
import '../../application/chat_reading_preferences.dart';
import '../../application/provider_settings.dart';
import '../components/muse_components.dart';
import '../library/global_workspace_navigation.dart';
import '../muse_theme.dart';
import 'appearance_preferences.dart';
import 'app_version.dart';
import 'backup_page.dart';
import 'player_persona_page.dart';
import 'provider_settings_page.dart';

part 'provider_management_pages.dart';
part 'model_list_page.dart';
part 'settings_preferences_pages.dart';

const _errorText = '设置读取失败，请稍后重试。';
const _ambiguousSaveText = '保存失败，可能已部分写入；请重试或重新加载。';
const _noneWrittenText = '保存失败，设置未改动。';
const _unverifiedText = '保存结果未能确认，请重新加载。';

String _phaseLabel(SettingsKeyPhase phase) {
  switch (phase) {
    case SettingsKeyPhase.apiKey:
      return '密钥是否已写入';
    case SettingsKeyPhase.baseUrl:
      return '接口地址';
    case SettingsKeyPhase.providerLabel:
      return '显示名';
    case SettingsKeyPhase.customProviders:
      return '提供者列表';
    case SettingsKeyPhase.modelEntries:
      return '模型表';
    case SettingsKeyPhase.defaultModel:
      return '默认模型';
    case SettingsKeyPhase.legacyOpenAiBaseUrl:
      return '旧版接口地址';
    case SettingsKeyPhase.globalParams:
      return '全局参数';
  }
}

String _joinedPhases(SettingsWriteReport report, SettingsKeyResult result) {
  final names = <String>[
    for (final phase in SettingsKeyPhase.values)
      if (report[phase] == result) _phaseLabel(phase),
  ];
  if (names.isEmpty) {
    return '无';
  }
  return names.join('、');
}

String _partialSaveText(SettingsWriteReport report) {
  return '保存失败。已写入：${_joinedPhases(report, SettingsKeyResult.succeeded)}。'
      '未写入：${_joinedPhases(report, SettingsKeyResult.failed)}。';
}

/// Copy for a multi-phase settings write. Non-report errors keep the old
/// ambiguous sentence so a caller without a phase report is not described as
/// unchanged or fully saved.
String _reportedSaveText(Object error) {
  if (error is! SettingsWriteException) {
    return _ambiguousSaveText;
  }
  switch (error.report.outcome) {
    case SettingsWriteOutcome.noneWritten:
      return _noneWrittenText;
    case SettingsWriteOutcome.unverified:
      return _unverifiedText;
    case SettingsWriteOutcome.partial:
      return _partialSaveText(error.report);
    case SettingsWriteOutcome.succeeded:
      return _ambiguousSaveText;
  }
}

/// `saveGlobalParams` has one phase. Do not list the other phases.
String _globalParamsSaveText(Object error) {
  if (error is! SettingsWriteException) {
    return _ambiguousSaveText;
  }
  switch (error.report.outcome) {
    case SettingsWriteOutcome.noneWritten:
      return _noneWrittenText;
    case SettingsWriteOutcome.unverified:
      return _unverifiedText;
    case SettingsWriteOutcome.partial:
      if (error.report[SettingsKeyPhase.globalParams] ==
          SettingsKeyResult.succeeded) {
        return '保存失败，全局参数未确认。';
      }
      return '保存失败，全局参数未写入。';
    case SettingsWriteOutcome.succeeded:
      return _ambiguousSaveText;
  }
}

String _discoverImportNotice(SettingsWriteException error) {
  final report = error.report;
  final entriesLanded =
      report[SettingsKeyPhase.modelEntries] == SettingsKeyResult.succeeded;
  final defaultResult = report[SettingsKeyPhase.defaultModel];
  final defaultOpen = defaultResult == SettingsKeyResult.failed ||
      defaultResult == SettingsKeyResult.unverified;
  if (entriesLanded && defaultOpen) {
    if (report.outcome == SettingsWriteOutcome.unverified) {
      return '$_unverifiedText模型表已写入，请重新加载后再设默认模型。';
    }
    return '保存失败。已写入：模型表。未写入：默认模型。请重新加载，再设默认模型。';
  }
  return _reportedSaveText(error);
}

class SettingsHubPage extends StatefulWidget {
  final ProviderSettingsService? service;
  final ChatReadingPreferences? readingPreferences;

  /// Falls back to the global workspace's client. Without either, the
  /// player-persona row is hidden.
  final ApiClient? api;
  const SettingsHubPage(
      {super.key, this.service, this.readingPreferences, this.api});

  @override
  State<SettingsHubPage> createState() => _SettingsHubPageState();
}

class _SettingsHubPageState extends State<SettingsHubPage> {
  late final _fallback = ProviderSettingsService();
  ProviderSettingsService get _service => widget.service ?? _fallback;
  late Future<String> _defaultModel = _service.defaultModelStrict();

  @override
  void didUpdateWidget(SettingsHubPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _defaultModel = _service.defaultModelStrict();
  }

  Future<void> _refresh() async {
    final future = _service.defaultModelStrict();
    setState(() {
      _defaultModel = future;
    });
    try {
      await future;
    } catch (_) {
      // The row renders the read failure.
    }
  }

  Future<void> _push(Widget page, String route) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
          settings: RouteSettings(name: route), builder: (_) => page),
    );
    if (mounted) await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final scope = GlobalWorkspaceScope.maybeOf(context);
    return Scaffold(
      backgroundColor: palette.canvas,
      appBar: settingsAppBar(context, '设置'),
      body: SettingsBody(
        child: RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.symmetric(vertical: MuseSpacing.s12),
            children: [
              MuseSectionGroup(
                children: [
                  FutureBuilder<String>(
                    future: _defaultModel,
                    builder: (context, snapshot) {
                      final subtitle = switch (snapshot) {
                        AsyncSnapshot(connectionState: ConnectionState.waiting) =>
                          '正在读取默认模型…',
                        AsyncSnapshot(hasError: true) => '默认模型读取失败，请重试',
                        AsyncSnapshot(data: final name?) when name.isNotEmpty =>
                          '当前默认模型：$name',
                        _ => '当前默认模型：未设置',
                      };
                      return ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 72),
                        child: DenovaGroupedRow(
                          key: const Key('settings-model-service'),
                          icon: Icons.dns_outlined,
                          title: '模型服务与默认模型',
                          subtitle: subtitle,
                          onTap: () => _push(
                            ProviderSettingsPage(
                              service: _service,
                              manageProviders: (_) => ProviderListPage(service: _service),
                              manageModels: (_) => ModelListPage(service: _service),
                            ),
                            '/settings/providers',
                          ),
                        ),
                      );
                    },
                  ),
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 56),
                    child: DenovaGroupedRow(
                      key: const Key('settings-global-params'),
                      icon: Icons.tune,
                      title: '全局生成参数',
                      onTap: () => _push(
                          GlobalParamsPage(service: _service), '/settings/params'),
                    ),
                  ),
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 72),
                    child: DenovaGroupedRow(
                      key: const Key('settings-reading'),
                      icon: Icons.format_size,
                      title: '阅读与写作外观',
                      subtitle: '配色、阅读字号与纯文本',
                      onTap: () => _push(
                          ReadingPreferencesPage(preferences: widget.readingPreferences),
                          '/settings/reading'),
                    ),
                  ),
                  if ((widget.api ?? scope?.api) case final api?)
                    ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 72),
                      child: DenovaGroupedRow(
                        key: const Key('settings-persona'),
                        icon: Icons.person_outline,
                        title: '玩家设定',
                        subtitle: '{{user}} 的名字、自我介绍和附加指令',
                        onTap: () => _push(PlayerPersonaPage(api: api),
                            '/settings/persona'),
                      ),
                    ),
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 72),
                    child: DenovaGroupedRow(
                      key: const Key('settings-backup'),
                      icon: Icons.archive_outlined,
                      title: '数据备份与恢复',
                      subtitle: '导出或恢复本地资料',
                      onTap: () =>
                          _push(BackupPage(api: scope?.api), '/settings/backup'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: MuseSpacing.s12),
              MuseSectionGroup(
                children: [
                  Material(
                    type: MaterialType.transparency,
                    child: ListTile(
                      key: const Key('settings-about'),
                      title: Text('版本',
                          style: MuseTypography.body.copyWith(color: palette.ink)),
                      trailing: Text(museAppVersion,
                          style: MuseTypography.label.copyWith(color: palette.ink2)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
