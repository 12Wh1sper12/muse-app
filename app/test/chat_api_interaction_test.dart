import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/core/chat/worldbook_snapshot.dart';
import 'package:muse_app/models.dart';

import 'support/turn_live_fixture.dart';
import 'support/session_isolation_fixture.dart';

class _UnknownOnceGateway extends ApiChatGateway {
  _UnknownOnceGateway(super.api);
  @override
  Future<ChatTurnResult> generate(ChatTurnRequest request,
      ChatCancellation cancellation, void Function(ChatEvent) onEvent) async {
    final actual = await super.generate(request, cancellation, onEvent);
    return ChatTurnResult(
        outcome: ChatTurnOutcome.unknown, runId: actual.runId);
  }
}

/// Real API + SQLite + local deterministic HTTP/SSE. No external provider.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const storage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late HttpServer server;
  HttpOverrides? previousOverrides;
  var failStream = true;
  var requests = 0;
  final bodies = <String>[];
  Completer<void>? enteredModel;
  Completer<void>? releaseModel;

  setUp(() async {
    previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    failStream = true;
    requests = 0;
    bodies.clear();
    enteredModel = null;
    releaseModel = null;
    server.listen((request) async {
      bodies.add(await utf8.decoder.bind(request).join());
      requests++;
      final response = request.response;
      response.headers.contentType = ContentType('text', 'event-stream');
      response.bufferOutput = false;
      response.write('data: ${jsonEncode({
            'choices': [
              {
                'delta': {
                  'content': failStream ? 'TASK6_PARTIAL' : 'TASK6_COMPLETE'
                }
              }
            ]
          })}\n\n');
      await response.flush();
      if (failStream) {
        response.write(
            'data: {"error":{"message":"task6 isolated stream fault"}}\n\n');
      } else {
        response.write(
            'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n');
      }
      await response.close();
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, (call) async {
      if (call.method != 'read') return null;
      final key = (call.arguments as Map)['key'];
      if (key == 'default_model' && releaseModel != null) {
        enteredModel!.complete();
        await releaseModel!.future;
      }
      if (key == 'base_url_task6local') {
        return 'http://127.0.0.1:${server.port}/v1';
      }
      return key == 'default_model' ? 'mock:task6' : null;
    });
    await Engine.initForTesting();
    await seedTurnLiveFixture(Engine.instance.db);
  });

  tearDown(() async {
    if (releaseModel != null && !releaseModel!.isCompleted) {
      releaseModel!.complete();
    }
    await server.close(force: true);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, null);
    Engine.reset();
    HttpOverrides.global = previousOverrides;
  });

  Future<void> localWriter(String id) => legacyChatApi(Engine.instance.db).updateCard(id, {
        'name': id,
        'default_model_id': 'task6local:writer',
      });

  Future<ChatController> controller({bool gate = false}) async {
    final c = ChatController(
        gateway: ApiChatGateway(legacyChatApi(Engine.instance.db)),
        sessionId: 's1',
        memberIds: ['c1', 'c2'],
        group: true,
        coordinator: gate);
    addTearDown(c.dispose);
    await c.initialize();
    c.selectSpeaker('c1');
    return c;
  }

  for (final gate in [false, true]) {
    for (final failFirst in [false, true]) {
      test(
          'first saved user keeps normal HTTP/SSE turn and no duplicate on retry gate=$gate failFirst=$failFirst',
          () async {
        final api = legacyChatApi(Engine.instance.db);
        final card = await api.createCard(
            {'name': '开场角色', 'default_model_id': 'task6local:writer'});
        final id = card['id'] as String;
        final session = await api.startGameChat(
            operationId: 'first-http',
            cardId: id,
            opening: GameChatOpening.firstMes('VISIBLE_GREETING'),
            initialUserMessage: 'FIRST_REPLY_BASELINE');
        final c = ChatController(
            gateway: ApiChatGateway(api),
            sessionId: session.sessionId,
            memberIds: [id],
            coordinator: gate);
        addTearDown(c.dispose);
        await c.initialize();
        c.updateDraft('FIRST_REPLY_BASELINE');
        failStream = failFirst;
        await c.send(userAlreadySaved: true);
        if (failFirst) {
          expect(c.state.feedback!.error, isTrue);
          failStream = false;
          await c.retry();
        }
        expect(c.state.feedback!.error, isFalse,
            reason: c.state.feedback!.message);
        final rows =
            await Engine.instance.db.select(Engine.instance.db.messages).get();
        final current =
            rows.where((m) => m.sessionId == session.sessionId).toList();
        expect(current.where((m) => m.content == 'VISIBLE_GREETING'),
            hasLength(1));
        expect(current.where((m) => m.role == 'user'), hasLength(1));
        expect(
            current.where((m) => m.content == 'TASK6_COMPLETE'), hasLength(1));
        expect(requests, failFirst ? 2 : 1);
        final messages = (jsonDecode(bodies.first) as Map)['messages'] as List;
        expect(
            messages.where((m) =>
                m['role'] == 'user' &&
                m['content'].toString().contains('FIRST_REPLY_BASELINE')),
            hasLength(1));
      });
    }

    test(
        'membership refresh updates original controller and new speaker gate=$gate',
        () async {
      final api = legacyChatApi(Engine.instance.db);
      final created = await api.createCard({
        'name': 'New member',
        'description': 'NEW_CARD',
        'default_model_id': 'task6local:writer'
      }, novelId: 'task5-novel');
      final id = created['id'] as String;
      final c = await controller(gate: gate);
      c.updateDraft('old history');
      await c.send();
      expect(c.beginInteraction(), isTrue);
      await api.updateSessionMembers('s1', [id]);
      await c.endInteraction(refreshHistory: true);
      expect(c.memberIds, [id]);
      expect(c.state.selectedSpeaker, isNull);
      expect(c.state.names['c1'], 'c1');
      expect(c.state.messages.any((m) => m.characterId == 'c1'), isTrue);
      c.selectSpeaker(id);
      c.updateDraft('new input');
      failStream = false;
      await c.send();
      expect(c.state.feedback!.error, isFalse,
          reason: c.state.feedback!.message);
      final rows =
          await Engine.instance.db.select(Engine.instance.db.messages).get();
      expect(rows.where((m) => m.characterId == id), hasLength(1));
      expect(rows.where((m) => m.role == 'user'), hasLength(2));
      expect(bodies.single, contains('NEW_CARD'));
      final reopened = await controller(gate: gate);
      expect(reopened.state.names['c1'], 'c1');
      final sessions = await api.listSessions();
      expect(sessions.singleWhere((s) => s['id'] == 's1')['mode'], 'group');
    });

    test('membership changes reject stale request after model await gate=$gate',
        () async {
      final api = legacyChatApi(Engine.instance.db);
      final gateway = ApiChatGateway(api);
      final metadata = await gateway.loadMetadata('s1', ['c1', 'c2']);
      enteredModel = Completer<void>();
      releaseModel = Completer<void>();
      final pending = gateway.generate(
          ChatTurnRequest(
              sessionId: 's1',
              storyLineId: 'main',
              content: 'must not save',
              cards: metadata.cards,
              memberRevisions: metadata.memberRevisions,
              coordinator: gate,
              speakerOverride: 'c2'),
          ChatCancellation(),
          (_) {});
      await enteredModel!.future;
      await api.updateSessionMembers('s1', ['c1']);
      releaseModel!.complete();
      final result = await pending;
      expect(result.outcome, ChatTurnOutcome.failed);
      expect(result.error, contains('成员已变化'));
      expect(await Engine.instance.db.select(Engine.instance.db.messages).get(),
          isEmpty);
      expect(requests, 0);
    });

    for (final unknown in [false, true]) {
      test(
          'failed recovery survives membership refresh failure without replay gate=$gate unknown=$unknown',
          () async {
        final api = legacyChatApi(Engine.instance.db);
        await localWriter('c2');
        final c = ChatController(
            gateway: unknown ? _UnknownOnceGateway(api) : ApiChatGateway(api),
            sessionId: 's1',
            memberIds: ['c1', 'c2'],
            group: true,
            coordinator: gate);
        addTearDown(c.dispose);
        await c.initialize();
        c.selectSpeaker('c2');
        c.updateDraft('same recovery');
        await c.send();
        expect(c.state.awaitingConfirmation, unknown);
        final db = Engine.instance.db;
        final before = await db.select(db.messages).get();
        final oldSuccess =
            before.where((m) => m.characterId == 'c1').firstOrNull;
        final created = await api.createCard({
          'name': 'Replacement',
          'description': 'REPLACEMENT_CARD',
          'default_model_id': 'task6local:writer'
        }, novelId: 'task5-novel');
        final id = created['id'] as String;
        await api.updateSessionMembers('s1', [id]);
        final savedBindings = await api.getSessionBindings('s1');
        await db.customStatement(
            'UPDATE conversations SET member_revisions = ? WHERE id = ?',
            ['invalid json', 's1']);
        await c.refresh();
        expect(c.state.canSend, isFalse);
        expect(c.state.awaitingConfirmation, isFalse);
        expect(c.state.draft, 'same recovery');
        await c.send();
        await c.retry(); // still cannot refresh malformed current card
        expect(await db.select(db.messages).get(), before);
        await api.updateCard(id, {
          'name': 'Replacement',
          'description': 'REPLACEMENT_CARD',
          'default_model_id': 'task6local:writer'
        });
        await db.customStatement(
            'UPDATE conversations SET member_revisions = ? WHERE id = ?',
            [jsonEncode(savedBindings), 's1']);
        await c.retry();
        expect(c.state.canSend, isTrue);
        expect(c.state.selectedSpeaker, isNull);
        expect(c.state.feedback!.message, contains('重新选择角色'));
        await c
            .send(); // group continuation must wait for explicit current speaker
        expect(await db.select(db.messages).get(), before);
        c.selectSpeaker(id);
        failStream = false;
        await c.send();
        if (unknown) await c.refresh();
        final after = await db.select(db.messages).get();
        expect(after.where((m) => m.role == 'user'), hasLength(1));
        expect(after.where((m) => m.characterId == id && m.isSelected),
            hasLength(1));
        if (oldSuccess != null) {
          expect(after.singleWhere((m) => m.id == oldSuccess.id), oldSuccess);
          expect(after.where((m) => m.characterId == 'c1'), hasLength(1));
        }
        expect(
            after.where((m) => m.characterId == 'c2'), hasLength(gate ? 0 : 1));
        expect(bodies.last, contains('REPLACEMENT_CARD'));
      });
    }
  }

  test('empty membership refresh blocks sends and pauses auto until repaired',
      () async {
    final api = legacyChatApi(Engine.instance.db);
    final c = await controller();
    c.toggleAutoMode();
    expect(c.state.autoMode, isTrue);
    c.updateDraft('keep empty-members draft');
    await api.updateSessionMembers('s1', []);
    await c.refresh();
    expect(c.state.canSend, isFalse);
    expect(c.state.autoMode, isFalse);
    await c.send();
    expect(await Engine.instance.db.select(Engine.instance.db.messages).get(),
        isEmpty);
    await api.updateSessionMembers('s1', ['c2']);
    await c.retry();
    expect(c.memberIds, ['c2']);
    expect(c.state.canSend, isTrue);
    expect(c.state.autoMode, isFalse);
    expect(c.state.draft, 'keep empty-members draft');
  });

  test('gated regeneration cannot truncate departed member history', () async {
    final api = legacyChatApi(Engine.instance.db);
    final c = await controller(gate: true);
    c.updateDraft('initial history');
    await c.send();
    final db = Engine.instance.db;
    final anchor = (await db.select(db.messages).get())
        .singleWhere((row) => row.characterId == 'c1');
    // A grouped target truncates history. Standalone regeneration retains it.
    await db.customStatement('UPDATE messages SET group_id = ? WHERE id = ?',
        [anchor.id, anchor.id]);
    await api.updateSessionMembers('s1', ['c1']);
    await c.refresh();
    final before = await db.select(db.messages).get();
    c.updateDraft('preserve draft');
    await c
        .regenerate(c.state.messages.singleWhere((m) => m.characterId == 'c1'));
    expect(c.state.feedback!.error, isFalse);
    expect(c.state.feedback!.message, contains('历史版本仅供查看或复制'));
    expect(await db.select(db.messages).get(), before);
    expect(c.state.draft, 'preserve draft');
    // Controller now rejects historical regeneration before invoking the port.
    // Keep the original coordinator scope guard independently exercised too.
    final gateway = ApiChatGateway(api);
    final metadata = await gateway.loadMetadata('s1', ['c1']);
    final requestsBeforeRegeneration = requests;
    final result = await gateway.generate(
        ChatTurnRequest(
          sessionId: 's1',
          storyLineId: 'main',
          content: '',
          cards: metadata.cards,
          memberRevisions: metadata.memberRevisions,
          coordinator: true,
          skipUserSave: true,
          speakerOverride: 'c1',
          replyToMessageId: anchor.id,
        ),
        ChatCancellation(),
        (_) {});
    expect(result.outcome, ChatTurnOutcome.failed);
    expect(result.error, contains('scope_violation'));
    expect(requests, requestsBeforeRegeneration);
    expect(await db.select(db.messages).get(), before);
    await c
        .regenerate(c.state.messages.singleWhere((m) => m.characterId == 'c2'));
    expect(c.state.feedback!.message, contains('移出会话'));
    expect(await db.select(db.messages).get(), before);
  });

  test(
      'legacy partial group retry replaces only failed c2 and never duplicates user or successful c1',
      () async {
    await localWriter('c2');
    final c = await controller();
    c.updateDraft('same input');
    await c.send();
    final db = Engine.instance.db;
    final before = await db.select(db.messages).get();
    final successful = before.singleWhere((m) => m.characterId == 'c1');
    final partial = before.singleWhere((m) => m.characterId == 'c2');
    expect(partial.content, 'TASK6_PARTIAL');
    expect(c.state.feedback!.action, '重新生成');
    expect(c.state.feedback!.error, isTrue);
    c.updateDraft('new draft must remain');
    c.selectSpeaker('c1');
    failStream = false;
    await c.retry();
    final after = await db.select(db.messages).get();
    expect(after.where((m) => m.role == 'user'), hasLength(1));
    final c1 = after.singleWhere((m) => m.characterId == 'c1');
    expect(c1.id, successful.id);
    expect(c1.content, successful.content);
    expect(c1.isSelected, isTrue);
    final c2 = after.singleWhere((m) => m.characterId == 'c2' && m.isSelected);
    expect(c2.content, 'TASK6_COMPLETE');
    expect(after.singleWhere((m) => m.id == partial.id).isSelected, isFalse);
    expect(c.state.draft, 'new draft must remain');
    expect(requests, 2);
  });

  test(
      'partial failure before a later group success conservatively continues only selected role',
      () async {
    await localWriter('c1');
    final c = await controller();
    c.updateDraft('same input');
    await c.send();
    final db = Engine.instance.db;
    final before = await db.select(db.messages).get();
    final c2 = before.singleWhere((m) => m.characterId == 'c2');
    expect(c.state.feedback!.action, isNull);
    expect(c.state.feedback!.message, contains('选择失败角色继续对话'));
    failStream = false;
    c.selectSpeaker('c1');
    await c.send();
    final after = await db.select(db.messages).get();
    expect(after.where((m) => m.role == 'user'), hasLength(1));
    expect(after.singleWhere((m) => m.characterId == 'c2').id, c2.id);
    expect(after.where((m) => m.characterId == 'c1'), hasLength(2));
    expect(requests, 2);
  });

  test('all-strategy explicit regeneration binds a single target character',
      () async {
    await localWriter('c2');
    failStream = false;
    final c = await controller();
    c.updateDraft('initial input');
    await c.send();
    final db = Engine.instance.db;
    final before = await db.select(db.messages).get();
    final c1 = before.singleWhere((m) => m.characterId == 'c1');
    final target = c.state.messages.singleWhere((m) => m.characterId == 'c2');
    await c.regenerate(target);
    final after = await db.select(db.messages).get();
    expect(after.where((m) => m.characterId == 'c1'), hasLength(1));
    expect(after.singleWhere((m) => m.characterId == 'c1').id, c1.id);
    expect(after.where((m) => m.role == 'user'), hasLength(1));
    expect(after.where((m) => m.characterId == 'c2'), hasLength(2));
    expect(requests, 2);
  });

  test(
      'failure before next SpeakerStart never attributes the previous successful role as failed',
      () async {
    await legacyChatApi(Engine.instance.db).updateCard('c2', {
      'name': 'c2',
      'authors_note': ['malformed fixture']
    });
    final c = await controller();
    c.updateDraft('same input');
    await c.send();
    final db = Engine.instance.db;
    final before = await db.select(db.messages).get();
    final c1 = before.singleWhere((m) => m.characterId == 'c1');
    expect(c.state.feedback!.error, isTrue);
    expect(c.state.feedback!.action, isNull);
    expect(c.state.feedback!.message, contains('选择失败角色继续对话'));
    // This signed live-card repair scenario predates R1. Keep its original
    // assertions against a historical format1 envelope. Format2 freezes the
    // complete original card and has a separate regression below.
    final row = (await db.select(db.generationWorldbookSnapshots).get()).single;
    final manifest = jsonDecode(row.sourceManifest) as Map<String, dynamic>
      ..remove('formatVersion')..remove('source_policy')..remove('member_ids')..remove('replaced_sources');
    final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
    (payload['scope'] as Map).remove('revision_sources');
    await db.update(db.generationWorldbookSnapshots).replace(row.copyWith(
      formatVersion: 1, sourceManifest: jsonEncode(manifest), payloadJson: jsonEncode(payload),
      digest: TurnWorldbookSnapshot.envelopeDigest(formatVersion: 1, manifest: manifest, payload: payload,
        operationId: row.operationId, sessionId: row.sessionId, storyLineId: row.storyLineId,
        novelId: row.novelId, anchorType: row.anchorType, anchorMessageId: row.anchorMessageId,
        anchorVersion: row.anchorVersion)));
    await legacyChatApi(Engine.instance.db)
        .updateCard('c2', {'name': 'c2'}, removeKeys: ['authors_note']);
    // Reload card metadata as the settings route would, while preserving the
    // original pending-input identity for a safe single-speaker continuation.
    await c.refresh();
    c.selectSpeaker('c2');
    await c.send();
    final after = await db.select(db.messages).get();
    expect(after.singleWhere((m) => m.characterId == 'c1').id, c1.id);
    expect(after.where((m) => m.role == 'user'), hasLength(1));
    expect(after.where((m) => m.characterId == 'c2'), hasLength(1));
  });

  test('R1 format2 live metadata repair preserves frozen failed card and original success', () async {
    await legacyChatApi(Engine.instance.db).updateCard('c2', {'name': 'c2', 'authors_note': ['malformed fixture']});
    final c = await controller();
    c.updateDraft('same input');
    await c.send();
    final db = Engine.instance.db;
    final original = (await db.select(db.messages).get()).singleWhere((m) => m.characterId == 'c1');
    final snapshot = (await db.select(db.generationWorldbookSnapshots).get()).single;
    expect(snapshot.formatVersion, 2);
    await legacyChatApi(Engine.instance.db).updateCard('c2', {'name': 'c2'}, removeKeys: ['authors_note']);
    await c.refresh();
    c.selectSpeaker('c2');
    await c.send();
    final after = await db.select(db.messages).get();
    expect(after.singleWhere((m) => m.characterId == 'c1').id, original.id);
    expect(after.where((m) => m.role == 'user'), hasLength(1));
    expect(after.where((m) => m.characterId == 'c2'), isEmpty);
    expect(c.state.feedback!.error, isTrue);
    expect((await db.select(db.generationWorldbookSnapshots).get()).single, snapshot);
  });

  test('API rejects edit delete and trace outside session or story line',
      () async {
    final c = await controller();
    c.updateDraft('saved input');
    await c.send();
    final message = c.state.messages.first;
    final gateway = ApiChatGateway(legacyChatApi(Engine.instance.db));
    await expectLater(gateway.edit('s2', 'main', message.messageId!, 'wrong'),
        throwsStateError);
    await expectLater(
        gateway.delete('s1', 'alt', message.messageId!), throwsStateError);
    await expectLater(
        gateway.trace('s2', 'main', message.messageId!), throwsStateError);
    final db = Engine.instance.db;
    final rows = await db.select(db.messages).get();
    expect(rows, hasLength(3));
    expect(rows.singleWhere((m) => m.id == message.messageId).content,
        'saved input');
  });

  test(
      'active story line changed during model await rejects original main request before writing',
      () async {
    final api = legacyChatApi(Engine.instance.db);
    final gateway = ApiChatGateway(api);
    final meta = await gateway.loadMetadata('s1', ['c1', 'c2']);
    enteredModel = Completer<void>();
    releaseModel = Completer<void>();
    final pending = gateway.generate(
        ChatTurnRequest(
            sessionId: 's1',
            storyLineId: 'main',
            content: 'stale main input',
            cards: meta.cards,
            memberRevisions: meta.memberRevisions,
            coordinator: true),
        ChatCancellation(),
        (_) {});
    await enteredModel!.future;
    final line = await api.createStoryLineInSession('s1', 'Alternate');
    await api.switchStoryLineInSession('s1', line);
    releaseModel!.complete();
    final result = await pending;
    expect(result.outcome, ChatTurnOutcome.failed);
    expect(await Engine.instance.db.select(Engine.instance.db.messages).get(),
        isEmpty);
    expect((await api.getStoryLineState('s1')).currentId, line);
  });
}
