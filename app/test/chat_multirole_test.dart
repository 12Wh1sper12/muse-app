import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'support/session_isolation_fixture.dart';

/// File SQLite, real API and controlled HTTP/SSE; no external model service.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const storage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late Directory dir;
  late HttpServer server;
  late ApiClient api;
  late String a, b, sid;
  late Map<String, String> bindings;
  HttpOverrides? previous;
  final bodies = <String>[];
  final workspaces = <ChatWorkspace>[];

  Future<ChatWorkspace> open([String? id]) async {
    final w = await ChatWorkspace.open(api, id ?? sid, [a, b],
        versionHistory: MessageVersionHistory(Engine.instance.db));
    workspaces.add(w);
    return w;
  }

  setUp(() async {
    previous = HttpOverrides.current;
    HttpOverrides.global = null;
    dir = await Directory.systemTemp.createTemp('muse-m25-');
    await Engine.initForTesting(filePath: '${dir.path}/roles.db');
    api = legacyChatApi(Engine.instance.db);
    bodies.clear();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      bodies.add(await utf8.decoder.bind(request).join());
      request.response.headers.contentType =
          ContentType('text', 'event-stream');
      request.response.write('data: ${jsonEncode({
            'choices': [
              {
                'delta': {'content': 'M25_REPLY_${bodies.length}'}
              }
            ]
          })}\n\n');
      request.response.write(
          'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n');
      await request.response.close();
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, (call) async {
      final key = (call.arguments as Map?)?['key'];
      return key == 'base_url_m25local'
          ? 'http://127.0.0.1:${server.port}/v1'
          : key == 'default_model'
              ? 'mock:m25'
              : null;
    });
    Future<String> card(String name) async => (await api.createCard({
          'name': name,
          'description': 'M25_${name}_REV0',
          'first_mes': '',
          'default_model_id': 'm25local:actor'
        }))['id'] as String;
    a = await card('A');
    b = await card('B');
    sid = (await api.createSession(mode: 'group', memberIds: [a, b])).id;
    bindings = await api.getSessionBindings(sid);
  });
  tearDown(() async {
    for (final w in workspaces) {
      w.dispose();
    }
    workspaces.clear();
    await server.close(force: true);
    await Engine.instance.db.close();
    Engine.reset();
    HttpOverrides.global = previous;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, null);
    await dir.delete(recursive: true);
  });

  test(
      'A/B sends and selected-role continuation use bound revision and real scope',
      () async {
    final w = await open(), db = Engine.instance.db;
    w.chat!.selectSpeaker(a);
    w.updateDraft('first');
    await w.send();
    w.chat!.selectSpeaker(b);
    w.updateDraft('second');
    await w.send();
    w.updateDraft('newer unsent draft');
    await w.chat!.continueConversation();
    final rows = await db.select(db.messages).get();
    final replies = rows.where((r) => r.role == 'assistant').toList();
    expect(rows.where((r) => r.role == 'user'), hasLength(2));
    expect(replies.map((r) => r.characterId), [a, b, b]);
    for (final row in replies) {
      expect(row.sessionId, sid);
      expect(row.storyLineId, w.chat!.state.storyLineId);
      expect(jsonDecode(row.provenance!)['card_revision_id'],
          bindings[row.characterId]);
    }
    expect(bodies, hasLength(3));
    expect(bodies.first, contains('M25_A_REV0'));
    expect(bodies[1], contains('M25_B_REV0'));
    expect(bodies.last, contains('M25_B_REV0'));
    expect(w.draft, 'newer unsent draft');
  });

  test('selecting B cannot move rewrite of A; old version and draft survive',
      () async {
    final w = await open(), db = Engine.instance.db;
    w.updateDraft('A please');
    await w.send();
    final original = w.chat!.state.lastAiMessage!;
    w.chat!.selectSpeaker(b);
    w.updateDraft('keep this');
    await w.chat!.regenerate(original);
    final rows = (await db.select(db.messages).get())
        .where((r) => r.role == 'assistant')
        .toList();
    expect(rows, hasLength(2));
    expect(rows.every((r) => r.characterId == a), isTrue);
    expect(rows.map((r) => r.groupId).toSet(), hasLength(1));
    expect(rows.map((r) => r.version).toSet(), hasLength(2));
    expect(rows.any((r) => r.id == original.messageId), isTrue);
    expect(bodies.last, contains('M25_A_REV0'));
    expect(w.chat!.state.selectedSpeaker, b);
    expect(w.draft, 'keep this');
    await w.chat!.continueConversation();
    final context = (jsonDecode(bodies.last)['messages'] as List)
        .where((m) => m['role'] == 'assistant')
        .map((m) => m['content']);
    expect(context, contains('M25_REPLY_2'));
    expect(context, isNot(contains('M25_REPLY_1')),
        reason: 'public history uses the selected reply, not its old sibling');
    expect(w.draft, 'keep this');
  });

  test(
      'global edits stay pinned; binding upgrade rejects stale workspace and old reply',
      () async {
    final w = await open();
    await api.updateCard(a, {'description': 'M25_A_REV1'});
    w.updateDraft('still pinned');
    await w.send();
    expect(bodies.last, contains('M25_A_REV0'));
    final versions = await api.sessionCardVersions(sid);
    final target = versions.firstWhere((v) => v.cardId == a);
    await api.upgradeSessionCard(sid, a,
        expectedRevisionId: bindings[a]!,
        targetRevisionId: target.currentRevisionId!);
    w.updateDraft('retained');
    await w.send();
    expect(bodies, hasLength(1));
    expect(w.draft, 'retained');
    expect(w.chat!.state.feedback!.error, isTrue);
    final fresh = await open();
    await fresh.chat!.regenerate(fresh.chat!.state.lastAiMessage!);
    expect(bodies, hasLength(1));
    expect(fresh.chat!.state.feedback!.message, contains('原回复'));
    fresh.updateDraft('new revision');
    await fresh.send();
    expect(bodies.last, contains('M25_A_REV1'));
  });

  test(
      'removed member rejects stale send without clearing input or existing rows',
      () async {
    final w = await open();
    w.chat!.selectSpeaker(b);
    await api.updateSessionMembers(sid, [a]);
    w.updateDraft('do not send B');
    await w.send();
    expect(bodies, isEmpty);
    expect(w.draft, 'do not send B');
    expect(w.chat!.state.feedback!.message, contains('成员'));
    expect(await Engine.instance.db.select(Engine.instance.db.messages).get(),
        isEmpty);
  });

  test(
      'unprovable old revision is readonly and opaque revision survives backup import',
      () async {
    final w = await open(), db = Engine.instance.db;
    w.updateDraft('save');
    await w.send();
    final original = w.chat!.state.lastAiMessage!;
    final backup = await api.exportAll();
    expect(backup, contains('card_revision_id'));
    await api.importAll(backup);
    final restored = await (db.select(db.messages)
          ..where((t) => t.id.equals(original.messageId!)))
        .getSingle();
    expect(jsonDecode(restored.provenance!)['card_revision_id'], bindings[a]);
    await (db.update(db.messages)
          ..where((t) => t.id.equals(original.messageId!)))
        .write(const MessagesCompanion(provenance: Value('{}')));
    await w.chat!.regenerate(original);
    expect(bodies, hasLength(1));
    expect(w.chat!.state.feedback!.error, isTrue);
    expect(w.chat!.state.feedback!.message, contains('修订'));
  });

  test(
      'nonmanual strategy exposes no fake selected speaker and keeps existing planner',
      () async {
    final all = await api.createSession(
        mode: 'group', memberIds: [a, b], speakerStrategy: 'all');
    final w = await open(all.id);
    expect(w.manualSpeakerSelection, isFalse);
    w.chat!.selectSpeaker(b);
    expect(w.chat!.state.selectedSpeaker, isNull);
    w.updateDraft('both');
    await w.send();
    await w.chat!.continueConversation();
    final rows =
        await Engine.instance.db.select(Engine.instance.db.messages).get();
    expect(rows.where((r) => r.role == 'user'), hasLength(1));
    expect(rows.where((r) => r.role == 'assistant').map((r) => r.characterId),
        [a, b, a, b]);
    expect(bodies, hasLength(4));
  });
}
