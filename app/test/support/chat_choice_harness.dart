import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_recovery_store.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/models.dart';
import 'session_isolation_fixture.dart';

class ChoiceGateway extends ChatGateway {
  final ApiChatGateway real;
  ChoiceGateway(this.real);
  bool unknownNext = false, resolve = false;
  ChatTurnResult? saved;
  int calls = 0;
  final callbacks = <void Function(ChatEvent)>[];
  @override
  Future<ChatMetadata> loadMetadata(String s, List<String> ids) =>
      real.loadMetadata(s, ids);
  @override
  Future<StoryLineState> loadStoryLines(String s) => real.loadStoryLines(s);
  @override
  Future<ChatHistory> loadHistory(String s, String l) => real.loadHistory(s, l);
  @override
  Future<ChatTurnResult> generate(ChatTurnRequest r, ChatCancellation c,
      void Function(ChatEvent) emit) async {
    calls++;
    callbacks.add(emit);
    final result = await real.generate(r, c, emit);
    if (unknownNext) {
      unknownNext = false;
      saved = result;
      return ChatTurnResult(
          outcome: ChatTurnOutcome.unknown,
          runId: result.runId,
          userSaved: result.userSaved,
          error: 'synthetic lost receipt');
    }
    return result;
  }

  @override
  Future<ChatTurnResult> reconcile(ChatTurnRequest r, ChatTurnResult p) async =>
      saved != null ? (resolve ? saved! : p) : await real.reconcile(r, p);
  @override
  Future<void> edit(String s, String l, String m, String c) =>
      real.edit(s, l, m, c);
  @override
  Future<void> delete(String s, String l, String m) => real.delete(s, l, m);
  @override
  Future<void> switchVersion(String s, String l, String g, int i) =>
      real.switchVersion(s, l, g, i);
  @override
  Future<Trace?> trace(String s, String l, String m) => real.trace(s, l, m);
}

class ChoiceHarness {
  static const channel =
      MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late Directory dir;
  late ApiClient api;
  late HttpServer server;
  late ChatWorkspace w;
  late ChoiceGateway gateway;
  late String sid, card;
  HttpOverrides? old;
  bool emitChoices = true, failHttp = false;
  Completer<void>? hold, arrived;
  final bodies = <Map<String, dynamic>>[];
  Future<void> init({bool group = false}) async {
    old = HttpOverrides.current;
    HttpOverrides.global = null;
    dir = await Directory.systemTemp.createTemp('m26c-choice-');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      bodies.add(jsonDecode(await utf8.decoder.bind(request).join())
          as Map<String, dynamic>);
      if (hold != null) {
        if (!(arrived?.isCompleted ?? true)) arrived!.complete();
        await hold!.future;
      }
      try {
        if (failHttp) {
          request.response.statusCode = 503;
          request.response.write('synthetic failure');
        } else {
          request.response.headers.contentType =
              ContentType('text', 'event-stream', charset: 'utf-8');
          final text =
              '*M26C 真实回复 ${bodies.length}。*${emitChoices ? '<choices><choice id="door" hint="进入房间">推开门</choice><choice id="wait">留在灯下</choice></choices>' : ''}';
          request.response.write('data: ${jsonEncode({
                'choices': [
                  {
                    'delta': {'content': text}
                  }
                ]
              })}\n\n');
          request.response.write(
              'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n');
        }
        await request.response.close();
      } catch (_) {/* cancellation closes the test transport */}
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      return (call.arguments as Map)['key'] == 'base_url_m26cwire'
          ? 'http://127.0.0.1:${server.port}/v1'
          : null;
    });
    await Engine.initForTesting(filePath: '${dir.path}/choices.db');
    api = legacyChatApi(Engine.instance.db);
    card = (await api.createCard(
            {'name': '选择角色', 'default_model_id': 'm26cwire:actor'}))['id']
        as String;
    sid = (await api
            .createSession(mode: group ? 'group' : 'single', memberIds: [card]))
        .id;
    await api.updateGameEngineConfig(sid, {'choices_enabled': true});
    await open();
  }

  Future<void> open() async {
    gateway = ChoiceGateway(ApiChatGateway(api));
    w = await ChatWorkspace.open(api, sid, [card],
        gateway: gateway,
        versionHistory: MessageVersionHistory(Engine.instance.db),
        recoveryStore: ChatRecoveryStore('${dir.path}/recovery'));
  }

  Future<void> seedChoices() async {
    w.updateDraft('产生真实选项');
    await w.send();
  }

  Future<List<String>> userMessages() async =>
      (await Engine.instance.db.select(Engine.instance.db.messages).get())
          .where((m) => m.role == 'user')
          .map((m) => m.content)
          .toList();
  Future<void> close() async {
    if (hold != null && !hold!.isCompleted) hold!.complete();
    w.dispose();
    await server.close(force: true);
    await Engine.instance.db.close();
    Engine.reset();
    await dir.delete(recursive: true);
    HttpOverrides.global = old;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  }
}
