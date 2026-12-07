import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/core/llm/llm.dart';
import 'package:muse_app/core/llm/providers.dart';

import 'support/turn_live_fixture.dart';

/// Regression for "does an unselected old message version reach the model
/// context?". Every assertion reads the ACTUAL request body captured by a local
/// HTTP/SSE server that the generation path really talks to — never a UI list or
/// a fake gateway return value.
///
/// The effective-history rule (mirrors `api/messages.dart`): a standalone row
/// (no groupId) is always kept, even when isSelected=false; inside a group only
/// the selected version is kept. Variant bypass rows and other session /
/// story-line rows never enter the context.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const storage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late HttpServer server;
  HttpOverrides? previousOverrides;
  late AppDatabase db;
  final bodies = <String>[];
  var responses = 0;

  setUp(() async {
    previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    bodies.clear();
    responses = 0;
    server.listen((request) async {
      bodies.add(await utf8.decoder.bind(request).join());
      responses++;
      final response = request.response;
      response.headers.contentType = ContentType('text', 'event-stream');
      response.bufferOutput = false;
      response.write('data: ${jsonEncode({
            'choices': [
              {
                'delta': {'content': 'RESPONSE_$responses'}
              }
            ]
          })}\n\n');
      await response.flush();
      response.write(
          'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n');
      await response.close();
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, (call) async {
      if (call.method != 'read') return null;
      final key = (call.arguments as Map)['key'];
      if (key == 'base_url_task6local') {
        return 'http://127.0.0.1:${server.port}/v1';
      }
      return key == 'default_model' ? 'mock:selected-version' : null;
    });
    await Engine.initForTesting();
    db = Engine.instance.db;
    await seedTurnLiveFixture(Engine.instance.db);
    // Only the speaker card resolves to the local HTTP writer, so every real
    // captured body is that speaker's request and there is exactly one per turn.
    await ApiClient().updateCard('c1', {
      'name': 'c1',
      'default_model_id': 'task6local:writer',
    });
  });

  tearDown(() async {
    await server.close(force: true);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, null);
    Engine.reset();
    HttpOverrides.global = previousOverrides;
  });

  Future<void> insert(
    String id,
    String content, {
    String role = 'assistant',
    String? characterId = 'c1',
    String? groupId,
    int version = 0,
    bool selected = true,
    String? variant,
    String session = 's1',
    String line = 'main',
    int seconds = 0,
  }) async {
    await db.into(db.messages).insert(MessagesCompanion.insert(
        id: id,
        sessionId: session,
        role: role,
        content: Value(content),
        characterId: Value(characterId),
        groupId: Value(groupId),
        version: Value(version),
        isSelected: Value(selected),
        variant: Value(variant),
        storyLineId: Value(line),
        createdAt:
            Value(DateTime.utc(2026, 1, 1).add(Duration(seconds: seconds)))));
  }

  Future<String> sendTurn({
    bool gate = false,
    String? replyTo,
    PromptProjectionMode promptProjection = PromptProjectionMode.legacy,
  }) async {
    final gateway = ApiChatGateway(ApiClient());
    final meta = await gateway.loadMetadata('s1', ['c1', 'c2']);
    final result = await gateway.generate(
        ChatTurnRequest(
            sessionId: 's1',
            storyLineId: 'main',
            content: '',
            cards: meta.cards,
            characterNames: meta.names,
            memberRevisions: meta.memberRevisions,
            coordinator: gate,
            promptProjection: promptProjection,
            skipUserSave: true,
            speakerOverride: 'c1',
            replyToMessageId: replyTo),
        ChatCancellation(),
        (_) {});
    expect(result.outcome, ChatTurnOutcome.committed);
    expect(bodies, isNotEmpty);
    return bodies.last;
  }

  test('director compaction sends only effective public history to HTTP model',
      () async {
    await (db.update(db.conversations)..where((t) => t.id.equals('s1'))).write(
        const ConversationsCompanion(
            gameEngineConfig: Value(
                '{"director":{"enabled":true},"director_agent_enabled":true}')));
    for (var i = 0; i < 7; i++) {
      await insert('checkpoint-$i', 'CHECKPOINT_FILLER_$i', seconds: i);
    }
    await insert('checkpoint-old', 'CHECKPOINT_OLD_UNSELECTED',
        groupId: 'checkpoint-group', selected: false, seconds: 10);
    await insert('checkpoint-new', 'CHECKPOINT_NEW_SELECTED',
        groupId: 'checkpoint-group', version: 1, seconds: 11);
    await insert('checkpoint-solo', 'CHECKPOINT_SOLO_UNSELECTED',
        selected: false, seconds: 12);
    await insert('checkpoint-empty-group', 'CHECKPOINT_EMPTY_GROUP_UNSELECTED',
        groupId: '', selected: false, seconds: 13);
    await insert('checkpoint-variant', 'CHECKPOINT_VARIANT',
        variant: 'dice_check', seconds: 14);
    await insert('checkpoint-other-session', 'CHECKPOINT_OTHER_SESSION',
        session: 's2', seconds: 15);
    await insert('checkpoint-other-line', 'CHECKPOINT_OTHER_LINE',
        line: 'alt', seconds: 16);

    final model = getModel('openai', 'checkpoint',
        baseUrl: 'http://127.0.0.1:${server.port}/v1');
    await compactDirectorMemory(db, 's1', complete: (messages,
        {int maxTokens = 0, double temperature = 0}) async {
      final result = await model.streamWithResult(messages,
          params: LLMParams(maxTokens: maxTokens, temperature: temperature));
      return result.content;
    });

    expect(bodies, hasLength(1));
    expect(bodies.single, contains('CHECKPOINT_NEW_SELECTED'));
    expect(bodies.single, contains('CHECKPOINT_SOLO_UNSELECTED'));
    expect(bodies.single, contains('CHECKPOINT_EMPTY_GROUP_UNSELECTED'));
    for (final excluded in [
      'CHECKPOINT_OLD_UNSELECTED',
      'CHECKPOINT_VARIANT',
      'CHECKPOINT_OTHER_SESSION',
      'CHECKPOINT_OTHER_LINE',
    ]) {
      expect(bodies.single, isNot(contains(excluded)));
    }
    final row = await (db.select(db.conversations)
          ..where((t) => t.id.equals('s1')))
        .getSingle();
    final director = jsonDecode(row.gameEngineConfig!)['runtime']['director'];
    expect(director['director_memory'], 'RESPONSE_1');
    expect(director['director_memory_watermark'], 10);
    expect(await db.select(db.messages).get(), hasLength(14));
  });

  for (final gate in [false, true]) {
    test(
        'controller swipe drives actual HTTP context; historical browsing leaves it unchanged gate=$gate',
        () async {
      await insert('controller-user', 'PLAYER_BEFORE_VERSIONS',
          role: 'user', characterId: null);
      await insert('controller-v0', 'CONTROLLER_VERSION_ZERO',
          groupId: 'controller-group', selected: false, seconds: 1);
      await insert('controller-v1', 'CONTROLLER_VERSION_ONE',
          groupId: 'controller-group', version: 1, seconds: 2);
      final c = ChatController(
          gateway: ApiChatGateway(ApiClient()),
          sessionId: 's1',
          memberIds: ['c1', 'c2'],
          group: true,
          coordinator: gate,
          versionHistory: MessageVersionHistory(db));
      addTearDown(c.dispose);
      await c.initialize();
      await c.swipeLeft(c.state.lastAiMessage!);
      c.selectSpeaker('c1');
      c.updateDraft('CONTINUE_AFTER_SWIPE');
      await c.send();
      expect(bodies.last, contains('CONTROLLER_VERSION_ZERO'));
      expect(bodies.last, isNot(contains('CONTROLLER_VERSION_ONE')));
      final historic =
          c.state.messages.firstWhere((m) => m.groupId == 'controller-group');
      expect(c.beginInteraction(), isTrue);
      expect((await c.readVersions(historic)).map((v) => v.content),
          ['CONTROLLER_VERSION_ZERO', 'CONTROLLER_VERSION_ONE']);
      await c.endInteraction();
      await c.swipeRight(historic);
      c.updateDraft('CONTINUE_AFTER_HISTORY_VIEW');
      await c.send();
      expect(bodies.last, contains('CONTROLLER_VERSION_ZERO'));
      expect(bodies.last, isNot(contains('CONTROLLER_VERSION_ONE')));
      expect(
          (await ApiClient().getGroupInfo('s1', 'controller-group'))!.index, 0);
    });

    test(
        'next turn sends only the effective version and keeps standalone/isolation boundaries gate=$gate',
        () async {
      // Standalone user question — always kept.
      await insert('u-question', 'USER_QUESTION_MARKER',
          role: 'user', characterId: null, seconds: 0);
      // Standalone assistant explicitly deselected but NOT grouped — the
      // effective-history rule keeps standalone rows regardless of isSelected.
      await insert('solo-deselected', 'STANDALONE_UNSELECTED_MARKER',
          selected: false, seconds: 1);
      // Two-version group: only the selected version may reach the model.
      await insert('g-old', 'GROUP_OLD_UNSELECTED_MARKER',
          groupId: 'g1', version: 0, selected: false, seconds: 2);
      await insert('g-new', 'GROUP_NEW_SELECTED_MARKER',
          groupId: 'g1', version: 1, selected: true, seconds: 3);
      // Variant bypass row never enters the context.
      await insert('dice', 'VARIANT_BYPASS_MARKER',
          variant: 'dice_check', seconds: 4);
      // Session / story-line isolation.
      await insert('other-session', 'OTHER_SESSION_MARKER',
          session: 's2', seconds: 5);
      await insert('other-line', 'OTHER_LINE_MARKER', line: 'alt', seconds: 6);

      final body = await sendTurn(gate: gate);
      expect(body, contains('USER_QUESTION_MARKER'));
      expect(body, contains('GROUP_NEW_SELECTED_MARKER'));
      expect(body, contains('STANDALONE_UNSELECTED_MARKER'),
          reason: 'a deselected standalone row is still effective history');
      expect(body, isNot(contains('GROUP_OLD_UNSELECTED_MARKER')),
          reason: 'the unselected version of a group must not reach the model');
      expect(body, isNot(contains('VARIANT_BYPASS_MARKER')));
      expect(body, isNot(contains('OTHER_SESSION_MARKER')));
      expect(body, isNot(contains('OTHER_LINE_MARKER')));

      // Switch the selected version; the next turn must follow the switch.
      await ApiClient().selectMessageVersion('s1', 'g1', 'g-old');
      final switched = await sendTurn(gate: gate);
      expect(switched, contains('GROUP_OLD_UNSELECTED_MARKER'));
      expect(switched, isNot(contains('GROUP_NEW_SELECTED_MARKER')),
          reason: 'after switching, the previously selected version is stale');
    });

    test(
        'regeneration completion never carries the unselected old version into the next turn gate=$gate',
        () async {
      // First turn produces the initial assistant version (RESPONSE_1).
      await sendTurn(gate: gate);
      final firstId = (await db.select(db.messages).get())
          .singleWhere((m) =>
              m.role == 'assistant' && m.characterId == 'c1' && m.isSelected)
          .id;

      // Regenerate it: RESPONSE_1 is demoted (kept, unselected) and RESPONSE_2
      // becomes the selected version. The target is promoted to group head, so
      // the group id equals firstId.
      await sendTurn(gate: gate, replyTo: firstId);
      final versions = await ApiClient().getMessageVersions('s1', firstId);
      expect(versions, hasLength(2));
      expect(versions.map((m) => m.messageId), contains(firstId));

      // The next turn must only carry the new selected version.
      final body = await sendTurn(gate: gate);
      expect(body, contains('RESPONSE_2'));
      expect(body, isNot(contains('RESPONSE_1')),
          reason: 'the demoted pre-regeneration version must not leak forward');

      // The old version is preserved and still switchable.
      final oldRow = (await db.select(db.messages).get())
          .singleWhere((m) => m.id == firstId);
      expect(oldRow.isSelected, isFalse);
      expect(oldRow.content, 'RESPONSE_1');
      await ApiClient().selectMessageVersion('s1', firstId, firstId);
      expect(
          (await db.select(db.messages).get())
              .singleWhere((m) => m.id == firstId)
              .isSelected,
          isTrue);
    });
  }

  test('阶段0真实HTTP body：A/B 私密、三人连续发言、共享摘要与他人 assistant 历史保持现状', () async {
    final api = ApiClient();
    await api.updateCard('c1', {
      'default_model_id': 'task6local:writer',
      'private': 'A_PRIVATE_STAGE0_MARKER',
    });
    await api.updateCard('c2', {
      'default_model_id': 'task6local:writer',
      'private': 'B_PRIVATE_STAGE0_MARKER',
    });
    await (db.update(db.conversations)..where((t) => t.id.equals('s1'))).write(
        const ConversationsCompanion(
            memory: Value('SHARED_SUMMARY_STAGE0_MARKER')));

    final gateway = ApiChatGateway(api);
    final meta = await gateway.loadMetadata('s1', ['c1', 'c2']);
    final result = await gateway.generate(
        ChatTurnRequest(
          sessionId: 's1',
          storyLineId: 'main',
          content: 'THREE_PERSON_USER_STAGE0_MARKER',
          cards: meta.cards,
          memberRevisions: meta.memberRevisions,
          coordinator: false,
          skipUserSave: false,
        ),
        ChatCancellation(),
        (_) {});

    expect(result.outcome, ChatTurnOutcome.committed);
    expect(bodies, hasLength(2),
        reason: 'all strategy should issue one real request for A and B');
    final decoded =
        bodies.map((body) => jsonDecode(body) as Map<String, dynamic>).toList();
    final aBody = decoded.singleWhere(
        (body) => jsonEncode(body).contains('A_PRIVATE_STAGE0_MARKER'));
    final bBody = decoded.singleWhere(
        (body) => jsonEncode(body).contains('B_PRIVATE_STAGE0_MARKER'));

    String systemText(Map<String, dynamic> body) => (body['messages'] as List)
        .where((message) => (message as Map)['role'] == 'system')
        .map((message) => (message as Map)['content']?.toString() ?? '')
        .join('\n');

    expect(systemText(aBody), contains('A_PRIVATE_STAGE0_MARKER'));
    expect(systemText(aBody), isNot(contains('B_PRIVATE_STAGE0_MARKER')));
    expect(systemText(aBody), contains('SHARED_SUMMARY_STAGE0_MARKER'));
    expect(systemText(bBody), contains('B_PRIVATE_STAGE0_MARKER'));
    expect(systemText(bBody), isNot(contains('A_PRIVATE_STAGE0_MARKER')));
    expect(systemText(bBody), contains('SHARED_SUMMARY_STAGE0_MARKER'));

    final bAssistantHistory = (bBody['messages'] as List)
        .cast<Map<String, dynamic>>()
        .where((message) => message['content'] == 'RESPONSE_1')
        .toList();
    expect(bAssistantHistory, hasLength(1));
    expect(bAssistantHistory.single['role'], 'assistant',
        reason: 'current behavior records the other character as assistant');
    final rows = await db.select(db.messages).get();
    expect(rows.where((row) => row.role == 'assistant'), hasLength(2));
    expect(rows.where((row) => row.role == 'user').single.content,
        'THREE_PERSON_USER_STAGE0_MARKER');
  });

  test(
      'Phase 1 projected prompt also works through the coordinator commit path',
      () async {
    await ApiClient().updateCard('c1', {
      'name': 'Alpha coordinator',
      'default_model_id': 'task6local:writer',
      'private': 'A_PRIVATE_COORDINATOR_MARKER',
    });
    await ApiClient().updateCard('c2', {
      'name': 'Beta coordinator',
      'default_model_id': 'task6local:writer',
      'private': 'B_PRIVATE_COORDINATOR_MARKER',
    });
    await insert('coordinator-history', 'COORDINATOR_OTHER_REPLY',
        characterId: 'c2', seconds: 1);

    final body = await sendTurn(
        gate: true, promptProjection: PromptProjectionMode.projected);
    expect(body, contains('A_PRIVATE_COORDINATOR_MARKER'));
    expect(body, isNot(contains('B_PRIVATE_COORDINATOR_MARKER')));
    expect(body, contains('[公开剧情事件｜发言人：Beta coordinator]'));
    expect(body, contains('COORDINATOR_OTHER_REPLY'));
  });

  test(
      'Phase 1 projected HTTP body maps other speakers to deterministic observations',
      () async {
    await ApiClient().updateCard('c1', {
      'name': 'Alpha',
      'default_model_id': 'task6local:writer',
      'private': 'A_PRIVATE_PROJECTED_MARKER',
    });
    await ApiClient().updateCard('c2', {
      'name': 'Beta',
      'default_model_id': 'task6local:writer',
      'private': 'B_PRIVATE_PROJECTED_MARKER',
    });
    final gateway = ApiChatGateway(ApiClient());
    final meta = await gateway.loadMetadata('s1', ['c1', 'c2']);
    final result = await gateway.generate(
        ChatTurnRequest(
          sessionId: 's1',
          storyLineId: 'main',
          content: 'THREE_PERSON_USER_PROJECTED_MARKER',
          cards: meta.cards,
          memberRevisions: meta.memberRevisions,
          coordinator: false,
          promptProjection: PromptProjectionMode.projected,
        ),
        ChatCancellation(),
        (_) {});

    expect(result.outcome, ChatTurnOutcome.committed);
    expect(bodies, hasLength(2));
    final decoded =
        bodies.map((body) => jsonDecode(body) as Map<String, dynamic>).toList();
    final bBody = decoded.singleWhere(
        (body) => jsonEncode(body).contains('B_PRIVATE_PROJECTED_MARKER'));
    final bHistory = (bBody['messages'] as List)
        .cast<Map<String, dynamic>>()
        .where((message) =>
            message['content']?.toString().contains('RESPONSE_1') == true)
        .toList();
    expect(bHistory, hasLength(1));
    expect(bHistory.single['role'], 'user');
    expect(jsonEncode(bBody), contains('[公开剧情事件｜发言人：Alpha]'));
    expect(jsonEncode(bBody), isNot(contains('A_PRIVATE_PROJECTED_MARKER')));
    expect(jsonEncode(bBody), contains('B_PRIVATE_PROJECTED_MARKER'));
  });
}
