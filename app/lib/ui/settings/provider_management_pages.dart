part of 'settings_hub_page.dart';

class ProviderListPage extends StatefulWidget {
  final ProviderSettingsService? service;
  const ProviderListPage({super.key, this.service});
  @override
  State<ProviderListPage> createState() => _ProviderListPageState();
}

class _ProviderListPageState extends State<ProviderListPage> {
  late final ProviderSettingsService service =
      widget.service ?? ProviderSettingsService();
  List<_ProviderRow> rows = const [];
  bool loading = true;
  bool readFailed = false;
  String? notice;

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
      final names = await service.customProvidersStrict();
      final next = <_ProviderRow>[];
      for (final name in names) {
        final config = await service.config(name);
        next.add(_ProviderRow(
            id: name,
            label: config.label,
            url: config.url,
            configured: config.key.isNotEmpty));
      }
      if (!mounted) return;
      setState(() {
        rows = next;
        loading = false;
        readFailed = false;
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        rows = const [];
        loading = false;
        readFailed = true;
        notice = _errorText;
      });
    }
  }

  Future<void> _add() async {
    await Navigator.of(context).push<void>(MaterialPageRoute(
        settings: const RouteSettings(name: '/settings/providers/add'),
        builder: (_) => ProviderSettingsPage(service: service)));
    if (mounted) await _reload();
  }

  Future<void> _edit(_ProviderRow row) async {
    await Navigator.of(context).push<void>(MaterialPageRoute(
        settings: const RouteSettings(name: '/settings/providers/edit'),
        builder: (_) =>
            ProviderEditorPage(provider: row.id, service: service)));
    if (mounted) await _reload();
  }

  Future<void> _delete(_ProviderRow row) async {
    final confirmed = await showDialog<bool>(
        context: context,
        animationStyle: settingsDialogAnimation(context),
        builder: (context) => AlertDialog(
              title: Text('删除 ${row.label.isEmpty ? row.id : row.label}？'),
              content: const Text(
                  '删除后不可恢复：API key、Base URL 与显示名将被清除；模型条目需在『模型列表』中单独删除。'),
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
    if (confirmed != true) return;
    try {
      await service.deleteCustom(row.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Provider 已删除。')));
      await _reload();
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => notice = _reportedSaveText(error));
    }
  }

  Future<void> _discover(_ProviderRow row) async {
    final result = await showDialog<String>(
        context: context,
        animationStyle: settingsDialogAnimation(context),
        builder: (context) => AlertDialog(
              title: const Text('测试连接'),
              content: Text(
                  '将向该服务发送一次真实请求。\n\n${row.url.isEmpty ? 'Base URL 未设置' : row.url}'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('取消')),
                FilledButton(
                    onPressed: () => Navigator.pop(context, row.id),
                    child: const Text('继续')),
              ],
            ));
    if (result == null) return;
    try {
      final models = await service.discover(row.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content:
              Text(models.isEmpty ? '未获取到模型列表' : '获取到 ${models.length} 个模型')));
    } on Object {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('未获取到模型列表')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final duration = MuseMotion.resolve(context, MuseMotion.state);
    final secondary = OutlinedButton.styleFrom(
      minimumSize: const Size(44, 44),
      side: BorderSide.none,
      backgroundColor: palette.surface2,
      foregroundColor: palette.ink,
      animationDuration: duration,
    );
    return Scaffold(
      backgroundColor: palette.canvas,
      appBar: settingsAppBar(context, 'Provider 列表'),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('provider-add'),
        backgroundColor: palette.ink,
        foregroundColor: palette.canvas,
        elevation: 0,
        onPressed: (loading || readFailed) ? null : _add,
        icon: const Icon(Icons.add),
        label: const Text('添加 Provider'),
      ),
      body: SettingsBody(
        child: loading
            ? const Center(child: CircularProgressIndicator())
            : RefreshIndicator(
                onRefresh: _reload,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.only(top: MuseSpacing.s12, bottom: 96),
                  children: [
                    if (notice case final message?) ...[
                      SettingsStatus(message,
                          textKey: const Key('provider-list-notice'),
                          colors: palette.warn),
                      OutlinedButton(
                        key: const Key('provider-list-retry'),
                        style: secondary,
                        onPressed: _reload,
                        child: const Text('重新加载'),
                      ),
                      const SizedBox(height: MuseSpacing.s12),
                    ],
                    if (notice == null && rows.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: MuseSpacing.s32),
                        child: Text('尚未配置 Provider。'),
                      ),
                    for (final row in rows)
                      Card(
                        elevation: 0,
                        color: palette.surface,
                        surfaceTintColor: Colors.transparent,
                        shape: const RoundedRectangleBorder(borderRadius: MuseRadii.cardBorder),
                        margin: const EdgeInsets.only(bottom: MuseSpacing.s12),
                        child: Padding(
                          padding: const EdgeInsets.all(MuseSpacing.s16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('${row.id} · ${row.label.isEmpty ? row.id : row.label}',
                                  style: MuseTypography.cardTitle.copyWith(color: palette.ink)),
                              const SizedBox(height: MuseSpacing.s4),
                              Text(
                                  '${row.url.isEmpty ? 'Base URL 未设置' : row.url}\n'
                                  'API key：${row.configured ? '已配置' : '未配置'}',
                                  style: MuseTypography.label.copyWith(color: palette.ink2)),
                              const SizedBox(height: MuseSpacing.s8),
                              Wrap(
                                spacing: MuseSpacing.s8,
                                runSpacing: MuseSpacing.s4,
                                children: [
                                  OutlinedButton(
                                    key: Key('provider-edit-${row.id}'),
                                    style: secondary,
                                    onPressed: () => _edit(row),
                                    child: const Text('编辑'),
                                  ),
                                  OutlinedButton(
                                    key: Key('provider-test-${row.id}'),
                                    style: secondary,
                                    onPressed: () => _discover(row),
                                    child: const Text('连接测试'),
                                  ),
                                  TextButton(
                                    key: Key('provider-delete-${row.id}'),
                                    style: TextButton.styleFrom(minimumSize: const Size(44, 44),
                                        foregroundColor: palette.danger.fg,
                                        animationDuration: duration),
                                    onPressed: () => _delete(row),
                                    child: const Text('删除'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
      ),
    );
  }
}

class _ProviderRow {
  final String id, label, url;
  final bool configured;
  const _ProviderRow(
      {required this.id,
      required this.label,
      required this.url,
      required this.configured});
}

class ProviderEditorPage extends StatefulWidget {
  final String provider;
  final ProviderSettingsService? service;
  const ProviderEditorPage({super.key, required this.provider, this.service});
  @override
  State<ProviderEditorPage> createState() => _ProviderEditorPageState();
}

class _ProviderEditorPageState extends State<ProviderEditorPage> {
  late final ProviderSettingsService service =
      widget.service ?? ProviderSettingsService();
  final form = GlobalKey<FormState>();
  late final id = TextEditingController(text: widget.provider);
  final label = TextEditingController();
  final url = TextEditingController();
  final key = TextEditingController();
  String existingKey = '';
  bool loading = true, saving = false, loadedOk = false;
  String? status;
  bool saved = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        loading = true;
        status = null;
        saved = false;
      });
    }
    try {
      final config = await service.config(widget.provider);
      existingKey = config.key;
      label.text = config.label;
      url.text = config.url;
      loadedOk = true;
      status = null;
    } on Object {
      loadedOk = false;
      status = _errorText;
    }
    if (mounted) setState(() => loading = false);
  }

  String? _required(String? value) =>
      value == null || value.trim().isEmpty ? '请填写此项' : null;

  String? _urlValidator(String? value) {
    final required = _required(value);
    if (required != null) return required;
    return validateProviderBaseUrl(value!);
  }

  Future<void> _save() async {
    if (!loadedOk || saving) return;
    if (!form.currentState!.validate()) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      saving = true;
      status = null;
      saved = false;
    });
    try {
      final storedKey = key.text.isEmpty ? existingKey : key.text;
      await service.saveConfig(widget.provider,
          key: storedKey, url: url.text, customLabel: label.text);
      if (!mounted) return;
      existingKey = storedKey;
      key.clear();
      setState(() {
        status = '已保存';
        saved = true;
      });
    } on Object catch (error) {
      // Failure and unverified keep this draft. existingKey changes only
      // after a confirmed save. This page does not clear the key the way
      // ProviderSettingsPage does.
      if (mounted) setState(() => status = _reportedSaveText(error));
    } finally {
      if (mounted) {
        setState(() => saving = false);
      }
    }
  }

  @override
  void dispose() {
    for (final c in [id, label, url, key]) {
      c.dispose();
    }
    super.dispose();
  }

  Widget _field(Key fieldKey, String fieldLabel, TextEditingController controller,
      {bool readOnly = false, bool secret = false, String? helper,
      String? Function(String?)? validator}) {
    final palette = MusePaletteTheme.of(context);
    return SettingsFieldLabel(
      label: fieldLabel,
      child: TextFormField(
        key: fieldKey,
        controller: controller,
        style: MuseTypography.body.copyWith(color: palette.ink),
        readOnly: readOnly,
        obscureText: secret,
        autocorrect: !secret,
        enableSuggestions: !secret,
        enableIMEPersonalizedLearning: !secret,
        validator: validator,
        errorBuilder: settingsFieldError(context),
        decoration: settingsFieldDecoration(context, helper: helper),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final duration = MuseMotion.resolve(context, MuseMotion.state);
    return Scaffold(
      backgroundColor: palette.canvas,
      appBar: settingsAppBar(context, '编辑 Provider'),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : SettingsBody(
              child: Column(
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(vertical: MuseSpacing.s12),
                      child: Form(
                        key: form,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _field(const Key('provider-edit-id'), 'Provider ID', id, readOnly: true),
                            const SizedBox(height: MuseSpacing.s16),
                            _field(const Key('provider-edit-label'), '显示名（可空）', label),
                            const SizedBox(height: MuseSpacing.s16),
                            _field(const Key('provider-edit-url'), 'Base URL', url,
                                validator: _urlValidator,
                                helper: 'HTTP(S)，不含凭据、查询参数或片段。'),
                            const SizedBox(height: MuseSpacing.s16),
                            _field(const Key('provider-edit-key'), 'API key（重新输入）', key,
                                secret: true,
                                helper: '留空＝保持现有 key；密钥不会回填。'),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (status case final message?)
                    SettingsStatus(message,
                        textKey: const Key('provider-edit-status'),
                        colors: saved ? palette.ok : palette.warn),
                  if (!loadedOk)
                    OutlinedButton(
                      key: const Key('provider-edit-retry'),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(44, 44),
                        side: BorderSide.none,
                        backgroundColor: palette.surface2,
                        foregroundColor: palette.ink,
                        animationDuration: duration,
                      ),
                      onPressed: _load,
                      child: const Text('重试加载'),
                    ),
                  SettingsActionBar(
                    child: FilledButton(
                      key: const Key('provider-edit-save'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(44, 48),
                        animationDuration: duration,
                      ),
                      onPressed: saving || !loadedOk ? null : _save,
                      child: Text(saving ? '保存中…' : '保存'),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}
