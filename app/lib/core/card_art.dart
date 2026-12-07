// 角色立绘文件存储（M1 P0-2）。
//
// 改动原因（2026-09-30）：酒馆 PNG 卡的图片本体即角色立绘，此前导入只取
// ccv3/chara/ccv2 文本块、图像直接丢弃（cards.dart readPngCard）。
// 本模块负责立绘文件落地/解析/清理；卡 data JSON 内只存相对路径
// （avatar 键），character_cards 表不迁移、备份走 data 列自动带上。
//
// 纯 Dart（dart:io 文件操作，无 Flutter import），根目录由调用方注入，
// 测试用临时目录即可全流程验证。
library;

import 'dart:io';
import 'dart:typed_data';
import 'package:path/path.dart' as p;
import 'package:crypto/crypto.dart';

/// 立绘在根目录下的子目录名。
const cardAvatarDir = 'avatars';

/// 小说封面在根目录下的子目录名。
const novelCoverDir = 'covers';

/// 角色立绘 / 小说封面文件存储。
class CardArtStore {
  static int _tempSeq = 0;

  /// 立绘根目录（通常为应用文档目录）。
  final String rootDir;

  /// 子目录（'avatars' 角色立绘 / 'covers' 小说封面）。
  final String subdir;

  const CardArtStore(this.rootDir, {this.subdir = cardAvatarDir});

  String _abs(String rel) {
    if (rel.contains('\\') ||
        rel.contains(':') ||
        p.posix.isAbsolute(rel) ||
        rel.split('/').any((s) => s.isEmpty || s == '.' || s == '..') ||
        !(rel.startsWith('avatars/') ||
            rel.startsWith('covers/') ||
            rel.startsWith('assets/imports/') ||
            rel.startsWith('assets/portraits/') ||
            rel.startsWith('assets/artwork/') ||
            rel.startsWith('staging/'))) {
      throw const FormatException('invalid local resource path');
    }
    return '$rootDir/$rel';
  }

  /// Publish only a unique operation-owned file. A retry verifies existing bytes.
  Future<void> publish(
      String operationId, String relativePath, Uint8List bytes) async {
    if (!RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(operationId)) {
      throw const FormatException('invalid operation ID');
    }
    final dest = fileFor(relativePath);
    if (await dest.exists()) {
      if (sha256.convert(await dest.readAsBytes()) != sha256.convert(bytes)) {
        throw StateError('resource collision');
      }
      return;
    }
    final stage = fileFor('staging/$operationId.part');
    await stage.parent.create(recursive: true);
    if (await stage.exists()) {
      if (await stage.length() != bytes.length ||
          sha256.convert(await stage.readAsBytes()) != sha256.convert(bytes)) {
        throw StateError('staged resource verification failed');
      }
    } else {
      await stage.writeAsBytes(bytes, flush: true);
    }
    if (sha256.convert(await stage.readAsBytes()) != sha256.convert(bytes)) {
      throw StateError('resource verification failed');
    }
    await dest.parent.create(recursive: true);
    await stage.rename(dest.path);
  }

  Future<void> deleteRelative(String relativePath) async {
    final file = fileFor(relativePath);
    if (await file.exists()) await file.delete();
  }

  /// 保存立绘文件，返回相对路径（'<subdir>/<cardId>.<ext>'）。
  /// [ext] 不带点；覆盖同 id 旧文件（换立绘即覆盖）。
  Future<String> saveForCard(String cardId, Uint8List bytes,
      {String ext = 'png'}) async {
    final dir = Directory('$rootDir/$subdir');
    final rel = '$subdir/$cardId.$ext';
    final destPath = _abs(rel);
    await dir.create(recursive: true);

    File temp;
    while (true) {
      temp = File('$destPath.tmp.$pid.${_tempSeq++}');
      try {
        await temp.create(exclusive: true);
        break;
      } on PathExistsException {
        // Isolates share a PID but have independent counters.
      }
    }
    try {
      await temp.writeAsBytes(bytes, flush: true);
      await temp.rename(destPath);
    } catch (_) {
      try {
        await temp.delete();
      } on FileSystemException {
        // Preserve the original write or rename failure.
      }
      rethrow;
    }
    return rel;
  }

  /// 相对路径 → 绝对路径 File。调用方负责判空与存在性回退。
  File fileFor(String relativePath) => File(_abs(relativePath));

  /// 删除指定扩展名立绘；文件不存在时静默成功（幂等清理）。
  Future<void> deleteForCard(String cardId, {String ext = 'png'}) async {
    final f = File(_abs('$subdir/$cardId.$ext'));
    if (await f.exists()) await f.delete();
  }
}
