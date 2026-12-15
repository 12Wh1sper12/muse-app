import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../api.dart';
import '../../application/worldbook_management.dart';
import '../components/muse_touch_target.dart';
import '../theme/muse_tokens.dart';
import 'worldbook_widgets.dart';

Future<({List<int> bytes, String name})?> pickWorldbookFile() async {
  final result = await FilePicker.platform.pickFiles(
      type: FileType.custom, allowedExtensions: ['json'], withReadStream: true);
  if (result == null) return null;
  final file = result.files.single;
  if (file.size > maxWorldbookImportBytes) {
    throw const WorldbookImportException(WorldbookImportProblem.tooLarge);
  }
  final stream = file.readStream ??
      (file.path == null ? null : File(file.path!).openRead());
  if (stream == null) throw const FormatException('无法读取所选文件，请重新选择');
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in stream) {
    if (bytes.length + chunk.length > maxWorldbookImportBytes) {
      throw const WorldbookImportException(WorldbookImportProblem.tooLarge);
    }
    bytes.add(chunk);
  }
  return (bytes: bytes.takeBytes(), name: file.name);
}

typedef WorldbookFilePicker = Future<({List<int> bytes, String name})?>
    Function();

class WorldbookImportPage extends StatefulWidget {
  final ApiClient api;
  final WorldbookFilePicker? pickFile;
  const WorldbookImportPage({super.key, required this.api, this.pickFile});
  @override
  State<WorldbookImportPage> createState() => _WorldbookImportPageState();
}

class _WorldbookImportPageState extends State<WorldbookImportPage> {
  WorldbookImportOperation? operation;
  WorldbookImportPreview? preview;
  bool busy = false;
  String? error;

  Future<void> choose() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
      operation = null;
      preview = null;
    });
    try {
      final file = await (widget.pickFile ?? pickWorldbookFile)();
      if (file == null) {
        return;
      }
      final next = WorldbookImportOperation(widget.api);
      final parsed = await next.previewFile(file.bytes, file.name);
      if (mounted) {
        setState(() {
          operation = next;
          preview = parsed;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          error = e is WorldbookImportException
              ? switch (e.problem) {
                  WorldbookImportProblem.tooLarge => '文件超过 8 MiB 导入上限。',
                  WorldbookImportProblem.rootNotObject => '正式入口只接受对象根 JSON。',
                  WorldbookImportProblem.unknownTopLevelField =>
                    '发现不支持的书级字段，文件未导入。',
                  WorldbookImportProblem.missingName => '世界书名称必须是非空字符串。',
                  WorldbookImportProblem.invalidEntries =>
                    'entries 必须是数组，或酒馆世界书的条目对象。',
                  WorldbookImportProblem.invalidEntry => 'entries 中每一项都必须是对象。',
                  WorldbookImportProblem.duplicateAlias => '发现重复别名或重复字段。',
                  WorldbookImportProblem.unsupportedField => '发现没有等价行为的高级控制字段。',
                  WorldbookImportProblem.invalidField => '发现字段类型或取值不合法。',
                  WorldbookImportProblem.duplicateIdentity => '发现重复条目身份。',
                  WorldbookImportProblem.malformed => 'JSON 损坏或包含重复键。',
                }
              : '文件未能读取，请重新选择。';
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> confirm() async {
    final next = operation;
    if (busy || next == null || preview == null) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final id = await next.confirm();
      if (mounted) Navigator.pop(context, id);
    } catch (_) {
      if (mounted) setState(() => error = '写入结果不明，未自动重试；请返回列表核实。');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        backgroundColor: palette.canvas,
        appBar: worldbookAppBar(context, '导入世界书'),
        body: worldbookBody(
          context,
          child: ListView(
            padding: const EdgeInsets.symmetric(vertical: MuseSpacing.s24),
            children: [
              Text('导入外部 JSON 世界书', style: MuseTypography.sectionTitle.copyWith(color: palette.ink)),
              const SizedBox(height: MuseSpacing.s12),
              Text('先预检并确认摘要，再创建新的全局管理书；不会覆盖同名原件，也不会自动挂载。最大 8 MiB。', style: MuseTypography.body.copyWith(color: palette.ink2)),
              const SizedBox(height: MuseSpacing.s24),
              OutlinedButton.icon(
                key: const Key('pick-worldbook-file'),
                style: worldbookButtonStyle(context, secondary: true, height: 48),
                onPressed: busy ? null : choose,
                icon: const Icon(Icons.folder_open),
                label: Text(preview == null ? '选择 JSON 文件' : '重新选择文件'),
              ),
              if (busy)
                const Padding(
                  padding: EdgeInsets.only(top: MuseSpacing.s20),
                  child: LinearProgressIndicator(),
                ),
              if (error != null) ...[
                const SizedBox(height: MuseSpacing.s16),
                WorldbookNotice(error!, tone: MuseStatusTone.danger),
              ],
              if (preview case final value?) ...[
                const SizedBox(height: MuseSpacing.s16),
                MuseSurfaceBox(
                  padding: const EdgeInsets.all(MuseSpacing.s16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(value.name,
                        key: const Key('worldbook-import-name'),
                        style: MuseTypography.sectionTitle.copyWith(color: palette.ink)),
                      const SizedBox(height: MuseSpacing.s8),
                      Text('${value.fileName} · ${value.byteLength} bytes · ${value.entryCount} 个条目',
                        key: const Key('worldbook-import-summary'),
                        style: MuseTypography.label.copyWith(color: palette.ink2)),
                      const SizedBox(height: MuseSpacing.s8),
                      Text('确认后一次性创建全局管理书。条目中的未知扩展会保留，但不承诺引擎行为。', style: MuseTypography.body.copyWith(color: palette.ink2)),
                      for (final (index, warning) in value.warnings.indexed) ...[
                        const SizedBox(height: MuseSpacing.s8),
                        WorldbookNotice(warning,
                            key: Key('worldbook-import-warning-$index')),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: MuseSpacing.s24),
                FilledButton(
                  key: const Key('confirm-worldbook-import'),
                  style: worldbookButtonStyle(context, primary: true, height: 48),
                  onPressed: busy ? null : confirm,
                  child: Text(busy ? '正在保存…' : '确认导入'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
