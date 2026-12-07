import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/effective_history.dart';
import 'package:muse_app/ui/chat/chat_page.dart';
import 'support/session_isolation_fixture.dart';

const _reasoningOnly = 'PRIVATE_REASONING_NEVER_A_REPLY';
const _normalBody = 'The guide opens the gate.';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
      'reasoning-only stop at 800 reports saved input through repeated retries',
      () async {
    final fixture = await _Fixture.open();
    final chat = await fixture.controller();
    fixture.replies.addAll([
      _sse(reasoning: _reasoningOnly, completionTokens: 800),
      _sse(),
      _sse(content: _normalBody),
    ]);

    chat.updateDraft('Open the gate');
    await chat.send();

    expect(fixture.requests.single['max_tokens'], 800);
    final usage = await fixture.db.select(fixture.db.usageStats).getSingle();
    expect((usage.model, usage.promptTokens, usage.completionTokens),
        ('emptyreply:actor', 42, 800));
    final before = await fixture.db.select(fixture.db.messages).get();
    expect(before.map((row) => (row.role, row.content)),
        [('user', 'Open the gate')]);
    expect(chat.state.feedback!.message, contains('消息已保存，模型未返回正文'));
    expect(chat.state.feedback!.message, contains('可能达到输出上限'));
    expect(chat.state.feedback!.error, isTrue);
    expect(chat.state.feedback!.action, '重试');

    await chat.retry();
    expect(chat.state.feedback!.message, '消息已保存，模型未返回正文。');
    expect(await fixture.db.select(fixture.db.messages).get(), before);

    await chat.retry();

    final after = await fixture.db.select(fixture.db.messages).get();
    expect(after.where((row) => row.role == 'user'), [before.single]);
    expect(after.singleWhere((row) => row.role == 'assistant').content,
        _normalBody);
    expect(chat.state.feedback!.message, '本轮已保存');
    expect(fixture.requests, hasLength(3));
    expect(jsonEncode(fixture.requests), isNot(contains(_reasoningOnly)));
  });

  for (final (label, response, reason) in [
    ('length', _sse(finish: 'length'), '模型未返回正文，输出达到上限。'),
    ('whitespace', _sse(content: ' \n\t '), '模型未返回正文。'),
    ('no usage', _sse(), '模型未返回正文。'),
    ('no finish reason', _sse(finish: null, completionTokens: 800), '模型未返回正文。'),
  ]) {
    test('$label reports an empty reply without a phantom assistant', () async {
      final fixture = await _Fixture.open();
      final chat = await fixture.controller();
      fixture.replies.add(response);
      chat.updateDraft('Only the player speaks');
      await chat.send();

      expect(chat.state.feedback!.message, '消息已保存，$reason');
      expect(chat.state.feedback!.error, isTrue);
      expect(chat.state.canRetry, isTrue);
      expect(fixture.requests, hasLength(1));
      expect((await fixture.db.select(fixture.db.messages).getSingle()).role,
          'user');
    });
  }

  test('body erased by output processing is treated as empty', () async {
    final fixture = await _Fixture.open();
    final chat = await fixture.controller(card: {
      'regex_scripts': [
        {'placement': 'ai_output', 'findRegex': 'HIDDEN_ONLY', 'replace': ' '},
      ],
    });
    fixture.replies.add(_sse(content: 'HIDDEN_ONLY'));
    chat.updateDraft('Say something visible');
    await chat.send();

    expect(chat.state.feedback!.message, '消息已保存，模型未返回正文。');
    final rows = await fixture.db.select(fixture.db.messages).get();
    expect(rows.map((row) => row.role), ['user']);
    expect(chat.state.messages.map((row) => row.content),
        ['Say something visible']);
  });

  test('an output containing only game protocol does not become a reply',
      () async {
    final fixture = await _Fixture.open();
    final chat = await fixture.controller();
    await fixture.api
        .updateGameEngineConfig(chat.sessionId, {'choices_enabled': true});
    fixture.replies
        .add(_sse(content: '<choices>Protocol without a reply</choices>'));
    chat.updateDraft('Show possible paths');
    await chat.send();

    expect(chat.state.feedback!.message, '消息已保存，模型未返回正文。');
    expect(chat.state.choices, isEmpty);
    expect((await fixture.db.select(fixture.db.messages).getSingle()).role,
        'user');
  });

  for (final continuationBody in [' beyond the wall.', '']) {
    test(
        'valid body survives length followed by ${continuationBody.isEmpty ? 'empty' : 'visible'} continuation',
        () async {
      final fixture = await _Fixture.open();
      final chat = await fixture.controller();
      fixture.replies.addAll([
        _sse(
            content: 'The guide sees a path',
            reasoning: _reasoningOnly,
            finish: 'length',
            completionTokens: 800),
        _sse(content: continuationBody, completionTokens: 23),
      ]);
      chat.updateDraft('Look ahead');
      await chat.send();

      expect(fixture.requests, hasLength(2));
      expect(jsonEncode(fixture.requests.last), contains('[CONTINUED]'));
      expect(jsonEncode(fixture.requests), isNot(contains(_reasoningOnly)));
      expect(chat.state.feedback!.message, '本轮已保存');
      final reply = (await fixture.db.select(fixture.db.messages).get())
          .singleWhere((row) => row.role == 'assistant');
      expect(reply.content, 'The guide sees a path$continuationBody');
      expect(jsonDecode(reply.provenance!)['generation_status'], 'complete');
      expect(
          (await fixture.db.select(fixture.db.usageStats).getSingle())
              .completionTokens,
          23);
    });
  }

  for (final mode in PromptProjectionMode.values) {
    test('$mode empty-only turn does not launch summary or memory generation',
        () async {
      final fixture = await _Fixture.open();
      final chat = await fixture.controller(projection: mode);
      final db = fixture.db;
      await withEffectiveHistoryMutation(db, chat.sessionId, 'main', () async {
        for (var i = 0; i < 21; i++) {
          await db.into(db.messages).insert(MessagesCompanion.insert(
                id: 'previous-$i',
                sessionId: chat.sessionId,
                role: 'user',
                content: Value('Previous message $i'),
              ));
        }
      });
      fixture.replies.add(_sse(reasoning: _reasoningOnly));
      chat.updateDraft('New input');
      await chat.send();

      expect(chat.state.feedback!.message, '消息已保存，模型未返回正文。');
      expect(fixture.requests, hasLength(1));
      expect(await db.select(db.conversationPublicSummaries).get(), isEmpty);
      expect(await db.select(db.characterPrivateSummaries).get(), isEmpty);
      expect((await db.select(db.conversations).getSingle()).memory, isNull);
      final memories = await db.select(db.memories).get();
      expect(memories.every((row) => !row.content.contains(_reasoningOnly)),
          isTrue);
      expect(
          (await readEffectiveHistory(db, chat.sessionId, 'main'))
              .map((row) => row.role),
          everyElement('user'));
    });

    test('$mode group retries only the empty speaker and keeps the other reply',
        () async {
      final fixture = await _Fixture.open();
      final chat = await fixture.controller(group: true, projection: mode);
      fixture.replies.addAll([
        _sse(reasoning: _reasoningOnly),
        _sse(content: 'The second speaker has a reply.'),
        _sse(content: _normalBody),
      ]);
      chat.updateDraft('Group input');
      await chat.send();

      expect(chat.state.feedback!.message, '消息已保存，模型未返回正文。');
      expect(chat.state.canRetry, isTrue);
      final before = await fixture.db.select(fixture.db.messages).get();
      final kept = before.singleWhere((row) => row.role == 'assistant');
      expect(kept.characterId, chat.memberIds[1]);
      expect(jsonEncode(fixture.requests[1]), isNot(contains(_reasoningOnly)));
      final prompt = (fixture.requests[1]['messages'] as List).cast<Map>();
      expect(
          prompt.where((row) =>
              row['role'] == 'assistant' &&
              row['content'].toString().trim().isEmpty),
          isEmpty);

      await chat.retry();

      final after = await fixture.db.select(fixture.db.messages).get();
      expect(after, containsAll(before));
      expect(after.where((row) => row.role == 'user'), hasLength(1));
      expect(
          after
              .singleWhere((row) => row.characterId == chat.memberIds[0])
              .content,
          _normalBody);
      expect(fixture.requests.map((request) => request['model']),
          ['actor', 'second', 'actor']);
    });
  }

  test('two empty group speakers use the existing selection fallback',
      () async {
    final fixture = await _Fixture.open();
    final chat = await fixture.controller(group: true);
    fixture.replies.addAll([_sse(), _sse(), _sse(content: _normalBody)]);
    chat.updateDraft('Group input');
    await chat.send();
    expect(chat.state.feedback!.message, contains('消息已保存，模型未返回正文'));
    expect(chat.state.feedback!.message, contains('选择失败角色'));
    expect(chat.state.feedback!.action, isNull);
    await chat.retry();
    await chat.send();
    expect(fixture.requests, hasLength(2));

    chat.selectSpeaker(chat.memberIds[1]);
    await chat.send();
    final rows = await fixture.db.select(fixture.db.messages).get();
    expect(rows.where((row) => row.role == 'user'), hasLength(1));
    expect(rows.singleWhere((row) => row.role == 'assistant').characterId,
        chat.memberIds[1]);
    expect(fixture.requests.map((request) => request['model']),
        ['actor', 'second', 'second']);
  });

  testWidgets(
      'automatic group exposes its participant picker for empty retries',
      (tester) async {
    final fixture = (await tester.runAsync(_Fixture.open))!;
    final session =
        (await tester.runAsync(() => fixture.controller(group: true)))!;
    final workspace = (await tester.runAsync(() => ChatWorkspace.open(
          fixture.api,
          session.sessionId,
          session.memberIds,
          versionHistory: MessageVersionHistory(fixture.db),
          coordinator: false,
        )))!;
    final chat = workspace.chat!;
    expect(workspace.manualSpeakerSelection, isFalse);
    fixture.replies.addAll([_sse(), _sse(), _sse(content: _normalBody)]);
    chat.updateDraft('Group input');
    await tester.runAsync(chat.send);
    expect(chat.state.retryNeedsSpeakerSelection, isTrue);

    await tester.pumpWidget(MaterialApp(home: ChatPage(workspace: workspace)));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('对话工具'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chat-cast')));
    final picker = find.descendant(
      of: find.widgetWithText(ListTile, 'second'),
      matching: find.text('发言'),
    );
    for (var i = 0; i < 50 && picker.evaluate().isEmpty; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pumpAndSettle();
    expect(picker, findsOneWidget);
    await tester.tap(picker);
    await tester.pumpAndSettle();
    expect(chat.state.selectedSpeaker, session.memberIds[1]);

    await tester.runAsync(chat.send);
    await tester.pumpAndSettle();
    expect(chat.state.feedback!.message, '本轮已保存');
    expect(chat.state.retryNeedsSpeakerSelection, isFalse);
    expect(fixture.requests.map((request) => request['model']),
        ['actor', 'second', 'second']);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Continue Story offers the empty-draft group retry picker',
      (tester) async {
    final fixture = (await tester.runAsync(_Fixture.open))!;
    final session =
        (await tester.runAsync(() => fixture.controller(group: true)))!;
    final workspace = (await tester.runAsync(() => ChatWorkspace.open(
          fixture.api,
          session.sessionId,
          session.memberIds,
          versionHistory: MessageVersionHistory(fixture.db),
          coordinator: false,
        )))!;
    final chat = workspace.chat!;
    fixture.replies.addAll([_sse(), _sse(), _sse(content: _normalBody)]);

    Future<void> continueStory() async {
      await tester.tap(find.byTooltip('对话工具'));
      await tester.pumpAndSettle();
      await tester.runAsync(
          () => tester.tap(find.byKey(const Key('chat-continue-tool'))));
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(MaterialApp(home: ChatPage(workspace: workspace)));
    await tester.pumpAndSettle();
    expect(chat.state.draft, isEmpty);
    await continueStory();
    await _pumpUntil(
        tester, () => fixture.requests.length == 2 && chat.state.canSend);
    expect(chat.state.feedback!.message, contains('选择失败角色'));
    expect(chat.state.retryNeedsSpeakerSelection, isTrue);
    expect(chat.state.selectedSpeaker, isNull);

    final feedback = chat.state.feedback;
    await tester.runAsync(chat.continueConversation);
    expect(fixture.requests, hasLength(2));
    expect(chat.state.feedback, same(feedback));
    expect(chat.state.draft, isEmpty);

    await tester.tap(find.byTooltip('对话工具'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chat-cast')));
    final picker = find.descendant(
      of: find.widgetWithText(ListTile, 'second'),
      matching: find.text('发言'),
    );
    await _pumpUntil(tester, () => picker.evaluate().isNotEmpty);
    await tester.pumpAndSettle();
    await tester.tap(picker);
    await tester.pumpAndSettle();
    expect(chat.state.selectedSpeaker, session.memberIds[1]);

    await continueStory();
    await _pumpUntil(
        tester, () => fixture.requests.length >= 3 && chat.state.canSend);
    expect(fixture.requests.map((request) => request['model']),
        ['actor', 'second', 'second']);
    final rows = (await tester
        .runAsync(() => fixture.db.select(fixture.db.messages).get()))!;
    expect((rows.single.role, rows.single.characterId, rows.single.content),
        ('assistant', session.memberIds[1], _normalBody));
    expect(chat.state.feedback!.message, '本轮已保存');
    expect(chat.state.draft, isEmpty);
    expect(chat.state.selectedSpeaker, isNull);
    expect(chat.state.retryNeedsSpeakerSelection, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('continuation retry preserves an ordinary draft and the operation',
      () async {
    final fixture = await _Fixture.open();
    final chat = await fixture.controller(group: true);
    final line = await fixture.api
        .createStoryLineInSession(chat.sessionId, 'Side story');
    await fixture.api.switchStoryLineInSession(chat.sessionId, line);
    await chat.refresh();
    fixture.replies.addAll([
      _sse(),
      _sse(),
      _sse(content: _normalBody),
      _sse(content: 'The actor answers the player.'),
      _sse(content: 'The second speaker answers the player.'),
    ]);
    const draft = '  A new player message.\n  ';
    chat.updateDraft(draft);
    await chat.continueConversation();

    expect(chat.state.retryNeedsSpeakerSelection, isTrue);
    expect(chat.state.draft, draft);
    final snapshots = fixture.db.generationWorldbookSnapshots;
    final original = await fixture.db.select(snapshots).getSingle();
    expect((original.sessionId, original.storyLineId, original.operationKind),
        (chat.sessionId, line, 'continue'));

    chat.selectSpeaker(chat.memberIds[1]);
    await chat.continueConversation();

    expect(await fixture.db.select(snapshots).get(), [original]);
    final kept = await fixture.db.select(fixture.db.messages).getSingle();
    expect((kept.role, kept.characterId), ('assistant', chat.memberIds[1]));
    expect(kept.storyLineId, line);
    expect(chat.state.draft, draft);
    expect(chat.state.selectedSpeaker, isNull);
    expect(chat.state.retryNeedsSpeakerSelection, isFalse);

    await chat.send();

    expect(fixture.requests.map((request) => request['model']),
        ['actor', 'second', 'second', 'actor', 'second']);
    final rows = await fixture.db.select(fixture.db.messages).get();
    expect(rows, contains(kept));
    expect(rows.singleWhere((row) => row.role == 'user').content, draft.trim());
  });

  test('normal send ignores a continuation retry even when the text matches',
      () async {
    final fixture = await _Fixture.open();
    final chat = await fixture.controller(group: true);
    fixture.replies.addAll([
      _sse(),
      _sse(),
      _sse(content: _normalBody),
      _sse(content: 'The second speaker replies.'),
    ]);
    const draft = '[Continue the conversation]';
    chat.updateDraft(draft);
    await chat.continueConversation();
    chat.selectSpeaker(chat.memberIds[1]);
    expect(chat.state.selectedSpeaker, chat.memberIds[1]);

    await chat.send();

    expect(fixture.requests.map((request) => request['model']),
        ['actor', 'second', 'actor', 'second']);
    final rows = await fixture.db.select(fixture.db.messages).get();
    expect(rows.singleWhere((row) => row.role == 'user').content, draft);
    expect(chat.state.selectedSpeaker, isNull);
  });

  test('continuation retry retains a reply the other speaker already saved',
      () async {
    final fixture = await _Fixture.open();
    final chat = await fixture.controller(group: true);
    const draft = '[Continue the conversation]';
    chat.updateDraft(draft);
    fixture.replies.addAll([
      _sse(content: 'The actor already replied.'),
      _sse(),
      _sse(content: _normalBody),
    ]);
    await chat.continueConversation();
    final kept = await fixture.db.select(fixture.db.messages).getSingle();

    await chat.continueConversation();

    expect(fixture.requests.map((request) => request['model']),
        ['actor', 'second', 'second']);
    final rows = await fixture.db.select(fixture.db.messages).get();
    expect(rows, contains(kept));
    expect(rows.map((row) => row.role), ['assistant', 'assistant']);
    expect(rows.singleWhere((row) => row.id != kept.id).characterId,
        chat.memberIds[1]);
    expect(chat.state.draft, draft);
  });

  test('continuation retry rejects a stale line and a non-member selection',
      () async {
    final fixture = await _Fixture.open();
    final chat = await fixture.controller(group: true);
    fixture.replies.addAll([_sse(), _sse()]);
    chat.updateDraft('Keep this draft.');
    await chat.continueConversation();

    chat.selectSpeaker('outside-the-session');
    expect(chat.state.selectedSpeaker, isNull);
    await chat.continueConversation();
    expect(fixture.requests, hasLength(2));

    chat.selectSpeaker(chat.memberIds[1]);
    expect(chat.state.selectedSpeaker, chat.memberIds[1]);
    final line = await fixture.api
        .createStoryLineInSession(chat.sessionId, 'Side story');
    await fixture.api.switchStoryLineInSession(chat.sessionId, line);
    await chat.continueConversation();

    expect(fixture.requests, hasLength(2));
    expect(await fixture.db.select(fixture.db.messages).get(), isEmpty);
    expect(chat.state.storyLineId, line);
    expect(chat.state.feedback!.message, contains('故事线已切换'));
    expect(chat.state.draft, 'Keep this draft.');
    expect(chat.state.retryNeedsSpeakerSelection, isFalse);
    expect(chat.state.selectedSpeaker, isNull);
  });

  test('empty regeneration leaves old versions and subsequent history intact',
      () async {
    final fixture = await _Fixture.open();
    final chat = await fixture.controller();
    fixture.replies.addAll([
      _sse(content: 'Original'),
      _sse(content: 'Selected alternate'),
      _sse(content: 'Later reply'),
      _sse(),
    ]);
    chat.updateDraft('First input');
    await chat.send();
    await chat.regenerate(chat.state.messages.last);
    chat.updateDraft('Later input');
    await chat.send();

    final db = fixture.db;
    final before = await db.select(db.messages).get();
    final oldVersion =
        before.singleWhere((row) => row.content == 'Selected alternate');
    expect(oldVersion.groupId, isNotEmpty);
    final identityBefore =
        await readHistoryRevisions(db, chat.sessionId, 'main');
    final gateway = ApiChatGateway(fixture.api);
    final meta = await gateway.loadMetadata(chat.sessionId, chat.memberIds);
    final result = await gateway.generate(
      ChatTurnRequest(
        sessionId: chat.sessionId,
        storyLineId: 'main',
        content: '',
        cards: meta.cards,
        characterNames: meta.names,
        memberRevisions: meta.memberRevisions,
        coordinator: false,
        skipUserSave: true,
        speakerOverride: oldVersion.characterId,
        replyToMessageId: oldVersion.id,
      ),
      ChatCancellation(),
      (_) {},
    );

    expect(result.outcome, ChatTurnOutcome.failed);
    expect(result.emptyReply, isTrue);
    expect(result.partialMessageId, isNull);
    expect(await db.select(db.messages).get(), before);
    expect(
        await readHistoryRevisions(db, chat.sessionId, 'main'), identityBefore);
    expect(fixture.requests, hasLength(4));
  });

  for (final coordinated in [false, true]) {
    test(
        'stop before any body preserves cancellation semantics coordinator=$coordinated',
        () async {
      final fixture = await _Fixture.open();
      final chat = await fixture.controller(coordinator: coordinated);
      fixture.replies.add(_sse());
      fixture.onRequest = (_) => chat.stop();
      chat.updateDraft('Stop now');
      await chat.send();

      expect(chat.state.feedback!.message, startsWith('已停止'));
      expect(chat.state.feedback!.error, isFalse);
      expect(chat.state.draft, 'Stop now');
      final db = fixture.db;
      final rows = await db.select(db.messages).get();
      expect(rows.map((row) => row.role), coordinated ? isEmpty : ['user']);
      if (coordinated) {
        final run =
            await db.customSelect('SELECT phase FROM turn_runs').getSingle();
        expect(run.read<String>('phase'), 'cancelled');
      }
      expect(fixture.requests, hasLength(1));
    });
  }
}

Future<void> _pumpUntil(WidgetTester tester, bool Function() ready) async {
  for (var i = 0; i < 100 && !ready(); i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 16));
  }
  expect(ready(), isTrue);
}

String _sse({
  String content = '',
  String? reasoning,
  String? finish = 'stop',
  int? completionTokens,
}) {
  String frame(Object value) => 'data: ${jsonEncode(value)}\n\n';
  final delta = frame({
    'choices': [
      {
        'delta': {
          'content': content,
          if (reasoning != null) 'reasoning_content': reasoning,
        },
      },
    ],
  });
  final terminal = frame({
    'choices': [
      {
        'delta': <String, Object?>{},
        if (finish != null) 'finish_reason': finish,
      },
    ],
  });
  final usage = completionTokens == null
      ? ''
      : frame({
          'choices': [],
          'usage': {'prompt_tokens': 42, 'completion_tokens': completionTokens},
        });
  return '$delta$terminal${usage}data: [DONE]\n\n';
}

class _Fixture {
  final AppDatabase db;
  final ApiClient api;
  final replies = <String>[];
  final requests = <Map<String, dynamic>>[];
  void Function(Map<String, dynamic>)? onRequest;

  _Fixture(this.db, this.api);

  static Future<_Fixture> open() async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final fixture = _Fixture(db, legacyChatApi(db));
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    const storage =
        MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() async {
      messenger.setMockMethodCallHandler(storage, null);
      await server.close(force: true);
      HttpOverrides.global = previousOverrides;
    });
    messenger.setMockMethodCallHandler(storage, (call) async {
      final key = (call.arguments as Map?)?['key'];
      return switch (key) {
        'default_model' => 'emptyreply:actor',
        'base_url_emptyreply' => 'http://127.0.0.1:${server.port}/v1',
        _ => null,
      };
    });
    server.listen((request) async {
      final body = jsonDecode(await utf8.decoder.bind(request).join())
          as Map<String, dynamic>;
      final index = fixture.requests.length;
      fixture.requests.add(body);
      fixture.onRequest?.call(body);
      final response = request.response;
      response.headers.contentType = ContentType('text', 'event-stream');
      if (index < fixture.replies.length) {
        response.write(fixture.replies[index]);
      } else {
        response.statusCode = HttpStatus.internalServerError;
      }
      await response.close();
    });
    return fixture;
  }

  Future<ChatController> controller({
    bool group = false,
    bool coordinator = false,
    PromptProjectionMode projection = PromptProjectionMode.legacy,
    Map<String, dynamic> card = const {},
  }) async {
    final owners = [
      for (final model in ['actor', if (group) 'second'])
        (await api.createCard({
          'name': model,
          'default_model_id': 'emptyreply:$model',
          ...card,
        }))['id'] as String,
    ];
    final session = await api.createSession(
        mode: group ? 'group' : 'single',
        memberIds: owners,
        speakerStrategy: group ? 'all' : 'manual');
    final chat = ChatController(
        gateway: ApiChatGateway(api),
        sessionId: session.id,
        memberIds: owners,
        group: group,
        requiresSpeakerSelection: !group,
        coordinator: coordinator,
        promptProjection: projection);
    addTearDown(chat.dispose);
    await chat.initialize();
    return chat;
  }
}
