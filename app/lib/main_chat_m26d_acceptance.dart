// Dedicated synthetic M2-6D acceptance. Production main never imports this file.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'api.dart';
import 'models.dart';
import 'application/chat_author_notes.dart';
import 'application/chat_configuration.dart';
import 'application/provider_settings.dart';
import 'application/chat_draft_file_store.dart';
import 'application/chat_reading_preferences.dart';
import 'application/chat_recovery_store.dart';
import 'application/chat_session.dart';
import 'application/chat_verified_draft_store.dart';
import 'core/chat/chat_recovery_identity.dart';
import 'core/db/app_database.dart' show ConversationsCompanion;
import 'core/engine.dart';
import 'core/services/key_store.dart';
import 'ui/chat/chat_page.dart';
import 'ui/chat/muse_chat_app.dart';

late File _fault, _audit;
Future<void> _auditTail = Future.value();
Future<Map<String, dynamic>> _flags() async => await _fault.exists()
    ? jsonDecode(await _fault.readAsString()) as Map<String, dynamic>
    : {};
String _hash(String value) => sha256.convert(utf8.encode(value)).toString();
Future<void> _log(Map<String, dynamic> data) {
  _auditTail = _auditTail.then((_) => _audit.writeAsString(
      '${jsonEncode({
            'at': DateTime.now().toUtc().toIso8601String(),
            ...data
          })}\n',
      mode: FileMode.append,
      flush: true));
  return _auditTail;
}

class _Notes extends ChatAuthorNotesAccess {
  int writes = 0;
  _Notes(super.api);
  @override
  Future<String> read(String sid) async {
    if ((await _flags())['notesReadUnavailable'] == true) {
      throw const FileSystemException('synthetic notes read unavailable');
    }
    return super.read(sid);
  }

  @override
  Future<List<String>> write(String sid, String text) async {
    writes++;
    await _log({
      'event': 'notes-write-attempt',
      'session': sid,
      'text_sha256': _hash(text),
      'attempt': writes
    });
    if ((await _flags())['notesFailBefore'] == true) {
      throw const FileSystemException('synthetic notes write unavailable');
    }
    final warnings = await super.write(sid, text);
    await _log({
      'event': 'notes-api-returned',
      'session': sid,
      'warning_count': warnings.length
    });
    return warnings;
  }

  @override
  Future<void> committed() async {
    await _log({'event': 'notes-committed'});
    if ((await _flags())['notesReceiptLost'] == true) {
      throw const FileSystemException('synthetic notes receipt unavailable');
    }
  }
}

class _Providers extends ProviderSettingsService {
  @override
  Future<List<Map<String, dynamic>>> models() async => [
        for (final name in ['actor', 'alternate'])
          {'id': 'm26ddevice:$name', 'provider': 'm26ddevice', 'model': name}
      ];
}

class _Config extends ChatConfigurationAccess {
  _Config(super.api);
  Future<void> before(ConfigurationField f) async {
    await _log({'event': 'configuration-write-attempt', 'field': f.name});
    while ((await _flags())['holdConfig'] == true) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    if ((await _flags())['configFailField'] == f.name) {
      throw StateError('M26D config before write');
    }
  }

  @override
  Future<void> writeModel(String sid, String value) async {
    await before(ConfigurationField.model);
    await super.writeModel(sid, value);
  }

  @override
  Future<void> writeParams(String sid, ChatParams value) async {
    await before(ConfigurationField.params);
    await super.writeParams(sid, value);
  }

  @override
  Future<void> writeWorldbooks(String sid, List<String> value) async {
    await before(ConfigurationField.worldbooks);
    await super.writeWorldbooks(sid, value);
  }

  @override
  Future<void> committed(ConfigurationField f) async {
    await _log({'event': 'configuration-committed', 'field': f.name});
    if ((await _flags())['configLostField'] == f.name) {
      throw StateError('M26D config receipt missing');
    }
  }
}

class _Gateway extends ChatGateway {
  final ApiChatGateway real;
  _Gateway(this.real);
  ChatTurnResult? saved;
  String consumedToken = '';
  int turns = 0;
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
    turns++;
    await _log({
      'event': 'turn',
      'session': r.sessionId,
      'line': r.storyLineId,
      'turn': turns,
      'choice': r.content.startsWith('【选择：'),
      'content_sha256': _hash(r.content),
      'skip_user_save': r.skipUserSave
    });
    final result = await real.generate(r, c, (event) {
      if (event is ChoicesEvent) {
        _log({'event': 'choices-event', 'choices': event.choices});
      }
      if (event is SpeakerEnd) {
        _log({
          'event': 'speaker-end',
          'message': event.messageId,
          'content_sha256': _hash(event.content)
        });
      }
      emit(event);
    });
    await _log({
      'event': 'turn-result',
      'outcome': result.outcome.name,
      'user_saved': result.userSaved
    });
    final token = (await _flags())['choiceUnknownToken']?.toString() ?? '';
    if (r.content.startsWith('【选择：') &&
        token.isNotEmpty &&
        token != consumedToken &&
        result.outcome == ChatTurnOutcome.committed) {
      consumedToken = token;
      saved = result;
      await _log({'event': 'receipt-unknown'});
      return ChatTurnResult(
          outcome: ChatTurnOutcome.unknown,
          runId: result.runId,
          userSaved: result.userSaved,
          error: 'M26D synthetic receipt unknown');
    }
    return result;
  }

  @override
  Future<ChatTurnResult> reconcile(
      ChatTurnRequest r, ChatTurnResult previous) async {
    await _log({'event': 'recheck-only'});
    if (saved != null) {
      return (await _flags())['resolveChoiceReceipt'] == true
          ? saved!
          : previous;
    }
    return real.reconcile(r, previous);
  }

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

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final dir = await getApplicationDocumentsDirectory();
  _fault = File(p.join(dir.path, 'chat_m26d_fault.json'));
  _audit = File(p.join(dir.path, 'chat_m26d_audit.jsonl'));
  final engine = await Engine.initForTesting(
      filePath: p.join(dir.path, 'chat_m26d_acceptance.db'));
  final api = ApiClient.forDatabase(engine.db);
  Future<String> globalHash() async => _hash(jsonEncode([
        await KeyStore.readPref('chat_style'),
        await KeyStore.readPref('chat_reading'),
        await KeyStore.readDefaultModel(),
        await KeyStore.readModelEntries()
      ]));
  final originalGlobal = await globalHash();
  final flags = await _flags();
  final applied = File(p.join(dir.path, 'chat_m26d_applied_controls.json'));
  final controls = await applied.exists()
      ? jsonDecode(await applied.readAsString()) as Map
      : <String, dynamic>{};
  for (final key in ['corruptReadingToken', 'clipboardToken']) {
    final token = flags[key]?.toString() ?? '';
    if (token.isNotEmpty && controls[key] != token) {
      if (key == 'corruptReadingToken') {
        await KeyStore.writePref('chat_m26d_reading', '{M26D invalid JSON');
      } else {
        await Clipboard.setData(
            const ClipboardData(text: 'M26D 合成粘贴\n光标与选区验收'));
      }
      controls[key] = token;
      await _log({
        'event': 'explicit-fixture-control',
        'control': key,
        'token': token
      });
    }
  }
  await applied.writeAsString(jsonEncode(controls), flush: true);
  var requests = 0;
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
    final messages = (body['messages'] as List).whereType<Map>();
    final input = messages
            .where((m) => m['role'] == 'user')
            .lastOrNull?['content']
            ?.toString() ??
        '';
    final choice = RegExp(r'【选择：([^】]*)】').firstMatch(input)?.group(1);
    requests++;
    final number = requests;
    final f = await _flags();
    await _log({
      'event': 'http',
      'request': number,
      'input_sha256': _hash(input),
      'choice': choice,
      'model': body['model'],
      'public_input': input,
      'temperature': body['temperature'],
      'max_tokens': body['max_tokens'],
      'failed': f['failHttp'] == true
    });
    await Future<void>.delayed(
        Duration(milliseconds: (f['delayMs'] as num?)?.toInt() ?? 1400));
    try {
      if (f['failHttp'] == true) {
        request.response.statusCode = 400;
        request.response.headers.contentType =
            ContentType('application', 'json', charset: 'utf-8');
        request.response.write(jsonEncode({
          'error': {'message': 'M26D injected provider failure'}
        }));
      } else {
        request.response.headers.contentType =
            ContentType('text', 'event-stream', charset: 'utf-8');
        final reply =
            '*M26D 第 $number 次受控本地回复。*<choices><choice id="door" hint="走近灯光，查看门后的房间">推开门，沿着灯光进入房间</choice><choice id="wait" hint="留出片刻思考">留在窗边，等待同行者回应</choice></choices>';
        await _log({'event': 'sse-response', 'request': number, 'text': reply});
        request.response.write('data: ${jsonEncode({
              'choices': [
                {
                  'delta': {'content': reply}
                }
              ]
            })}\n\n');
        request.response.write(
            'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n');
      }
      await request.response.close();
    } catch (_) {
      await _log({'event': 'transport-closed', 'request': number});
    }
  });
  await KeyStore.writeBaseUrl(
      'm26ddevice', 'http://127.0.0.1:${server.port}/v1');
  await KeyStore.write('m26ddevice', 'M26D_SYNTHETIC_LOCAL_ONLY');
  if ((await engine.db.select(engine.db.conversations).get()).isEmpty) {
    final novel = await api.createNovel(name: 'M26D 独立验收作品', data: {});
    final card = (await api.createCard({
      'name': '守灯人 · M26D',
      'description': '只用于本阶段独立验收',
      'private': 'M26D_SYNTHETIC_SECRET_幕后伏笔只供作者使用',
      'default_model_id': 'm26ddevice:actor'
    }))['id'] as String;
    final second = (await api.createCard({
      'name': '引路人 · M26D',
      'description': 'M26D 第二角色仅用于集成验收',
      'default_model_id': 'm26ddevice:actor'
    }))['id'] as String;
    final sid = (await api.createSession(
            mode: 'group',
            memberIds: [card, second],
            novelId: novel,
            name: 'M26D · 双角色集成'))
        .id;
    final other = (await api.createSession(
            mode: 'single', memberIds: [card], name: 'M26D · 单角色对照'))
        .id;
    for (final id in [sid, other]) {
      await (engine.db.update(engine.db.conversations)
            ..where((t) => t.id.equals(id)))
          .write(ConversationsCompanion(
              gameEngineConfig: Value(jsonEncode({
        'config_overrides': {
          'choices_enabled': true,
          'director': {'enabled': false}
        },
        'runtime': {
          'director': {
            'author_notes': 'M26D 原始作者笔记。\n请保持从容节奏。',
            'world_state': '窗边与灯光',
            'event_status': {'fixture': 'done'},
            'future_director': {
              'retained': [null, true, 7]
            }
          },
          'future_runtime': {'keep': true}
        }
      }))));
    }
    await api.createStoryLineInSession(sid, 'M26D 备用线');
    final global = await api.saveWorldbook(name: 'M26D 全局灯塔规则', entries: [
      {'uid': 1, 'content': 'M26D 灯塔守望规则', 'constant': true}
    ]);
    final own =
        await api.saveWorldbook(name: 'M26D 本作品庭院', novelId: novel, entries: [
      {'uid': 2, 'content': 'M26D 庭院仅属本作品', 'constant': true}
    ]);
    for (final id in [sid, other]) {
      // Historical synthetic fixture, including the invalid novel/global case.
      // This raw seeding path is not imported by the production entry point.
      await api.updateSessionWorldbookIds(id, [global]);
      await (engine.db.update(engine.db.conversations)
            ..where((t) => t.id.equals(id)))
          .write(const ConversationsCompanion(
              worldbookState: Value('{"m26d_sentinel":{"keep":[null,true,7]}}'),
              params: Value(
                  '{"temperature":0.4,"future_m26d":{"nested":[null,true,7]}}')));
    }
    await _log({
      'event': 'seed',
      'session': sid,
      'other_session': other,
      'novel': novel,
      'card': card,
      'second_card': second,
      'global_book': global,
      'own_book': own
    });
  }
  final notes = _Notes(api);
  final gateway = _Gateway(ApiChatGateway(api));
  final reading = ChatReadingPreferences(
      key: 'chat_m26d_reading',
      write: (raw) async {
        await _log({'event': 'reading-write-attempt', 'raw': raw});
        final f = await _flags();
        if (f['readingFailBefore'] == true) {
          throw const FileSystemException('M26D reading write failed');
        }
        await KeyStore.writePref('chat_m26d_reading', raw);
        await _log({
          'event': 'reading-write-returned',
          'raw': await KeyStore.readPref('chat_m26d_reading')
        });
        if (f['readingThrowAfter'] == true) {
          throw const FileSystemException('M26D reading receipt unavailable');
        }
      });
  Future<void> projection = Future.value();
  Future<void> project() => projection = projection.then((_) async {
        final rows = await engine.db.select(engine.db.conversations).get();
        final messages = await engine.db.select(engine.db.messages).get();
        final currentGlobal = await globalHash();
        final data = {
          'global_fingerprint': currentGlobal,
          'global_unchanged_since_boot': currentGlobal == originalGlobal,
          'reading_key': 'pref_chat_m26d_reading',
          'reading_raw': await KeyStore.readPref('chat_m26d_reading'),
          'reading_confirmed': {
            'factor': reading.value.factor,
            'plain': reading.value.plain
          },
          'requests_this_boot': requests,
          'sessions': [
            for (final r in rows)
              {
                'id': r.id,
                'name': r.name,
                'novel': r.novelId,
                'members': r.memberIds,
                'bindings': r.memberRevisions,
                'engine': r.gameEngineConfig,
                'story_lines': r.storyLines,
                'params': r.params,
                'worldbook_ids': r.worldbookIds,
                'worldbook_state': r.worldbookState
              }
          ],
          'messages': [
            for (final m in messages)
              {
                'id': m.id,
                'session': m.sessionId,
                'line': m.storyLineId,
                'role': m.role,
                'content': m.content,
                'group': m.groupId,
                'variant': m.variant
              }
          ]
        };
        final target = File(p.join(dir.path, 'chat_m26d_projection.json'));
        final temp = File('${target.path}.tmp');
        await temp.writeAsString(jsonEncode(data), flush: true);
        await temp.rename(target.path);
      }).catchError((Object _) {
        _log({'event': 'projection-error'});
      });
  Timer.periodic(const Duration(seconds: 2), (_) => project());
  await project();
  await _log({'event': 'boot', 'global_fingerprint': originalGlobal});
  final recovery = ChatRecoveryStore(p.join(dir.path, 'chat_m26d_recovery'));
  final drafts = p.join(dir.path, 'chat_m26d_drafts');
  runApp(MuseChatApp(
      api: api,
      versionHistory: MessageVersionHistory(engine.db),
      gateway: gateway,
      draftStore: ChatVerifiedDraftStore(
          ChatDraftFileStore(drafts), recovery, ChatRecoveryIdentity(engine.db),
          directoryPath: drafts),
      recoveryStore: recovery,
      chatPageBuilder: (w) => ChatPage(
          workspace: w,
          authorNotesAccess: notes,
          readingPreferences: reading,
          configurationAccess: _Config(api),
          configurationProviders: _Providers()),
      onWorkspaceOpened: (w) async {
        await _log({
          'event': 'opened',
          'session': w.chat!.sessionId,
          'line': w.chat!.state.storyLineId
        });
        var last = '';
        w.chat!.addListener(() {
          final s = w.chat!.state;
          final key =
              '${s.phase}:${s.autoMode}:${s.interaction}:${s.awaitingConfirmation}:${s.choices.length}';
          if (last != key) {
            last = key;
            _log({
              'event': 'state',
              'session': w.chat!.sessionId,
              'line': s.storyLineId,
              'phase': s.phase.name,
              'auto': s.autoMode,
              'interaction': s.interaction,
              'awaiting': s.awaitingConfirmation,
              'choices': s.choices.length
            });
          }
        });
      }));
}
