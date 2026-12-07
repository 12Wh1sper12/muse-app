import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../../api.dart';
import '../../application/editing.dart';
import '../../application/provider_settings.dart';
import '../../core/cards.dart';
import '../components/muse_components.dart';
import '../theme/muse_tokens.dart';
import 'character_widgets.dart';

typedef CardImagePicker = Future<({Uint8List bytes, String ext})?> Function();

Future<({Uint8List bytes, String ext})?> pickCardImage() async {
  const formats = ['png', 'jpg', 'jpeg'];
  final result = await FilePicker.platform.pickFiles(
    type: FileType.custom,
    allowedExtensions: formats,
    withReadStream: true,
  );
  if (result == null) return null;
  final file = result.files.single;
  final ext = file.extension?.toLowerCase();
  if (ext == null || !formats.contains(ext)) {
    throw const FormatException('请选择 PNG 或 JPEG 图片。');
  }
  final limit = maxCardBytesForFormat(ext);
  final tooLarge = FormatException('图片超过 ${limit ~/ (1024 * 1024)} MiB 上限。');
  if (file.size > limit) throw tooLarge;
  final path = file.path;
  final stream =
      file.readStream ?? (path == null ? null : File(path).openRead());
  if (stream == null) {
    throw const FormatException('无法读取所选图片，请重新选择。');
  }
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in stream) {
    if (bytes.length + chunk.length > limit) throw tooLarge;
    bytes.add(chunk);
  }
  if (bytes.isEmpty) throw const FormatException('所选图片为空。');
  return (bytes: bytes.takeBytes(), ext: ext);
}

/// Edits a character's profile, openings, and agent configuration.
class CharacterEditorPage extends StatefulWidget {
  final ApiClient api;
  final String? cardId;
  final String? novelId;
  final CardImagePicker? pickImage;
  final Future<List<Map<String, dynamic>>> Function()? loadModels;

  const CharacterEditorPage({
    super.key,
    required this.api,
    this.cardId,
    this.novelId,
    this.pickImage,
    this.loadModels,
  });

  @override
  State<CharacterEditorPage> createState() => _CharacterEditorPageState();
}

const _allFieldKeys = [
  'name',
  'description',
  'personality',
  'scenario',
  'first_mes',
  'private',
  'mes_example',
  'system_prompt',
  'post_history_instructions',
  'creator',
  'character_version',
  'creator_notes',
];

const _advancedFields = {
  'mes_example': '对话示例',
  'system_prompt': '系统提示',
  'post_history_instructions': '历史后提示',
  'creator': '创作者',
  'character_version': '版本',
  'creator_notes': '创作者说明',
};

class _CharacterEditorPageState extends State<CharacterEditorPage> {
  final fields = {
    for (final key in _allFieldKeys) key: TextEditingController(),
  };
  final alternates = <int, String>{};
  int nextAlternate = 0;
  List<String> originalAlternates = [];
  Map<String, dynamic> original = {};
  Set<String> models = {};
  String model = '';
  String? savedId, error, loadError;
  ({Uint8List bytes, String ext})? avatar;
  bool loading = true, saving = false, picking = false, confirmingDiscard = false;
  int _tab = 0;

  static const _missingName = '请先填写角色名称。';

  bool get busy => loading || saving || picking;

  @override
  void initState() {
    super.initState();
    loadCard();
    loadModels();
  }

  Future<void> loadCard() async {
    setState(() {
      loading = true;
      loadError = null;
    });
    try {
      final id = widget.cardId;
      final detail = id == null ? null : await widget.api.getCardDetail(id);
      if (id != null && (detail == null || detail.data.isEmpty)) {
        throw StateError('没有找到这个角色。');
      }
      if (!mounted) return;
      setState(() {
        original = detail?.data ?? const {};
        for (final entry in fields.entries) {
          entry.value.text = original[entry.key]?.toString() ?? '';
        }
        model = detail?.defaultModelId ?? '';
        final openings = original['alternate_greetings'];
        originalAlternates =
            openings is List ? openings.whereType<String>().toList() : [];
        alternates.clear();
        for (final opening in originalAlternates) {
          alternates[nextAlternate++] = opening;
        }
        loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          loading = false;
          loadError = '无法读取角色资料：$e';
        });
      }
    }
  }

  Future<void> loadModels() async {
    try {
      final entries =
          await (widget.loadModels ?? ProviderSettingsService().models)();
      if (mounted) {
        setState(() {
          models = entries
              .where((entry) => entry['enabled'] == true)
              .map((entry) => entry['id'])
              .whereType<String>()
              .where((id) => id.trim().isNotEmpty)
              .toSet();
        });
      }
    } catch (_) {}
  }

  ({Map<String, dynamic> changes, Set<String> removeKeys}) get patch {
    final changes = <String, dynamic>{};
    final removeKeys = <String>{};
    void updateText(String key, String value) {
      if (value == (original[key]?.toString() ?? '')) return;
      final trimmed = value.trim();
      if (trimmed.isNotEmpty) {
        changes[key] = trimmed;
      } else if (original.containsKey(key)) {
        removeKeys.add(key);
      }
    }

    for (final entry in fields.entries) {
      updateText(entry.key, entry.value.text);
    }
    updateText('default_model_id', model);
    final rawOpenings = alternates.values.toList();
    if (!listEquals(rawOpenings, originalAlternates)) {
      final openings = rawOpenings
          .map((value) => value.trim())
          .where((value) => value.isNotEmpty)
          .toList();
      if (openings.isNotEmpty) {
        changes['alternate_greetings'] = openings;
      } else if (original.containsKey('alternate_greetings')) {
        removeKeys.add('alternate_greetings');
      }
    }
    return (changes: changes, removeKeys: removeKeys);
  }

  bool get dirty =>
      avatar != null ||
      model != (original['default_model_id']?.toString() ?? '') ||
      !listEquals(alternates.values.toList(), originalAlternates) ||
      fields.entries.any(
          (entry) => entry.value.text != (original[entry.key]?.toString() ?? ''));

  Future<void> chooseAvatar() async {
    if (busy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => picking = true);
    try {
      final picked = await (widget.pickImage ?? pickCardImage)();
      if (mounted && picked != null) {
        setState(() {
          avatar = picked;
          error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = '无法读取图片：$e');
    } finally {
      if (mounted) setState(() => picking = false);
    }
  }

  Future<void> save() async {
    if (busy || loadError != null) return;
    if (fields['name']!.text.trim().isEmpty) {
      setState(() => error = _missingName);
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final edits = patch;
      final currentId = savedId ?? widget.cardId;
      if (currentId == null ||
          edits.changes.isNotEmpty ||
          edits.removeKeys.isNotEmpty) {
        final result = await CardEditingService(widget.api).save(
          cardId: currentId,
          novelId: widget.novelId,
          original: original,
          changes: edits.changes,
          removeKeys: edits.removeKeys,
        );
        if (!mounted) return;
        savedId = result['id'] as String;
        original = {...original, ...edits.changes, 'name': result['name']};
        for (final key in edits.removeKeys) {
          original.remove(key);
        }
        for (final entry in fields.entries) {
          entry.value.text = original[entry.key]?.toString() ?? '';
        }
        model = original['default_model_id']?.toString() ?? '';
        final openings = original['alternate_greetings'];
        originalAlternates =
            openings is List ? openings.whereType<String>().toList() : [];
        alternates.clear();
        for (final opening in originalAlternates) {
          alternates[nextAlternate++] = opening;
        }
      } else {
        savedId = currentId;
      }
      final image = avatar;
      if (image != null) {
        final String path;
        try {
          path = await widget.api.setCardAvatar(savedId!, image.bytes, image.ext);
        } catch (e) {
          if (mounted) {
            setState(() => error = '角色文字已保存，图片上传失败。请更换图片或再次保存以重试。\n$e');
          }
          return;
        }
        final file = await widget.api.cardAvatarFile(path);
        if (file != null) {
          MuseMediaRevisions.bumpPath(file.path);
          await FileImage(file).evict();
        }
      }
      if (mounted) Navigator.pop(context, savedId);
    } catch (e) {
      if (mounted) setState(() => error = '角色保存失败：$e');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> confirmDiscard() async {
    if (saving || confirmingDiscard || !dirty) return;
    FocusManager.instance.primaryFocus?.unfocus();
    confirmingDiscard = true;
    final palette = MusePaletteTheme.of(context);
    try {
      final discard = await showDialog<bool>(
        context: context,
        animationStyle: museFormDialogAnimation(context),
        builder: (context) => AlertDialog(
          backgroundColor: palette.surface,
          surfaceTintColor: Colors.transparent,
          shape: const RoundedRectangleBorder(borderRadius: MuseRadii.cardBorder),
          titleTextStyle: MuseTypography.sectionTitle.copyWith(color: palette.ink),
          scrollable: true,
          title: const Text('放弃未保存的修改？'),
          actions: [
            TextButton(
              style: museFormButtonStyle(context),
              onPressed: () => Navigator.pop(context, false),
              child: const Text('继续编辑'),
            ),
            FilledButton(
              style: museFormButtonStyle(context, primary: true),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('放弃'),
            ),
          ],
        ),
      );
      if (mounted && discard == true) Navigator.pop(context, savedId);
    } finally {
      confirmingDiscard = false;
    }
  }

  Widget _groupedField(
    String key,
    String label, {
    int minLines = 2,
    int maxLines = 6,
    String? hint,
  }) {
    final palette = MusePaletteTheme.of(context);
    return Padding(
      padding: const EdgeInsets.all(MuseSpacing.s12),
      child: museFieldLabel(
        context,
        label: label,
        child: TextField(
          key: Key('character-field-${key.replaceAll('_', '-')}'),
          controller: fields[key],
          enabled: !busy,
          minLines: minLines,
          maxLines: maxLines,
          onChanged: (_) => setState(() {}),
          style: MuseTypography.body.copyWith(color: palette.ink),
          decoration: museFieldDecoration(context, hint: hint),
        ),
      ),
    );
  }

  Widget _modelDropdown() {
    final palette = MusePaletteTheme.of(context);
    final stored = original['default_model_id']?.toString() ?? '';
    return MuseSurfaceBox(
      padding: const EdgeInsets.all(MuseSpacing.s12),
      child: museFieldLabel(
        context,
        label: '默认模型',
        child: DropdownButtonFormField<String>(
          key: const Key('character-field-default-model'),
          initialValue: model,
          isExpanded: true,
          dropdownColor: palette.surface,
          style: MuseTypography.body.copyWith(color: palette.ink),
          decoration: museFieldDecoration(context),
          items: [
            for (final id in {
              '',
              ...models,
              if (stored.isNotEmpty) stored,
              if (model.isNotEmpty) model,
            })
              DropdownMenuItem(
                value: id,
                child: Text(
                  id.isEmpty
                      ? '跟随全局默认'
                      : models.contains(id) ? id : '$id（未启用）',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: busy ? null : (value) => setState(() => model = value ?? ''),
        ),
      ),
    );
  }

  Widget _identity(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final image = avatar;
    final name = fields['name']!;
    var decoration = museFieldDecoration(context);
    if (error == _missingName) {
      decoration = decoration.copyWith(
        enabledBorder: decoration.errorBorder,
        focusedBorder: decoration.focusedErrorBorder,
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: MuseSpacing.s12),
      child: Row(
        children: [
          MuseTouchTarget(
            key: const Key('character-pick-avatar'),
            onTap: busy ? null : chooseAvatar,
            semanticLabel: '选择或更换角色图片',
            tooltip: '选择或更换角色图片',
            child: image == null
                ? CharacterAvatar(
                    api: widget.api,
                    cardId: savedId ?? widget.cardId ?? 'draft',
                    name: name.text,
                    path: original['avatar'] as String?,
                    size: 64,
                    showEmptyIcon: true,
                  )
                : ClipOval(
                    child: SizedBox.square(
                      dimension: 64,
                      child: Image.memory(image.bytes, fit: BoxFit.cover, cacheWidth: 256),
                    ),
                  ),
          ),
          const SizedBox(width: MuseSpacing.s12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                museFieldLabel(
                  context,
                  label: '角色名称（必填）',
                  child: TextField(
                    key: const Key('character-field-name'),
                    controller: name,
                    enabled: !busy,
                    onChanged: (_) => setState(() {
                      if (error == _missingName) error = null;
                    }),
                    style: MuseTypography.body.copyWith(color: palette.ink),
                    decoration: decoration,
                  ),
                ),
                if (image != null)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton(
                      style: museFormButtonStyle(context, destructive: true),
                      onPressed: busy ? null : () => setState(() {
                        avatar = null;
                        error = null;
                      }),
                      child: const Text('移除待上传图片'),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _profile(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    return ListView(
      primary: false,
      padding: const EdgeInsets.only(top: MuseSpacing.s12, bottom: MuseSpacing.s24),
      children: [
        MuseSectionGroup(
          showDividers: false,
          children: [
            _groupedField('description', '简介', minLines: 2, maxLines: 6),
            _groupedField('personality', '性格', minLines: 2, maxLines: 5),
            _groupedField('scenario', '背景与场景', minLines: 2, maxLines: 5),
          ],
        ),
        const SizedBox(height: MuseSpacing.s16),
        MuseSurfaceBox(
          child: Material(
            type: MaterialType.transparency,
            child: ExpansionTile(
              shape: const Border(),
              collapsedShape: const Border(),
              expansionAnimationStyle: AnimationStyle(
                duration: MuseMotion.resolve(context, MuseMotion.state),
              ),
              iconColor: palette.ink2,
              collapsedIconColor: palette.ink2,
              title: Text('高级设定', style: MuseTypography.body.copyWith(color: palette.ink)),
              subtitle: Text('对话示例、系统提示、版本与说明',
                style: MuseTypography.caption.copyWith(color: palette.ink2)),
              children: [
                for (final entry in _advancedFields.entries)
                  _groupedField(
                    entry.key,
                    entry.value,
                    minLines: entry.key == 'creator' || entry.key == 'character_version' ? 1 : 2,
                    maxLines: entry.key == 'creator' || entry.key == 'character_version' ? 1 : 6,
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _openings(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    return ListView(
      primary: false,
      padding: const EdgeInsets.only(top: MuseSpacing.s12, bottom: MuseSpacing.s24),
      children: [
        MuseSurfaceBox(child: _groupedField('first_mes', '主开场白', minLines: 4, maxLines: 8)),
        const SizedBox(height: MuseSpacing.s12),
        Wrap(
          spacing: MuseSpacing.s8,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            Text('备选开场', style: MuseTypography.label.copyWith(color: palette.ink2)),
            TextButton.icon(
              key: const Key('character-add-alternate'),
              style: museFormButtonStyle(context),
              onPressed: busy ? null : () => setState(() => alternates[nextAlternate++] = ''),
              icon: const Icon(Icons.add),
              label: const Text('添加备选开场'),
            ),
          ],
        ),
        for (final entry in alternates.entries)
          Padding(
            key: ValueKey(entry.key),
            padding: const EdgeInsets.only(bottom: MuseSpacing.s12),
            child: MuseSurfaceBox(
              padding: const EdgeInsets.all(MuseSpacing.s12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: museFieldLabel(
                      context,
                      label: '备选开场内容',
                      child: TextFormField(
                        key: Key('character-alternate-${entry.key}'),
                        initialValue: entry.value,
                        enabled: !busy,
                        minLines: 2,
                        maxLines: 6,
                        onChanged: (value) => setState(() => alternates[entry.key] = value),
                        style: MuseTypography.body.copyWith(color: palette.ink),
                        decoration: museFieldDecoration(context),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '移除此备选开场',
                    constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                    style: museFormIconButtonStyle(context),
                    onPressed: busy ? null : () => setState(() => alternates.remove(entry.key)),
                    icon: Icon(Icons.remove_circle_outline, color: palette.danger.mark),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _agent(BuildContext context) => ListView(
    primary: false,
    padding: const EdgeInsets.only(top: MuseSpacing.s12, bottom: MuseSpacing.s24),
    children: [
      _modelDropdown(),
      const SizedBox(height: MuseSpacing.s16),
      MuseSurfaceBox(
        child: _groupedField(
          'private',
          '私密设定（仅本人可见）',
          minLines: 5,
          maxLines: 8,
          hint: '仅注入此角色自身代理上下文的隐藏信息…',
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final editing = widget.cardId != null || savedId != null;
    final inset = MuseSpacing.pageHorizontal(MediaQuery.sizeOf(context).width);
    return PopScope<String>(
      canPop: !saving && !dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) confirmDiscard();
      },
      child: Scaffold(
        backgroundColor: palette.canvas,
        appBar: AppBar(
          backgroundColor: palette.canvas,
          foregroundColor: palette.ink,
          scrolledUnderElevation: 0,
          surfaceTintColor: Colors.transparent,
          leading: BackButton(
            style: museFormIconButtonStyle(context),
            onPressed: saving ? null : () {
              if (dirty) {
                confirmDiscard();
              } else {
                Navigator.pop(context, savedId);
              }
            },
          ),
          title: Text(editing ? '编辑角色' : '新建角色',
            style: MuseTypography.sectionTitle.copyWith(color: palette.ink)),
          actions: [
            TextButton(
              key: const Key('character-save'),
              style: museFormButtonStyle(context),
              onPressed: busy || loadError != null ? null : save,
              child: Text(saving ? '保存中…' : '保存'),
            ),
          ],
        ),
        body: Theme(
          data: Theme.of(context).copyWith(
            visualDensity: VisualDensity.standard,
            materialTapTargetSize: MaterialTapTargetSize.padded,
            splashFactory: NoSplash.splashFactory,
            highlightColor: palette.surfaceHover,
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: inset),
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: MuseSpacing.maxReadingWidth),
                  child: loading
                      ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
                      : loadError != null
                          ? ListView(
                              padding: const EdgeInsets.symmetric(vertical: MuseSpacing.s12),
                              children: [
                                MuseInlineStatusBanner(
                                  message: loadError!,
                                  tone: MuseStatusTone.danger,
                                  icon: Icons.error_outline,
                                  actionLabel: '重试',
                                  onAction: loadCard,
                                ),
                              ],
                            )
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (error != null)
                                  ConstrainedBox(
                                    constraints: const BoxConstraints(maxHeight: 104),
                                    child: SingleChildScrollView(
                                      primary: false,
                                      child: MuseInlineStatusBanner(
                                        message: error!,
                                        tone: MuseStatusTone.danger,
                                        icon: Icons.error_outline,
                                      ),
                                    ),
                                  ),
                                _identity(context),
                                MuseSegmentedPill<int>(
                                  segments: const {0: '资料', 1: '开场', 2: '代理配置'},
                                  segmentKeys: const {
                                    0: Key('character-tab-profile'),
                                    1: Key('character-tab-openings'),
                                    2: Key('character-tab-agent'),
                                  },
                                  value: _tab,
                                  onChanged: (next) {
                                    FocusManager.instance.primaryFocus?.unfocus();
                                    setState(() => _tab = next);
                                  },
                                ),
                                Expanded(
                                  child: IndexedStack(
                                    index: _tab,
                                    children: [
                                      TickerMode(enabled: _tab == 0, child: _profile(context)),
                                      TickerMode(enabled: _tab == 1, child: _openings(context)),
                                      TickerMode(enabled: _tab == 2, child: _agent(context)),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    for (final controller in fields.values) {
      controller.dispose();
    }
    super.dispose();
  }
}
