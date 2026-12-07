// Synthetic cross-module journeys. Real loopback sockets, production resolver,
// providers, controllers and SQLite; no user configuration or external traffic.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/writing_agent.dart';
import 'package:muse_app/models.dart';
import 'package:muse_app/application/writing_agent_session.dart';
import 'package:muse_app/application/writing_session.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late AppDatabase db;
  late ApiClient api;
  late HttpServer server;
  HttpOverrides? previousOverrides;
  final captured = <Map<String, dynamic>>[];
  String provider = 'openai', mode = 'normal', output = '';
  late Completer<void> release;
  late String work, chapter;

  setUp(() async {
    previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    temp = await Directory.systemTemp.createTemp('muse_batch6_owned_');
    db = AppDatabase.forTesting(NativeDatabase(File('${temp.path}/source.db')));
    api = ApiClient.forDatabase(db, strictSessionAllowed: (_) => false, cardArtStore: CardArtStore('${temp.path}/art'));
    captured.clear();
    mode = 'normal';
    provider = 'openai';
    release = Completer<void>();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      captured.add(jsonDecode(await utf8.decoder.bind(request).join())
          as Map<String, dynamic>);
      final response = request.response;
      response.headers.contentType = ContentType('text', 'event-stream');
      response.bufferOutput = false;
      void text(String value) {
        final event = provider == 'anthropic'
            ? {
                'type': 'content_block_delta',
                'index': 0,
                'delta': {'type': 'text_delta', 'text': value}
              }
            : {
                'choices': [
                  {
                    'delta': {'content': value}
                  }
                ]
              };
        response.write('data: ${jsonEncode(event)}\n\n');
      }

      try {
        if (mode == 'error') {
          response.statusCode = 429;
          response.write('{"error":{"message":"synthetic rate limit"}}');
        } else if (mode == 'disconnect') {
          final socket = await response.detachSocket(writeHeaders: false);
          final fragment = jsonEncode(provider == 'anthropic'
              ? {
                  'type': 'content_block_delta',
                  'index': 0,
                  'delta': {'type': 'text_delta', 'text': 'PARTIAL'}
                }
              : {
                  'choices': [
                    {
                      'delta': {'content': 'PARTIAL'}
                    }
                  ]
                });
          socket.write('HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\n'
              'Content-Length: 100000\r\nConnection: close\r\n\r\n'
              'data: $fragment\n\n');
          await socket.flush();
          socket.destroy();
          return;
        } else {
          final split = output.length ~/ 2;
          text(output.substring(0, split));
          await response.flush();
          if (mode == 'hold') await release.future;
          text(output.substring(split));
          if (mode != 'missing') {
            response.write(provider == 'anthropic'
                ? 'data: {"type":"message_delta","delta":{"stop_reason":"end_turn"}}\n\n'
                    'data: {"type":"message_stop"}\n\n'
                : 'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\n'
                    'data: [DONE]\n\n');
          }
        }
        await response.close();
      } on IOException {
        // A cancelled client can close before the fixture's late frame.
      }
    });
    FlutterSecureStorage.setMockInitialValues({
      'default_model': 'openai:batch6-synthetic',
      'base_url_openai': 'http://127.0.0.1:${server.port}/v1',
      'base_url_anthropic': 'http://127.0.0.1:${server.port}',
    });
    work = await api.createNovel(name: 'Synthetic work', data: {});
    chapter =
        await api.createChapter(novelId: work, title: 'One', content: 'BASE');
    await api.createWritingAgentSession(novelId: work, operationId: 'agent');
  });
  tearDown(() async {
    if (!release.isCompleted) release.complete();
    await server.close(force: true);
    await db.close();
    HttpOverrides.global = previousOverrides;
    await temp.delete(recursive: true);
  });

  String proposal(int revision) => jsonEncode({
        'suggestion': 'Synthetic suggestion',
        'proposals': [
          {
            'kind': 'chapter_replace',
            'targetId': chapter,
            'expectedRevision': revision,
            'summary': 'Rewrite',
            'content': 'ACCEPTED'
          },
          {
            'kind': 'character_create',
            'summary': 'Private character',
            'name': 'Accepted character',
            'description': 'Synthetic',
            'personality': ''
          },
          {
            'kind': 'character_create',
            'summary': 'Rejected character',
            'name': 'Rejected character',
            'description': 'Synthetic',
            'personality': ''
          },
        ]
      });

  Future<WritingAgentController> agent() async {
    final c =
        WritingAgentController(api: api, novelId: work, sessionId: 'agent');
    addTearDown(c.dispose);
    await c.load();
    expect(c.error, isNull);
    c.model = '$provider:batch6-synthetic';
    c.edit('Review selected text',
        selected: WritingAgentSelection(chapterIds: [chapter]));
    await c.flush();
    return c;
  }

  test(
      'imported fixed card -> default legacy gateway -> socket -> persisted history -> JSON empty restore',
      () async {
    final preview = await api.previewCardImport(
        utf8.encode(jsonEncode(
            {'name': 'Synthetic player', 'description': 'FIXED_GAME_CONTEXT'})),
        'public-synthetic.json');
    final card =
        await api.confirmCardImport(preview, operationId: 'game-import');
    final created = await api.startGameChat(
        operationId: 'game', cardId: card.id, opening: GameChatOpening.none);
    await api.updateCard(card.id, {'description': 'UNSELECTED_NEW_HEAD'});
    final gateway = ApiChatGateway(api);
    final metadata = await gateway.loadMetadata(created.sessionId, []);
    output = 'SYNTHETIC_GAME_REPLY';
    final events = <ChatEvent>[];
    final result = await gateway.generate(
        ChatTurnRequest(
            sessionId: created.sessionId,
            storyLineId: 'main',
            content: 'Synthetic input',
            cards: metadata.cards,
            memberRevisions: metadata.memberRevisions,
            coordinator: false),
        ChatCancellation(),
        events.add);
    expect(result.outcome, ChatTurnOutcome.committed);
    expect(captured.length, 1);
    expect(jsonEncode(captured.single), contains('FIXED_GAME_CONTEXT'));
    expect(jsonEncode(captured.single), isNot(contains('UNSELECTED_NEW_HEAD')));
    expect(events.whereType<Done>().length, 1);
    final restored = AppDatabase.forValidation();
    try {
      final target = ApiClient.forDatabase(restored);
      await target.importAll(await api.exportAll());
      final history =
          await ApiChatGateway(target).loadHistory(created.sessionId, 'main');
      expect(history.messages.where((m) => m.isUser).single.content,
          'Synthetic input');
      expect(history.messages.where((m) => m.isAssistant).single.content,
          'SYNTHETIC_GAME_REPLY');
    } finally {
      await restored.close();
    }
  });

  test(
      'import revisions -> single opening -> independent group -> upgrade -> portable empty restore',
      () async {
    final preview = await api.previewCardImport(
        utf8.encode(jsonEncode({
          'name': 'Synthetic A',
          'description': 'IMMUTABLE_A',
          'first_mes': 'OPENING_A',
          'unknown_batch6': {'retained': true}
        })),
        'synthetic.json');
    final imported =
        await api.confirmCardImport(preview, operationId: 'import');
    final a = imported.id;
    final b = (await api.createCard({'name': 'Synthetic B'}))['id'] as String;
    final aRev = (await api.listCardRevisions(a)).last.id;
    final bRev = (await api.listCardRevisions(b)).last.id;
    final single = await api.startGameChat(
        operationId: 'single',
        cardId: a,
        opening: GameChatOpening.firstMes('OPENING_A'));
    final sid = single.sessionId;
    await db.into(db.memories).insert(MemoriesCompanion.insert(
        id: 'private',
        sessionId: sid,
        content: const Value('PRIVATE_SENTINEL')));
    await api.updateCard(a, {'description': 'NEW_GLOBAL_A'});
    final source = await api.groupSourceSnapshot(sid);
    final group = await api.createGroupFromSingle(
        operationId: 'group',
        sourceSessionId: sid,
        sourceStoryLineId: source.line,
        sourceRevisions: source.revisions,
        sourceHistoryToken: source.historyToken,
        invitedRevisions: {b: bRev},
        historyMode: GroupHistoryMode.continueCurrent);
    expect(group.sessionId, isNot(sid));
    expect(await api.getSessionBindings(group.sessionId), {a: aRev, b: bRev});
    expect(
        (await ApiChatGateway(api).loadMetadata(group.sessionId, []))
            .cards[a]!['description'],
        'IMMUTABLE_A');
    expect((await api.sessionCardVersions(group.sessionId)).first.changedFields,
        contains('description'));
    final newRev = (await api.listCardRevisions(a)).last.id;
    await api.upgradeSessionCard(group.sessionId, a,
        expectedRevisionId: aRev, targetRevisionId: newRev);
    final backup = await api.exportPortableBackup();
    final restored = AppDatabase.forValidation();
    final target = ApiClient.forDatabase(restored,
        cardArtStore: CardArtStore('${temp.path}/restored-art'));
    try {
      await target.importPortableBackup(backup, operationId: 'restore');
      await target.importPortableBackup(backup, operationId: 'restore');
      expect(await target.getSessionBindings(sid), {a: aRev});
      expect(await target.getSessionBindings(group.sessionId),
          {a: newRev, b: bRev});
      final rows = await restored.select(restored.conversations).get();
      expect(rows.length, 2);
      expect(rows.every((r) => r.memoryScope == 'independent'), isTrue);
      expect((await restored.select(restored.memories).get()).single.sessionId,
          sid);
      final messages = await restored.select(restored.messages).get();
      expect(messages.where((m) => m.sessionId == sid).single.content,
          'OPENING_A');
      expect(
          messages.where((m) => m.sessionId == group.sessionId).single.content,
          'OPENING_A');
      expect((await target.listCardRevisions(a)).length, 2);
      expect(await target.exportAll(), contains('unknown_batch6'));
    } finally {
      await restored.close();
    }
  });

  for (final protocol in ['openai', 'anthropic']) {
    test(
        '$protocol socket -> body draft -> scoped Agent -> accept/reject -> reopen -> JSON/package',
        () async {
      provider = protocol;
      final global = (await api.createCard(
          {'name': 'Source', 'description': 'SELECTED_CARD'}))['id'] as String;
      final rev = (await api.listCardRevisions(global)).last.id;
      final private = await api.referenceWritingCharacter(
          novelId: work, sourceCardId: global, sourceRevisionId: rev);
      await api.updateCard(global, {'description': 'UNSELECTED_GLOBAL_HEAD'});
      final other = await api.createNovel(name: 'Unselected', data: {});
      await api.createChapter(
          novelId: other, title: 'Secret', content: 'OTHER_WORK_SENTINEL');
      final body =
          WritingController(api: api, novelId: work, chapterId: chapter);
      await body.load();
      body.edit('One', 'DRAFT_TO_AGENT');
      expect(await body.flush(), isTrue);
      expect(body.bodySaved, isTrue);
      output = proposal(body.revision);
      final c = await agent();
      final selectedRev = (await api.listCardRevisions(private)).last.id;
      c.edit(c.task,
          selected: WritingAgentSelection(
              chapterIds: [chapter],
              cards: [WritingAgentCardSelection(private, selectedRev)]));
      await c.send().timeout(const Duration(seconds: 8));
      expect(c.requests.single['status'], 'completed');
      expect(c.messages.length, 2);
      expect(c.proposals.length, 3);
      expect(captured.single['model'], 'batch6-synthetic');
      final sent = jsonEncode(captured.single);
      expect(sent, contains('DRAFT_TO_AGENT'));
      expect(sent, contains('SELECTED_CARD'));
      expect(sent, isNot(contains('OTHER_WORK_SENTINEL')));
      expect(sent, isNot(contains('UNSELECTED_GLOBAL_HEAD')));
      final pid = c.proposals[0]['id'] as String;
      await db.customStatement(
          "CREATE TRIGGER batch6_receipt AFTER UPDATE ON writing_agent_proposals BEGIN SELECT RAISE(ABORT,'batch6'); END");
      await expectLater(api.acceptWritingAgentProposal(work, 'agent', pid),
          throwsA(anything));
      expect((await api.getChapter(chapter))!['content'], 'DRAFT_TO_AGENT');
      await db.customStatement('DROP TRIGGER batch6_receipt');
      final receipt = await api.acceptWritingAgentProposal(work, 'agent', pid);
      await api.acceptWritingAgentProposal(
          work, 'agent', c.proposals[1]['id'] as String);
      await api.rejectWritingAgentProposal(
          work, 'agent', c.proposals[2]['id'] as String);
      body.edit('One', 'STALE_LOCAL_DRAFT');
      await body.flush();
      expect(body.conflict, isTrue);
      expect(body.durable, isTrue);
      body.dispose();
      await db.close();
      db = AppDatabase.forTesting(
          NativeDatabase(File('${temp.path}/source.db')));
      api = ApiClient.forDatabase(db, strictSessionAllowed: (_) => false, cardArtStore: CardArtStore('${temp.path}/art'));
      expect((await api.getChapter(chapter))!['content'], 'ACCEPTED');
      expect(
          (await api.writingDrafts(work, chapter))
              .any((d) => d.content == 'STALE_LOCAL_DRAFT'),
          isTrue);
      final json = await api.exportAll();
      final portable = await api.exportPortableBackup();
      for (final package in [false, true]) {
        final restored = AppDatabase.forValidation();
        final target = ApiClient.forDatabase(restored,
            cardArtStore: CardArtStore('${temp.path}/restore-$package'));
        try {
          if (package) {
            await target.importPortableBackup(portable, operationId: 'restore');
          } else {
            await target.importAll(json);
          }
          expect(await target.acceptWritingAgentProposal(work, 'agent', pid),
              receipt);
          expect((await target.getChapter(chapter))!['revision'], 2);
          expect((await target.writingCharacters(work)).length, 2);
          expect(
              (await target.listWritingAgentProposals(work, 'agent'))
                  .map((p) => p['state']),
              ['accepted', 'accepted', 'rejected']);
          expect(
              (await target.getWritingAgentSession(work, 'agent'))
                  .selection
                  .cards
                  .map((c) => c.toJson()),
              [
                {'cardId': private, 'revisionId': selectedRev}
              ]);
        } finally {
          await restored.close();
        }
      }
      expect(captured.length, 1); // Restoring never calls the model.
    });

    for (final failure in ['missing', 'disconnect', 'error', 'hold']) {
      test(
          '$protocol socket $failure cannot publish proposals and preserves next draft',
          () async {
        provider = protocol;
        mode = failure;
        output = proposal(0);
        final c = await agent();
        final partial = Completer<void>();
        c.addListener(() {
          if (c.partial.isNotEmpty && !partial.isCompleted) partial.complete();
        });
        final running = c.send();
        if (failure == 'hold') {
          await partial.future.timeout(const Duration(seconds: 8));
          c.edit('NEXT_INPUT');
          await c.stop();
          expect(c.busy, isFalse);
          release.complete(); // Late valid JSON and final frames after stop.
        }
        await running.timeout(const Duration(seconds: 8));
        expect(c.requests.single['status'],
            failure == 'hold' ? 'stopped' : 'failed');
        expect(c.proposals, isEmpty);
        expect((await api.getChapter(chapter))!['revision'], 0);
        expect(captured.length, 1);
        if (failure == 'hold') {
          expect(c.task, 'NEXT_INPUT');
          expect((await api.getWritingAgentSession(work, 'agent')).taskDraft,
              'NEXT_INPUT');
          expect(c.messages.last.content, contains('输出不完整'));
        }
        final restored = AppDatabase.forValidation();
        try {
          final target = ApiClient.forDatabase(restored);
          await target.importAll(await api.exportAll());
          expect(
              (await target.listWritingAgentRequests(work, 'agent'))
                  .single['status'],
              failure == 'hold' ? 'stopped' : 'failed');
          expect(
              await target.listWritingAgentProposals(work, 'agent'), isEmpty);
        } finally {
          await restored.close();
        }
      });
    }
  }

  for (final deleted in ['chapter', 'session']) {
    test(
        'socket late completion after $deleted deletion cannot recreate target',
        () async {
      mode = 'hold';
      output = proposal(0);
      final c = await agent();
      final partial = Completer<void>();
      c.addListener(() {
        if (c.partial.isNotEmpty && !partial.isCompleted) partial.complete();
      });
      final running = c.send();
      await partial.future.timeout(const Duration(seconds: 8));
      if (deleted == 'chapter') {
        await api.deleteChapter(chapter);
      } else {
        await api.deleteWritingAgentSession(work, 'agent');
      }
      release.complete();
      await running.timeout(const Duration(seconds: 8));
      if (deleted == 'chapter') {
        expect(await api.getChapter(chapter), isNull);
        // Frozen output is reviewable; acceptance cannot recreate a target.
        final pending = await api.listWritingAgentProposals(work, 'agent');
        await expectLater(
            api.acceptWritingAgentProposal(
                work, 'agent', pending.first['id'] as String),
            throwsA(anything));
        expect(
            (await api.listWritingAgentRequests(work, 'agent'))
                .single['status'],
            'completed');
        // Explicit deletion evidence preserves the whole assistant history.
        final restored = AppDatabase.forValidation();
        try {
          final target = ApiClient.forDatabase(restored);
          await target.importAll(await api.exportAll());
          expect(await target.getChapter(chapter), isNull);
          expect(await target.listWritingAgentMessages(work, 'agent'),
              hasLength(c.messages.length));
          expect(
              (await target.listWritingAgentRequests(work, 'agent'))
                  .single['status'],
              'completed');
          expect(await target.listWritingAgentProposals(work, 'agent'),
              hasLength(pending.length));
          await expectLater(
              target.acceptWritingAgentProposal(
                  work, 'agent', pending.first['id'] as String),
              throwsA(anything));
          expect(await target.exportAll(), isNotEmpty);
        } finally {
          await restored.close();
        }
      } else {
        expect(await db.select(db.writingAgentProposals).get(), isEmpty);
        expect(await api.listWritingAgentSessions(work), isEmpty);
        expect(await db.select(db.writingAgentRequests).get(), isEmpty);
        expect(await db.select(db.writingAgentMessages).get(), isEmpty);
      }
    });
  }
}
