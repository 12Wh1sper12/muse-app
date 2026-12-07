import 'dart:convert';
import 'dart:io';

import 'key_store_backend.dart';

class JsonFileKeyStoreBackend implements KeyStoreBackend {
  JsonFileKeyStoreBackend(this.filePath);

  final String filePath;
  static int _seq = 0;
  Map<String, String>? _values;
  Future<void> _queue = Future<void>.value();

  Future<T> _serialize<T>(Future<T> Function() action) {
    final result = _queue.then((_) => action());
    _queue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<Map<String, String>> _load() async {
    if (_values case final values?) return values;
    final file = File(filePath);
    final values = <String, String>{};
    if (await file.exists()) {
      try {
        final decoded = jsonDecode(utf8.decode(await file.readAsBytes()));
        if (decoded is Map<String, dynamic> &&
            decoded.values.every((value) => value is String)) {
          values.addAll(decoded.cast<String, String>());
        }
      } on FormatException {
        // Recover from malformed JSON or UTF-8 on the next write.
      }
    }
    _values = values;
    return values;
  }

  Future<void> _save(Map<String, String> values) async {
    final temp = File('$filePath.tmp.$pid.${_seq++}');
    try {
      await temp.parent.create(recursive: true);
      await temp.writeAsString(jsonEncode(values), encoding: utf8, flush: true);
      await temp.rename(filePath);
      _values = values;
    } catch (_) {
      try {
        await temp.delete();
      } on FileSystemException {
        // The temp file may not have been created.
      }
      rethrow;
    }
  }

  @override
  Future<String?> read(String key) =>
      _serialize(() async => (await _load())[key]);

  @override
  Future<void> write(String key, String value) => _serialize(() async {
        final values = await _load();
        await _save({...values, key: value});
      });

  @override
  Future<void> delete(String key) => _serialize(() async {
        final values = await _load();
        if (!values.containsKey(key)) return;
        await _save(Map<String, String>.of(values)..remove(key));
      });
}

class MigratingKeyStoreBackend implements KeyStoreBackend {
  MigratingKeyStoreBackend({
    required KeyStoreBackend primary,
    required KeyStoreBackend legacy,
  })  : _primary = primary,
        _legacy = legacy;

  final KeyStoreBackend _primary;
  final KeyStoreBackend _legacy;
  Future<void> _queue = Future<void>.value();

  Future<T> _serialize<T>(Future<T> Function() action) {
    final result = _queue.then((_) => action());
    _queue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  // Reserved internal namespace, outside the KeyStore pref_ keyspace.
  String _deletedKey(String key) => '\u0000deleted:$key';

  @override
  Future<String?> read(String key) => _serialize(() async {
        final value = await _primary.read(key);
        if (value != null) return value;
        if (await _primary.read(_deletedKey(key)) != null) return null;

        final legacyValue = await _legacy.read(key);
        if (legacyValue != null) {
          try {
            await _primary.write(key, legacyValue);
          } catch (_) {
            // A failed migration still returns the legacy preference.
          }
        }
        return legacyValue;
      });

  @override
  Future<void> write(String key, String value) => _serialize(() async {
        await _primary.write(key, value);
        await _primary.delete(_deletedKey(key));
      });

  @override
  Future<void> delete(String key) => _serialize(() async {
        var legacyCleared = false;
        try {
          await _legacy.delete(key);
          legacyCleared = true;
        } catch (_) {
          // Remember a failed legacy deletion across app restarts.
          await _primary.write(_deletedKey(key), '1');
        }
        await _primary.delete(key);
        if (legacyCleared) {
          await _primary.delete(_deletedKey(key));
        }
      });
}
