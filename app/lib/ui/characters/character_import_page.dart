import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../../api.dart';
import '../../application/card_link.dart';
import '../../application/file_operations.dart';
import '../../core/cards.dart';
import '../components/muse_components.dart';
import '../theme/muse_tokens.dart';
import '../worldbooks/worldbook_management_page.dart';
import 'card_image.dart';

/// Reads the native picker's selected file with a bounded stream. Parsing and
/// transactional publication stay in the existing CardImportOperation/API.
Future<({List<int> bytes, String name})?> pickCharacterFile() async {
  final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['json', 'png'],
      withReadStream: true);
  if (result == null) return null;
  final file = result.files.single;
  final format = file.name.toLowerCase().split('.').last;
  final limit = maxCardBytesForFormat(format);
  if (file.size > limit) {
    throw FormatException('文件超过${format == 'png' ? '64' : '32'} MiB上限');
  }
  final stream = file.readStream ??
      (file.path == null ? null : File(file.path!).openRead());
  if (stream == null) throw const FormatException('无法读取所选文件，请重新选择');
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in stream) {
    if (bytes.length + chunk.length > limit) {
      throw FormatException('文件超过${format == 'png' ? '64' : '32'} MiB上限');
    }
    bytes.add(chunk);
  }
  return (bytes: bytes.takeBytes(), name: file.name);
}

typedef CharacterFilePicker = Future<({List<int> bytes, String name})?>
    Function();

class CharacterImportPage extends StatefulWidget {
  final ApiClient api;
  final CharacterFilePicker? pickFile;
  final CharacterLinkReader? readLink;
  final String? novelId;
  const CharacterImportPage(
      {super.key,
      required this.api,
      this.pickFile,
      this.novelId,
      this.readLink});
  @override
  State<CharacterImportPage> createState() => _CharacterImportPageState();
}

class _CharacterImportPageState extends State<CharacterImportPage> {
  CardImportOperation? operation;
  GameCardImportView? view;
  ({List<int> bytes, String name})? selectedFile;
  bool busy = false, committing = false, allowCopy = false;
  String? error;
  bool scopeRejected = false;
  final link = TextEditingController();

  Future<void> choose() => _preview(widget.pickFile ?? pickCharacterFile);

  Future<void> chooseLink() => _preview(() {
        final uri = Uri.parse(link.text.trim());
        validateCharacterLink(uri);
        return (widget.readLink ?? readCharacterLink)(uri);
      });

  @override
  void dispose() {
    link.dispose();
    super.dispose();
  }

  Future<void> _preview(CharacterFilePicker loadFile) async {
    if (busy || committing) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final file = await loadFile();
      if (file == null) return;
      if (!mounted) return;
      selectedFile = file;
      final next = CardImportOperation(widget.api, novelId: widget.novelId);
      final preview = await next.preview(file.bytes, file.name);
      final summary =
          await widget.api.describeCardImport(preview, novelId: widget.novelId);
      if (mounted) {
        setState(() {
          operation = next;
          view = summary;
          allowCopy = false;
          scopeRejected = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          view = null;
          operation = null;
          scopeRejected = e is CardImportException &&
              e.problem ==
                  CardImportProblem.privateEmbeddedWorldbookUnsupported;
          error = e is CardImportException
              ? e.toString()
              : e is FormatException
                  ? '无法导入：文件损坏、内容不符合角色卡格式，或超过上限。\n${e.message}'
                  : '文件未能读取，请重新选择。';
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> confirm() async {
    if (busy || operation == null || (view!.hasDuplicates && !allowCopy)) {
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      busy = true;
      committing = true;
      error = null;
    });
    try {
      final saved = await operation!.confirm();
      final receipt =
          await widget.api.inspectCardImportReceipt(operation!.operationId);
      final bookId = receipt.managedWorldbookId;
      if (!mounted) return;
      if (bookId != null) {
        final palette = MusePaletteTheme.of(context);
        final manage = await showDialog<bool>(
            context: context,
            animationStyle: museFormDialogAnimation(context),
            builder: (context) => AlertDialog(
                  backgroundColor: palette.surface,
                  surfaceTintColor: Colors.transparent,
                  shape: const RoundedRectangleBorder(borderRadius: MuseRadii.cardBorder),
                  titleTextStyle: MuseTypography.sectionTitle.copyWith(color: palette.ink),
                  scrollable: true,
                  title: Text(receipt.reused ? '已复用原导入修订与管理书' : '角色卡与管理书已保存'),
                  content: SelectableText(
                      '原始卡档案完整保留。\n原导入修订 ${receipt.revisionId}\n管理书可独立编辑。\n${receipt.managedWorldbookName}\n$bookId',
                      style: MuseTypography.body.copyWith(color: palette.ink2)),
                  actions: [
                    TextButton(
                        style: museFormButtonStyle(context),
                        onPressed: () => Navigator.pop(context, false),
                        child: const Text('完成')),
                    FilledButton(
                        style: museFormButtonStyle(context, primary: true),
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text('管理世界书'))
                  ],
                ));
        if (!mounted) return;
        if (manage == true) {
          await Navigator.push(
              context,
              MaterialPageRoute<void>(
                  builder: (_) => WorldbookManagementPage(
                      api: widget.api,
                      scope: const WorldbookManagementScope.global())));
        }
      }
      if (mounted) Navigator.pop(context, saved.id);
    } catch (e) {
      if (mounted) {
        setState(() {
          scopeRejected = e is CardImportException &&
              e.problem ==
                  CardImportProblem.privateEmbeddedWorldbookUnsupported;
          error = e is CardImportException
              ? e.toString()
              : '导入结果暂时无法核实，请使用本次确认操作重试。';
          if (scopeRejected) committing = false;
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final inset = MuseSpacing.pageHorizontal(MediaQuery.sizeOf(context).width);
    final body = MuseTypography.body.copyWith(color: palette.ink);
    final secondary = MuseTypography.label.copyWith(color: palette.ink2);
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        backgroundColor: palette.canvas,
        appBar: AppBar(
          backgroundColor: palette.canvas,
          foregroundColor: palette.ink,
          scrolledUnderElevation: 0,
          surfaceTintColor: Colors.transparent,
          title: Text(view == null ? '导入角色卡' : '导入预览',
            style: MuseTypography.sectionTitle.copyWith(color: palette.ink)),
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
                  child: ListView(
                    padding: const EdgeInsets.symmetric(vertical: MuseSpacing.s24),
                    children: [
                      Text(
                        '支持现有解析器验证的 JSON、PNG 嵌入角色资料（V2/V3）。JSON 最大32 MiB，PNG 最大64 MiB。CHARX、外部资源包暂不支持。',
                        style: secondary,
                      ),
                      const SizedBox(height: MuseSpacing.s24),
                      OutlinedButton.icon(
                        key: const Key('pick-character-file'),
                        style: museFormButtonStyle(context, secondary: true, height: 48),
                        onPressed: busy || committing ? null : choose,
                        icon: const Icon(Icons.folder_open),
                        label: Text(view == null ? '选择本地文件' : '重新选择文件'),
                      ),
                      const SizedBox(height: MuseSpacing.s12),
                      museFieldLabel(
                        context,
                        label: '从链接（URL）快速导入',
                        child: TextField(
                          key: const Key('character-import-url'),
                          controller: link,
                          enabled: !busy && !committing,
                          keyboardType: TextInputType.url,
                          autocorrect: false,
                          style: body,
                          decoration: museFieldDecoration(context),
                          onSubmitted: (_) => chooseLink(),
                        ),
                      ),
                      TextButton.icon(
                        style: museFormButtonStyle(context),
                        onPressed: busy || committing ? null : chooseLink,
                        icon: const Icon(Icons.link),
                        label: const Text('读取链接并预览'),
                      ),
                      if (busy)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: MuseSpacing.s12),
                          child: LinearProgressIndicator(),
                        ),
                      if (error != null)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: MuseSpacing.s12),
                          child: MuseInlineStatusBanner(
                            message: error!,
                            tone: MuseStatusTone.danger,
                            icon: Icons.error_outline,
                          ),
                        ),
                      if (view == null && selectedFile != null)
                        Text(selectedFile!.name,
                          key: const Key('selected-character-file'), style: secondary),
                      if (scopeRejected && error != null)
                        TextButton(
                          key: const Key('dismiss-import-error'),
                          style: museFormButtonStyle(context),
                          onPressed: () => setState(() => error = null),
                          child: const Text('关闭提示'),
                        ),
                      if (view case final summary?) ..._previewSections(context, summary),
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

  List<Widget> _previewSections(BuildContext context, GameCardImportView summary) {
    final palette = MusePaletteTheme.of(context);
    final body = MuseTypography.body.copyWith(color: palette.ink);
    final secondary = MuseTypography.label.copyWith(color: palette.ink2);
    final heading = MuseTypography.sectionTitle.copyWith(color: palette.ink);
    final firstMessage = summary.preview.card['first_mes']?.toString() ?? '';
    final hasLore = summary.embeddedLoreCount > 0;
    return [
      const SizedBox(height: MuseSpacing.s20),
      MuseSurfaceBox(
        padding: const EdgeInsets.all(MuseSpacing.s16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (summary.preview.format == 'png') ...[
              ClipOval(
                child: SizedBox.square(
                  dimension: 96,
                  child: DownsampledCardImage(
                    bytes: summary.preview.bytes,
                    maxDimension: 512,
                    fit: BoxFit.cover,
                    errorBuilder: (_) => Icon(
                      Icons.broken_image_outlined,
                      color: palette.danger.mark,
                      size: 44,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: MuseSpacing.s12),
            ],
            Text(summary.name, style: heading),
            const SizedBox(height: MuseSpacing.s8),
            if (summary.name == 'Unnamed')
              const MuseInlineStatusBanner(
                message: '缺少有效名称，按现有导入规则保存为 Unnamed。',
                tone: MuseStatusTone.warn,
                icon: Icons.warning_amber_rounded,
              ),
            SelectableText(
              summary.description.isEmpty ? '这张角色卡没有简介。' : summary.description,
              style: body,
            ),
            const SizedBox(height: MuseSpacing.s12),
            Text(
              '${summary.preview.fileName}\n${summary.preview.card['spec']} · ${summary.greetingCount} 个开场 · ${summary.embeddedLoreCount} 条内嵌世界书资料',
              style: secondary,
            ),
            if (firstMessage.isNotEmpty) ...[
              const SizedBox(height: MuseSpacing.s16),
              Text('开场白', style: heading),
              const SizedBox(height: MuseSpacing.s8),
              SelectableText(firstMessage, style: body),
            ],
          ],
        ),
      ),
      const SizedBox(height: MuseSpacing.s16),
      MuseSurfaceBox(
        padding: const EdgeInsets.all(MuseSpacing.s16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('资料保留与兼容范围', style: heading),
            const SizedBox(height: MuseSpacing.s8),
            if (hasLore) ...[
              Text(
                '发现内嵌世界书，共 ${summary.embeddedLoreCount} 条，可安全转换 ${summary.embeddedLoreCount} 条。'
                '${summary.hasDuplicates ? '确认后检查并复用原导入修订及其管理书，历史缺少关联时安全拒绝。' : '确认后创建独立 Muse 全局管理书，后续可在资料库中独立编辑。'}'
                '原始卡档案保留。\n重复的空标题别名按 Muse 空值规则规范化。position、depth、case_sensitive、useProbability 和未知扩展保留，未承诺运行等价。',
                key: const Key('embedded-book-preview'),
                style: body,
              ),
              const SizedBox(height: MuseSpacing.s8),
            ],
            Text(
              '原始文件与完整资料会保存。未知扩展、世界书特殊规则和V3资源引用会保留，但不保证运行生效；不执行文件中的脚本或下载外部资源。',
              style: secondary,
            ),
            Material(
              type: MaterialType.transparency,
              child: ExpansionTile(
                shape: const Border(),
                collapsedShape: const Border(),
                expansionAnimationStyle: AnimationStyle(
                  duration: MuseMotion.resolve(context, MuseMotion.state),
                ),
                iconColor: palette.ink2,
                collapsedIconColor: palette.ink2,
                tilePadding: EdgeInsets.zero,
                expandedCrossAxisAlignment: CrossAxisAlignment.start,
                title: Text('查看字段兼容性', style: body),
                children: [
                  Text(
                    '现有提示词规则：${summary.effectiveFields.join('、')}\n保留，部分需映射：${summary.needsMappingFields.join('、')}\n仅保存：${summary.savedOnlyFields.join('、')}',
                    style: body,
                  ),
                  const SizedBox(height: MuseSpacing.s8),
                  Text('非空 system_prompt 会替代默认简介/性格/场景槽位；自定义宏与扩展不代表全面兼容。',
                    style: secondary),
                ],
              ),
            ),
          ],
        ),
      ),
      if (summary.hasDuplicates) ...[
        const SizedBox(height: MuseSpacing.s16),
        MuseSurfaceBox(
          padding: const EdgeInsets.all(MuseSpacing.s16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('发现相同文件', style: heading),
              const SizedBox(height: MuseSpacing.s8),
              Text(
                hasLore
                    ? '角色库已有同指纹资料。R1 导入返回原修订与原管理书，保留已有编辑。历史未关联修订需要另行审核迁移。'
                    : '角色库已有同指纹资料。可以查看已有角色，或明确保存另一份副本；不会覆盖原卡。',
                style: body,
              ),
              for (final duplicate in summary.duplicates)
                TextButton(
                  style: museFormButtonStyle(context),
                  onPressed: busy ? null : () => Navigator.pop(context, duplicate.cardId),
                  child: Text('查看已有：${duplicate.cardName}'),
                ),
              Material(
                type: MaterialType.transparency,
                child: CheckboxListTile(
                  key: const Key('allow-import-copy'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(hasLore ? '确认复用既有导入结果' : '仍然导入为独立副本', style: body),
                  value: allowCopy,
                  onChanged: busy ? null : (value) => setState(() => allowCopy = value ?? false),
                ),
              ),
            ],
          ),
        ),
      ],
      const SizedBox(height: MuseSpacing.s24),
      FilledButton(
        key: const Key('confirm-character-import'),
        style: museFormButtonStyle(context, primary: true, height: 48),
        onPressed: busy || scopeRejected || (summary.hasDuplicates && !allowCopy)
            ? null
            : confirm,
        child: Text(busy ? '正在保存…' : '确认导入到角色库'),
      ),
    ];
  }
}
