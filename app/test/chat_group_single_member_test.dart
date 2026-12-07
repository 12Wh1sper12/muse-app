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

/// M2-5 F1：group 会话只剩一名成员时，重新打开仍按真实 session.mode
/// 执行群聊原回复 card_revision_id 核查。文件 SQLite、现有 API 与受控
/// HTTP/SSE；无外部模型服务。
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

  Future<ChatWorkspace> open([List<String>? members]) async {
    final w = await ChatWorkspace.open(api, sid, members ?? [a, b],
        versionHistory: MessageVersionHistory(Engine.instance.db));
    workspaces.add(w);
    return w;
  }

  setUp(() async {
    previous = HttpOverrides.current;
    HttpOverrides.global = null;
    dir = await Directory.systemTemp.createTemp('muse-m25f1-');
    await Engine.initForTesting(filePath: '${dir.path}/single-member.db');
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
                'delta': {'content': 'F1_REPLY_${bodies.length}'}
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
      return key == 'base_url_m25f1local'
          ? 'http://127.0.0.1:${server.port}/v1'
          : key == 'default_model'
              ? 'mock:m25f1'
              : null;
    });
    Future<String> card(String name) async => (await api.createCard({
          'name': name,
          'description': 'F1_${name}_REV0',
          'first_mes': '',
          'default_model_id': 'm25f1local:actor'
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

  Future<dynamic> lastAiRow() async {
    final rows = (await Engine.instance.db
            .select(Engine.instance.db.messages)
            .get())
        .where((r) => r.role == 'assistant')
        .toList();
    return rows.last;
  }

  test(
      'group reduced to one member reopens as group and rejects revision-less rewrite',
      () async {
    final w = await open(), db = Engine.instance.db;
    w.updateDraft('save');
    await w.send();
    final original = w.chat!.state.lastAiMessage!;
    expect(bodies, hasLength(1));
    await (db.update(db.messages)..where((t) => t.id.equals(original.messageId!)))
        .write(const MessagesCompanion(provenance: Value('{}')));
    await api.updateSessionMembers(sid, [a]);
    expect(await api.getSessionMembers(sid), [a]);

    final fresh = await open([a]);
    expect(fresh.chat!.group, isTrue,
        reason: '群聊身份必须来自真实 session.mode，而不是成员数量');
    await fresh.chat!.regenerate(original);
    expect(bodies, hasLength(1), reason: '无修订证据的原回复不得重写');
    expect(fresh.chat!.state.feedback!.error, isTrue);
    expect(fresh.chat!.state.feedback!.message, contains('无法核实原回复的角色修订'));
    final replies = (await db.select(db.messages).get())
        .where((r) => r.role == 'assistant')
        .toList();
    expect(replies, hasLength(1));
    expect(replies.single.id, original.messageId);
  });

  test('stale original revision after binding upgrade is rejected on reopen',
      () async {
    final w = await open();
    w.updateDraft('save');
    await w.send();
    final original = w.chat!.state.lastAiMessage!;
    await api.updateCard(a, {'description': 'F1_A_REV1'});
    final versions = await api.sessionCardVersions(sid);
    final target = versions.firstWhere((v) => v.cardId == a);
    await api.upgradeSessionCard(sid, a,
        expectedRevisionId: bindings[a]!,
        targetRevisionId: target.currentRevisionId!);
    await api.updateSessionMembers(sid, [a]);

    final fresh = await open([a]);
    expect(fresh.chat!.group, isTrue);
    await fresh.chat!.regenerate(original);
    expect(bodies, hasLength(1), reason: '原回复修订与当前绑定不同时必须拒绝');
    expect(fresh.chat!.state.feedback!.message, contains('无法核实原回复的角色修订'));
    fresh.updateDraft('new revision works');
    await fresh.send();
    expect(bodies, hasLength(2));
    expect(bodies.last, contains('F1_A_REV1'));
    final row = await lastAiRow();
    expect(row.characterId, a);
    expect(jsonDecode(row.provenance!)['card_revision_id'],
        target.currentRevisionId);
  });

  test('valid same-revision rewrite appends a version and keeps the original',
      () async {
    final w = await open(), db = Engine.instance.db;
    w.updateDraft('save');
    await w.send();
    final original = w.chat!.state.lastAiMessage!;
    await api.updateSessionMembers(sid, [a]);

    final fresh = await open([a]);
    await fresh.chat!.regenerate(original);
    expect(bodies, hasLength(2));
    final replies = (await db.select(db.messages).get())
        .where((r) => r.role == 'assistant')
        .toList();
    expect(replies, hasLength(2));
    expect(replies.every((r) => r.characterId == a), isTrue);
    expect(replies.map((r) => r.groupId).toSet(), hasLength(1));
    expect(replies.map((r) => r.version).toSet(), hasLength(2));
    expect(replies.any((r) => r.id == original.messageId), isTrue,
        reason: '合法重写保留原版本');
    for (final row in replies) {
      expect(jsonDecode(row.provenance!)['card_revision_id'], bindings[a]);
    }
    // 原消息首条无组 ID，重写按 P0-c B17 提升为自身组；可见列表只含被选
    // 版本，组内版本数以重写后的末条 AI 消息为准。
    final tail = fresh.chat!.state.lastAiMessage!;
    expect(tail.messageId, isNot(original.messageId));
    expect(fresh.chat!.state.versionOf(tail).count, 2);
  });

  test('single session keeps its legacy rewrite behavior', () async {
    final db = Engine.instance.db;
    final single = await api.createSession(mode: 'single', memberIds: [a]);
    final ws = await ChatWorkspace.open(api, single.id, [a],
        versionHistory: MessageVersionHistory(Engine.instance.db));
    workspaces.add(ws);
    expect(ws.chat!.group, isFalse);
    ws.updateDraft('solo');
    await ws.send();
    expect(bodies, hasLength(1));
    final original = ws.chat!.state.lastAiMessage!;
    await (db.update(db.messages)..where((t) => t.id.equals(original.messageId!)))
        .write(const MessagesCompanion(provenance: Value('{}')));
    await ws.chat!.regenerate(original);
    expect(bodies, hasLength(2), reason: 'mode=single 会话保持原有重写行为');
    final replies = (await db.select(db.messages).get())
        .where((r) => r.role == 'assistant' && r.sessionId == single.id)
        .toList();
    expect(replies, hasLength(2));
    expect(replies.map((r) => r.version).toSet(), hasLength(2));
  });

  test(
      'reopened one-member group auto run keeps the 3-tick cap and safety lock',
      () async {
    final w = await open();
    w.updateDraft('save');
    await w.send();
    await api.updateSessionMembers(sid, [a]);

    final fresh = await open([a]);
    expect(fresh.chat!.group, isTrue);
    fresh.chat!.toggleAutoMode();
    expect(fresh.chat!.state.autoMode, isTrue);
    expect(fresh.chat!.state.automaticInteractionLocked, isTrue,
        reason: '重开的单成员群聊仍执行群聊安全锁');
    expect(fresh.chat!.state.canSend, isFalse);
    for (var i = 0; i < 3; i++) {
      await fresh.chat!.autoTick();
    }
    expect(bodies, hasLength(4), reason: '首发 1 次 + 3 次有限自动轮次');
    expect(fresh.chat!.state.autoMode, isFalse);
    expect(fresh.chat!.state.autoTicks, 3);
    expect(fresh.chat!.state.notice, contains('上限'));
    final autoReplies = (await Engine.instance.db
            .select(Engine.instance.db.messages)
            .get())
        .where((r) => r.role == 'assistant')
        .skip(1)
        .toList();
    expect(autoReplies.map((r) => r.characterId), everyElement(a));
  });
}
