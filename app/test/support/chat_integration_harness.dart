import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_draft_file_store.dart';
import 'package:muse_app/application/chat_draft_store.dart';
import 'package:muse_app/application/chat_recovery_store.dart';
import 'package:muse_app/application/chat_verified_draft_store.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/core/chat/chat_recovery_identity.dart';
import 'package:muse_app/core/engine.dart';
import 'chat_choice_harness.dart';

/// Integration composition over the existing real-file SQLite + HTTP/SSE harness.
class IntegrationHarness extends ChoiceHarness {
  late ChatDraftFileStore files;
  late ChatRecoveryStore recovery;
  late String lineB, book, second, otherSession;
  final secure = <String, String>{};
  final gates = <Completer<void>>[];
  final workspaces = <ChatWorkspace>[];
  bool persistDrafts = true;
  Future<void> integrate() async {
    await init(group: true);
    w.dispose();
    files = ChatDraftFileStore('${dir.path}/chat_m26d_drafts');
    recovery = ChatRecoveryStore('${dir.path}/chat_m26d_recovery');
    secure.addAll({
      'base_url_m26cwire': 'http://127.0.0.1:${server.port}/v1',
      'default_model': 'm26cwire:actor',
      'api_key_m26cwire': 'M26D_SYNTHETIC_ONLY',
      'model_entries': jsonEncode([
        {'id': 'm26cwire:actor', 'provider': 'm26cwire', 'model': 'actor'},
        {
          'id': 'm26cwire:alternate',
          'provider': 'm26cwire',
          'model': 'alternate'
        }
      ]),
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ChoiceHarness.channel, (call) async {
      final args = call.arguments as Map;
      final key = args['key'] as String;
      if (call.method == 'read') return secure[key];
      if (call.method == 'write') secure[key] = args['value'] as String;
      if (call.method == 'delete') secure.remove(key);
      return null;
    });
    lineB = await api.createStoryLineInSession(sid, 'M26D B');
    book = await api.saveWorldbook(name: 'M26D world', entries: [
      {
        'content': 'M26D public world',
        'key': ['M26D'],
        'constant': true
      }
    ]);
    second = (await api.createCard({
      'name': 'M26D second',
      'default_model_id': 'm26cwire:actor'
    }))['id'] as String;
    otherSession =
        (await api.createSession(mode: 'single', memberIds: [second])).id;
    await openIntegrated();
  }

  Future<ChatWorkspace> openIntegrated(
      {String? session, ChatDraftStore? draftOverride}) async {
    final target = session ?? sid;
    final members = await api.getSessionMembers(target);
    gateway = ChoiceGateway(ApiChatGateway(api));
    final next = await ChatWorkspace.open(api, target, members,
        gateway: gateway,
        versionHistory: MessageVersionHistory(Engine.instance.db),
        draftStore: draftOverride ??
            (!persistDrafts
                ? null
                : ChatVerifiedDraftStore(
                    files, recovery, ChatRecoveryIdentity(Engine.instance.db),
                    directoryPath: files.rootDir)),
        recoveryStore: recovery);
    workspaces.add(next);
    if (target == sid) w = next;
    return next;
  }

  Future<ChatDraftRecord?> draft(String line) async =>
      (await files.load(FormalDraftScope(sessionId: sid, storyLineId: line)))
          .record;
  @override
  Future<void> close() async {
    for (final gate in gates) {
      if (!gate.isCompleted) gate.complete();
    }
    for (final workspace in workspaces) {
      workspace.dispose();
      await workspace.store?.flush();
    }
    await files.flush();
    await super.close();
  }
}
