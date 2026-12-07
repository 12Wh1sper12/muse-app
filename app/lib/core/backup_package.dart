/// Bounded, portable backup container. Only explicit resource fields are visited;
/// original JSON, prose, extensions and unknown strings are never rewritten.
library;

import 'dart:convert';
import 'dart:typed_data';
import 'card_art.dart';
import 'cards.dart';

const maxBackupPackageBytes = 128 * 1024 * 1024;
const maxBackupSnapshotBytes = 16 * 1024 * 1024;
const maxBackupResourceBytes = maxCardFileBytes;
const maxBackupResourceTotalBytes = 64 * 1024 * 1024;
const maxBackupResources = 256;

String checkedBackupJson(Map<String, dynamic> snapshot) {
  final json = jsonEncode(snapshot);
  if (json.length > maxBackupSnapshotBytes ||
      utf8.encode(json).length > maxBackupSnapshotBytes) {
    throw const FormatException('backup snapshot exceeds 16 MiB');
  }
  return json;
}

String backupResourceType(String path) {
  // fileFor performs lexical allowlist validation only, without reading disk.
  (const CardArtStore('.')).fileFor(path);
  if (path.startsWith('staging/')) {
    throw const FormatException('staging is not a published resource');
  }
  final extension = path.split('.').last.toLowerCase();
  final type = {
    'json': 'application/json',
    'png': 'image/png',
    'jpg': 'image/jpeg',
    'jpeg': 'image/jpeg',
    'webp': 'image/webp',
    'gif': 'image/gif',
    'bmp': 'image/bmp'
  }[extension];
  if (type == null) {
    throw FormatException('unsupported managed resource type: $path');
  }
  return type;
}

typedef ResourceVisitor = String Function(
    String path, String? expectedFingerprint);

/// Visits and, when requested, replaces actual managed references only.
void visitBackupResources(
    Map<String, dynamic> snapshot, ResourceVisitor visitor) {
  String pathValue(dynamic path, {String? fingerprint}) {
    if (path is! String || path.isEmpty) {
      throw const FormatException('invalid managed resource reference');
    }
    backupResourceType(path);
    return visitor(path, fingerprint);
  }

  void card(Map<String, dynamic> data) {
    final avatar = data['avatar'];
    if (avatar != null && avatar != '') data['avatar'] = pathValue(avatar);
  }

  void cardJson(Map row) {
    final raw = row['data'];
    if (raw is! String) {
      throw const FormatException('card data must be JSON text');
    }
    final parsed = jsonDecode(raw);
    if (parsed is! Map<String, dynamic>) {
      throw const FormatException('card data must be an object');
    }
    final before = parsed['avatar'];
    card(parsed);
    if (before != parsed['avatar']) row['data'] = jsonEncode(parsed);
  }

  for (final row in snapshot['cards'] as List? ?? const []) {
    cardJson(row as Map);
  }
  for (final row in snapshot['card_revisions'] as List? ?? const []) {
    cardJson(row as Map);
  }
  for (final value in snapshot['card_archives'] as List? ?? const []) {
    final row = value as Map;
    final fingerprint = row['fingerprint'];
    if (fingerprint is! String ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(fingerprint)) {
      throw const FormatException('invalid original fingerprint');
    }
    row['originalPath'] =
        pathValue(row['originalPath'], fingerprint: fingerprint);
  }
  for (final value in snapshot['scenarios'] as List? ?? const []) {
    final row = value as Map;
    if (row['cover'] != null && row['cover'] != '') {
      row['cover'] = pathValue(row['cover']);
    }
    final raw = row['data'];
    if (raw is String) {
      final parsed = jsonDecode(raw);
      if (parsed is Map<String, dynamic> && parsed['cards'] is List) {
        final before = jsonEncode(parsed);
        for (final entry in parsed['cards'] as List) {
          if (entry is Map<String, dynamic>) card(entry);
        }
        if (jsonEncode(parsed) != before) row['data'] = jsonEncode(parsed);
      }
    }
  }
  for (final value in snapshot['card_file_operations'] as List? ?? const []) {
    final row = value as Map;
    if (['committed', 'restored_committed'].contains(row['state'])) {
      final paths = jsonDecode(row['paths'] as String) as List;
      row['paths'] = jsonEncode(paths
          .map((p) => pathValue(p, fingerprint: row['fingerprint'] as String))
          .toList());
    }
  }
}

Map<String, String?> backupResourceReferences(Map<String, dynamic> snapshot) {
  final references = <String, String?>{};
  visitBackupResources(snapshot, (path, fingerprint) {
    final old = references[path];
    if (old != null && fingerprint != null && old != fingerprint) {
      throw const FormatException('conflicting resource fingerprints');
    }
    references[path] = fingerprint ?? old;
    return path;
  });
  if (references.length > maxBackupResources) {
    throw const FormatException('backup has more than 256 resources');
  }
  return references;
}

class PortableBackupResource {
  final String id;
  final String path;
  final int size;
  final String fingerprint;
  final String type;
  final String encoded;
  const PortableBackupResource(
      this.id, this.path, this.size, this.fingerprint, this.type, this.encoded);
  Uint8List decode() {
    if (encoded.length != ((size + 2) ~/ 3) * 4 ||
        !RegExp(r'^[A-Za-z0-9+/]*={0,2}$').hasMatch(encoded)) {
      throw const FormatException('invalid resource encoding');
    }
    final bytes = base64.decode(encoded);
    if (bytes.length != size || cardFileFingerprint(bytes) != fingerprint) {
      throw const FormatException('resource size or fingerprint mismatch');
    }
    return bytes;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'path': path,
        'size': size,
        'sha256': fingerprint,
        'type': type,
        'base64': encoded
      };
}

class PortableBackupPackage {
  final Map<String, dynamic> snapshot;
  final List<PortableBackupResource> resources;
  final String fingerprint;
  const PortableBackupPackage(this.snapshot, this.resources, this.fingerprint);
}

PortableBackupPackage decodePortableBackup(String text) {
  if (text.length > maxBackupPackageBytes ||
      utf8.encode(text).length > maxBackupPackageBytes) {
    throw const FormatException('backup package exceeds 128 MiB');
  }
  final data = jsonDecode(text);
  if (data is! Map<String, dynamic> ||
      data['packageVersion'] != 1 ||
      data['snapshot'] is! Map<String, dynamic> ||
      data['resources'] is! List) {
    throw const FormatException('unsupported portable backup package');
  }
  final snapshot = data['snapshot'] as Map<String, dynamic>;
  checkedBackupJson(snapshot);
  final manifest = data['resources'] as List;
  if (manifest.length > maxBackupResources) {
    throw const FormatException('backup has more than 256 resources');
  }
  final references = backupResourceReferences(snapshot);
  final resources = <PortableBackupResource>[];
  final identities = <String>{};
  final paths = <String>{};
  var total = 0;
  for (final item in manifest) {
    if (item is! Map<String, dynamic> ||
        item['id'] is! String ||
        !RegExp(r'^[a-zA-Z0-9_-]{1,128}$').hasMatch(item['id'] as String) ||
        item['path'] is! String ||
        item['size'] is! int ||
        item['sha256'] is! String ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(item['sha256'] as String) ||
        item['base64'] is! String) {
      throw const FormatException('invalid resource manifest');
    }
    final path = item['path'] as String;
    final size = item['size'] as int;
    if (!identities.add(item['id'] as String) || !paths.add(path)) {
      throw const FormatException('duplicate resource identity or path');
    }
    if (size < 0 || size > maxBackupResourceBytes) {
      throw const FormatException('resource exceeds 32 MiB');
    }
    total += size;
    if (total > maxBackupResourceTotalBytes) {
      throw const FormatException('resource total exceeds 64 MiB');
    }
    if (backupResourceType(path) != item['type'] ||
        !references.containsKey(path) ||
        (references[path] != null && references[path] != item['sha256'])) {
      throw const FormatException(
          'resource type, reference or original fingerprint mismatch');
    }
    final resource = PortableBackupResource(
        item['id'] as String,
        path,
        size,
        item['sha256'] as String,
        item['type'] as String,
        item['base64'] as String);
    resources.add(resource);
  }
  if (paths.length != references.length ||
      !paths.containsAll(references.keys)) {
    throw const FormatException('backup resource manifest is incomplete');
  }
  // Reject aggregate limits before allocating any decoded binary buffer.
  for (final resource in resources) {
    resource.decode();
  }
  return PortableBackupPackage(
      snapshot, resources, cardFileFingerprint(utf8.encode(text)));
}
