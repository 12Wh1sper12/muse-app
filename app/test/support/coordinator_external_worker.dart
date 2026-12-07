// Explicit acceptance runner only. No credential lookup occurs in the suite.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/llm/llm.dart';
import 'package:muse_app/core/turn_coordinator.dart';
import 'package:muse_app/core/turn_repository.dart';
import 'package:muse_app/core/turn_run_protocol.dart';

import 'turn_live_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final credentialPath = Platform.environment['MUSE_TASK5_CREDENTIAL'];
  final outPath = Platform.environment['MUSE_TASK5_OUT'];
  test('explicit external coordinator acceptance', () async {
    final credential =
        jsonDecode(await File(credentialPath!).readAsString()) as Map;
    final out = Directory(outPath!);
    await out.create(recursive: true);
    final priorOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    final proxy = _Proxy('${credential['baseUrl']}', '${credential['apiKey']}');
    await proxy.start();
    const channel =
        MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      final key = (call.arguments as Map)['key'];
      if (key == 'base_url_task5_external') {
        return 'http://127.0.0.1:${proxy.server.port}/v1';
      }
      if (key == 'api_key_task5_external') return credential['apiKey'];
      return null;
    });
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final repo = TurnRepository(db);
    final evidence = <Map<String, Object?>>[];
    try {
      await seedTurnLiveFixture(db);
      await (db.update(db.conversations)..where((t) => t.id.equals('s1')))
          .write(ConversationsCompanion(
              modelOverride: Value('task5_external:${credential['model']}'),
              params: const Value('{"max_tokens":400,"temperature":0.2}')));
      final modes = Platform.environment['MUSE_TASK5_CASES']?.split(',') ??
          [
            'normal',
            'before',
            'stream',
            'drop',
            'drop_clean',
            'retry',
            'late',
            'long'
          ];
      for (final mode in modes) {
        proxy.reset(mode);
        if (mode == 'long') {
          await (db.update(db.conversations)..where((t) => t.id.equals('s1')))
              .write(const ConversationsCompanion(memberIds: Value('["c1"]')));
        }
        final before = await liveBusinessRows(db);
        final token = CancelToken();
        final events = _Events(token, mode);
        final runId = 'external-$mode';
        final start = Stopwatch()..start();
        final generated = handleUser(db,
            sessionId: 's1',
            content: mode == 'normal' || mode == 'retry'
                ? 'Reply with exactly TASK5_${mode.toUpperCase()}_OK, in one short sentence.'
                : 'Output TASK5_START followed by the numbers 1 to 60 in order. No explanation.',
            cards: const {},
            events: events,
            cancelToken: token,
            summaryThreshold: 100000,
            turnCoordinator: TurnCoordinator(
                repository: repo,
                ownerId: 'external-owner',
                leaseDuration: mode == 'long'
                    ? const Duration(milliseconds: 900)
                    : const Duration(minutes: 2)),
            runId: runId,
            attemptId: 'attempt');
        if (mode == 'before' || mode == 'late') {
          await proxy.held.future.timeout(const Duration(seconds: 60));
          token.cancel();
        }
        final results = await generated.timeout(const Duration(seconds: 90));
        final after = await liveBusinessRows(db);
        final persisted = (await repo.getRun(runId))!;
        final failed =
            ['before', 'stream', 'drop', 'drop_clean', 'late'].contains(mode);
        await File('${out.path}/external-$mode-candidate-worker.json')
            .writeAsString(const JsonEncoder.withIndent('  ').convert({
          'case': mode,
          'phase': persisted.phase.name,
          'cancelled': token.isCancelled,
          'token_callbacks': events.tokens.length,
          'errors': events.errors,
          'results': results.length,
          'upstream': proxy.requests.toList(),
          'before': before,
          'after': after
        }));
        expect(results, failed ? isEmpty : isNotEmpty);
        if (failed) expect(after, before);
        expect(
            persisted.phase,
            mode == 'drop' || mode == 'drop_clean'
                ? TurnRunPhase.failed
                : failed
                    ? TurnRunPhase.cancelled
                    : TurnRunPhase.committed);
        if (mode == 'late') {
          proxy.release.complete();
          await proxy.finished.future.timeout(const Duration(seconds: 60));
          expect(await liveBusinessRows(db), after);
          expect(events.tokens, isEmpty);
        } else if (mode == 'before') {
          proxy.release.complete();
          await proxy.finished.future.timeout(const Duration(seconds: 60));
        }
        await proxy.waitForIdle();
        final replayBefore = await liveBusinessRows(db);
        if (!failed) {
          expect(
              (await repo.commit(
                      runId: runId,
                      ownerId: 'external-owner',
                      attemptId: 'attempt',
                      baseRevision: persisted.baseRevision))
                  .didCommit,
              true);
          expect(await liveBusinessRows(db), replayBefore);
          await expectLater(
              handleUser(db,
                  sessionId: 's1',
                  content: 'duplicate',
                  cards: const {},
                  turnCoordinator: TurnCoordinator(
                      repository: repo, ownerId: 'external-owner'),
                  runId: runId,
                  attemptId: 'duplicate'),
              throwsA(isA<TurnLeaseConflictException>()));
          expect(await liveBusinessRows(db), replayBefore);
        }
        final record = <String, Object?>{
          'case': mode,
          'pid': pid,
          'endpoint': '${credential['baseUrl']}/chat/completions',
          'model': credential['model'],
          'transport': 'real upstream HTTPS, controlled local streaming proxy',
          'injection': proxy.injection,
          'elapsed_ms': start.elapsedMilliseconds,
          'phase': persisted.phase.name,
          'error_code': persisted.errorCode,
          'results': results
              .map((r) => {
                    'character': r.characterId,
                    'message_id': r.messageId,
                    'chars': r.content.length,
                    'content': r.content
                  })
              .toList(),
          'token_callbacks': events.tokens.length,
          'ends': events.ends,
          'errors': events.errors,
          'done': events.done,
          'business_before_sha256':
              sha256.convert(utf8.encode(jsonEncode(before))).toString(),
          'business_after_sha256':
              sha256.convert(utf8.encode(jsonEncode(after))).toString(),
          'journal': (await repo.readEvents(runId))
              .map((e) => {
                    'seq': e.sequence,
                    'kind': e.kind.name,
                    'semantics': e.semantics.name
                  })
              .toList(),
          'upstream': proxy.requests.toList(),
        };
        evidence.add(record);
        await File('${out.path}/external-$mode-worker.json')
            .writeAsString(const JsonEncoder.withIndent('  ').convert(record));
        stdout.writeln(
            'External $mode: ${persisted.phase.name}, ${results.length} committed results, ${start.elapsedMilliseconds}ms');
      }
      await File('${out.path}/external-summary-worker.json')
          .writeAsString(const JsonEncoder.withIndent('  ').convert(evidence));
    } finally {
      await db.close();
      await proxy.close();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      HttpOverrides.global = priorOverrides;
    }
  },
      skip: credentialPath == null || outPath == null,
      timeout: const Timeout(Duration(minutes: 12)));
}

class _Events extends GenerationEvents {
  final CancelToken cancel;
  final String mode;
  final List<String> tokens = [], errors = [];
  final List<List<String>> ends = [];
  int done = 0;
  _Events(this.cancel, this.mode);
  @override
  void onSpeakerStart(String c, String n) {}
  @override
  void onToken(String c, String t) {
    tokens.add(t);
    if (mode == 'stream') cancel.cancel();
  }

  @override
  void onSpeakerEnd(String c, String id, String content) =>
      ends.add([c, id, content]);
  @override
  void onChoices(List<Map<String, String>> choices) {}
  @override
  void onError(String error) => errors.add(error);
  @override
  void onDone() => done++;
}

class _Proxy {
  final String baseUrl, key;
  late HttpServer server;
  final HttpClient upstream = HttpClient();
  String mode = 'normal';
  final List<Map<String, Object?>> requests = [];
  late Completer<void> held, release, finished;
  int active = 0;
  String get injection => switch (mode) {
        'before' =>
          'hold real response headers, user cancel before first token',
        'late' =>
          'hold real content until handleUser cancellation returns; consume upstream after cancel',
        'drop' =>
          'truncate downstream real SSE with incorrect Content-Length after first content chunk',
        'long' =>
          'hold real response for 3.3s while lease=900ms; repeated actual renewals',
        _ => 'none'
      };
  _Proxy(this.baseUrl, this.key);
  void reset(String next) {
    mode = next;
    requests.clear();
    held = Completer();
    release = Completer();
    finished = Completer();
  }

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      active++;
      final record = <String, Object?>{'case': mode};
      requests.add(record);
      final response = request.response;
      final clock = Stopwatch()..start();
      try {
        final body = await request
            .fold<List<int>>([], (all, chunk) => all..addAll(chunk));
        final upstreamRequest =
            await upstream.postUrl(Uri.parse('$baseUrl/chat/completions'));
        upstreamRequest.headers
            .set(HttpHeaders.authorizationHeader, 'Bearer $key');
        upstreamRequest.headers.contentType = ContentType.json;
        upstreamRequest.add(body);
        final remote =
            await upstreamRequest.close().timeout(const Duration(seconds: 60));
        record['status'] = remote.statusCode;
        record['headers_ms'] = clock.elapsedMilliseconds;
        record['content_type'] = remote.headers.contentType?.toString();
        response.statusCode = remote.statusCode;
        response.headers.contentType = ContentType('text', 'event-stream');
        response.bufferOutput = false;
        if (mode == 'drop') response.contentLength = 64000000;
        if (mode == 'before') {
          if (!held.isCompleted) held.complete();
          await release.future;
        }
        if (mode == 'long') {
          await Future<void>.delayed(const Duration(milliseconds: 3300));
        }
        var bytes = 0, lateBytes = 0;
        var sawContent = false;
        await for (final chunk in remote) {
          bytes += chunk.length;
          final chunkText = utf8.decode(chunk, allowMalformed: true);
          final content = chunkText.contains('"content"') &&
              !chunkText.contains('"content":""');
          if (content && !sawContent) {
            sawContent = true;
            record['first_content_ms'] = clock.elapsedMilliseconds;
            if (mode == 'late') {
              if (!held.isCompleted) held.complete();
              await release.future;
            }
          }
          if (mode == 'late' && release.isCompleted) lateBytes += chunk.length;
          if (mode != 'before' && mode != 'late') {
            response.add(chunk);
            await response.flush();
          }
          if ((mode == 'drop' || mode == 'drop_clean') && sawContent) {
            record['controlled_cutoff_ms'] = clock.elapsedMilliseconds;
            break;
          }
        }
        record['bytes'] = bytes;
        record['late_upstream_bytes_after_cancel'] = lateBytes;
        record['finished_ms'] = clock.elapsedMilliseconds;
      } catch (_) {
        record['transport_closed'] = true;
        record['finished_ms'] = clock.elapsedMilliseconds;
      } finally {
        await response.close().catchError((Object _) {});
        active--;
        if (!finished.isCompleted) finished.complete();
      }
    });
  }

  Future<void> waitForIdle() async {
    for (var i = 0; active > 0 && i < 600; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(active, 0);
  }

  Future<void> close() async {
    if (!release.isCompleted) release.complete();
    upstream.close(force: true);
    await server.close(force: true);
  }
}
