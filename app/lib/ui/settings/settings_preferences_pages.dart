part of 'settings_hub_page.dart';

class GlobalParamsPage extends StatefulWidget {
  final ProviderSettingsService? service;
  const GlobalParamsPage({super.key, this.service});
  @override
  State<GlobalParamsPage> createState() => _GlobalParamsPageState();
}

class _GlobalParamsPageState extends State<GlobalParamsPage> {
  late final ProviderSettingsService service =
      widget.service ?? ProviderSettingsService();
  final temperature = TextEditingController();
  final topP = TextEditingController();
  final maxTokens = TextEditingController();
  final form = GlobalKey<FormState>();
  bool loading = true, saving = false;
  bool unset = false;
  String? status;
  bool saved = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final values = await service.globalParams();
      unset = values.isEmpty;
      temperature.text = values['temperature']?.toString() ?? '';
      topP.text = values['top_p']?.toString() ?? '';
      maxTokens.text = values['max_tokens']?.toString() ?? '';
    } on Object {
      status = _errorText;
    }
    if (mounted) setState(() => loading = false);
  }

  String? _temperature(String? value) {
    if (value == null || value.trim().isEmpty) return null;
    final parsed = double.tryParse(value.trim());
    return parsed == null || !parsed.isFinite || parsed < 0 || parsed > 2
        ? '请输入 0–2 之间的数值'
        : null;
  }

  String? _topP(String? value) {
    if (value == null || value.trim().isEmpty) return null;
    final parsed = double.tryParse(value.trim());
    return parsed == null || !parsed.isFinite || parsed < 0 || parsed > 1
        ? '请输入 0–1 之间的数值'
        : null;
  }

  String? _tokens(String? value) {
    if (value == null || value.trim().isEmpty) return null;
    final parsed = int.tryParse(value.trim());
    return parsed == null || parsed <= 0 ? '请输入正整数' : null;
  }

  Future<void> _save() async {
    if (!form.currentState!.validate()) return;
    FocusManager.instance.primaryFocus?.unfocus();
    saved = false;
    if (temperature.text.trim().isEmpty ||
        topP.text.trim().isEmpty ||
        maxTokens.text.trim().isEmpty) {
      setState(() => status = '三项需同时填写后才能保存。');
      return;
    }
    final t = double.tryParse(temperature.text.trim());
    final p = double.tryParse(topP.text.trim());
    final m = int.tryParse(maxTokens.text.trim());
    if (t == null ||
        !t.isFinite ||
        t < 0 ||
        t > 2 ||
        p == null ||
        !p.isFinite ||
        p < 0 ||
        p > 1 ||
        m == null ||
        m <= 0) {
      setState(
          () => status = '请输入合法值：temperature 0–2、top_p 0–1、max_tokens 正整数。');
      return;
    }
    setState(() {
      saving = true;
      status = null;
    });
    try {
      await service.saveGlobalParams(temperature: t, topP: p, maxTokens: m);
      final readback = await service.globalParams();
      if (readback['temperature'] != t ||
          readback['top_p'] != p ||
          readback['max_tokens'] != m) {
        throw StateError('readback');
      }
      if (mounted) {
        setState(() {
          unset = false;
          saved = true;
          status = '全局参数已保存并重新读取确认。';
        });
      }
    } on Object catch (error) {
      if (mounted) setState(() => status = _globalParamsSaveText(error));
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  void dispose() {
    temperature.dispose();
    topP.dispose();
    maxTokens.dispose();
    super.dispose();
  }

  Widget _field(
    Key fieldKey,
    String name,
    TextEditingController controller,
    String? Function(String?) validator,
    String helper, {
    TextInputType keyboard = const TextInputType.numberWithOptions(decimal: true),
  }) {
    final palette = MusePaletteTheme.of(context);
    return SettingsFieldLabel(
      label: name,
      child: TextFormField(
        key: fieldKey,
        controller: controller,
        style: MuseTypography.body.copyWith(color: palette.ink),
        keyboardType: keyboard,
        validator: validator,
        errorBuilder: settingsFieldError(context),
        decoration: settingsFieldDecoration(context, helper: helper),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    return Scaffold(
      backgroundColor: palette.canvas,
      appBar: settingsAppBar(context, '全局 LLM 参数'),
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
                            Text(
                              '全局参数可被角色卡与会话设置逐级覆盖（全局 → 角色卡 → 会话）。'
                              '已保存的值会预填到输入框；清空任一项后，需三项同时填写才能重新保存。',
                              style: MuseTypography.body.copyWith(color: palette.ink),
                            ),
                            if (unset)
                              Padding(
                                padding: const EdgeInsets.only(top: MuseSpacing.s8),
                                child: Text('当前未设置 · 使用引擎默认值',
                                    style: MuseTypography.caption.copyWith(color: palette.ink3)),
                              ),
                            const SizedBox(height: MuseSpacing.s20),
                            _field(const Key('global-temperature'), 'temperature', temperature, _temperature,
                                '范围：0–2；保存需三项同时填写'),
                            const SizedBox(height: MuseSpacing.s16),
                            _field(const Key('global-top-p'), 'top_p', topP, _topP, '范围：0–1；保存需三项同时填写'),
                            const SizedBox(height: MuseSpacing.s16),
                            _field(const Key('global-max-tokens'), 'max_tokens', maxTokens, _tokens, '正整数；保存需三项同时填写',
                                keyboard: TextInputType.number),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (status case final message?)
                    SettingsStatus(message,
                        textKey: const Key('global-status'),
                        colors: saved ? palette.ok : palette.warn),
                  SettingsActionBar(
                    child: FilledButton(
                      key: const Key('global-save'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(44, 48),
                        animationDuration: MuseMotion.resolve(context, MuseMotion.state),
                      ),
                      onPressed: saving ? null : _save,
                      child: Text(saving ? '保存中…' : '保存'),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

class ReadingPreferencesPage extends StatefulWidget {
  final ChatReadingPreferences? preferences;
  const ReadingPreferencesPage({super.key, this.preferences});
  @override
  State<ReadingPreferencesPage> createState() => _ReadingPreferencesPageState();
}

class _ReadingPreferencesPageState extends State<ReadingPreferencesPage> {
  late final ChatReadingPreferences preferences =
      widget.preferences ?? ChatReadingPreferences.shared;
  double factor = 1;
  bool plain = false, loading = true, saving = false;
  String? status;
  bool saved = false;

  @override
  void initState() {
    super.initState();
    preferences.addListener(_changed);
    _load();
  }

  void _changed() {
    if (!mounted) return;
    setState(() {
      factor = preferences.value.factor;
      plain = preferences.value.plain;
      loading = preferences.loading;
    });
  }

  Future<void> _load() async {
    await preferences.load();
    if (!mounted) return;
    setState(() {
      factor = preferences.value.factor;
      plain = preferences.value.plain;
      loading = false;
      status = preferences.loadNotice;
    });
  }

  Future<void> _save() async {
    setState(() => saving = true);
    final receipt =
        await preferences.save(ChatReadingValue(factor: factor, plain: plain));
    if (!mounted) return;
    setState(() {
      saving = false;
      status = receipt.message;
      saved = receipt.verified;
    });
  }

  @override
  void dispose() {
    preferences.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    return Scaffold(
      backgroundColor: palette.canvas,
      appBar: settingsAppBar(context, '阅读偏好'),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : SettingsBody(
              child: Column(
                children: [
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.symmetric(vertical: MuseSpacing.s12),
                      children: [
                        if (MuseAppearanceScope.maybeOf(context) != null) ...[
                          const MuseSurfaceBox(
                            padding: EdgeInsets.all(MuseSpacing.s16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                ThemePreferenceSelector(),
                                WritingFontScaleSelector(),
                              ],
                            ),
                          ),
                          const SizedBox(height: MuseSpacing.s12),
                        ],
                        MuseSectionGroup(
                          children: [
                            Padding(
                              padding: const EdgeInsets.all(MuseSpacing.s16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('聊天字号', style: MuseTypography.label.copyWith(color: palette.ink2)),
                                  const SizedBox(height: MuseSpacing.s4),
                                  ChipTheme(
                                    data: settingsChipTheme(context),
                                    child: Wrap(
                                      spacing: MuseSpacing.s8,
                                      runSpacing: MuseSpacing.s4,
                                      children: [
                                        for (final option in const [1.0, 1.25, 1.5])
                                          ChoiceChip(
                                            key: Key('reading-factor-$option'),
                                            chipAnimationStyle: settingsChipAnimation(context),
                                            materialTapTargetSize: MaterialTapTargetSize.padded,
                                            selected: factor == option,
                                            onSelected: saving
                                                ? null
                                                : (_) => setState(() => factor = option),
                                            label: Text('${(option * 100).round()}%'),
                                          ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Material(
                              type: MaterialType.transparency,
                              child: SwitchListTile(
                                key: const Key('reading-plain-toggle'),
                                value: plain,
                                onChanged: saving ? null : (value) => setState(() => plain = value),
                                title: Text('纯文本阅读',
                                    style: MuseTypography.body.copyWith(color: palette.ink)),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (status case final message?)
                    SettingsStatus(message,
                        textKey: const Key('reading-preferences-status'),
                        colors: saved ? palette.ok : palette.warn),
                  SettingsActionBar(
                    child: FilledButton(
                      key: const Key('reading-preferences-save'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(44, 48),
                        animationDuration: MuseMotion.resolve(context, MuseMotion.state),
                      ),
                      onPressed: saving ? null : _save,
                      child: Text(saving ? '保存中…' : '保存'),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    return Scaffold(
      backgroundColor: palette.canvas,
      appBar: settingsAppBar(context, '关于 muse'),
      body: SettingsBody(
        child: ListView(
          padding: const EdgeInsets.symmetric(vertical: MuseSpacing.s12),
          children: [
            MuseSurfaceBox(
              padding: const EdgeInsets.all(MuseSpacing.s16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('muse', style: MuseTypography.sectionTitle.copyWith(color: palette.ink)),
                  const SizedBox(height: MuseSpacing.s8),
                  Text('版本 $museAppVersion',
                      style: MuseTypography.label.copyWith(color: palette.ink2)),
                  const SizedBox(height: MuseSpacing.s16),
                  Text('在本地书房里阅读、创作并与角色展开故事。',
                      style: MuseTypography.body.copyWith(color: palette.ink)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
