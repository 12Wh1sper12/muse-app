import 'dart:convert';
import 'dart:io';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_m26dr1_fixture.dart';
import 'package:muse_app/core/chat/game_engine_store.dart';
import 'package:muse_app/core/chat/director.dart';
import 'package:muse_app/core/chat/story_line.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/engine.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late AppDatabase db;
  late ApiClient api;
  late SnapshotAcceptanceData data;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('m26dr1-snapshot-');
    await Engine.initForTesting(filePath: '${dir.path}/snapshot.db');
    db = Engine.instance.db;
    api = ApiClient();
    data = await createSnapshotAcceptanceFixture(api, db);
  });
  tearDown(() async {
    await db.close();
    Engine.reset();
    await dir.delete(recursive: true);
  });
  Future<Conversation> row() =>
      (db.select(db.conversations)..where((t) => t.id.equals(data.session)))
          .getSingle();
  Future<void> evidence(String label) async {
    final target = Platform.environment['M26DR1_EVIDENCE'];
    if (target == null) return;
    final r = await row();
    await File('$target/$label.json')
        .writeAsString(const JsonEncoder.withIndent('  ').convert({
      'session': r.toJson(),
      'messages':
          (await db.select(db.messages).get()).map((m) => m.toJson()).toList()
    }));
  }

  Future<void> targetSnapshot(String line, String raw) async {
    final state = await api.getStoryLineState(data.session);
    await (db.update(db.conversations)..where((t) => t.id.equals(data.session)))
        .write(ConversationsCompanion(
            storyLines: Value(encodeStoryLineState(
                saveStoryLineSnapshot(state, line, directorJson: raw)))));
  }

  test('R1 file SQLite A B A preserves valid event and future values twice',
      () async {
    final initial = await row();
    final messages = await db.select(db.messages).get();
    final before = decodeGameEngineColumn(initial.gameEngineConfig);
    final view = await loadGameEngineView(db, initial);
    expect((view['director']['events'] as List).single['id'], snapshotEventId);
    expect((view['director']['events'] as List).single['status'], 'active');
    await evidence('before');
    for (var i = 1; i <= 2; i++) {
      await api.switchStoryLineInSession(data.session, data.lineB);
      final b = await row();
      await evidence('B-round-$i');
      await api.switchStoryLineInSession(data.session, 'main');
      await evidence('after-round-$i');
      expect(decodeGameEngineColumn(b.gameEngineConfig)['runtime']['director'],
          snapshotRuntimeB());
      expect(b.actorState, snapshotActorB);
      final current = await row();
      expect(decodeGameEngineColumn(current.gameEngineConfig), before);
      expect(current.actorState, initial.actorState);
      expect(current.memberRevisions, initial.memberRevisions);
      expect(current.memberIds, initial.memberIds);
      expect(current.worldbookState, initial.worldbookState);
      expect(current.params, initial.params);
      expect(await db.select(db.messages).get(), messages);
      final state = await api.getStoryLineState(data.session);
      expect(jsonDecode(getStoryLineSnapshot(state, 'main').directorJson!),
          snapshotRuntimeA());
    }
  });
  test(
      'R1 ambiguous target rolls back every conversation column and preserves raw evidence',
      () async {
    final before = await row();
    final messages = await db.select(db.messages).get();
    await evidence('invalid-before');
    await expectLater(
        api.switchStoryLineInSession(data.session, data.invalidLine),
        throwsFormatException);
    expect(await row(), before);
    expect(await db.select(db.messages).get(), messages);
    await evidence('invalid-after');
    expect(
        getStoryLineSnapshot(
                await api.getStoryLineState(data.session), data.invalidLine)
            .directorJson,
        '{"future_only":{"keep":[null,true]}}');
  });
  test(
      'R1 damaged target refuses direct restore and repeated switching without writes',
      () async {
    await targetSnapshot(data.lineB, 'not json');
    final before = await row();
    for (var i = 0; i < 2; i++) {
      await expectLater(api.switchStoryLineInSession(data.session, data.lineB),
          throwsFormatException);
      expect(await row(), before);
    }
    await expectLater(
        restoreDirectorRuntimeFromJson(db, data.session, 'not json'),
        throwsFormatException);
    expect(await row(), before);
  });
  test('R1 deleting current line cannot half commit an ambiguous main restore',
      () async {
    await api.switchStoryLineInSession(data.session, data.lineB);
    await targetSnapshot(
        'main', '{"events":[],"event_status":{"e1":"active"}}');
    final before = await row();
    await expectLater(api.deleteStoryLineInSession(data.session, data.lineB),
        throwsFormatException);
    expect(await row(), before);
    expect((await api.getStoryLineState(data.session)).currentId, data.lineB);
  });
  test(
      'R1 historical DirectorConfig snapshot converts without leaking configuration',
      () async {
    const legacy =
        DirectorConfig(enabled: true, directorPlan: 'old plan', events: [
      DirectorEvent(
          id: snapshotEventId,
          name: 'defined',
          status: DirectorEventStatus.planted)
    ]);
    await targetSnapshot(data.lineB, jsonEncode(legacy.toJson()));
    final before = decodeGameEngineColumn((await row()).gameEngineConfig);
    await api.switchStoryLineInSession(data.session, data.lineB);
    final restored = decodeGameEngineColumn((await row()).gameEngineConfig);
    expect(restored['runtime']['director'], directorRuntimeJson(legacy));
    expect(restored['config_overrides'], before['config_overrides']);
    expect(restored['runtime']['future_runtime'],
        before['runtime']['future_runtime']);
    await api.switchStoryLineInSession(data.session, 'main');
    expect(
        decodeGameEngineColumn((await row()).gameEngineConfig)['runtime']
            ['director'],
        snapshotRuntimeA());
  });
  test('R1 old version1 backup and blob director work without manual upgrade',
      () async {
    final backup = await File('test/fixtures/director_snapshot_legacy_v1.json')
        .readAsString();
    await api.importAll(backup);
    Future<Conversation> oldRow() => (db.select(db.conversations)
          ..where((t) => t.id.equals('m26dr1-legacy')))
        .getSingle();
    expect(
        decodeGameEngineColumn((await oldRow()).gameEngineConfig)['runtime']
            ['director']['event_status'],
        {'e1': 'active'});
    await api.switchStoryLineInSession('m26dr1-legacy', 'old-B');
    expect(
        decodeGameEngineColumn((await oldRow()).gameEngineConfig)['runtime']
            ['director']['event_status'],
        {'e1': 'planted'});
    expect((await oldRow()).actorState, '{"hero":42}');
    await api.switchStoryLineInSession('m26dr1-legacy', 'main');
    expect(
        decodeGameEngineColumn((await oldRow()).gameEngineConfig)['runtime']
            ['director']['event_status'],
        {'e1': 'active'});
    expect((await oldRow()).actorState, '{"hero":81}');
  });
  test(
      'R1 current backup keeps raw unknown snapshots and schema on import and second roundtrip',
      () async {
    await api.switchStoryLineInSession(data.session, data.lineB);
    await api.switchStoryLineInSession(data.session, 'main');
    final before = await row();
    final version = await db.customSelect('pragma user_version').getSingle();
    final backup = await api.exportAll();
    expect(jsonDecode(backup)['formatVersion'], 6);
    await api.importAll(backup);
    expect((await row()).storyLines, before.storyLines);
    expect((await row()).gameEngineConfig, before.gameEngineConfig);
    expect(
        await db
            .customSelect('pragma user_version')
            .getSingle()
            .then((r) => r.data),
        version.data);
    await api.switchStoryLineInSession(data.session, data.lineB);
    await api.switchStoryLineInSession(data.session, 'main');
    expect(
        decodeGameEngineColumn((await row()).gameEngineConfig)['runtime']
            ['director'],
        snapshotRuntimeA());
    await expectLater(
        api.switchStoryLineInSession(data.session, data.invalidLine),
        throwsFormatException);
  });
}
