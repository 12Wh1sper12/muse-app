import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/ui/worldbooks/worldbook_management_page.dart';
import 'package:muse_app/ui/worldbooks/worldbook_import_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late AppDatabase db;
  late ApiClient api;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('muse-bprime1-import-widget-');
    db = AppDatabase.forTesting(NativeDatabase(File('${dir.path}/muse.db')));
    api = ApiClient.forDatabase(db);
  });

  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  testWidgets('file precheck summary confirmation creates one global book',
      (tester) async {
    final bytes = utf8.encode(jsonEncode({
      'name': '预检书',
      'entries': [
        {
          'keys': ['城堡'],
          'content': '内容'
        }
      ]
    }));
    await tester.pumpWidget(MaterialApp(
        home: WorldbookImportPage(
            api: api,
            pickFile: () async => (bytes: bytes, name: 'preflight.json'))));
    await tester.tap(find.byKey(const Key('pick-worldbook-file')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('worldbook-import-summary')), findsOneWidget);
    expect(find.textContaining('1 个条目'), findsOneWidget);
    await tester.tap(find.byKey(const Key('confirm-worldbook-import')));
    await tester.pumpAndSettle();
    expect(await api.listWorldbooks(), hasLength(1));
    expect((await api.listWorldbooks()).single['name'], '预检书');
  });

  testWidgets(
      'picker cancellation writes nothing and invalid file stays on page',
      (tester) async {
    var cancelled = true;
    await tester.pumpWidget(MaterialApp(
        home: WorldbookImportPage(
            api: api,
            pickFile: () async => cancelled
                ? null
                : (
                    bytes: utf8.encode('{"name":"x","entries":[1]}'),
                    name: 'bad.json'
                  ))));
    await tester.tap(find.byKey(const Key('pick-worldbook-file')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('worldbook-import-summary')), findsNothing);
    expect(await api.listWorldbooks(), isEmpty);
    cancelled = false;
    await tester.tap(find.byKey(const Key('pick-worldbook-file')));
    await tester.pumpAndSettle();
    expect(find.text('entries 中每一项都必须是对象。'), findsOneWidget);
    expect(await api.listWorldbooks(), isEmpty);
  });

  testWidgets('private management page has no global JSON import entry',
      (tester) async {
    final novelId = await api.createNovel(name: '私有页', data: {});
    await tester.pumpWidget(MaterialApp(
        home: WorldbookManagementPage(
            api: api,
            scope: WorldbookManagementScope.novel(novelId),
            novelName: '私有页')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('worldbooks-import')), findsNothing);
  });
}
