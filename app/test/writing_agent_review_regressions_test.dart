import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/llm/llm.dart';
import 'package:muse_app/core/llm/providers.dart';
import 'package:muse_app/core/writing_agent.dart';
import 'package:muse_app/application/writing_agent_session.dart';

class _FailHistoryRead extends QueryInterceptor {
  bool enabled = false;
  @override
  Future<List<Map<String, Object?>>> runSelect(
      QueryExecutor executor, String statement, List<Object?> args) async {
    if (enabled && statement.contains('writing_agent_messages')) {
      throw StateError('history SQL read failure');
    }
    return executor.runSelect(statement, args);
  }
}

String _event(Map<String, dynamic> value) => 'data: ${jsonEncode(value)}\n\n';
String _text(String value) => _event({
      'type': 'content_block_delta',
      'index': 0,
      'delta': {'type': 'text_delta', 'text': value}
    });
String _reason(String value) => _event({
      'type': 'message_delta',
      'delta': {'stop_reason': value}
    });
String get _end => _event({'type': 'message_stop'});

void main() {
  late AppDatabase db;
  late ApiClient api;
  late String work, chapter;
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    db = AppDatabase.forValidation();
    api = ApiClient.forDatabase(db);
    work = await api.createNovel(name: 'Review work', data: {});
    chapter = await api.createChapter(
        novelId: work, title: 'Chapter', content: 'Original');
    await api.createWritingAgentSession(novelId: work, operationId: 's');
    await api.saveWritingAgentDraft(
        novelId: work,
        sessionId: 's',
        expectedVersion: 0,
        name: 'Assistant',
        taskDraft: 'Revise',
        selection: WritingAgentSelection(chapterIds: [chapter]));
  });
  tearDown(() => db.close());
  String output() => jsonEncode({
        'suggestion': 'Suggestion',
        'proposals': [
          {
            'kind': 'chapter_replace',
            'targetId': chapter,
            'expectedRevision': 0,
            'summary': 'Change',
            'content': 'Proposed body'
          }
        ]
      });
  Future<void> prepare() async {
    await api.prepareWritingAgentRequest(
        novelId: work,
        sessionId: 's',
        requestId: 'r',
        expectedVersion: 1,
        model: 'fixture');
  }

  Future<void> pendingProposal() async {
    await prepare();
    await api.startWritingAgentRequest(work, 's', 'r');
    await api.finishWritingAgentRequest(work, 's', 'r',
        response: output(), outcome: 'completed');
  }

  void forge(Map<String, dynamic> snapshot) {
    final p = (snapshot['writing_agent_proposals'] as List).single as Map;
    p['state'] = 'accepted';
    p['receipt'] = jsonEncode({
      'proposalId': p['id'],
      'kind': 'chapter_replace',
      'targetId': chapter,
      'revision': 1
    });
  }

  test(
      'F1 successful reload cannot erase pending SQL save error or overwrite newer task',
      () async {
    final c = WritingAgentController(api: api, novelId: work, sessionId: 's');
    await c.load();
    await db.customStatement(
        "CREATE TRIGGER fail_save BEFORE UPDATE ON writing_agent_sessions BEGIN SELECT RAISE(ABORT,'save failure'); END");
    c.edit('New task after save failure');
    await c.flush();
    expect(c.error, contains('任务草稿保存失败'));
    await c.load();
    expect(c.error, contains('任务草稿保存失败'));
    expect(c.task, 'New task after save failure');
    await db.customStatement('DROP TRIGGER fail_save');
    await c.retry();
    expect(c.error, isNull);
    expect((await api.getWritingAgentSession(work, 's')).taskDraft, c.task);
    c.dispose();
  });
  test(
      'F1 successful draft save leaves failed hydrated history load due for retry',
      () async {
    final fault = _FailHistoryRead();
    final localDb =
        AppDatabase.forTesting(NativeDatabase.memory().interceptWith(fault));
    final local = ApiClient.forDatabase(localDb);
    try {
      final w = await local.createNovel(name: 'Read failure', data: {});
      await local.createWritingAgentSession(novelId: w, operationId: 'local');
      final c =
          WritingAgentController(api: local, novelId: w, sessionId: 'local');
      fault.enabled = true;
      await c.load();
      expect(c.openingError, isNotNull);
      expect(c.session, isNotNull);
      c.edit('Typed after history failure');
      await c.flush();
      expect(c.durable, isTrue);
      expect(c.openingError, isNotNull);
      fault.enabled = false;
      await c.retry();
      expect(c.error, isNull);
      expect(c.task, 'Typed after history failure');
      expect(
          (await local.getWritingAgentSession(w, 'local')).taskDraft, c.task);
      c.dispose();
    } finally {
      await localDb.close();
    }
  });
  for (final advanced in [false, true]) {
    test(
        'F2 forged chapter receipt rejected by JSON/portable restore and bad exports (same revision=$advanced)',
        () async {
      await pendingProposal();
      if (advanced) {
        await api.saveChapter(
            id: chapter, expectedRevision: 0, content: 'Unrelated edit');
      }
      final before = await api.exportAll();
      final bad = jsonDecode(before) as Map<String, dynamic>;
      forge(bad);
      await expectLater(
          api.importAll(jsonEncode(bad)), throwsA(isA<FormatException>()));
      expect(await api.exportAll(), before);
      final dir =
          await Directory.systemTemp.createTemp('agent-review-receipt-');
      try {
        final source =
            ApiClient.forDatabase(db, cardArtStore: CardArtStore(dir.path));
        final pack = jsonDecode(await source.exportPortableBackup())
            as Map<String, dynamic>;
        forge(pack['snapshot'] as Map<String, dynamic>);
        await expectLater(
            source.importPortableBackup(jsonEncode(pack),
                operationId: 'forged-receipt'),
            throwsA(isA<FormatException>()));
        expect(await api.exportAll(), before);
        final p = (bad['writing_agent_proposals'] as List).single as Map;
        await db.customStatement(
            "UPDATE writing_agent_proposals SET state='accepted', receipt=?",
            [p['receipt']]);
        await expectLater(api.exportAll(), throwsA(isA<FormatException>()));
        await expectLater(
            source.exportPortableBackup(), throwsA(isA<FormatException>()));
        await expectLater(
            api.acceptWritingAgentProposal(work, 's', 'r:proposal:0'),
            throwsA(isA<FormatException>()));
        expect((await api.getWritingChapter(work, chapter))['content'],
            advanced ? 'Unrelated edit' : 'Original');
        expect((await api.getWritingChapter(work, chapter))['revision'],
            advanced ? 1 : 0);
      } finally {
        await dir.delete(recursive: true);
      }
    });
  }
  for (final later in [false, true]) {
    test(
        'F2 legitimate current or historical accepted body receipt replays after JSON and full package (later=$later)',
        () async {
      await pendingProposal();
      final receipt =
          await api.acceptWritingAgentProposal(work, 's', 'r:proposal:0');
      if (later) {
        await api.saveChapter(
            id: chapter, expectedRevision: 1, content: 'Legitimate later edit');
      }
      final expected = await api.getWritingChapter(work, chapter);
      final backup = await api.exportAll();
      await api.importAll(backup);
      expect(await api.acceptWritingAgentProposal(work, 's', 'r:proposal:0'),
          receipt);
      expect(await api.getWritingChapter(work, chapter), expected);
      final dir =
          await Directory.systemTemp.createTemp('agent-review-valid-receipt-');
      try {
        final source =
            ApiClient.forDatabase(db, cardArtStore: CardArtStore(dir.path));
        final pack = await source.exportPortableBackup();
        await source.importPortableBackup(pack, operationId: 'valid-receipt');
        expect(
            await source.acceptWritingAgentProposal(work, 's', 'r:proposal:0'),
            receipt);
        expect(await source.getWritingChapter(work, chapter), expected);
      } finally {
        await dir.delete(recursive: true);
      }
    });
  }
  final endings = <String, String>{
    'end_turn': _reason('end_turn') + _end,
    'stop_sequence': _reason('stop_sequence') + _end,
    'max_tokens': _reason('max_tokens') + _end,
    'tool_use': _reason('tool_use') + _end,
    'unknown': _reason('unknown') + _end,
    'missing_message_stop': _reason('end_turn'),
    'missing_reason': _end,
    'missing_all': '',
  };
  for (final e in endings.entries) {
    test('F3 real Anthropic SSE adapter to controller publication: ${e.key}',
        () async {
      final client = MockClient((_) async => http.Response(
          _text(output()) + e.value, 200,
          headers: {'content-type': 'text/event-stream'}));
      final c = WritingAgentController(
          api: api,
          novelId: work,
          sessionId: 's',
          resolver: (_) async => AnthropicProvider(
              id: 'fixture',
              label: 'fixture',
              model: 'fixture',
              baseUrl: 'https://fixture.invalid',
              apiKey: 'fixture',
              httpClient: client));
      try {
        await c.load();
        c.model = 'fixture';
        await c.send();
        final success = ['end_turn', 'stop_sequence'].contains(e.key);
        expect((await api.listWritingAgentRequests(work, 's')).single['status'],
            success ? 'completed' : 'failed');
        expect(await api.listWritingAgentProposals(work, 's'),
            hasLength(success ? 1 : 0));
        expect((await api.getWritingChapter(work, chapter))['revision'], 0);
      } finally {
        c.dispose();
        client.close();
      }
    });
  }
  test(
      'F3 real Anthropic adapter returns legacy finishReason plus accurate raw stopReason',
      () async {
    for (final e in {
      'end_turn': StopReason.stop,
      'stop_sequence': StopReason.stop,
      'max_tokens': StopReason.length,
      'tool_use': StopReason.toolUse
    }.entries) {
      final client = MockClient((_) async =>
          http.Response(_text('partial') + _reason(e.key) + _end, 200));
      try {
        final provider = AnthropicProvider(
            id: 'fixture', label: 'fixture', httpClient: client);
        final result = await provider.streamWithResult([
          {'role': 'user', 'content': 'task'}
        ], params: const LLMParams(requireStreamTerminal: true));
        expect(result.stopReason, e.value);
        expect(result.finishReason, e.key == 'max_tokens' ? 'length' : 'stop');
      } finally {
        client.close();
      }
    }
  });
  test(
      'F3 legacy caller without strict stream gate still tolerates omitted terminal',
      () async {
    final client =
        MockClient((_) async => http.Response(_text('legacy text'), 200));
    try {
      final provider = AnthropicProvider(
          id: 'fixture', label: 'fixture', httpClient: client);
      final result = await provider.streamWithResult([
        {'role': 'user', 'content': 'task'}
      ]);
      expect(result.content, 'legacy text');
      expect(result.finishReason, 'stop');
      expect(result.stopReason, StopReason.unknown);
    } finally {
      client.close();
    }
  });
  test(
      'F3 real Anthropic stream cancellation retains partial and forbids proposals on late terminal',
      () async {
    final entered = Completer<void>(), release = Completer<void>();
    final client = MockClient.streaming(
        (request, body) async => http.StreamedResponse((() async* {
              yield utf8.encode(_text('Partial suggestion'));
              entered.complete();
              await release.future;
              yield utf8.encode(_text(output()) + _reason('end_turn') + _end);
            })(), 200));
    final c = WritingAgentController(
        api: api,
        novelId: work,
        sessionId: 's',
        resolver: (_) async => AnthropicProvider(
            id: 'fixture', label: 'fixture', httpClient: client));
    try {
      await c.load();
      final sending = c.send();
      await entered.future;
      await c.stop();
      expect(c.busy, isFalse);
      release.complete();
      await sending;
      expect((await api.listWritingAgentRequests(work, 's')).single['status'],
          'stopped');
      expect(c.partial, 'Partial suggestion');
      expect(await api.listWritingAgentProposals(work, 's'), isEmpty);
    } finally {
      if (!release.isCompleted) release.complete();
      c.dispose();
      client.close();
    }
  });
}
