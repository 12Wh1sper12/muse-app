import 'dart:convert';

import '../api.dart';
import '../core/backup_package.dart';
import 'file_operations.dart';

/// Read-only preview of one existing portable package.
///
/// The numbers are the package's own manifest. This wrapper does not add a
/// version field or a second package format.
class BackupPackagePreview {
  final Object? formatVersion;
  final Object? packageVersion;
  final Map<String, int> tableRowCounts;
  final int resourceCount;
  final int resourceBytes;
  final bool includesTurnJournal;
  final bool targetLibraryNonEmpty;

  const BackupPackagePreview({
    required this.formatVersion,
    required this.packageVersion,
    required this.tableRowCounts,
    required this.resourceCount,
    required this.resourceBytes,
    required this.includesTurnJournal,
    required this.targetLibraryNonEmpty,
  });
}

/// One layer over the existing portable backup engine.
///
/// Export, decode, disposable validation, restore identity and recovery all
/// stay in the current API. File bytes and SQLite are not one transaction.
class BackupTransfer {
  BackupTransfer(this.api) : _request = BackupRestoreRequest(api);

  final ApiClient api;
  final BackupRestoreRequest _request;

  /// Rejects a declared length before any package bytes are read.
  void ensureWithinLimit(int declaredLength) {
    if (declaredLength > maxBackupPackageBytes) {
      throw const FormatException('Backup exceeds 128 MiB');
    }
  }

  Future<String> exportPackage() => api.exportPortableBackup();

  /// Decodes [text] and runs the existing import validator on a disposable
  /// database. The target library is only read to report whether it has rows.
  Future<BackupPackagePreview> preview(String text) async {
    ensureWithinLimit(text.length);
    ensureWithinLimit(utf8.encode(text).length);
    final root = jsonDecode(text);
    if (root is! Map<String, dynamic>) {
      throw const FormatException('unsupported portable backup package');
    }
    final package = decodePortableBackup(text);
    await ApiBackup.validateBackupSnapshot(jsonEncode(package.snapshot));
    final counts = <String, int>{
      for (final entry in package.snapshot.entries)
        if (entry.value is List) entry.key: (entry.value as List).length,
    };
    final formatVersion = package.snapshot['formatVersion'];
    var resources = 0;
    for (final resource in package.resources) {
      resources += resource.size;
    }
    return BackupPackagePreview(
      formatVersion: formatVersion,
      packageVersion: root['packageVersion'],
      tableRowCounts: counts,
      resourceCount: package.resources.length,
      resourceBytes: resources,
      includesTurnJournal:
          formatVersion is num && formatVersion.toInt() >= 2,
      targetLibraryNonEmpty: await _targetLibraryNonEmpty(),
    );
  }

  Future<void> restore(List<int> bytes) {
    ensureWithinLimit(bytes.length);
    return _request.restore(bytes);
  }

  Future<int> recover() => api.recoverBackupRestoreOperations();

  Future<bool> _targetLibraryNonEmpty() async {
    try {
      return await api.hasLocalLibraryData();
    } catch (_) {
      // A damaged or unreadable target still requires overwrite confirmation.
      return true;
    }
  }
}
