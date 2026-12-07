import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

/// UI recovery evidence, never a message identity or a replacement for SQLite.
/// Kept separate from the approved v1 draft files. No startup deletion policy.
class ChatRecoveryStore {
  final Directory directory;
  Future<void> _tail = Future.value();
  ChatRecoveryStore(String path) : directory = Directory(path);

  File fileFor(String key) => File('${directory.path}/'
      '${sha256.convert(utf8.encode(key))}.json');

  Future<T> _serial<T>(Future<T> Function() action) {
    final next = _tail.then((_) => action());
    _tail = next.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return next;
  }

  Future<Map<String, dynamic>?> read(String key) => _serial(() async {
        final file = fileFor(key);
        if (!await file.exists()) return null;
        try {
          final json = jsonDecode(await file.readAsString());
          if (json is! Map<String, dynamic> ||
              json['version'] != 1 ||
              json['key'] != key ||
              json['value'] is! Map<String, dynamic>) {
            throw const FormatException('Invalid recovery record');
          }
          return json['value'] as Map<String, dynamic>;
        } on FormatException {
          // Keep the active file too: further writes must fail closed until
          // the user resolves it, instead of overwriting an unreadable intent.
          throw StateError('恢复记录损坏，原文件已保留；请先核对存储。');
        }
      });

  Future<void> write(String key, Map<String, dynamic> value) =>
      _serial(() async {
        await directory.create(recursive: true);
        final target = fileFor(key);
        if (await target.exists()) {
          try {
            final old = jsonDecode(await target.readAsString());
            if (old is! Map ||
                old['version'] != 1 ||
                old['key'] != key ||
                old['value'] is! Map) {
              throw const FormatException();
            }
          } on FormatException {
            throw StateError('恢复记录损坏，原文件已保留；未覆盖。');
          }
        }
        final tmp = File('${target.path}.tmp');
        await tmp.writeAsString(
            jsonEncode({
              'version': 1,
              'key': key,
              'value': value,
            }),
            flush: true);
        await tmp.rename(target.path);
      });

  /// Only a confirmed receipt or explicit human acknowledgement removes an
  /// individual intent. Missing targets are already in the requested state.
  Future<void> remove(String key) => _serial(() async {
        try {
          await fileFor(key).delete();
        } on PathNotFoundException {
          // No record to acknowledge.
        }
      });

  Future<void> flush() => _tail;
}
