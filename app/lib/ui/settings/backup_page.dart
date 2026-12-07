import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../api.dart';
import '../../application/backup_transfer.dart';
import '../../core/backup_package.dart';
import '../components/muse_touch_target.dart';
import '../theme/muse_tokens.dart';
import 'appearance_preferences.dart';

typedef BackupFilePicker = Future<BackupSelectedFile?> Function();
typedef BackupFileSaver = Future<bool> Function(List<int> bytes, String name);

/// A selected backup. [length] is the declared size and is checked before
/// [read] so a too-large file is never loaded.
class BackupSelectedFile {
  final String name;
  final int length;
  final Future<List<int>> Function() read;

  const BackupSelectedFile(
      {required this.name, required this.length, required this.read});
}

/// System save dialog. Tests inject [BackupPage.saveFile] and do not call this.
Future<bool> saveBackupFile(List<int> bytes, String name) async {
  final saved = await FilePicker.platform.saveFile(
      dialogTitle: '保存资料库备份',
      fileName: name,
      type: FileType.custom,
      allowedExtensions: const ['json'],
      bytes: Uint8List.fromList(bytes));
  return saved != null;
}

/// System file picker. Tests inject [BackupPage.pickFile] and do not call this.
Future<BackupSelectedFile?> pickBackupFile() async {
  final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['json'],
      withReadStream: true);
  if (result == null || result.files.isEmpty) {
    return null;
  }
  final file = result.files.single;
  return BackupSelectedFile(
      name: file.name, length: file.size, read: () => _readBackupFile(file));
}

Future<List<int>> _readBackupFile(PlatformFile file) async {
  if (file.size > maxBackupPackageBytes) {
    throw const FormatException('Backup exceeds 128 MiB');
  }
  final inline = file.bytes;
  if (inline != null) {
    if (inline.length > maxBackupPackageBytes) {
      throw const FormatException('Backup exceeds 128 MiB');
    }
    return inline;
  }
  final stream = file.readStream ??
      (file.path == null ? null : File(file.path!).openRead());
  if (stream == null) {
    throw const FormatException('无法读取所选文件，请重新选择');
  }
  final builder = BytesBuilder(copy: false);
  await for (final chunk in stream) {
    if (builder.length + chunk.length > maxBackupPackageBytes) {
      throw const FormatException('Backup exceeds 128 MiB');
    }
    builder.add(chunk);
  }
  return builder.takeBytes();
}

enum _BackupPhase {
  idle,
  previewing,
  failed,
  ready,
  importing,
  success,
  committed
}

String _phaseLabel(_BackupPhase phase) {
  switch (phase) {
    case _BackupPhase.idle:
      return '未选';
    case _BackupPhase.previewing:
      return '预检中';
    case _BackupPhase.failed:
      return '预检失败';
    case _BackupPhase.ready:
      return '待确认';
    case _BackupPhase.importing:
      return '导入中';
    case _BackupPhase.success:
      return '成功';
    case _BackupPhase.committed:
      return '已提交待确认';
  }
}

String _summaryText(BackupPackagePreview preview) {
  final rows = preview.tableRowCounts.entries
      .map((entry) => '${entry.key}：${entry.value}')
      .join('\n');
  var total = 0;
  for (final count in preview.tableRowCounts.values) {
    total += count;
  }
  final journal = preview.includesTurnJournal ? '含' : '不含';
  final library = preview.targetLibraryNonEmpty ? '非空' : '空';
  return '格式版本：${preview.formatVersion ?? '无'}\n'
      '包版本：${preview.packageVersion}\n'
      '表行数：共 $total 行\n'
      '$rows\n'
      '资源：${preview.resourceCount} 个，${preview.resourceBytes} 字节\n'
      '回合日志：$journal\n'
      '当前资料库：$library\n'
      '整库覆盖，不是合并。导入会替换当前资料库，不会把两边的行并在一起。';
}

class BackupPage extends StatefulWidget {
  final ApiClient? api;
  final BackupFilePicker? pickFile;
  final BackupFileSaver? saveFile;
  final BackupTransfer? transfer;

  const BackupPage(
      {super.key, this.api, this.pickFile, this.saveFile, this.transfer});

  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  _BackupPhase _phase = _BackupPhase.idle;
  BackupPackagePreview? _preview;
  List<int>? _bytes;
  String? _detail;
  String? _exportNotice;
  bool _exporting = false;
  bool _overwriteArmed = false;
  BackupTransfer? _owned;

  ApiClient get _api => widget.api ?? ApiClient();

  BackupTransfer get _transfer =>
      widget.transfer ?? (_owned ??= BackupTransfer(_api));

  bool get _busy =>
      _phase == _BackupPhase.previewing ||
      _phase == _BackupPhase.importing ||
      _exporting;

  Future<void> _export() async {
    if (_busy) {
      return;
    }
    setState(() {
      _exporting = true;
      _exportNotice = null;
    });
    try {
      final text = await _transfer.exportPackage();
      if (!mounted) {
        return;
      }
      final saved = await (widget.saveFile ?? saveBackupFile)(
          utf8.encode(text), 'muse-backup.json');
      if (!mounted) {
        return;
      }
      setState(() => _exportNotice = saved ? '已交给系统保存。' : '未保存。');
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() => _exportNotice = '导出失败，资料库未改动。');
    } finally {
      if (mounted) {
        setState(() => _exporting = false);
      }
    }
  }

  Future<void> _pick() async {
    if (_busy) {
      return;
    }
    BackupSelectedFile? selected;
    try {
      selected = await (widget.pickFile ?? pickBackupFile)();
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _phase = _BackupPhase.failed;
        _preview = null;
        _bytes = null;
        _overwriteArmed = false;
        _detail = '预检失败。文件未能通过校验，资料库未改动。';
      });
      return;
    }
    if (selected == null) {
      return;
    }
    try {
      _transfer.ensureWithinLimit(selected.length);
    } on FormatException {
      if (!mounted) {
        return;
      }
      setState(() {
        _phase = _BackupPhase.failed;
        _preview = null;
        _bytes = null;
        _overwriteArmed = false;
        _detail = '备份超过 128 MiB，已拒绝。';
      });
      return;
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _phase = _BackupPhase.previewing;
      _preview = null;
      _bytes = null;
      _overwriteArmed = false;
      _detail = null;
    });
    try {
      final bytes = await selected.read();
      _transfer.ensureWithinLimit(bytes.length);
      final preview = await _transfer.preview(utf8.decode(bytes));
      if (!mounted) {
        return;
      }
      setState(() {
        _bytes = bytes;
        _preview = preview;
        _phase = _BackupPhase.ready;
        _detail = null;
      });
    } on FormatException catch (error) {
      if (!mounted) {
        return;
      }
      final tooLarge = error.message.contains('128 MiB');
      setState(() {
        _phase = _BackupPhase.failed;
        _preview = null;
        _bytes = null;
        _detail = tooLarge
            ? '备份超过 128 MiB，已拒绝。'
            : '预检失败。文件未能通过校验，资料库未改动。';
      });
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _phase = _BackupPhase.failed;
        _preview = null;
        _bytes = null;
        _detail = '预检失败。文件未能通过校验，资料库未改动。';
      });
    }
  }

  Future<void> _confirm() async {
    final preview = _preview;
    if (_busy || _phase != _BackupPhase.ready || preview == null) {
      return;
    }
    if (preview.targetLibraryNonEmpty && !_overwriteArmed) {
      setState(() => _overwriteArmed = true);
      return;
    }
    await _import();
  }

  Future<void> _import() async {
    final bytes = _bytes;
    if (_busy || bytes == null) {
      return;
    }
    setState(() {
      _phase = _BackupPhase.importing;
      _detail = null;
    });
    try {
      await _transfer.restore(bytes);
      if (!mounted) {
        return;
      }
      setState(() {
        _phase = _BackupPhase.success;
        _detail = '导入完成。当前资料库已替换为该备份。';
      });
    } on BackupRestoreCommittedException {
      await _recoverQuietly();
      if (!mounted) {
        return;
      }
      setState(() {
        _phase = _BackupPhase.committed;
        _detail = '库已提交、资源确认中断。请用同一文件再试。';
      });
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _phase = _BackupPhase.ready;
        _detail = '导入未完成，当前资料库没有被这次导入替换。';
      });
    }
  }

  Future<void> _recoverQuietly() async {
    try {
      await _transfer.recover();
    } on Object {
      // A failed pending-row cleanup does not roll back the committed library.
      return;
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = MusePaletteTheme.of(context);
    final duration = MuseMotion.resolve(context, MuseMotion.state);
    final preview = _preview;
    final showSummary = preview != null &&
        _phase != _BackupPhase.idle &&
        _phase != _BackupPhase.failed &&
        _phase != _BackupPhase.previewing;
    final colors = switch (_phase) {
      _BackupPhase.success => palette.ok,
      _BackupPhase.failed => palette.danger,
      _BackupPhase.ready || _BackupPhase.committed => palette.warn,
      _ => MuseSemanticColor(
          fg: palette.ink2, mark: palette.ink2, tint: Colors.transparent),
    };
    final actionStyle = FilledButton.styleFrom(
      minimumSize: const Size(44, 48),
      animationDuration: duration,
    );
    final FilledButton? confirmAction;
    if (_phase == _BackupPhase.ready && !_overwriteArmed) {
      confirmAction = FilledButton(
        key: const Key('backup-confirm'),
        style: actionStyle,
        onPressed: _confirm,
        child: const Text('确认导入'),
      );
    } else if (_phase == _BackupPhase.ready &&
        _overwriteArmed && preview?.targetLibraryNonEmpty == true) {
      confirmAction = FilledButton(
        key: const Key('backup-overwrite'),
        style: FilledButton.styleFrom(
          minimumSize: const Size(44, 48),
          animationDuration: duration,
          backgroundColor: palette.danger.mark,
          foregroundColor: dangerActionForeground(context),
        ),
        onPressed: _confirm,
        child: const Text('覆盖当前资料'),
      );
    } else if (_phase == _BackupPhase.committed) {
      confirmAction = FilledButton(
        key: const Key('backup-retry'),
        style: actionStyle,
        onPressed: _busy ? null : _import,
        child: const Text('用同一文件再试'),
      );
    } else {
      confirmAction = null;
    }

    return Scaffold(
      key: const Key('backup-page'),
      backgroundColor: palette.canvas,
      appBar: settingsAppBar(context, '资料库备份'),
      body: SettingsBody(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(vertical: MuseSpacing.s12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Semantics(
                        liveRegion: true,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: Color.alphaBlend(colors.tint, palette.surface),
                            borderRadius: MuseRadii.pillBorder,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: MuseSpacing.s12, vertical: MuseSpacing.s8),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.circle, size: 8, color: colors.mark),
                                const SizedBox(width: MuseSpacing.s8),
                                Flexible(
                                  child: Text(_phaseLabel(_phase),
                                      key: const Key('backup-status'),
                                      style: MuseTypography.label.copyWith(color: colors.fg)),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: MuseSpacing.s12),
                    MuseSurfaceBox(
                      padding: const EdgeInsets.all(MuseSpacing.s16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('导出当前资料库的便携备份，或从本机选择一个备份导入。',
                              style: MuseTypography.body.copyWith(color: palette.ink)),
                          const SizedBox(height: MuseSpacing.s8),
                          Text('文件发布和数据库写入不是同一个事务。',
                              style: MuseTypography.label.copyWith(color: palette.ink2)),
                        ],
                      ),
                    ),
                    const SizedBox(height: MuseSpacing.s16),
                    FilledButton(
                      key: const Key('backup-export'),
                      style: confirmAction == null
                          ? actionStyle
                          : FilledButton.styleFrom(
                              minimumSize: const Size(44, 48),
                              backgroundColor: palette.surface2,
                              foregroundColor: palette.ink,
                              animationDuration: duration,
                            ),
                      onPressed: _busy ? null : _export,
                      child: const Text('导出'),
                    ),
                    const SizedBox(height: MuseSpacing.s8),
                    FilledButton.tonal(
                      key: const Key('backup-pick'),
                      style: actionStyle,
                      onPressed: _busy ? null : _pick,
                      child: const Text('选择备份'),
                    ),
                    if (_exportNotice case final message?) ...[
                      const SizedBox(height: MuseSpacing.s12),
                      SettingsStatus(message,
                          colors: message == '已交给系统保存。' ? palette.ok : palette.warn),
                    ],
                    if (_detail case final detail?) ...[
                      const SizedBox(height: MuseSpacing.s12),
                      SettingsStatus(detail,
                          textKey: const Key('backup-detail'), colors: colors),
                    ],
                    if (showSummary) ...[
                      const SizedBox(height: MuseSpacing.s16),
                      MuseSurfaceBox(
                        padding: const EdgeInsets.all(MuseSpacing.s16),
                        child: Text(_summaryText(preview),
                            key: const Key('backup-summary'),
                            style: MuseTypography.body.copyWith(color: palette.ink)),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (_phase == _BackupPhase.ready && _overwriteArmed)
              MuseSurfaceBox(
                padding: const EdgeInsets.all(MuseSpacing.s12),
                child: Text('当前资料库非空。下一次确认才会覆盖。',
                    style: MuseTypography.body.copyWith(color: palette.danger.fg)),
              ),
            if (confirmAction != null) SettingsActionBar(child: confirmAction),
          ],
        ),
      ),
    );
  }
}
