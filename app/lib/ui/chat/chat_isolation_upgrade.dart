import 'package:flutter/material.dart';

import '../../api.dart';
import '../../application/provider_settings.dart';
import '../settings/backup_page.dart';
import '../settings/provider_settings_page.dart';

Future<bool> showChatIsolationUpgrade(
  BuildContext context, {
  required ApiClient api,
  required String sessionId,
  required String lineId,
  Map<String, String> names = const {},
  bool Function()? ownsWorkspace,
}) async {
  final legacyModel = await api.getModelOverride(sessionId);
  final members = await api.getSessionMembers(sessionId);
  if (!context.mounted || ownsWorkspace?.call() == false) return false;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (_) => _UpgradeDialog(
        api, sessionId, lineId, members, names, legacyModel, ownsWorkspace),
  );
  return confirmed == true;
}

Future<void> openChatProviderSettings(BuildContext context) async {
  final route = MaterialPageRoute<void>(
      settings: const RouteSettings(name: '/settings/providers'),
      builder: (_) => const ProviderSettingsPage());
  await Navigator.of(context).push(route);
  await route.completed;
}

Future<bool> showChatEntryRepair(
    BuildContext context, ApiClient api, String sid, Object failure) async {
  String? line;
  ChatIsolation? isolation;
  try {
    line = (await api.getStoryLineState(sid)).currentId;
    isolation = await api.getChatIsolation(sid, line);
  } catch (_) {
    // Keep the backup recovery entry available for malformed metadata.
  }
  if (!context.mounted) return false;
  final action = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
              title: const Text('暂时无法打开对话'),
              scrollable: true,
              content: Text('对话和草稿已保留。\n$failure'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(dialog),
                    child: const Text('返回')),
                TextButton(
                    onPressed: () => Navigator.pop(dialog, 'backup'),
                    child: const Text('备份与恢复')),
                if (isolation?.canUpgrade == true ||
                    isolation?.linePending == true)
                  TextButton(
                      onPressed: () => Navigator.pop(dialog, 'upgrade'),
                      child: const Text('核对资料并预览升级')),
              ]));
  if (!context.mounted) return false;
  if (action == 'upgrade' && line != null) {
    return showChatIsolationUpgrade(context,
        api: api, sessionId: sid, lineId: line);
  }
  if (action == 'backup') {
    await Navigator.of(context).push(MaterialPageRoute<void>(
        settings: const RouteSettings(name: '/settings/backup'),
        builder: (_) => BackupPage(api: api)));
  }
  return false;
}

class _UpgradeDialog extends StatefulWidget {
  final ApiClient api;
  final String sid, line, legacyModel;
  final List<String> members;
  final Map<String, String> names;
  final bool Function()? ownsWorkspace;
  const _UpgradeDialog(this.api, this.sid, this.line, this.members, this.names,
      this.legacyModel, this.ownsWorkspace);

  @override
  State<_UpgradeDialog> createState() => _UpgradeDialogState();
}

class _UpgradeDialogState extends State<_UpgradeDialog> {
  SessionModelOverrideAction? decision;
  SessionIsolationUpgrade? plan;
  bool repairWorldbooks = false;
  bool running = false;
  String? issue;
  bool providerIssue = false;
  final selectedModels = <String, String>{};
  List<String> models = [];

  @override
  void initState() {
    super.initState();
    loadModels();
  }

  Future<void> loadModels() async {
    final registry = await ProviderSettingsService().models();
    if (!mounted) return;
    setState(() {
      models = {
        for (final entry in registry)
          if (entry['enabled'] == true && entry['id'] is String)
            entry['id'] as String,
      }.toList();
      selectedModels.removeWhere((_, id) => !models.contains(id));
    });
  }

  Future<void> apply() async {
    setState(() {
      running = true;
      issue = null;
      providerIssue = false;
    });
    try {
      final current = plan;
      if (current == null) {
        final preview = await widget.api.previewSessionIsolationUpgrade(
          widget.sid,
          widget.line,
          legacyModelDecision: decision,
          repairWorldbooks: repairWorldbooks,
          baseModels: selectedModels,
        );
        if (mounted) setState(() => plan = preview);
      } else {
        await widget.api.confirmSessionIsolationUpgrade(current,
            ownsWorkspace: () =>
                mounted && (widget.ownsWorkspace?.call() ?? true));
        if (mounted) Navigator.pop(context, true);
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          plan = null;
          issue = error.toString();
          providerIssue = error is AgentBindingException &&
              const {
                'model_id',
                'model_unavailable',
                'provider_route',
                'provider_settings'
              }.contains(error.code);
        });
      }
    } finally {
      if (mounted) setState(() => running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = plan;
    return PopScope(
      canPop: !running,
      child: AlertDialog(
        title: const Text('本线角色使用独立记忆'),
        scrollable: true,
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (current == null) ...[
              const Text('先核对本线角色资料与模型，再预览记忆归档并确认升级。'),
              if (widget.legacyModel.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text('旧模型覆盖 · ${widget.legacyModel}'),
                DropdownButton<SessionModelOverrideAction>(
                  key: const Key('isolation-legacy-model'),
                  isExpanded: true,
                  value: decision,
                  hint: const Text('请选择旧模型覆盖的处置'),
                  items: const [
                    DropdownMenuItem(
                        value: SessionModelOverrideAction.adoptLegacy,
                        child: Text('沿用到当前故事线')),
                    DropdownMenuItem(
                        value: SessionModelOverrideAction.dismissLegacy,
                        child: Text('弃用旧覆盖')),
                  ],
                  onChanged: running
                      ? null
                      : (value) => setState(() => decision = value),
                ),
              ],
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('恢复角色卡内嵌世界书并移除无效挂载'),
                value: repairWorldbooks,
                onChanged: running
                    ? null
                    : (value) =>
                        setState(() => repairWorldbooks = value == true),
              ),
              if (models.isNotEmpty)
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: const Text('选择角色基础模型'),
                  children: [
                    for (final id in widget.members)
                      DropdownButtonFormField<String>(
                        initialValue: selectedModels[id] ?? '',
                        isExpanded: true,
                        decoration:
                            InputDecoration(labelText: widget.names[id] ?? id),
                        items: [
                          const DropdownMenuItem(
                              value: '', child: Text('继承角色卡或全局模型')),
                          for (final model in models)
                            DropdownMenuItem(value: model, child: Text(model)),
                        ],
                        onChanged: running
                            ? null
                            : (value) {
                                if (value == null || value.isEmpty) {
                                  selectedModels.remove(id);
                                } else {
                                  selectedModels[id] = value;
                                }
                              },
                      ),
                  ],
                ),
            ] else ...[
              for (final entry in current.routes.entries)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Text('${widget.names[entry.key] ?? entry.key}\n'
                      '固定修订 ${current.fixedRevisions[entry.key]}\n'
                      '${entry.value.modelId}${entry.value.endpoint == null ? '' : ' · ${entry.value.endpoint}'}'),
                ),
              const SizedBox(height: 8),
              Text(current.repairsWorldbooks
                  ? '恢复角色卡内嵌世界书并移除无效挂载。'
                  : '沿用已核实的世界书来源和挂载。'),
              if (current.archivesSharedMemory) const Text('归档旧共享摘要。'),
              if (current.legacyModelDecision ==
                  SessionModelOverrideAction.adoptLegacy)
                Text('本线沿用旧模型覆盖 ${widget.legacyModel}。'),
              if (current.legacyModelDecision ==
                  SessionModelOverrideAction.dismissLegacy)
                const Text('本线弃用旧模型覆盖。'),
              if (current.legacyMemoryCount > 0)
                Text('归档本线 ${current.legacyMemoryCount} 条未分类记忆。'),
              if (current.pendingLineCount > 0)
                Text('其余 ${current.pendingLineCount} 条故事线在切入时分别确认。'),
              const Text('确认后建立当前线的独立角色状态。'),
            ],
            if (issue case final text?) ...[
              const SizedBox(height: 8),
              Text(text, key: const Key('isolation-upgrade-error')),
            ],
            if (providerIssue)
              TextButton(
                  onPressed: running
                      ? null
                      : () async {
                          await openChatProviderSettings(context);
                          if (mounted) await loadModels();
                        },
                  child: const Text('模型服务设置')),
          ],
        ),
        actions: [
          TextButton(
              onPressed: running ? null : () => Navigator.pop(context, false),
              child: const Text('取消')),
          FilledButton(
              key: const Key('confirm-isolation-upgrade'),
              onPressed: running ? null : apply,
              child: Text(running
                  ? '正在核对…'
                  : current == null
                      ? '预览迁移方案'
                      : '确认升级')),
        ],
      ),
    );
  }
}
