import 'dart:async';
import 'dart:convert';
import 'package:drift/drift.dart';
import 'package:file_picker/file_picker.dart';

/// Only replaces the OS picker; database and backup API calls stay real.
class BackupFixturePicker extends FilePicker {
  FilePickerResult? selection;
  Completer<FilePickerResult?>? holdPick;
  String? destination;
  Object? saveError;
  Uint8List? saved;
  int picks = 0, saves = 0;
  bool? eagerRead;

  void choose(String text, {String name = 'muse-example.json'}) {
    final bytes = Uint8List.fromList(utf8.encode(text));
    selection = FilePickerResult(
        [PlatformFile(name: name, size: bytes.length, bytes: bytes)]);
  }

  @override
  Future<String?> saveFile(
      {String? dialogTitle,
      String? fileName,
      String? initialDirectory,
      FileType type = FileType.any,
      List<String>? allowedExtensions,
      Uint8List? bytes,
      bool lockParentWindow = false}) async {
    saves++;
    saved = bytes;
    if (saveError != null) {
      throw saveError!;
    }
    return destination;
  }

  @override
  Future<FilePickerResult?> pickFiles(
      {String? dialogTitle,
      String? initialDirectory,
      FileType type = FileType.any,
      List<String>? allowedExtensions,
      Function(FilePickerStatus)? onFileLoading,
      bool allowCompression = true,
      int compressionQuality = 30,
      bool allowMultiple = false,
      bool withData = false,
      bool withReadStream = false,
      bool lockParentWindow = false,
      bool readSequential = false}) async {
    picks++;
    eagerRead = withData;
    return holdPick == null ? selection : await holdPick!.future;
  }
}

/// Commits SQLite, then loses one commit response, as on the real API boundary.
class BackupCommitResponseFailure extends QueryInterceptor {
  bool _armed = false;
  bool _failed = false;
  @override
  Future<int> runUpdate(
      QueryExecutor executor, String sql, List<Object?> args) async {
    final result = await executor.runUpdate(sql, args);
    if (!_failed &&
        sql.contains('backup_restore_operations') &&
        args.contains('committed')) {
      _armed = true;
    }
    return result;
  }

  @override
  Future<void> commitTransaction(TransactionExecutor inner) async {
    await inner.send();
    if (_armed) {
      _armed = false;
      _failed = true;
      throw StateError('fixture lost commit response');
    }
  }
}
