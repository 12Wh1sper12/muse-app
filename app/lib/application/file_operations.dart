import 'dart:convert';
import '../api.dart';
import '../core/backup_package.dart';
import '../core/cards.dart';
import '../core/util.dart' show newId;

/// File picking and navigation belong to the replacement frontend/platform.
/// This object owns the persistent import intent across errors and retries.
class CardImportOperation {
  CardImportOperation(this.api, {this.novelId, String? operationId})
      : operationId = operationId ?? newId();
  final ApiClient api;
  final String? novelId;
  final String operationId;
  CardImportPreview? _preview;
  Future<({String id, String name})>? _pending;
  ({String id, String name})? result;
  bool _submitted = false;
  bool _previewing = false;

  Future<CardImportPreview> preview(List<int> bytes, String fileName) async {
    if (_submitted || _previewing) {
      throw StateError('Import already submitted');
    }
    final format = fileName.toLowerCase().split('.').last;
    if (bytes.length > maxCardBytesForFormat(format)) {
      throw FormatException('Card file too large (${format == 'png' ? '64' : '32'} MiB limit)');
    }
    _previewing = true;
    try {
      return _preview = await api.previewGameCardImport(bytes, fileName,
          novelId: novelId);
    } on CardImportException catch (error) {
      if (error.problem == CardImportProblem.privateEmbeddedWorldbookUnsupported) {
        _preview = null;
      }
      rethrow;
    } finally {
      _previewing = false;
    }
  }

  /// [mark] is the user's multi-character decision. It is written only when
  /// the card is saved; a confirm that already succeeded returns that card.
  Future<({String id, String name})> confirm({MultiCharacterMark? mark}) {
    if (_previewing) throw StateError('Wait for the preview to finish');
    if (result case final saved?) return Future.value(saved);
    if (_pending case final pending?) return pending;
    final preview = _preview;
    if (preview == null) throw StateError('Preview is required');
    _submitted = true;
    final future = api
        .confirmCardImport(preview,
            operationId: operationId, novelId: novelId, mark: mark)
        .then((saved) {
      result = saved;
      return saved;
    });
    late final Future<({String id, String name})> operation;
    operation = future.whenComplete(() {
      if (identical(_pending, operation)) _pending = null;
    });
    return _pending = operation;
  }
}

typedef BackupRestoreCommand = Future<void> Function(String text,
    {required String operationId});

class BackupRestoreRequest {
  BackupRestoreRequest(this.api, {BackupRestoreCommand? restoreCommand})
      : _restore = restoreCommand ?? api.importBackupFile;
  final ApiClient api;
  final BackupRestoreCommand _restore;
  String? _fingerprint, _operationId;
  Future<void>? _pending;

  /// Retry retains the identity for the same file, including uncertain receipts.
  /// The host obtains explicit overwrite confirmation before calling restore.
  Future<void> restore(List<int> bytes) {
    if (bytes.length > maxBackupPackageBytes) {
      throw const FormatException('Backup exceeds 128 MiB');
    }
    final fingerprint = cardFileFingerprint(bytes);
    if (_pending != null) {
      if (fingerprint != _fingerprint) {
        throw StateError('A different restore is running');
      }
      return _pending!;
    }
    if (_fingerprint != fingerprint) {
      _fingerprint = fingerprint;
      _operationId = newId();
    }
    late final Future<void> operation;
    operation = _restore(utf8.decode(bytes), operationId: _operationId!)
        .then<void>((_) {})
        .whenComplete(() {
      if (identical(_pending, operation)) _pending = null;
    });
    return _pending = operation;
  }
}
