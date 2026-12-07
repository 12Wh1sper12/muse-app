import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/backup_transfer.dart';
import 'package:muse_app/core/backup_package.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/ui/library/global_workspace_navigation.dart';
import 'package:muse_app/ui/muse_theme.dart';
import 'package:muse_app/ui/settings/backup_page.dart';
import 'package:muse_app/ui/settings/settings_hub_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase database;
  late ApiClient api;

  setUp(() {
    database = AppDatabase.forValidation();
    api = ApiClient.forDatabase(database);
  });

  tearDown(() async {
    await database.close();
  });

  Future<void> pump(WidgetTester tester, Widget home) async {
    await tester.pumpWidget(MaterialApp(theme: museTheme(), home: home));
    await tester.pump();
  }

  BackupSelectedFile fileOf(List<int> bytes, {int? length, int? reads}) {
    final counter = reads == null ? null : _Count();
    return BackupSelectedFile(
        name: 'muse-backup.json',
        length: length ?? bytes.length,
        read: () async {
          counter?.value++;
          return bytes;
        });
  }

  testWidgets('settings hub opens the backup page', (tester) async {
    await tester.pumpWidget(MaterialApp(
        theme: museTheme(),
        builder: (context, child) =>
            GlobalWorkspaceScope(api: api, child: child!),
        home: const SettingsHubPage()));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
        find.byKey(const Key('settings-backup')), 400,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(find.byKey(const Key('settings-backup')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('backup-page')), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('backup-status'))).data,
        '未选');
  });

  testWidgets('backup page starts unselected', (tester) async {
    await pump(tester, BackupPage(api: api, pickFile: () async => null));
    expect(tester.widget<Text>(find.byKey(const Key('backup-status'))).data,
        '未选');
    expect(find.text('覆盖当前资料'), findsNothing);
  });

  testWidgets('pick shows previewing then the precheck summary', (tester) async {
    final gate = Completer<BackupPackagePreview>();
    final transfer = _ScriptedTransfer(api, previewGate: gate);
    var picks = 0;
    await pump(
        tester,
        BackupPage(
            api: api,
            transfer: transfer,
            pickFile: () async {
              picks++;
              return fileOf(utf8.encode('{"packageVersion":1}'));
            },
            saveFile: (_, __) async => true));
    await tester.tap(find.byKey(const Key('backup-pick')));
    await tester.pump();
    expect(picks, 1);
    expect(tester.widget<Text>(find.byKey(const Key('backup-status'))).data,
        '预检中');
    gate.complete(const BackupPackagePreview(
        formatVersion: 2,
        packageVersion: 1,
        tableRowCounts: {'cards': 1, 'messages': 0},
        resourceCount: 2,
        resourceBytes: 40,
        includesTurnJournal: true,
        targetLibraryNonEmpty: false));
    await tester.pump();
    expect(tester.widget<Text>(find.byKey(const Key('backup-status'))).data,
        '待确认');
    final summary =
        tester.widget<Text>(find.byKey(const Key('backup-summary'))).data!;
    expect(summary, contains('格式版本：2'));
    expect(summary, contains('包版本：1'));
    expect(summary, contains('表行数：'));
    expect(summary, contains('cards：1'));
    expect(summary, contains('资源：2 个，40 字节'));
    expect(summary, contains('回合日志：含'));
    expect(summary, contains('当前资料库：空'));
    expect(summary, contains('整库覆盖，不是合并'));
    expect(find.text('文件发布和数据库写入不是同一个事务。'), findsOneWidget);
  });

  testWidgets('preview failure keeps the library unconfirmed', (tester) async {
    final transfer = _ScriptedTransfer(api, previewError: const FormatException('bad'));
    await pump(
        tester,
        BackupPage(
            api: api,
            transfer: transfer,
            pickFile: () async => fileOf(utf8.encode('{')),
            saveFile: (_, __) async => true));
    await tester.tap(find.byKey(const Key('backup-pick')));
    await tester.pump();
    expect(tester.widget<Text>(find.byKey(const Key('backup-status'))).data,
        '预检失败');
    expect(find.text('预检失败。文件未能通过校验，资料库未改动。'), findsOneWidget);
    expect(transfer.restores, 0);
    expect(find.byKey(const Key('backup-confirm')), findsNothing);
  });

  testWidgets('empty library confirms once and does not offer overwrite',
      (tester) async {
    final transfer = _ScriptedTransfer(
        api,
        previewResult: const BackupPackagePreview(
            formatVersion: 2,
            packageVersion: 1,
            tableRowCounts: {'cards': 1},
            resourceCount: 0,
            resourceBytes: 0,
            includesTurnJournal: true,
            targetLibraryNonEmpty: false));
    await pump(
        tester,
        BackupPage(
            api: api,
            transfer: transfer,
            pickFile: () async => fileOf(utf8.encode('{}')),
            saveFile: (_, __) async => true));
    await tester.tap(find.byKey(const Key('backup-pick')));
    await tester.pump();
    expect(find.text('覆盖当前资料'), findsNothing);
    await tester.tap(find.byKey(const Key('backup-confirm')));
    await tester.pump();
    expect(transfer.restores, 1);
    expect(find.text('覆盖当前资料'), findsNothing);
    expect(tester.widget<Text>(find.byKey(const Key('backup-status'))).data,
        '成功');
  });

  testWidgets('non-empty library requires a second confirm labeled overwrite',
      (tester) async {
    final transfer = _ScriptedTransfer(
        api,
        previewResult: const BackupPackagePreview(
            formatVersion: 2,
            packageVersion: 1,
            tableRowCounts: {'cards': 2},
            resourceCount: 1,
            resourceBytes: 8,
            includesTurnJournal: false,
            targetLibraryNonEmpty: true));
    await pump(
        tester,
        BackupPage(
            api: api,
            transfer: transfer,
            pickFile: () async => fileOf(utf8.encode('{}')),
            saveFile: (_, __) async => true));
    await tester.tap(find.byKey(const Key('backup-pick')));
    await tester.pump();
    expect(find.textContaining('当前资料库：非空'), findsOneWidget);
    expect(find.textContaining('回合日志：不含'), findsOneWidget);
    expect(find.text('覆盖当前资料'), findsNothing);
    await tester.tap(find.byKey(const Key('backup-confirm')));
    await tester.pump();
    expect(transfer.restores, 0);
    expect(tester.widget<Text>(find.byKey(const Key('backup-status'))).data,
        '待确认');
    expect(find.text('覆盖当前资料'), findsOneWidget);
    await tester.tap(find.byKey(const Key('backup-overwrite')));
    await tester.pump();
    expect(transfer.restores, 1);
    expect(tester.widget<Text>(find.byKey(const Key('backup-status'))).data,
        '成功');
  });

  testWidgets('importing state is visible before success', (tester) async {
    final gate = Completer<void>();
    final transfer = _ScriptedTransfer(
        api,
        previewResult: const BackupPackagePreview(
            formatVersion: 2,
            packageVersion: 1,
            tableRowCounts: {'cards': 1},
            resourceCount: 0,
            resourceBytes: 0,
            includesTurnJournal: true,
            targetLibraryNonEmpty: false),
        restoreGate: gate);
    await pump(
        tester,
        BackupPage(
            api: api,
            transfer: transfer,
            pickFile: () async => fileOf(utf8.encode('{}')),
            saveFile: (_, __) async => true));
    await tester.tap(find.byKey(const Key('backup-pick')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('backup-confirm')));
    await tester.pump();
    expect(tester.widget<Text>(find.byKey(const Key('backup-status'))).data,
        '导入中');
    gate.complete();
    await tester.pump();
    expect(tester.widget<Text>(find.byKey(const Key('backup-status'))).data,
        '成功');
  });

  testWidgets('committed interrupt names the library and asks for the same file',
      (tester) async {
    final transfer = _ScriptedTransfer(
        api,
        previewResult: const BackupPackagePreview(
            formatVersion: 2,
            packageVersion: 1,
            tableRowCounts: {'cards': 1},
            resourceCount: 0,
            resourceBytes: 0,
            includesTurnJournal: true,
            targetLibraryNonEmpty: false),
        restoreError: BackupRestoreCommittedException(
            'op-b1', StateError('lost response')));
    await pump(
        tester,
        BackupPage(
            api: api,
            transfer: transfer,
            pickFile: () async => fileOf(utf8.encode('{}')),
            saveFile: (_, __) async => true));
    await tester.tap(find.byKey(const Key('backup-pick')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('backup-confirm')));
    await tester.pump();
    expect(tester.widget<Text>(find.byKey(const Key('backup-status'))).data,
        '已提交待确认');
    expect(find.textContaining('库已提交、资源确认中断'), findsOneWidget);
    expect(find.textContaining('请用同一文件再试'), findsOneWidget);
    expect(find.textContaining('全部失败'), findsNothing);
    expect(find.textContaining('全部回滚'), findsNothing);
    expect(transfer.recovers, 1);
    expect(transfer.restores, 1);
    await tester.tap(find.byKey(const Key('backup-retry')));
    await tester.pump();
    expect(transfer.restores, 2);
    expect(tester.widget<Text>(find.byKey(const Key('backup-status'))).data,
        '成功');
  });

  testWidgets('UI precheck rejects a fake length above 128 MiB without reading',
      (tester) async {
    final reads = _Count();
    final transfer = _ScriptedTransfer(api);
    await pump(
        tester,
        BackupPage(
            api: api,
            transfer: transfer,
            pickFile: () async => BackupSelectedFile(
                name: 'huge.json',
                length: maxBackupPackageBytes + 1,
                read: () async {
                  reads.value++;
                  return const [1];
                }),
            saveFile: (_, __) async => true));
    await tester.tap(find.byKey(const Key('backup-pick')));
    await tester.pump();
    expect(reads.value, 0);
    expect(transfer.previews, 0);
    expect(transfer.restores, 0);
    expect(tester.widget<Text>(find.byKey(const Key('backup-status'))).data,
        '预检失败');
    expect(find.text('备份超过 128 MiB，已拒绝。'), findsOneWidget);
  });

  testWidgets('export calls save and pick calls the injected picker',
      (tester) async {
    var picks = 0;
    var saves = 0;
    List<int>? saved;
    const package = '{"packageVersion":1,"resources":[]}';
    await pump(
        tester,
        BackupPage(
            api: api,
            transfer: _ExportTransfer(api, package),
            pickFile: () async {
              picks++;
              return null;
            },
            saveFile: (bytes, name) async {
              saves++;
              saved = bytes;
              expect(name, 'muse-backup.json');
              return true;
            }));
    await tester.tap(find.byKey(const Key('backup-export')));
    await tester.pump();
    expect(saves, 1);
    expect(utf8.decode(saved!), package);
    expect(find.text('已交给系统保存。'), findsOneWidget);
    await tester.tap(find.byKey(const Key('backup-pick')));
    await tester.pump();
    expect(picks, 1);
    expect(tester.widget<Text>(find.byKey(const Key('backup-status'))).data,
        '未选');
  });
}

class _Count {
  int value = 0;
}

class _ExportTransfer extends BackupTransfer {
  _ExportTransfer(super.api, this.package);
  final String package;

  @override
  Future<String> exportPackage() async => package;
}

class _ScriptedTransfer extends BackupTransfer {
  _ScriptedTransfer(super.api,
      {this.previewResult,
      this.previewGate,
      this.previewError,
      this.restoreGate,
      this.restoreError});

  final BackupPackagePreview? previewResult;
  final Completer<BackupPackagePreview>? previewGate;
  final Object? previewError;
  final Completer<void>? restoreGate;
  final Object? restoreError;
  int previews = 0;
  int restores = 0;
  int recovers = 0;

  @override
  Future<BackupPackagePreview> preview(String text) async {
    previews++;
    final error = previewError;
    if (error != null) {
      throw error;
    }
    final gate = previewGate;
    if (gate != null) {
      return gate.future;
    }
    return previewResult!;
  }

  @override
  Future<void> restore(List<int> bytes) async {
    restores++;
    final gate = restoreGate;
    if (gate != null) {
      await gate.future;
    }
    final error = restoreError;
    if (error != null && restores == 1) {
      throw error;
    }
  }

  @override
  Future<int> recover() async {
    recovers++;
    return 0;
  }
}
