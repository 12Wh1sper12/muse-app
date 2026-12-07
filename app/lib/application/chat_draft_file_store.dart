/// Chat 草稿的文件存储适配器（M2-2）。
///
/// 契约见 `chat_draft_store.dart`。本文件是唯一接触 dart:io 的草稿层：
/// - 应用私有目录下每作用域一个 JSON 文件（`formal-<会话>-<故事线>.json`、
///   `preview-<角色卡>.json`），无共享索引，删除即删文件。
/// - 原子写：先写 `<name>.json.tmp` 再 rename 替换；启动时清理残留 tmp。
/// - 损坏/不识别版本：原文件改名 `<name>.json.corrupt-<时间戳>` 留证，
///   load 返回 corrupted，本次按无草稿进入；不自动清库、不静默丢弃。
/// - 文件名安全编码：只允许 `[0-9A-Za-z_-]`，其余字符按十六进制转义，
///   超长段改用 SHA-256，不把任何未校验的用户文本直接拼进路径。
/// - 全程不输出草稿正文到日志；错误只携带作用域键与序号。
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'chat_draft_store.dart';

class ChatDraftFileStore implements ChatDraftStore {
  /// 草稿根目录（通常为应用私有文档目录下的 `chat_drafts`）。
  final String rootDir;
  final DraftSerialGate _gate = DraftSerialGate();

  ChatDraftFileStore(this.rootDir);

  Directory get _dir => Directory(rootDir);

  Future<Directory> _ensureDir() =>
      _dir.create(recursive: true).then((_) => _dir);

  /// 启动清理：删除上次进程遗留的 `.tmp` 残片。失败不阻塞启动。
  Future<void> pruneTempFiles() async {
    try {
      final dir = _dir;
      if (!await dir.exists()) return;
      await for (final entity
          in dir.list(followLinks: false).where((e) => e is File)) {
        final file = entity as File;
        if (file.path.endsWith('.tmp')) {
          try {
            await file.delete();
          } on FileSystemException {
            // 单个残片删除失败不阻塞其余清理。
          }
        }
      }
    } on FileSystemException {
      // 目录不可用时交给后续 save/load 的错误路径处理。
    }
  }

  // —— 文件名安全编码 ————————————————————————————————

  static bool _safeCodeUnit(int c) =>
      (c >= 0x30 && c <= 0x39) ||
      (c >= 0x41 && c <= 0x5A) ||
      (c >= 0x61 && c <= 0x7A) ||
      c == 0x2D ||
      c == 0x5F;

  /// 只保留 `[0-9A-Za-z_-]`，其余按大写十六进制逐码元转义；
  /// 转义结果超过 96 字符时改用 SHA-256 摘要，杜绝超长/不可控路径。
  static String safeSegment(String raw) {
    final buffer = StringBuffer();
    for (final c in raw.codeUnits) {
      if (_safeCodeUnit(c)) {
        buffer.writeCharCode(c);
      } else {
        buffer.write('%${c.toRadixString(16).toUpperCase().padLeft(4, '0')}');
      }
    }
    final encoded = buffer.toString();
    if (encoded.length <= 96) return encoded;
    return 'h${sha256.convert(utf8.encode(raw)).toString()}';
  }

  File _fileOf(ChatDraftScope scope) {
    final name = switch (scope) {
      FormalDraftScope(:final sessionId, :final storyLineId) =>
        'formal-${safeSegment(sessionId)}-${safeSegment(storyLineId)}',
      PreviewDraftScope(:final cardId) => 'preview-${safeSegment(cardId)}',
    };
    return File('${_dir.path}/$name.json');
  }

  // —— 契约实现 ————————————————————————————————————

  @override
  Future<ChatDraftLoad> load(ChatDraftScope scope) {
    // 与写共用同一作用域队列：切换作用域时不会读到未完成写之前的旧状态。
    return _gate.enqueue(scope.key, () async {
      final loaded = await _read(scope);
      final record = loaded.record;
      if (record != null) _gate.markWritten(scope, record.editSerial);
      return ChatDraftLoad(
          record: record,
          corrupted: loaded.corrupted,
          serialFloor:
              _gate.serialFloor(scope, recordSerial: record?.editSerial ?? 0));
    });
  }

  Future<ChatDraftLoad> _read(ChatDraftScope scope) async {
    final file = _fileOf(scope);
    String contents;
    try {
      contents = await file.readAsString();
    } on PathNotFoundException {
      return const ChatDraftLoad();
    } on FileSystemException {
      // 读取失败（权限/IO）：按损坏路径保留原文件并上报，不吞错误迹象。
      return const ChatDraftLoad(corrupted: true);
    }
    try {
      final decoded = _decode(contents, scope);
      return ChatDraftLoad(record: decoded);
    } on FormatException {
      await _quarantine(file);
      return const ChatDraftLoad(corrupted: true);
    }
  }

  ChatDraftRecord _decode(String contents, ChatDraftScope scope) {
    final Map<String, Object?> json;
    try {
      final value = jsonDecode(contents);
      if (value is! Map<String, Object?>) {
        throw const FormatException('draft record is not an object');
      }
      json = value;
    } on FormatException {
      rethrow;
    }
    if (json['schemaVersion'] != ChatDraftRecord.schemaVersion) {
      throw const FormatException('unsupported draft schemaVersion');
    }
    if (json['kind'] != scope.kind) {
      throw const FormatException('draft scope kind mismatch');
    }
    final text = json['text'];
    if (text is! String) throw const FormatException('draft text missing');
    final serial = json['editSerial'];
    if (serial is! int || serial < 0) {
      throw const FormatException('draft editSerial invalid');
    }
    final updatedAt = json['updatedAt'];
    if (updatedAt is! int) {
      throw const FormatException('draft updatedAt invalid');
    }
    int? selection(Object? key) {
      final value = json[key];
      if (value == null) return null;
      if (value is! int || value < 0) {
        throw const FormatException('draft selection invalid');
      }
      return value;
    }

    // 作用域字段逐项核对，防止串稿；不匹配视作损坏记录。
    switch (scope) {
      case FormalDraftScope(:final sessionId, :final storyLineId):
        if (json['sessionId'] != sessionId ||
            json['storyLineId'] != storyLineId) {
          throw const FormatException('draft scope mismatch');
        }
      case PreviewDraftScope(:final cardId):
        if (json['cardId'] != cardId) {
          throw const FormatException('draft scope mismatch');
        }
    }
    return ChatDraftRecord(
      scope: scope,
      text: text,
      selectionBase: selection('selectionBase'),
      selectionExtent: selection('selectionExtent'),
      editSerial: serial,
      updatedAt: DateTime.fromMillisecondsSinceEpoch(updatedAt),
    );
  }

  /// 保留损坏原文件：改名 `.corrupt-<时间戳>`；改名失败则原地保留。
  Future<void> _quarantine(File file) async {
    try {
      await file.rename(
          '${file.path}.corrupt-${DateTime.now().millisecondsSinceEpoch}');
    } on FileSystemException {
      // 原文件保留在原地，后续保存覆盖前仍然可被人工检查。
    }
  }

  @override
  Future<ChatDraftSaveOutcome> save(ChatDraftRecord record) {
    final generation = _gate.generation;
    return _gate.enqueue(record.scope.key, () async {
      if (generation != _gate.generation) {
        return ChatDraftSaveOutcome.superseded;
      }
      if (_gate.gated(record.scope, record.editSerial)) {
        return ChatDraftSaveOutcome.superseded;
      }
      await _ensureDir();
      final target = _fileOf(record.scope);
      final tmp = File('${target.path}.tmp');
      await tmp.writeAsString(_encode(record), flush: true);
      try {
        await tmp.rename(target.path);
      } on FileSystemException {
        try {
          await tmp.delete();
        } on FileSystemException {
          // rename 与删除都失败时保留 tmp 供下次启动清理。
        }
        rethrow;
      }
      _gate.markWritten(record.scope, record.editSerial);
      return ChatDraftSaveOutcome.committed;
    });
  }

  String _encode(ChatDraftRecord record) {
    final formal = record.scope is FormalDraftScope
        ? record.scope as FormalDraftScope
        : null;
    final preview = record.scope is PreviewDraftScope
        ? record.scope as PreviewDraftScope
        : null;
    return jsonEncode({
      'schemaVersion': ChatDraftRecord.schemaVersion,
      'kind': record.scope.kind,
      if (formal != null) ...{
        'sessionId': formal.sessionId,
        'storyLineId': formal.storyLineId,
      },
      if (preview != null) 'cardId': preview.cardId,
      'text': record.text,
      'selectionBase': record.selectionBase,
      'selectionExtent': record.selectionExtent,
      'editSerial': record.editSerial,
      'updatedAt': record.updatedAt.millisecondsSinceEpoch,
    });
  }

  @override
  Future<void> clear(ChatDraftScope scope, {required int serial}) {
    final generation = _gate.generation;
    return _gate.enqueue(scope.key, () async {
      if (generation != _gate.generation) return;
      // Read the actual record too: a newly constructed store has no in-memory
      // lastWritten yet. Corrupt/unreadable originals remain preserved.
      final loaded = await _read(scope);
      if (loaded.corrupted ||
          _gate.newerWritten(scope, serial) ||
          (loaded.record?.editSerial ?? 0) > serial) {
        return;
      }
      _gate.markScopeCleared(scope, serial);
      await _deleteQuietly(_fileOf(scope));
    });
  }

  @override
  Future<void> clearSession(String sessionId, {required int serial}) {
    return _gate.enqueue('formal:$sessionId', () async {
      _gate.markSessionCleared(sessionId, serial);
      final prefix = 'formal-${safeSegment(sessionId)}-';
      await _deleteMatches(prefix);
    });
  }

  @override
  Future<void> clearCard(String cardId, {required int serial}) {
    return _gate.enqueue('preview:$cardId', () async {
      _gate.markCardCleared(cardId, serial);
      await _deleteQuietly(
          File('${_dir.path}/preview-${safeSegment(cardId)}.json'));
    });
  }

  @override
  Future<void> clearAll() async {
    _gate.resetForWipe();
    await _gate.drain();
    try {
      if (!await _dir.exists()) return;
      await for (final entity
          in _dir.list(followLinks: false).where((e) => e is File)) {
        final file = entity as File;
        final name = file.uri.pathSegments.last;
        if (name.endsWith('.json') ||
            name.endsWith('.tmp') ||
            name.contains('.json.corrupt-')) {
          await _deleteQuietly(file);
        }
      }
    } on FileSystemException {
      // 清理失败保留现场，不阻塞调用方。
    }
  }

  Future<void> _deleteMatches(String prefix) async {
    try {
      if (!await _dir.exists()) return;
      await for (final entity
          in _dir.list(followLinks: false).where((e) => e is File)) {
        final file = entity as File;
        final name = file.uri.pathSegments.last;
        if (name.startsWith(prefix) && name.endsWith('.json')) {
          await _deleteQuietly(file);
        }
      }
    } on FileSystemException {
      // 清理失败保留现场。
    }
  }

  Future<void> _deleteQuietly(File file) async {
    try {
      await file.delete();
    } on PathNotFoundException {
      // 目标已不存在，即为本来的目标状态。
    } on FileSystemException {
      // 删除失败保留现场，不阻塞队列。
    }
  }

  @override
  Future<void> flush() => _gate.drain();
}
