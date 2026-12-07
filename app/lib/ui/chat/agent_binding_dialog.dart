part of 'chat_configuration_sheet.dart';

const _samplingLabels = {
  'temperature': '温度',
  'top_p': 'Top P',
  'max_tokens': '最大输出 token',
  'frequency_penalty': '频率惩罚',
  'presence_penalty': '存在惩罚',
};

class _AgentBindingEditDialog extends StatefulWidget {
  final String name;
  final List<Map<String, dynamic>> models;
  final AgentBindingSettings base;
  final Future<AgentBindingProposal> Function(String?, Map<String, Object?>)
      preview;

  const _AgentBindingEditDialog(
      {required this.name,
      required this.models,
      required this.base,
      required this.preview});

  @override
  State<_AgentBindingEditDialog> createState() =>
      _AgentBindingEditDialogState();
}

class _AgentBindingEditDialogState extends State<_AgentBindingEditDialog> {
  final fields = <String, String>{};
  bool submitting = false;
  String? issue;
  String? model;

  Future<void> preview() async {
    if (submitting) return;
    final sampling = <String, Object?>{};
    for (final key in _samplingLabels.keys) {
      final text = fields[key]?.trim() ?? '';
      if (text.isEmpty) continue;
      final value =
          key == 'max_tokens' ? int.tryParse(text) : double.tryParse(text);
      if (value == null || !value.isFinite) {
        setState(() => issue = '${_samplingLabels[key]}请输入有效数值。');
        return;
      }
      sampling[key] = value;
    }
    final stop = fields['stop'];
    if (stop != null && stop.isNotEmpty) {
      sampling['stop'] =
          stop.split('\n').where((line) => line.isNotEmpty).toList();
    }
    if (fields['clear_stop'] == 'true') sampling['stop'] = <String>[];
    setState(() {
      submitting = true;
      issue = null;
    });
    try {
      final proposal = await widget.preview(model, sampling);
      if (mounted) Navigator.pop(context, proposal);
    } on AgentBindingException catch (error) {
      if (mounted) setState(() => issue = error.message);
    } catch (_) {
      if (mounted) setState(() => issue = '无法核实候选配置，请重新读取设置。');
    } finally {
      if (mounted) setState(() => submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final existing = widget.base.binding;
    final saved = widget.base.preset?.asParams();
    return AlertDialog(
      title: Text('${widget.name} · 基础绑定'),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<String>(
              key: const Key('agent-binding-model'),
              initialValue: '',
              isExpanded: true,
              decoration: const InputDecoration(labelText: '基础模型'),
              items: [
                DropdownMenuItem(
                  value: '',
                  child: Text(existing?.modelId ?? '使用固定卡／全局默认',
                      overflow: TextOverflow.ellipsis),
                ),
                for (final id in {
                  for (final entry in widget.models)
                    if (entry['enabled'] == true && entry['id'] is String)
                      entry['id'] as String,
                })
                  DropdownMenuItem(
                      value: id,
                      child: Text(id, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: submitting
                  ? null
                  : (value) => model = value?.isEmpty == true ? null : value,
            ),
            const SizedBox(height: 10),
            Text(saved == null ? '留空沿用固定卡与全局的采样默认值。' : '留空保留当前基础采样。'),
            for (final field in _samplingLabels.entries)
              TextFormField(
                key: Key('agent-binding-${field.key}'),
                readOnly: submitting,
                keyboardType: TextInputType.numberWithOptions(
                    signed: field.key.endsWith('_penalty'),
                    decimal: field.key != 'max_tokens'),
                decoration: InputDecoration(
                    labelText: field.value,
                    hintText: saved?[field.key]?.toString()),
                onChanged: (value) => fields[field.key] = value,
              ),
            TextFormField(
              key: const Key('agent-binding-stop'),
              readOnly: submitting || fields['clear_stop'] == 'true',
              decoration: const InputDecoration(labelText: '停止序列（每行一条）'),
              maxLines: 2,
              onChanged: (value) => fields['stop'] = value,
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: fields['clear_stop'] == 'true',
              onChanged: submitting
                  ? null
                  : (checked) => setState(() =>
                      fields['clear_stop'] = (checked == true).toString()),
              title: const Text('清除停止序列'),
            ),
            if (issue != null) Text(issue!),
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context), child: const Text('取消')),
        FilledButton(
            key: const Key('agent-binding-preview'),
            onPressed: submitting ? null : preview,
            child: const Text('核对设置')),
      ],
    );
  }
}

Future<bool?> _confirmAgentBinding(
    BuildContext context, String name, AgentBindingProposal proposal) {
  var authorize = false;
  final params = proposal.preset.asParams();
  final stop = proposal.preset.stop;
  final source = switch (proposal.source) {
    AgentBindingModelSource.fixedCard => '固定卡默认',
    AgentBindingModelSource.global => '全局默认',
    AgentBindingModelSource.explicit => '本次选择',
    AgentBindingModelSource.saved => '当前绑定',
  };
  return showDialog<bool>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: Text(
            '确认${proposal.action == AgentBindingAction.restoreInheritance ? '恢复继承' : '基础绑定'}'),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(name),
              Text('${proposal.route.modelId}（$source）',
                  key: const Key('agent-binding-target')),
              Text(proposal.route.endpoint?.toString() ?? '本地 Mock'),
              for (final label in _samplingLabels.entries)
                Text('${label.value} ${params[label.key]}'),
              Text(stop.isEmpty ? '无停止序列' : '停止序列\n${stop.join('\n')}'),
              if (proposal.base.binding != null)
                CheckboxListTile(
                  key: const Key('agent-binding-authorize-private'),
                  contentPadding: EdgeInsets.zero,
                  value: authorize,
                  onChanged: (checked) =>
                      setState(() => authorize = checked == true),
                  title: const Text('允许上述服务接收此角色已有的私有上下文'),
                  subtitle: const Text('仅沿用通过原证明核验的状态和摘要。'),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(
              key: const Key('agent-binding-confirm'),
              onPressed: () => Navigator.pop(context, authorize),
              child: const Text('确认保存')),
        ],
      ),
    ),
  );
}

Future<bool?> _confirmAgentStateVerification(
    BuildContext context, String name, AgentStateVerification proposal) {
  return showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('确认 Agent 状态验源'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('按当前故事线和固定授权为 $name 建立干净状态。已有的 Agent 状态将被重置。'),
            if (proposal.legacyMemoryCount > 0)
              Text('本故事线的 ${proposal.legacyMemoryCount} 条未分类记忆将归档停用。'),
            if (proposal.hasSharedMemory)
              const Text('此会话的旧共享摘要将清除，影响该会话的所有故事线。'),
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context), child: const Text('取消')),
        FilledButton(
          key: const Key('agent-state-confirm'),
          onPressed: () => Navigator.pop(context, true),
          child: Text(proposal.requiresLegacyDisposition ? '处置并验源' : '确认验源'),
        ),
      ],
    ),
  );
}
