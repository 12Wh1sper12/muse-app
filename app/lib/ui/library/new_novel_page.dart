import 'dart:typed_data';
import 'package:flutter/material.dart';

import '../../api.dart';
import '../characters/character_editor_page.dart'
    show CardImagePicker, pickCardImage;
import '../components/muse_components.dart';
import '../theme/muse_tokens.dart';

/// Creates a work with an optional illustrated cover.
class NewNovelPage extends StatefulWidget {
  final ApiClient api;
  final CardImagePicker? pickCover;
  const NewNovelPage({super.key, required this.api, this.pickCover});
  @override
  State<NewNovelPage> createState() => _NewNovelPageState();
}

class _NewNovelPageState extends State<NewNovelPage> {
  final form = GlobalKey<FormState>();
  final name = TextEditingController(), description = TextEditingController();
  ({Uint8List bytes, String ext})? cover;
  bool saving = false, picking = false;
  String? error;

  Future<void> chooseCover() async {
    if (saving || picking) return;
    setState(() => picking = true);
    try {
      final picked = await (widget.pickCover ?? pickCardImage)();
      if (mounted && picked != null) {
        setState(() {
          cover = picked;
          error = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => error = '无法读取封面图片：$e');
      }
    } finally {
      if (mounted) setState(() => picking = false);
    }
  }

  Future<void> save() async {
    if (saving || !form.currentState!.validate()) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final id = await widget.api.createNovel(
          name: name.text.trim(),
          description: description.text.trim(),
          data: {
            'mode': 'group',
            'speakerStrategy': 'manual',
            'autoContinue': false,
          });
      if (cover != null) {
        try {
          await widget.api.setNovelCover(id, cover!.bytes, cover!.ext);
        } catch (_) {
          // Novel is created; cover upload failure is non-fatal.
        }
      }
      if (!mounted) return;
      setState(() => saving = false);
      Navigator.of(context).pop(id);
    } catch (_) {
      if (mounted) {
        setState(() {
          saving = false;
          error = '作品未能保存，请重试。';
        });
      }
    }
  }

  InputDecoration _fieldDecoration(
    BuildContext context,
    MusePaletteTheme palette,
    String hint, {
    String? counterText,
  }) {
    const border = OutlineInputBorder(
      borderRadius: MuseRadii.fieldBorder,
      borderSide: BorderSide.none,
    );
    final errorBorder = border.copyWith(
      borderSide: BorderSide(color: palette.danger.mark, width: 1.5),
    );
    return InputDecoration(
      hintText: hint,
      hintStyle: MuseTypography.body.copyWith(color: palette.ink2),
      counterText: counterText,
      constraints: const BoxConstraints(minHeight: 52),
      contentPadding: const EdgeInsets.symmetric(
        horizontal: MuseSpacing.s16,
        vertical: MuseSpacing.s12,
      ),
      filled: true,
      fillColor: palette.surface2,
      border: border,
      enabledBorder: border,
      disabledBorder: border,
      focusedBorder: border.copyWith(
        borderSide: BorderSide(
          color: Theme.of(context).brightness == Brightness.dark
              ? palette.dialogue.withValues(alpha: 0.70)
              : palette.ink,
          width: 1.5,
        ),
      ),
      errorBorder: errorBorder,
      focusedErrorBorder: errorBorder,
      errorStyle: MuseTypography.caption.copyWith(color: palette.danger.fg),
    );
  }

  @override
  Widget build(BuildContext context) {
    final busy = saving || picking;
    final duration = MuseMotion.resolve(context, MuseMotion.state);
    final palette = MusePaletteTheme.of(context);
    final horizontal = MuseSpacing.pageHorizontal(MediaQuery.sizeOf(context).width);
    final fieldStyle = MuseTypography.body.copyWith(color: palette.ink);
    final labelStyle = MuseTypography.label.copyWith(color: palette.ink2);
    return PopScope(
      canPop: !saving,
      child: Scaffold(
        backgroundColor: palette.canvas,
        appBar: AppBar(
          backgroundColor: palette.canvas,
          scrolledUnderElevation: 0,
          surfaceTintColor: Colors.transparent,
          title: Text(
            '新建书籍',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: MuseTypography.cardTitle.copyWith(color: palette.ink),
          ),
          leading: BackButton(
            onPressed: saving ? null : () => Navigator.of(context).pop(),
          ),
        ),
        body: SafeArea(
          top: false,
          child: Column(
            children: [
              Expanded(
                child: Form(
                  key: form,
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(
                      horizontal, MuseSpacing.s20, horizontal, MuseSpacing.s20,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text('书名', style: labelStyle),
                        const SizedBox(height: MuseSpacing.s8),
                        TextFormField(
                          key: const Key('novel-name'),
                          controller: name,
                          enabled: !busy,
                          maxLength: 120,
                          textInputAction: TextInputAction.next,
                          style: fieldStyle,
                          decoration: _fieldDecoration(
                            context, palette, '输入作品名称（必填）', counterText: '',
                          ),
                          validator: (value) => value == null || value.trim().isEmpty
                              ? '请填写书名'
                              : null,
                          errorBuilder: (context, message) => Row(
                            children: [
                              Icon(Icons.error_outline,
                                  size: 16, color: palette.danger.mark),
                              const SizedBox(width: MuseSpacing.s4),
                              Expanded(
                                child: Text(
                                  message,
                                  style: MuseTypography.caption.copyWith(
                                    color: palette.danger.fg,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: MuseSpacing.s16),
                        Text('简介（选填）', style: labelStyle),
                        const SizedBox(height: MuseSpacing.s8),
                        TextFormField(
                          key: const Key('novel-description'),
                          controller: description,
                          enabled: !busy,
                          minLines: 2,
                          maxLines: 5,
                          style: fieldStyle,
                          decoration: _fieldDecoration(context, palette, '题材、背景或大纲说明'),
                        ),
                        const SizedBox(height: MuseSpacing.s20),
                        _coverUpload(palette, busy),
                        if (error != null) ...[
                          const SizedBox(height: MuseSpacing.s12),
                          MuseInlineStatusBanner(
                            tone: MuseStatusTone.danger,
                            message: error!,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              ColoredBox(
                color: palette.surface,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    horizontal, MuseSpacing.s8, horizontal, MuseSpacing.s8,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextButton(
                          key: const Key('cancel-novel'),
                          style: TextButton.styleFrom(
                            minimumSize: const Size(44, 44),
                            visualDensity: VisualDensity.standard,
                            foregroundColor: palette.ink2,
                            animationDuration: duration,
                          ),
                          onPressed: saving ? null : () => Navigator.of(context).pop(),
                          child: const Text('取消'),
                        ),
                      ),
                      const SizedBox(width: MuseSpacing.s8),
                      Expanded(
                        child: FilledButton(
                          key: const Key('save-novel'),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(44, 44),
                            visualDensity: VisualDensity.standard,
                            backgroundColor: palette.ink,
                            foregroundColor: palette.canvas,
                            animationDuration: duration,
                          ),
                          onPressed: busy ? null : save,
                          child: Text(saving ? '正在创建…' : '创建'),
                        ),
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

  Widget _coverUpload(MusePaletteTheme palette, bool busy) {
    final image = cover;
    return MuseSurfaceBox(
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: const Key('novel-cover-upload'),
          onTap: busy ? null : chooseCover,
          borderRadius: MuseRadii.cardBorder,
          highlightColor: palette.surfaceHover,
          splashColor: Colors.transparent,
          splashFactory: NoSplash.splashFactory,
          child: Padding(
            padding: const EdgeInsets.all(MuseSpacing.s12),
            child: Row(
              children: [
                SizedBox(
                  width: 66,
                  height: 88,
                  child: image != null
                      ? ClipRRect(
                          borderRadius: MuseRadii.coverBorder,
                          child: Image.memory(
                            image.bytes,
                            fit: BoxFit.cover,
                            cacheWidth: 256,
                          ),
                        )
                      : ValueListenableBuilder<TextEditingValue>(
                          valueListenable: name,
                          builder: (context, value, _) {
                            final title = value.text.trim();
                            return MuseBookCover(
                              novelId: 'new-book-preview',
                              title: title.isEmpty ? '新作品' : title,
                            );
                          },
                        ),
                ),
                const SizedBox(width: MuseSpacing.s12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        image == null ? '上传封面' : '更换封面',
                        style: MuseTypography.label.copyWith(color: palette.ink),
                      ),
                      const SizedBox(height: MuseSpacing.s4),
                      Text(
                        image == null ? '选填 · 默认使用布面封面' : '已选择自定义封面图片',
                        style: MuseTypography.caption.copyWith(color: palette.ink3),
                      ),
                      if (image != null)
                        MuseTouchTarget(
                          onTap: busy ? null : () => setState(() => cover = null),
                          child: Text(
                            '移除',
                            style: MuseTypography.label.copyWith(color: palette.danger.fg),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    name.dispose();
    description.dispose();
    super.dispose();
  }
}
