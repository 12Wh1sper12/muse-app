// A2（停止按钮）取消管道测试：
// - LLM 层：streamWithResult 流中取消 → 返回部分内容 + finishReason='cancel'
//   + stopReason=StopReason.cancel（glm53 T1-7 三段取值统一）
//   （MockProvider 走基类实现；OpenAICompat/Anthropic 走各自的 SSE 事件循环）
// - 编排层：handleUser 中途停止 → 部分输出落库、无 error、触发 onDone；
//   预取消 → 跳过所有发言人
// - glm53 T2-12：连接期超时（send 加 timeout）+ 真取消（cancel 挂接底层
//   http.Client.close()，连接挂起也能立即中断）
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:muse_app/core/chat/generation_handler.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/llm/llm.dart';
import 'package:muse_app/core/llm/providers.dart';
import 'test_ids.dart';

http.Client _sseClient(List<String> events) => MockClient.streaming(
      (req, bodyStream) async => http.StreamedResponse(
        Stream<List<int>>.fromIterable(
            events.map((e) => utf8.encode('data: $e\n\n'))),
        200,
      ),
    );

void main() {
  group('LLM 层取消（streamWithResult）', () {
    test('MockProvider 流中取消：返回部分内容 + finishReason=cancel', () async {
      final m = MockProvider(id: 'mock', label: 'Mock', model: 'test');
      final token = CancelToken();
      var seen = 0;
      final r = await m.streamWithResult(
        [
          {'role': 'user', 'content': 'hi'}
        ],
        onToken: (_) {
          // 第 3 个 token 后触发停止按钮
          if (++seen == 3) token.cancel();
        },
        cancelToken: token,
      );
      expect(r.finishReason, 'cancel');
      expect(r.stopReason, StopReason.cancel); // glm53 T1-7：三处取消路径统一
      expect(r.content, isNotEmpty);
      // Mock 全文远长于 3 字符，取消后内容必须是截断的
      expect(r.content.length, lessThan(50));
      expect(r.content.length, greaterThanOrEqualTo(3));
    });

    test('未取消时行为不变（回归）', () async {
      final m = MockProvider(id: 'mock', label: 'Mock', model: 'test');
      final r = await m.streamWithResult(
        [
          {'role': 'user', 'content': 'hi'}
        ],
        cancelToken: CancelToken(),
      );
      expect(r.finishReason, 'stop');
      expect(r.content, contains('[mock:test]'));
    });

    test('OpenAICompat SSE 流中取消：返回已流出部分', () async {
      final client = _sseClient([
        '{"choices":[{"delta":{"content":"A"}}]}',
        '{"choices":[{"delta":{"content":"B"}}]}',
        '{"choices":[{"delta":{"content":"C"}}]}',
        '{"choices":[{"delta":{"content":"D"}}]}',
      ]);
      final p = OpenAICompatProvider(
          id: 'o', label: 'O', model: 'm', apiKey: 'k', httpClient: client);
      final token = CancelToken();
      final r = await p.streamWithResult(
        [
          {'role': 'user', 'content': 'hi'}
        ],
        onToken: (_) => token.cancel(), // 第 1 个 delta 后立即停止
        cancelToken: token,
      );
      expect(r.finishReason, 'cancel');
      expect(r.stopReason, StopReason.cancel);
      expect(r.content, 'A'); // B/C/D 未消费
    });

    test('Anthropic SSE 流中取消：返回已流出部分', () async {
      final client = _sseClient([
        '{"type":"content_block_delta","delta":{"text":"X"}}',
        '{"type":"content_block_delta","delta":{"text":"Y"}}',
        '{"type":"content_block_delta","delta":{"text":"Z"}}',
      ]);
      final p = AnthropicProvider(
          id: 'a', label: 'A', model: 'c', apiKey: 'k', httpClient: client);
      final token = CancelToken();
      final r = await p.streamWithResult(
        [
          {'role': 'user', 'content': 'hi'}
        ],
        onToken: (_) => token.cancel(),
        cancelToken: token,
      );
      expect(r.finishReason, 'cancel');
      expect(r.stopReason, StopReason.cancel);
      expect(r.content, 'X');
    });
  });

  group('T2-12 连接期超时 + 真取消', () {
    test('CancelToken listener：cancel 触发、removeListener 后不触发、已取消立即触发',
        () {
      final token = CancelToken();
      var fired = 0;
      void listener() => fired++;
      token.addListener(listener);
      token.cancel();
      expect(fired, 1);
      token.cancel(); // 幂等，不重复触发
      expect(fired, 1);

      final token2 = CancelToken();
      var fired2 = 0;
      void listener2() => fired2++;
      token2.addListener(listener2);
      token2.removeListener(listener2);
      token2.cancel();
      expect(fired2, 0);

      final token3 = CancelToken()..cancel();
      var fired3 = 0;
      token3.addListener(() => fired3++);
      expect(fired3, 1); // 已取消时注册立即触发
    });

    test('连接期超时：send 超过 connectTimeout 抛 LLMHttpException', () async {
      final client = MockClient((_) async {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        return http.Response('data: {"choices":[]}\n\n', 200);
      });
      final p = OpenAICompatProvider(
          id: 'o',
          label: 'O',
          model: 'm',
          apiKey: 'k',
          httpClient: client,
          connectTimeout: const Duration(milliseconds: 50));
      await expectLater(
        p.streamWithResult([
          {'role': 'user', 'content': 'hi'}
        ]),
        throwsA(isA<LLMHttpException>()
            .having((e) => e.message, 'message', contains('连接超时'))),
      );
    });

    test('真取消（OpenAICompat 自有 client）：连接挂起时 cancel 立即中断', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final sub = server.listen((_) {}); // 永不响应
      try {
        // 不注入 client → 自有 client，cancel 走 listener 真断连
        final p = OpenAICompatProvider(
            id: 'o',
            label: 'O',
            model: 'm',
            apiKey: 'k',
            baseUrl: 'http://127.0.0.1:${server.port}');
        final token = CancelToken();
        final future = p.streamWithResult(
          [
            {'role': 'user', 'content': 'hi'}
          ],
          cancelToken: token,
        );
        await Future<void>.delayed(const Duration(milliseconds: 200));
        token.cancel();
        // 若没真断开，send 会挂到 connectTimeout（默认 30s）→ 5s 超时失败
        final r = await future.timeout(const Duration(seconds: 5));
        expect(r.finishReason, 'cancel');
        expect(r.content, isEmpty);
      } finally {
        await sub.cancel();
        await server.close(force: true);
      }
    });

    test('真取消（Anthropic 自有 client）：连接挂起时 cancel 立即中断', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final sub = server.listen((_) {}); // 永不响应
      try {
        final p = AnthropicProvider(
            id: 'a',
            label: 'A',
            model: 'c',
            apiKey: 'k',
            baseUrl: 'http://127.0.0.1:${server.port}');
        final token = CancelToken();
        final future = p.streamWithResult(
          [
            {'role': 'user', 'content': 'hi'}
          ],
          cancelToken: token,
        );
        await Future<void>.delayed(const Duration(milliseconds: 200));
        token.cancel();
        final r = await future.timeout(const Duration(seconds: 5));
        expect(r.finishReason, 'cancel');
        expect(r.content, isEmpty);
      } finally {
        await sub.cancel();
        await server.close(force: true);
      }
    });
  });

  group('handleUser 取消（编排层）', () {
    late AppDatabase db;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
    });

    tearDown(() async {
      await db.close();
    });

    Future<String> createSession() async {
      final id = testId('s');
      await db.into(db.conversations).insert(ConversationsCompanion.insert(
            id: id,
            memberIds: const Value('["c1"]'),
            speakerStrategy: const Value('manual'),
            worldbook: const Value('[]'),
            worldbookIds: const Value('[]'),
          ));
      return id;
    }

    test('中途停止：部分输出落库、无 error、触发 done', () async {
      final sid = await createSession();
      final events = <String>[];
      final token = CancelToken();
      final results = await handleUser(
        db,
        sessionId: sid,
        content: '你好',
        cards: {
          'c1': {'name': '艾拉'}
        },
        events: _CancelOnFirstToken(events, token),
        defaultProvider: 'mock',
        cancelToken: token,
      );

      expect(results, hasLength(1));
      // 部分输出已落库（取消保留已生成内容）
      final msgs = await (db.select(db.messages)
            ..where((t) =>
                t.sessionId.equals(sid) & t.role.equals('assistant')))
          .get();
      expect(msgs, hasLength(1));
      expect(msgs.first.content, isNotEmpty);
      expect(msgs.first.content.length, lessThan(20)); // 截断而非全文
      // 取消不是错误：正常收尾事件
      expect(events, containsAll(['speaker_start', 'token', 'speaker_end']));
      expect(events, contains('done'));
      expect(events, isNot(contains('error')));
    });

    test('预取消：跳过所有发言人，无 assistant 落库', () async {
      final sid = await createSession();
      final events = <String>[];
      final token = CancelToken()..cancel();
      final results = await handleUser(
        db,
        sessionId: sid,
        content: '你好',
        cards: {
          'c1': {'name': '艾拉'}
        },
        events: _RecordingEvents(events),
        defaultProvider: 'mock',
        cancelToken: token,
      );

      expect(results, isEmpty);
      final msgs = await (db.select(db.messages)
            ..where((t) =>
                t.sessionId.equals(sid) & t.role.equals('assistant')))
          .get();
      expect(msgs, isEmpty);
      expect(events, contains('done'));
      expect(events, isNot(contains('token')));
    });
  });
}

/// 首个 token 即取消的事件录制（模拟用户在流出瞬间点停止）。
class _CancelOnFirstToken extends _RecordingEvents {
  final CancelToken token;
  _CancelOnFirstToken(super.log, this.token);

  @override
  void onToken(String characterId, String token_) {
    super.onToken(characterId, token_);
    token.cancel();
  }
}

class _RecordingEvents implements GenerationEvents {
  final List<String> log;
  _RecordingEvents(this.log);

  @override
  void onSpeakerStart(String characterId, String characterName) =>
      log.add('speaker_start');

  @override
  void onToken(String characterId, String token) => log.add('token');

  @override
  void onSpeakerEnd(String characterId, String messageId, String content) =>
      log.add('speaker_end');

  @override
  void onError(String content) => log.add('error');

  @override
  void onDone() => log.add('done');

  @override
  void onChoices(List<Map<String, String>> choices) {}

  @override
  void onContentRuleViolations(List<Map<String, dynamic>> violations) {}

  @override
  void onReview(String characterId, Map<String, dynamic> review) {}

  @override
  void onActorStateUpdate(List<Map<String, dynamic>> updates) {}

  @override
  void onDiceResult(String characterId, String messageId, String content) {}

  @override
  void onMonologue(String characterId, String messageId, String content) {}

  @override
  void onDirectorLedger(String messageId, String content) {}

  @override
  void onRelationshipLedger(String messageId, String content) {}

  @override
  void onSuspicionLedger(String messageId, String content) {}
}
