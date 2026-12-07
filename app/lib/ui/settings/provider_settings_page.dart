import 'package:flutter/material.dart';

import '../../application/provider_settings.dart';
import '../theme/muse_tokens.dart';
import 'appearance_preferences.dart';

String _providerPhaseLabel(SettingsKeyPhase phase) {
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

String _providerJoinedPhases(
    SettingsWriteReport report, SettingsKeyResult result) {
  final names = <String>[
    for (final phase in SettingsKeyPhase.values)
      if (report[phase] == result) _providerPhaseLabel(phase),
  ];
  if (names.isEmpty) {
    return '无';
  }
  return names.join('、');
}

String _providerPartialText(SettingsWriteReport report) {
  return '保存失败。已写入：${_providerJoinedPhases(report, SettingsKeyResult.succeeded)}。'
      '未写入：${_providerJoinedPhases(report, SettingsKeyResult.failed)}。';
}

/// This page always clears the key field. Copy stays on the A1 per-key report
/// and never includes the key value. Non-report errors keep a generic failure.
String _providerFailureText(Object error) {
  if (error is SettingsWriteException) {
    switch (error.report.outcome) {
      case SettingsWriteOutcome.noneWritten:
        return '保存失败，设置未改动。请重新填写 API key。';
      case SettingsWriteOutcome.unverified:
        return '保存结果未能确认，请重新加载后重新填写 API key。';
      case SettingsWriteOutcome.partial:
        return '${_providerPartialText(error.report)}请重新填写 API key。';
      case SettingsWriteOutcome.succeeded:
        return '保存失败，配置可能已部分写入。请重新填写 API key。';
    }
  }
  return '保存失败，配置可能已部分写入。请重新填写 API key。';
}

const _presets = [
  (id: 'openai', name: 'OpenAI', url: 'https://api.openai.com/v1'),
  (id: 'anthropic', name: 'Anthropic', url: 'https://api.anthropic.com'),
  (id: 'deepseek', name: 'DeepSeek', url: 'https://api.deepseek.com/v1'),
  (id: 'openrouter', name: 'OpenRouter', url: 'https://openrouter.ai/api/v1'),
  (
    id: 'siliconflow',
    name: 'SiliconFlow',
    url: 'https://api.siliconflow.cn/v1'
  ),
  (id: 'ollama', name: '本地 Ollama', url: 'http://127.0.0.1:11434/v1'),
];

typedef _Preset = ({String id, String name, String url});
typedef DiscoveredSelection = ({List<String> models, String defaultModel});

class ProviderSettingsPage extends StatefulWidget {
  final ProviderSettingsService? service;
  final bool showAppBar;
  final WidgetBuilder? manageProviders;
  final WidgetBuilder? manageModels;
  const ProviderSettingsPage(
      {super.key,
      this.service,
      this.showAppBar = true,
      this.manageProviders,
      this.manageModels});

  @override
  State<ProviderSettingsPage> createState() => _ProviderSettingsPageState();
}

class _ProviderSettingsPageState extends State<ProviderSettingsPage> {
  final _form = GlobalKey<FormState>();
  final _provider = TextEditingController();
  final _label = TextEditingController();
  final _url = TextEditingController();
  final _key = TextEditingController();
  final _model = TextEditingController();
  late final _service = widget.service ?? ProviderSettingsService();
  bool _saving = false;
  bool _fetching = false;
  String? _status;
  bool _statusSaved = false;
  _Preset? _preset;
  String _savedKey = '';
  bool _editing = false;
  DiscoveredSelection? _selection;

  Future<void> _choosePreset(_Preset? preset) async {
    if (_saving || _fetching) return;
    setState(() {
      _preset = preset;
      _provider.text = preset?.id ?? '';
      _label.text = preset?.name ?? '';
      _url.text = preset?.url ?? '';
      _key.text = preset?.id == 'ollama' ? 'ollama' : '';
      _model.clear();
      _status = null;
      _statusSaved = false;
      _savedKey = '';
      _selection = null;
      _editing = false;
      _fetching = preset != null;
    });
    if (preset == null) return;
    try {
      final config = await _service.config(preset.id);
      final ids = await _service.customProvidersStrict();
      if (!mounted || _preset != preset) return;
      if (ids.contains(preset.id) || config.key.isNotEmpty) {
        setState(() {
          _editing = true;
          _savedKey = config.key;
          _key.clear();
          if (config.label.isNotEmpty) _label.text = config.label;
          if (config.url.isNotEmpty) _url.text = config.url;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _status = '现有连接读取失败，请重新选择预设。');
    } finally {
      if (mounted) setState(() => _fetching = false);
    }
  }

  String get _effectiveKey =>
      _key.text.trim().isEmpty ? _savedKey : _key.text.trim();

  Future<void> _manage(WidgetBuilder builder) async {
    await Navigator.of(context).push<void>(MaterialPageRoute(builder: builder));
  }

  @override
  void dispose() {
    for (final controller in [_provider, _label, _url, _key, _model]) {
      controller.dispose();
    }
    super.dispose();
  }

  String? _required(String? value) =>
      value == null || value.trim().isEmpty ? '请填写此项' : null;

  Future<void> _save() async {
    if (_saving || _fetching || !_form.currentState!.validate()) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final provider = _provider.text.trim();
    final model = _model.text.trim();
    final selection = _selection;
    final key = _effectiveKey;
    setState(() {
      _saving = true;
      _status = null;
    });
    String status;
    var saved = false;
    try {
      final result = await _service.saveProviderSetup(
        provider: provider,
        key: key,
        url: _url.text,
        label: _label.text,
        manualModel: model,
        discoveredSelection: selection,
      );
      if (selection != null) {
        status =
            '已启用 ${result.enabledModelCount} 个模型，默认使用 ${result.defaultModelId}';
      } else {
        status = '已保存，默认模型：${result.defaultModelId}';
      }
      saved = true;
      if (_preset != null) {
        _savedKey = key;
        _editing = true;
      }
    } on Object catch (error) {
      // Success, failure, and unverified all clear below. The hub editor
      // keeps a failed draft instead. Never expose exception text: platform
      // errors may contain submitted credentials.
      status = _providerFailureText(error);
    }
    if (!mounted) return;
    _key.clear();
    setState(() {
      _saving = false;
      _status = status;
      _statusSaved = saved;
    });
  }

  Future<void> _fetchModels() async {
    if (_saving || _fetching) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final provider = _provider.text.trim();
    final baseUrl = _url.text.trim();
    final apiKey = _effectiveKey;
    _statusSaved = false;
    if (provider.isEmpty || baseUrl.isEmpty || apiKey.isEmpty) {
      setState(() => _status = '先填写 Provider ID、Base URL 和 API key 再拉取');
      return;
    }
    if (provider.contains(':')) {
      setState(() => _status = 'Provider ID 不能包含冒号');
      return;
    }
    setState(() {
      _fetching = true;
      _statusSaved = false;
      _status = null;
    });
    try {
      final models = await _service.discoverWith(
          provider: provider, baseUrl: baseUrl, apiKey: apiKey);
      if (!mounted) return;
      if (models.isEmpty) {
        setState(() => _status = '未获取到模型列表，请检查 Base URL 与 API key，或稍后重试');
        return;
      }
      setState(() => _fetching = false);
      final selected = await showDialog<DiscoveredSelection>(
        context: context,
        animationStyle: settingsDialogAnimation(context),
        builder: (_) => DiscoveredModelsDialog(models: models),
      );
      if (!mounted || selected == null) return;
      setState(() {
        _selection = selected;
        _model.text = selected.defaultModel;
      });
    } on Object {
      // Discovery failures may include URLs or credentials; show category only.
      if (mounted) {
        setState(() => _status = '未获取到模型列表，请检查 Base URL 与 API key，或稍后重试');
      }
    } finally {
      if (mounted) setState(() => _fetching = false);
    }
  }

  Widget _field(String id, String label, TextEditingController controller,
      {String? Function(String?)? validator, String? helper, bool secret = false}) {
    final palette = MusePaletteTheme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: MuseSpacing.s20),
      child: SettingsFieldLabel(
        label: label,
        child: TextFormField(
          key: Key('provider-$id'),
          controller: controller,
          style: MuseTypography.body.copyWith(color: palette.ink),
          enabled: !_saving && !_fetching,
          readOnly: id == 'id' && _preset != null,
          onChanged: (_) {
            if (id != 'label' && _selection != null) {
              setState(() => _selection = null);
            }
          },
          obscureText: secret,
          autocorrect: false,
          enableSuggestions: false,
          enableIMEPersonalizedLearning: !secret,
          validator: validator,
          errorBuilder: settingsFieldError(context),
          decoration: settingsFieldDecoration(context, helper: helper),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final duration = MuseMotion.resolve(context, MuseMotion.state);
    final busy = _saving || _fetching;
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        backgroundColor: palette.canvas,
        appBar: widget.showAppBar ? settingsAppBar(context, '模型服务设置') : null,
        body: SettingsBody(
          child: Column(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(vertical: MuseSpacing.s12),
                  child: Form(
                    key: _form,
                    onChanged: () {
                      if (!_saving && _status != null) {
                        setState(() => _status = null);
                      }
                    },
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          _editing ? '编辑现有 ${_preset!.name} 连接' : '选择服务商或填写自定义连接',
                          style: MuseTypography.cardTitle.copyWith(color: palette.ink),
                        ),
                        const SizedBox(height: MuseSpacing.s8),
                        ChipTheme(
                          data: settingsChipTheme(context),
                          child: Wrap(
                            spacing: MuseSpacing.s8,
                            runSpacing: MuseSpacing.s4,
                            children: [
                              for (final preset in _presets)
                                ChoiceChip(
                                  key: Key('provider-preset-${preset.id}'),
                                  chipAnimationStyle: settingsChipAnimation(context),
                                  materialTapTargetSize: MaterialTapTargetSize.padded,
                                  label: Text(preset.name),
                                  selected: _preset == preset,
                                  onSelected: busy ? null : (_) => _choosePreset(preset),
                                ),
                              ChoiceChip(
                                chipAnimationStyle: settingsChipAnimation(context),
                                materialTapTargetSize: MaterialTapTargetSize.padded,
                                label: const Text('自定义 OpenAI 兼容接口'),
                                selected: _preset == null,
                                onSelected: busy ? null : (_) => _choosePreset(null),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: MuseSpacing.s24),
                        _field('id', 'Provider ID', _provider, validator: (value) {
                          final required = _required(value);
                          if (required != null) return required;
                          return value!.contains(':') ? 'Provider ID 不能包含冒号' : null;
                        }),
                        _field('label', '显示名（可空）', _label),
                        _field('url', 'Base URL', _url, validator: (value) {
                          final required = _required(value);
                          if (required != null) return required;
                          return validateProviderBaseUrl(value!);
                        }, helper: _preset?.id == 'ollama'
                            ? '远程 Ollama 服务需要 HTTPS，本机回环可以使用 HTTP。'
                            : '填写服务基础地址，不含 /chat/completions。'),
                        _field('key', 'API key', _key,
                            validator: (_) => _required(_effectiveKey),
                            secret: true,
                            helper: _preset?.id == 'ollama'
                                ? '本地无鉴权服务会忽略占位凭据 ollama。'
                                : _editing
                                    ? '留空使用已保存的密钥。'
                                    : '密钥安全存储。'),
                        OutlinedButton(
                          key: const Key('provider-fetch-models'),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(44, 48),
                            side: BorderSide.none,
                            backgroundColor: palette.surface2,
                            foregroundColor: palette.ink,
                            animationDuration: duration,
                          ),
                          onPressed: busy ? null : _fetchModels,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              if (_fetching) ...[
                                SizedBox.square(
                                  dimension: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: palette.ink2,
                                  ),
                                ),
                                const SizedBox(width: MuseSpacing.s8),
                              ],
                              Flexible(child: Text(_fetching ? '拉取中…' : '拉取模型列表')),
                            ],
                          ),
                        ),
                        const SizedBox(height: MuseSpacing.s20),
                        _field('model', '模型 ID', _model, validator: _required),
                        if (_selection case final selection?)
                          Text('已选 ${selection.models.length} 个模型 · 默认 ${selection.defaultModel}',
                              style: MuseTypography.body.copyWith(color: palette.ink2)),
                        if (widget.manageProviders case final manage?)
                          TextButton(
                            onPressed: busy ? null : () => _manage(manage),
                            child: const Text('管理接入点'),
                          ),
                        if (widget.manageModels case final manage?)
                          TextButton(
                            onPressed: busy ? null : () => _manage(manage),
                            child: const Text('管理模型与默认模型'),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              if (_status case final status?)
                SettingsStatus(status,
                    textKey: const Key('provider-status'),
                    colors: _statusSaved ? palette.ok : palette.warn),
              SettingsActionBar(
                child: FilledButton(
                  key: const Key('provider-save'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(44, 48),
                    animationDuration: duration,
                  ),
                  onPressed: busy ? null : _save,
                  child: Text(_saving ? '保存中…' : '保存并设为默认模型'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> enableDiscoveredModels(ProviderSettingsService service,
    String provider, DiscoveredSelection selection) async {
  final models = selection.models.toSet();
  if (models.isEmpty || !models.contains(selection.defaultModel)) {
    throw const FormatException('Invalid model selection');
  }
  final defaultId = '$provider:${selection.defaultModel}';
  // If the registry is empty, its native first-entry default is also the
  // explicit user choice. The final write still verifies the designated model.
  await service.addDiscoveredModels(provider, [
    selection.defaultModel,
    ...models.where((name) => name != selection.defaultModel),
  ]);
  final ids = models.map((name) => '$provider:$name').toSet();
  for (final id in ids) {
    await service.setModelEnabled(id, true);
  }
  await service.selectModel(defaultId);
  final entries = await service.modelsStrict();
  final persistedDefault = await service.defaultModelStrict();
  final enabled = entries
      .where((entry) => entry['enabled'] == true)
      .map((entry) => entry['id'])
      .toSet();
  if (!enabled.containsAll(ids) || persistedDefault != defaultId) {
    throw StateError('Discovered models could not be verified');
  }
}

class DiscoveredModelsDialog extends StatefulWidget {
  final List<String> models;
  const DiscoveredModelsDialog({super.key, required this.models});

  @override
  State<DiscoveredModelsDialog> createState() => _DiscoveredModelsDialogState();
}

class _DiscoveredModelsDialogState extends State<DiscoveredModelsDialog> {
  final _selected = <String>{};
  String? _default;

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final duration = MuseMotion.resolve(context, MuseMotion.state);
    return AlertDialog(
      backgroundColor: palette.surface,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(borderRadius: MuseRadii.cardBorder),
      title: Text('选择模型',
          style: MuseTypography.sectionTitle.copyWith(color: palette.ink)),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final model in widget.models.toSet())
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _selected.contains(model),
                  materialTapTargetSize: MaterialTapTargetSize.padded,
                  title: Text(model,
                      style: MuseTypography.body.copyWith(color: palette.ink)),
                  onChanged: (checked) => setState(() {
                    if (checked == true) {
                      _selected.add(model);
                      _default ??= model;
                    } else {
                      _selected.remove(model);
                      if (_default == model) _default = _selected.firstOrNull;
                    }
                  }),
                ),
              if (_default != null) ...[
                const SizedBox(height: MuseSpacing.s8),
                SettingsFieldLabel(
                  label: '默认模型',
                  child: DropdownButtonFormField<String>(
                    key: ValueKey(_default),
                    decoration: settingsFieldDecoration(context),
                    initialValue: _default,
                    isExpanded: true,
                    items: [
                      for (final model in _selected)
                        DropdownMenuItem(
                          value: model,
                          child: Text(model, overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    onChanged: (model) => setState(() => _default = model),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          style: TextButton.styleFrom(
            minimumSize: const Size(44, 44),
            visualDensity: VisualDensity.standard,
            foregroundColor: palette.ink2,
            animationDuration: duration,
          ),
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            minimumSize: const Size(44, 44),
            visualDensity: VisualDensity.standard,
            backgroundColor: palette.ink,
            foregroundColor: palette.canvas,
            animationDuration: duration,
          ),
          onPressed: _default == null
              ? null
              : () => Navigator.pop(
                  context, (models: _selected.toList(), defaultModel: _default!)),
          child: const Text('确认所选模型'),
        ),
      ],
    );
  }
}
