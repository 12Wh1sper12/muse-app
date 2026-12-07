part of 'settings_hub_page.dart';

class ModelListPage extends StatefulWidget {
  final ProviderSettingsService? service;
  const ModelListPage({super.key, this.service});
  @override
  State<ModelListPage> createState() => _ModelListPageState();
}

class _ModelListPageState extends State<ModelListPage> {
  late final ProviderSettingsService service =
      widget.service ?? ProviderSettingsService();
  List<Map<String, dynamic>> entries = const [];
  String defaultModel = '';
  List<String> providers = const [];
  bool loading = true;
  bool saving = false;
  bool readFailed = false;
  String? notice;

  bool get canOperate => !loading && !saving && !readFailed;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    setState(() {
      loading = true;
      notice = null;
    });
    try {
      final values = await Future.wait([
        service.modelsStrict(),
        service.defaultModelStrict(),
        service.customProvidersStrict()
      ]);
      if (!mounted) return;
      setState(() {
        entries = List<Map<String, dynamic>>.from(values[0] as List);
        defaultModel = values[1] as String;
        providers = List<String>.from(values[2] as List);
        loading = false;
        readFailed = false;
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        entries = const [];
        defaultModel = '';
        providers = const [];
        loading = false;
        readFailed = true;
        notice = _errorText;
      });
    }
  }

  Future<void> _select(String id) async {
    await _saveModel(() => service.selectModel(id, enabled: true));
  }

  Future<void> _setEnabled(String id, bool enabled) async {
    await _saveModel(() => service.setModelEnabled(id, enabled));
  }

  Future<void> _saveModel(Future<void> Function() action) async {
    if (!canOperate) return;
    setState(() {
      saving = true;
      notice = null;
    });
    try {
      await action();
      if (!mounted) return;
      await _reload();
    } on Object catch (error) {
      if (mounted) setState(() => notice = _reportedSaveText(error));
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> _remove(Map<String, dynamic> entry) async {
    final ok = await showDialog<bool>(
        context: context,
        animationStyle: settingsDialogAnimation(context),
        builder: (context) => AlertDialog(
              backgroundColor: MusePaletteTheme.of(context).surface,
              surfaceTintColor: Colors.transparent,
              title: const Text('删除模型？'),
              content: Text('将删除 ${entry['id']}，此操作不可恢复。'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('取消')),
                FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(44, 44),
                      animationDuration: MuseMotion.resolve(context, MuseMotion.state),
                      backgroundColor: MusePaletteTheme.of(context).danger.mark,
                      foregroundColor: dangerActionForeground(context),
                    ),
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('确认删除')),
              ],
            ));
    if (ok != true) return;
    await _saveModel(() => service.removeModel(entry['id'] as String));
  }

  Future<void> _manual() async {
    final provider =
        ValueNotifier<String>(providers.isEmpty ? '' : providers.first);
    final model = TextEditingController();
    final result = await showDialog<bool>(
        context: context,
        animationStyle: settingsDialogAnimation(context),
        builder: (context) => AlertDialog(
              backgroundColor: MusePaletteTheme.of(context).surface,
              surfaceTintColor: Colors.transparent,
              shape: const RoundedRectangleBorder(borderRadius: MuseRadii.cardBorder),
              scrollable: true,
              title: const Text('手动添加（添加并设为默认）'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SettingsFieldLabel(
                    label: 'Provider',
                    child: ValueListenableBuilder<String>(
                      valueListenable: provider,
                      builder: (context, value, _) =>
                          DropdownButtonFormField<String>(
                            isExpanded: true,
                            initialValue: value.isEmpty ? null : value,
                            items: providers
                                .map((p) =>
                                    DropdownMenuItem(value: p, child: Text(p)))
                                .toList(),
                            onChanged: providers.isEmpty
                                ? null
                                : (v) => provider.value = v ?? '',
                            decoration: settingsFieldDecoration(context),
                          ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  SettingsFieldLabel(
                    label: '模型 ID',
                    child: TextField(
                      key: const Key('manual-model'),
                      controller: model,
                      decoration: settingsFieldDecoration(context),
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('取消')),
                FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(44, 44),
                      animationDuration: MuseMotion.resolve(context, MuseMotion.state),
                    ),
                    child: const Text('添加并设为默认')),
              ],
            ));
    if (result != true) {
      return;
    }
    if (!mounted || !canOperate) return;
    setState(() => saving = true);
    try {
      if (provider.value.isEmpty || model.text.trim().isEmpty) {
        throw const FormatException();
      }
      await service.addManualModel(provider.value, model.text);
      await _reload();
    } on FormatException {
      if (mounted) setState(() => notice = '请填写 Provider 和模型 ID。');
    } on SettingsWriteException catch (error) {
      if (mounted) setState(() => notice = _reportedSaveText(error));
    } on StateError catch (error) {
      if (mounted) {
        setState(() => notice = error.message == 'Model already exists'
            ? '该模型已存在，未重复添加。'
            : _ambiguousSaveText);
      }
    } on Object catch (error) {
      if (mounted) setState(() => notice = _reportedSaveText(error));
    } finally {
      if (mounted) setState(() => saving = false);
      // The dialog route owns the active field subtree until its pop
      // transition completes; controllers are short-lived and intentionally
      // left to that route lifecycle here.
    }
  }

  Future<void> _discoverImport() async {
    if (providers.isEmpty) {
      setState(() => notice = '请先配置 Provider。');
      return;
    }
    final provider = ValueNotifier<String>(providers.first);
    final selected = <String>{};
    final models = await showDialog<List<String>>(
        context: context,
        animationStyle: settingsDialogAnimation(context),
        builder: (context) => _DiscoverDialog(
            providers: providers,
            provider: provider,
            service: service,
            selected: selected));
    final selectedProvider = provider.value;
    if (models == null || models.isEmpty) return;
    if (!mounted || !canOperate) return;
    setState(() => saving = true);
    try {
      final chosen =
          await service.addDiscoveredModels(selectedProvider, models);
      await _reload();
      if (mounted && chosen == 0) setState(() => notice = '所选模型均已存在，未新增。');
    } on FormatException {
      if (mounted) setState(() => notice = '所选模型包含无效 id，整批未导入。');
    } on SettingsWriteException catch (error) {
      if (mounted) setState(() => notice = _discoverImportNotice(error));
    } on Object {
      if (mounted) setState(() => notice = '未获取到模型列表');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final duration = MuseMotion.resolve(context, MuseMotion.state);
    final secondary = OutlinedButton.styleFrom(
      minimumSize: const Size(44, 44),
      side: BorderSide.none,
      foregroundColor: palette.ink,
      backgroundColor: palette.surface2,
      animationDuration: duration,
    );
    return Scaffold(
      backgroundColor: palette.canvas,
      appBar: settingsAppBar(context, '模型列表'),
      body: SettingsBody(
        child: loading
            ? const Center(child: CircularProgressIndicator())
            : RefreshIndicator(
                onRefresh: () async {
                  if (!saving) await _reload();
                },
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.only(top: MuseSpacing.s12, bottom: MuseSpacing.s32),
                  children: [
                    if (notice case final message?) ...[
                      SettingsStatus(message,
                          textKey: const Key('model-list-notice'),
                          colors: palette.warn),
                      OutlinedButton(
                        key: const Key('model-list-retry'),
                        style: secondary,
                        onPressed: saving ? null : _reload,
                        child: const Text('重新加载'),
                      ),
                      const SizedBox(height: MuseSpacing.s12),
                    ],
                    Wrap(
                      spacing: MuseSpacing.s8,
                      runSpacing: MuseSpacing.s8,
                      children: [
                        FilledButton.tonal(
                          key: const Key('model-manual-add'),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(44, 44),
                            animationDuration: duration,
                          ),
                          onPressed: canOperate ? _manual : null,
                          child: const Text('手动添加（添加并设为默认）'),
                        ),
                        OutlinedButton(
                          key: const Key('model-discover-import'),
                          style: secondary,
                          onPressed: canOperate ? _discoverImport : null,
                          child: const Text('发现导入'),
                        ),
                      ],
                    ),
                    const SizedBox(height: MuseSpacing.s16),
                    if (notice == null && entries.isEmpty)
                      const Text('尚未添加模型。'),
                    for (final entry in entries) ...[
                      _modelRow(entry, palette, duration),
                      const SizedBox(height: MuseSpacing.s12),
                    ],
                  ],
                ),
              ),
      ),
    );
  }

  Widget _modelRow(Map<String, dynamic> entry, MusePaletteTheme palette,
      Duration duration) {
    final id = entry['id'] as String;
    final selected = id == defaultModel;
    final enabled = entry['enabled'] == true;
    final subtitle = '${entry['provider']} · ${entry['model']} · '
        '${selected ? '当前默认模型 · ' : ''}${enabled ? '已启用' : '未启用'}';
    return MuseSurfaceBox(
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              key: Key('model-row-$id'),
              title: Text(id,
                  style: MuseTypography.cardTitle.copyWith(color: palette.ink)),
              subtitle: Row(
                children: [
                  if (selected) ...[
                    Icon(Icons.check_circle_outline, size: 16, color: palette.ok.mark),
                    const SizedBox(width: MuseSpacing.s4),
                  ],
                  Expanded(
                    child: Text(subtitle,
                        style: MuseTypography.label.copyWith(
                            color: selected ? palette.ok.fg : palette.ink2)),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                  MuseSpacing.s16, 0, MuseSpacing.s16, MuseSpacing.s8),
              child: Wrap(
                spacing: MuseSpacing.s4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Switch(
                    key: Key('model-enabled-$id'),
                    materialTapTargetSize: MaterialTapTargetSize.padded,
                    value: enabled,
                    onChanged: canOperate ? (value) => _setEnabled(id, value) : null,
                  ),
                  if (!selected)
                    TextButton(
                      key: Key('model-select-$id'),
                      style: TextButton.styleFrom(
                        minimumSize: const Size(44, 44),
                        animationDuration: duration,
                      ),
                      onPressed: canOperate ? () => _select(id) : null,
                      child: const Text('设为默认'),
                    ),
                  IconButton(
                    key: Key('model-delete-$id'),
                    tooltip: '删除',
                    style: IconButton.styleFrom(
                      minimumSize: const Size(44, 44),
                      foregroundColor: palette.danger.fg,
                      animationDuration: duration,
                    ),
                    onPressed: canOperate ? () => _remove(entry) : null,
                    icon: const Icon(Icons.delete_outline),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DiscoverDialog extends StatefulWidget {
  final List<String> providers;
  final ValueNotifier<String> provider;
  final ProviderSettingsService service;
  final Set<String> selected;
  const _DiscoverDialog(
      {required this.providers,
      required this.provider,
      required this.service,
      required this.selected});
  @override
  State<_DiscoverDialog> createState() => _DiscoverDialogState();
}

class _DiscoverDialogState extends State<_DiscoverDialog> {
  List<String> models = const [];
  bool loading = false;
  String? notice;
  Future<void> _load() async {
    setState(() {
      loading = true;
      models = const [];
      widget.selected.clear();
      notice = null;
    });
    try {
      models = await widget.service.discover(widget.provider.value);
      if (models.isEmpty) notice = '未获取到模型列表';
    } on Object {
      models = [];
      notice = '未获取到模型列表';
    }
    if (mounted) setState(() => loading = false);
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        backgroundColor: MusePaletteTheme.of(context).surface,
        surfaceTintColor: Colors.transparent,
        title: const Text('发现导入'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SettingsFieldLabel(
                  label: 'Provider',
                  child: ValueListenableBuilder<String>(
                    valueListenable: widget.provider,
                    builder: (context, value, _) =>
                        DropdownButtonFormField<String>(
                          isExpanded: true,
                          initialValue: value,
                          items: widget.providers
                              .map((p) =>
                                  DropdownMenuItem(value: p, child: Text(p)))
                              .toList(),
                          onChanged: loading
                              ? null
                              : (v) {
                                  if (v == null) return;
                                  widget.selected.clear();
                                  widget.provider.value = v;
                                  _load();
                                },
                          decoration: settingsFieldDecoration(context),
                        ),
                  ),
                ),
                const SizedBox(height: 12),
                if (loading) const CircularProgressIndicator(),
                if (!loading && notice != null) Text(notice!),
                for (final model in models)
                  CheckboxListTile(
                      value: widget.selected.contains(model),
                      onChanged: (value) => setState(() {
                            if (value == true) {
                              widget.selected.add(model);
                            } else {
                              widget.selected.remove(model);
                            }
                          }),
                      title: Text(model),
                      materialTapTargetSize: MaterialTapTargetSize.padded),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(
              onPressed: loading
                  ? null
                  : () => Navigator.pop(
                      context,
                      widget.selected
                          .where((model) => models.contains(model))
                          .toList()),
              style: FilledButton.styleFrom(
                minimumSize: const Size(44, 44),
                animationDuration: MuseMotion.resolve(context, MuseMotion.state),
              ),
              child: const Text('导入所选')),
        ],
      );
}
