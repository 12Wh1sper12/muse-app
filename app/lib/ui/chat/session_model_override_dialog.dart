part of 'chat_configuration_sheet.dart';

Future<String?> _selectOverrideModel(
    BuildContext context, List<Map<String, dynamic>> models) {
  String? selected;
  return showDialog<String>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: const Text('选择角色模型'),
        content: DropdownButtonFormField<String>(
          key: const Key('model-override-model'),
          decoration: const InputDecoration(labelText: '模型'),
          isExpanded: true,
          items: [
            for (final id in {
              for (final entry in models)
                if (entry['enabled'] == true && entry['id'] is String)
                  entry['id'] as String,
            })
              DropdownMenuItem(
                  value: id, child: Text(id, overflow: TextOverflow.ellipsis)),
          ],
          onChanged: (value) => setState(() => selected = value),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(
              key: const Key('model-override-preview'),
              onPressed: selected == null
                  ? null
                  : () => Navigator.pop(context, selected),
              child: const Text('核对设置')),
        ],
      ),
    ),
  );
}

Future<bool?> _confirmModelOverride(BuildContext context,
    SessionModelOverrideProposal proposal, Map<String, String> names) {
  final title = switch (proposal.action) {
    SessionModelOverrideAction.setAgent => '确认单角色覆盖',
    SessionModelOverrideAction.setAll => '确认统一覆盖',
    SessionModelOverrideAction.clearAgent => '清除该角色覆盖？',
    SessionModelOverrideAction.clearAll => '清除本线全部覆盖？',
    SessionModelOverrideAction.adoptLegacy => '确认采用旧会话模型',
    SessionModelOverrideAction.dismissLegacy => '保留当前角色设置？',
  };
  final route = proposal.route;
  return showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('当前故事线 · 涉及角色'),
            for (final id in proposal.targets)
              Text(names[id] ?? id, key: Key('model-override-target-$id')),
            if (route != null) ...[
              Text(route.modelId,
                  key: const Key('model-override-target-model')),
              Text(route.endpoint?.toString() ?? '本地 Mock'),
              const Text('保存后，该服务可以接收上述角色在新回合获准使用的上下文。'),
            ] else if (proposal.action ==
                SessionModelOverrideAction.dismissLegacy)
              const Text('继续使用角色当前的设置，本线不再提示这个旧值。')
            else
              const Text('清除后，新回合恢复使用涉及角色的基础绑定。'),
          ],
        ),
      ),
      actions: [
        TextButton(
            key: const Key('model-override-cancel'),
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消')),
        FilledButton(
            key: const Key('model-override-confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认保存')),
      ],
    ),
  );
}
