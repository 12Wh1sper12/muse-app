import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/db/app_database.dart';

import '../card_foundation_test.dart' show cardPng;

const privateBookMessage = '小说私有卡带内嵌世界书暂不支持此导入；未创建卡或世界书、未修改文件/现有数据。';

Matcher get scopeRefusal => throwsA(isA<CardImportException>().having(
    (error) => error.problem,
    'problem',
    CardImportProblem.privateEmbeddedWorldbookUnsupported));

String scopeCardJson(
    {int version = 2,
    Object? book = const {
      'entries': [
        {'content': 'SYNTHETIC_SCOPE_LORE', 'constant': true}
      ]
    },
    bool includeBook = true}) {
  final card = <String, dynamic>{
    'name': 'Synthetic scope card',
    'first_mes': 'Synthetic greeting',
    'vendor_unknown': {
      'nested': [1, null, true, 'unchanged']
    },
    if (includeBook) 'character_book': book,
  };
  return jsonEncode(version == 3
      ? {'spec': 'chara_card_v3', 'spec_version': '3.0', 'data': card}
      : {'spec': 'chara_card_v2', 'spec_version': '2.0', ...card});
}

Uint8List scopeCardBytes(String raw, String format) =>
    format == 'png' ? cardPng(raw) : Uint8List.fromList(utf8.encode(raw));

class ScopeSqlAudit extends QueryInterceptor {
  final events = <String>[];
  @override
  TransactionExecutor beginTransaction(QueryExecutor parent) {
    events.add('begin');
    return super.beginTransaction(parent);
  }

  @override
  Future<void> commitTransaction(TransactionExecutor inner) {
    events.add('commit');
    return super.commitTransaction(inner);
  }

  @override
  Future<int> runInsert(
      QueryExecutor executor, String sql, List<Object?> args) {
    events.add(sql);
    return super.runInsert(executor, sql, args);
  }

  @override
  Future<int> runUpdate(
      QueryExecutor executor, String sql, List<Object?> args) {
    events.add(sql);
    return super.runUpdate(executor, sql, args);
  }

  @override
  Future<int> runDelete(
      QueryExecutor executor, String sql, List<Object?> args) {
    events.add(sql);
    return super.runDelete(executor, sql, args);
  }

  @override
  Future<void> runCustom(
      QueryExecutor executor, String sql, List<Object?> args) {
    events.add(sql);
    return super.runCustom(executor, sql, args);
  }

  @override
  Future<void> runBatched(
      QueryExecutor executor, BatchedStatements statements) {
    events.add('batch');
    return super.runBatched(executor, statements);
  }
}

class ScopeArtStore extends CardArtStore {
  ScopeArtStore(super.rootDir);
  final events = <String>[];
  @override
  Future<void> publish(String id, String path, Uint8List bytes) {
    events.add('publish $id $path');
    return super.publish(id, path, bytes);
  }

  @override
  Future<void> deleteRelative(String path) {
    events.add('delete $path');
    return super.deleteRelative(path);
  }
}

class ScopeGateHarness {
  late Directory temp;
  late AppDatabase db;
  late ApiClient api;
  late ScopeArtStore store;
  final audit = ScopeSqlAudit();
  late String novelId;
  late String seedCardId;
  late String privateBookId;

  Future<void> open() async {
    temp = await Directory.systemTemp.createTemp('muse_r1_scope_synthetic_');
    // The SQLite file is never enumerated, copied, hashed or exported.
    db = AppDatabase.forTesting(
        NativeDatabase(File('${temp.path}/synthetic.sqlite'))
            .interceptWith(audit));
    store = ScopeArtStore('${temp.path}/art');
    await Directory(store.rootDir).create();
    await Directory('${temp.path}/inputs').create();
    api = ApiClient.forDatabase(db, cardArtStore: store);
    novelId = await api.createNovel(name: 'Synthetic work', data: {});
    seedCardId = (await api.confirmCardImport(
            await api.previewCardImport(
                utf8.encode(scopeCardJson()), 'seed.json'),
            operationId: 'seed'))
        .id;
    privateBookId = await api.copyGlobalWorldbookToNovel(
        novelId: novelId,
        sourceId: (await api.cardManagedWorldbookId(seedCardId))!);
    final plain =
        await api.createCard({'name': 'Existing private'}, novelId: novelId);
    final session = await api.createSession(
        mode: 'group',
        novelId: novelId,
        memberIds: [seedCardId, plain['id'] as String],
        managedBookSelections: {seedCardId: privateBookId});
    await db.into(db.messages).insert(MessagesCompanion.insert(
        id: 'old-message',
        sessionId: session.id,
        role: 'user',
        content: const Value('SYNTHETIC_OLD_MESSAGE')));
    await store
        .fileFor('staging/unrelated.part')
        .parent
        .create(recursive: true);
    await store.fileFor('staging/unrelated.part').writeAsBytes([7, 8, 9]);
  }

  Future<File> input(List<int> bytes, String name) async {
    final file = File('${temp.path}/inputs/$name');
    await file.writeAsBytes(bytes);
    return file;
  }

  Future<Map<String, Object?>> snapshot() async {
    final tables = <String, Object?>{};
    for (final table in const [
      'card_file_operations',
      'card_archives',
      'character_cards',
      'card_revisions',
      'worldbooks',
      'conversations',
      'messages',
      'generation_worldbook_snapshots',
      'writing_card_sources',
      'scenarios',
    ]) {
      tables[table] =
          (await db.customSelect('SELECT * FROM $table ORDER BY rowid').get())
              .map((row) => row.data)
              .toList();
    }
    final files = <String, Object?>{};
    for (final directory in [
      Directory(store.rootDir),
      Directory('${temp.path}/inputs')
    ]) {
      final entries =
          await directory.list(recursive: true, followLinks: false).toList();
      entries.sort((a, b) => a.path.compareTo(b.path));
      for (final entry in entries) {
        files[entry.path.substring(temp.path.length)] = entry is File
            ? base64Encode(await entry.readAsBytes())
            : 'directory';
      }
    }
    final changes =
        await db.customSelect('SELECT total_changes() AS n').getSingle();
    return {
      'tables': tables,
      'files': files,
      'totalChanges': changes.read<int>('n')
    };
  }

  Future<void> unchanged(String label, Future<void> Function() action) async {
    final before = await snapshot();
    audit.events.clear();
    store.events.clear();
    await action();
    final after = await snapshot();
    expect(after, before, reason: label);
    expect(audit.events, isEmpty,
        reason: 'No mutation, transaction or compensation');
    expect(store.events, isEmpty, reason: 'No publication or cleanup');
    final export = Platform.environment['R1_SCOPE_EVIDENCE_EXPORT'];
    if (export != null) {
      await Directory(export).create(recursive: true);
      await File('$export/$label.json')
          .writeAsString(const JsonEncoder.withIndent('  ').convert({
        'synthetic': true,
        'before': before,
        'after': after,
        'sqlMutationAndTransactionEvents': audit.events,
        'fileMutationEvents': store.events,
        'equal': true,
      }));
    }
  }

  Future<void> close() async {
    await db.close();
    await temp.delete(recursive: true);
  }
}
