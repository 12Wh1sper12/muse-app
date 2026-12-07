// Dedicated M2-6B acceptance data. Production main never imports this file.
// Registry/defaults are private fixture files; real global defaults are read
// only as hashes. Only the dedicated test provider URL is written to KeyStore.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'api.dart';
import 'application/chat_configuration.dart';
import 'application/chat_draft_file_store.dart';
import 'application/chat_recovery_store.dart';
import 'application/chat_session.dart';
import 'application/chat_verified_draft_store.dart';
import 'application/provider_settings.dart';
import 'core/chat/chat_recovery_identity.dart';
import 'core/db/app_database.dart' show ConversationsCompanion;
import 'core/engine.dart';
import 'core/services/key_store.dart';
import 'ui/chat/chat_page.dart';
import 'ui/chat/muse_chat_app.dart';

class _FixtureProviders extends ProviderSettingsService {
  final File registry, fault;
  final String url;
  _FixtureProviders(this.registry, this.fault, this.url);
  Future<Map<String, dynamic>> flags() async => await fault.exists()
      ? jsonDecode(await fault.readAsString()) as Map<String, dynamic>
      : {};
  @override
  Future<List<Map<String, dynamic>>> models() async {
    if ((await flags())['emptyModels'] == true) return [];
    return List<Map<String, dynamic>>.from(
        (jsonDecode(await registry.readAsString()) as Map)['models'] as List);
  }

  @override
  Future<({String key, String url, String label})> config(
          String provider) async =>
      provider == 'm26bdevice' && (await flags())['missingProvider'] != true
          ? (key: 'synthetic-fixture-only', url: url, label: '受控本地HTTP')
          : (key: '', url: '', label: '测试未配置');
}

class _FixtureAccess extends ChatConfigurationAccess {
  final File registry, fault;
  final Future<void> Function(Map<String, dynamic>) log;
  _FixtureAccess(super.api, this.registry, this.fault, this.log);
  @override
  Future<String> globalModel() async {
    final flags = await fault.exists()
        ? jsonDecode(await fault.readAsString()) as Map
        : {};
    return flags['missingGlobal'] == true
        ? ''
        : (jsonDecode(await registry.readAsString()) as Map)['default']
            as String;
  }

  @override
  Future<void> committed(ConfigurationField field) async {
    await log({'event': 'config-committed', 'field': field.name});
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final dir = await getApplicationDocumentsDirectory();
  final engine = await Engine.initForTesting(
      filePath: p.join(dir.path, 'chat_m26b_acceptance.db'));
  final api = ApiClient.forDatabase(engine.db);
  final audit = File(p.join(dir.path, 'chat_m26b_audit.jsonl'));
  var tail = Future<void>.value();
  Future<void> log(Map<String, dynamic> event) {
    tail = tail.then((_) => audit.writeAsString(
        '${jsonEncode({
              'at': DateTime.now().toUtc().toIso8601String(),
              ...event
            })}\n',
        mode: FileMode.append,
        flush: true));
    return tail;
  }

  final globalHash = sha256
      .convert(utf8.encode(jsonEncode([
        await KeyStore.readDefaultModel(),
        await KeyStore.readModelEntries()
      ])))
      .toString();
  var requests = 0;
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
    requests++;
    await log({
      'event': 'http',
      'request': requests,
      'model': body['model'],
      'temperature': body['temperature'],
      'max_tokens': body['max_tokens']
    });
    await Future<void>.delayed(const Duration(milliseconds: 1400));
    request.response.headers.contentType =
        ContentType('text', 'event-stream', charset: 'utf-8');
    request.response.write('data: ${jsonEncode({
          'choices': [
            {
              'delta': {'content': '*M26B 第 $requests 次受控本地回复。*'}
            }
          ]
        })}\n\n');
    request.response.write(
        'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n');
    await request.response.close();
  });
  final url = 'http://127.0.0.1:${server.port}/v1';
  await KeyStore.writeBaseUrl('m26bdevice', url);
  final registry = File(p.join(dir.path, 'chat_m26b_registry.json'));
  final fault = File(p.join(dir.path, 'chat_m26b_fault.json'));
  if (!await registry.exists()) {
    await registry.writeAsString(
        jsonEncode({
          'default': 'mock:m26b-global',
          'models': [
            {
              'id': 'm26bdevice:actor',
              'provider': 'm26bdevice',
              'model': 'actor',
              'enabled': true
            },
            {
              'id': 'm26bdevice:alternate',
              'provider': 'm26bdevice',
              'model': 'alternate',
              'enabled': false
            },
            {
              'id': 'm26bunconfigured:missing',
              'provider': 'm26bunconfigured',
              'model': 'missing',
              'enabled': false
            },
            {
              'id': 'mock:m26b-global',
              'provider': 'mock',
              'model': 'm26b-global',
              'enabled': false
            },
            for (var i = 0; i < 12; i++)
              {
                'id': 'mock:m26b-option-$i',
                'provider': 'mock',
                'model': 'm26b-option-$i',
                'enabled': false
              },
          ]
        }),
        flush: true);
  }
  if ((await api.listSessions()).isEmpty) {
    final novel = await api.createNovel(name: 'M26B · 本作品', data: {});
    final other = await api.createNovel(name: 'M26B · 其他作品', data: {});
    final card = (await api.createCard({
      'name': '守页人 · M26B',
      'description': '独立配置验收资料',
      'default_model_id': 'm26bdevice:actor'
    }))['id'] as String;
    final missing = (await api.createCard({
      'name': '缺失配置 · M26B',
      'description': '仅测试失效模型提示',
      'default_model_id': 'gone:card'
    }))['id'] as String;
    final normal = (await api.createSession(
            mode: 'group',
            memberIds: [card],
            novelId: novel,
            name: 'M26B · 正常配置'))
        .id;
    final broken = (await api.createSession(
            mode: 'single',
            memberIds: [missing],
            name: 'M26B · 缺失配置',
            modelOverride: 'gone:override'))
        .id;
    await api.updateChatParams(
        normal,
        ChatParams.fromJson(
            '{"temperature":0.5,"top_p":0.85,"max_tokens":400,"future_m26b":{"nested":[null,true,{"v":3}]}}'));
    await api.updateSessionWorldbook(normal, [
      {
        'comment': '会话内嵌 · 只读',
        'keys': ['灯'],
        'content': '这是会话内嵌资料，挂载操作不得清除它或 sticky 状态。',
        'enabled': true,
        'future': {'retained': true}
      }
    ]);
    final books = <String>[];
    for (var i = 0; i < 12; i++) {
      books.add(await api.saveWorldbook(
          name: 'M26B ${i < 4 ? '全局' : '本作品'}世界书 ${i + 1}',
          novelId: i < 4 ? null : novel,
          description: '配置验收书 · 只在当前会话明确确认后挂载',
          loadMode: i.isEven ? 'auto' : 'resident',
          entries: [
            {'comment': '条目$i', 'content': 'M26B 合成资料 $i'}
          ]));
    }
    await api
        .saveWorldbook(name: 'M26B 其他作品私有书（不得出现）', novelId: other, entries: [
      {'content': 'PRIVATE_FIXTURE'}
    ]);
    // Historical synthetic fixture: deliberately retains the pre-W3 invalid
    // novel/global mount. Production configuration now uses the M2 delta API.
    await api.updateSessionWorldbookIds(normal, [books.first]);
    await (engine.db.update(engine.db.conversations)
          ..where((t) => t.id.equals(normal)))
        .write(const ConversationsCompanion(
            worldbookState: Value('{"sticky":{"fixture":7}}')));
    await log({
      'event': 'seed',
      'normal': normal,
      'missing': broken,
      'novel': novel,
      'books': books
    });
  }
  Future<void> project() async {
    final rows = await engine.db.select(engine.db.conversations).get();
    final currentGlobal = sha256
        .convert(utf8.encode(jsonEncode([
          await KeyStore.readDefaultModel(),
          await KeyStore.readModelEntries()
        ])))
        .toString();
    final data = {
      'global_fingerprint': currentGlobal,
      'global_unchanged_since_boot': globalHash == currentGlobal,
      'http_count': requests,
      'sessions': [
        for (final r in rows)
          {
            'id': r.id,
            'name': r.name,
            'novelId': r.novelId,
            'members': r.memberIds,
            'bindings': r.memberRevisions,
            'worldbookIds': r.worldbookIds,
            'worldbook': r.worldbook,
            'sticky': r.worldbookState,
            'modelOverride': r.modelOverride,
            'params': r.params,
            'storyLines': r.storyLines
          }
      ],
      'message_count': (await engine.db.select(engine.db.messages).get()).length
    };
    await File(p.join(dir.path, 'chat_m26b_projection.json'))
        .writeAsString(jsonEncode(data), flush: true);
  }

  Timer.periodic(const Duration(seconds: 2), (_) => project());
  await project();
  await log({'event': 'boot', 'global_fingerprint': globalHash});
  final draftPath = p.join(dir.path, 'chat_m26b_drafts');
  final recovery = ChatRecoveryStore(p.join(dir.path, 'chat_m26b_recovery'));
  final providers = _FixtureProviders(registry, fault, url);
  runApp(MuseChatApp(
      api: api,
      versionHistory: MessageVersionHistory(engine.db),
      draftStore: ChatVerifiedDraftStore(ChatDraftFileStore(draftPath),
          recovery, ChatRecoveryIdentity(engine.db), directoryPath: draftPath),
      recoveryStore: recovery,
      chatPageBuilder: (w) => ChatPage(
          workspace: w,
          configurationProviders: providers,
          configurationAccess: _FixtureAccess(api, registry, fault, log)),
      onWorkspaceOpened: (w) async {
        await log({
          'event': 'opened',
          'session': w.chat!.sessionId,
          'line': w.chat!.state.storyLineId
        });
        var last = '';
        w.chat!.addListener(() {
          final state = w.chat!.state;
          final key = '${state.phase}:${state.autoMode}:${state.interaction}';
          if (last != key) {
            last = key;
            log({
              'event': 'state',
              'session': w.chat!.sessionId,
              'line': state.storyLineId,
              'phase': state.phase.name,
              'auto': state.autoMode,
              'interaction': state.interaction
            });
          }
        });
      }));
}
