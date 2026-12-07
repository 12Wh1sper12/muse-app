import 'dart:async';
import 'dart:io';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/models.dart';
import 'support/session_isolation_fixture.dart';

class _Port extends ApiChatGateway {
  _Port(super.api);
  bool failBefore = false, failAfter = false;
  int edits = 0, requests = 0;
  Completer<void>? entered, release;
  @override
  Future<void> edit(String sid, String line, String mid, String content) async {
    edits++;
    if (entered != null) {
      entered!.complete();
      await release!.future;
    }
    if (failBefore) throw StateError('before update');
    await super.edit(sid, line, mid, content);
    if (failAfter) throw StateError('lost receipt');
  }

  @override
  Future<ChatTurnResult> generate(ChatTurnRequest request,
      ChatCancellation cancel, void Function(ChatEvent) onEvent) async {
    requests++;
    return const ChatTurnResult(outcome: ChatTurnOutcome.unknown);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const secure = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late Directory dir;
  late ApiClient api;
  late String id, card;
  late _Port port;
  late ChatController c;
  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secure, (_) async => null);
    dir = await Directory.systemTemp.createTemp('m24-ops-');
    await Engine.initForTesting(filePath: '${dir.path}/persistent.db');
    api = legacyChatApi(Engine.instance.db);
    card = (await api
            .createCard({'name': '角色', 'default_model_id': 'mock:m24'}))['id']
        as String;
    id = (await api.startGameChat(
            operationId: 'tail',
            cardId: card,
            opening: GameChatOpening.firstMes('开场'),
            initialUserMessage: '**原文**\n第二行\n\n尾段'))
        .sessionId;
    port = _Port(api);
    c = ChatController(
        gateway: port,
        sessionId: id,
        memberIds: [card],
        versionHistory: MessageVersionHistory(Engine.instance.db));
    await c.initialize();
  });
  tearDown(() async {
    c.dispose();
    await Engine.instance.db.close();
    Engine.reset();
    await dir.delete(recursive: true);
  });
  Future<ChatMessageEdit> target() async {
    expect(c.beginMessageInspection(), isTrue);
    return c.prepareMessageEdit(c.state.messages.last, 'main');
  }

  Future<void> append(String row, String role, {String? variant}) async {
    final db = Engine.instance.db;
    await db.into(db.messages).insert(MessagesCompanion.insert(
        id: row,
        sessionId: id,
        role: role,
        content: Value(row),
        characterId: Value(role == 'assistant' ? card : null),
        variant: Value(variant)));
  }

  Future<String> actual() async =>
      (await api.getMessages(id)).where((m) => m.isUser).first.content;

  test(
      'inspection reads fresh raw Markdown and newlines; cancellation writes nothing',
      () async {
    final old = c.state.messages.last;
    await api.editMessage(id, old.messageId!, '新的 **原文**\n\n换行');
    expect(c.beginMessageInspection(), isTrue);
    final fresh = await c.inspectMessage(old, 'main');
    expect(fresh.content, '新的 **原文**\n\n换行');
    await c.endMessageInspection();
    expect(port.edits, 0);
    expect(port.requests, 0);
  });
  test(
      'same inspection lock saves tail user, reads back and preserves composer and creation identity',
      () async {
    c.updateDraft('较新草稿🙂');
    final before = (await Engine.instance.db
            .select(Engine.instance.db.conversations)
            .get())
        .single
        .creationRecord;
    final edit = await target();
    expect(
        await c
            .saveMessageEdit(edit, '改写 **原文**\n\n末行')
            .timeout(const Duration(seconds: 3)),
        ChatMessageEditResult.saved);
    expect(await actual(), '改写 **原文**\n\n末行');
    expect(c.state.messages.last.content, await actual());
    expect(c.state.draft, '较新草稿🙂');
    expect(port.requests, 0);
    expect(
        (await Engine.instance.db
                .select(Engine.instance.db.conversations)
                .get())
            .single
            .creationRecord,
        before);
    expect(c.state.interaction, isTrue);
    await c.endMessageInspection();
    expect(c.state.canSend, isTrue);
  });
  for (final after in [false, true]) {
    test(
        'edit failure afterUpdate=$after rolls back and explicit retry rechecks same original',
        () async {
      port.failBefore = !after;
      port.failAfter = after;
      final edit = await target();
      final original = await actual();
      expect(
          await c.saveMessageEdit(edit, '失败缓冲'), ChatMessageEditResult.failed);
      expect(await actual(), original);
      port.failAfter = false;
      port.failBefore = false;
      expect(
          await c.saveMessageEdit(edit, '失败缓冲'), ChatMessageEditResult.saved);
      expect(await actual(), '失败缓冲');
      expect(port.edits, 2);
      expect(port.requests, 0);
      await c.endMessageInspection();
    });
  }
  test('AI, historical public user and later side-effect rows cannot be edited',
      () async {
    final user = c.state.messages.last;
    await append('ai', 'assistant');
    await c.refresh();
    expect(c.beginMessageInspection(), isTrue);
    expect(c.canEditMessage(await c.inspectMessage(user, 'main')), isFalse);
    expect(
        c.canEditMessage(await c.inspectMessage(c.state.messages.last, 'main')),
        isFalse);
    await c.endMessageInspection();
    await append('new-user', 'user');
    await append('ledger', 'assistant', variant: 'director_ledger');
    await c.refresh();
    expect(c.beginMessageInspection(), isTrue);
    expect(c.canEditMessage(c.state.messages[c.state.messages.length - 2]),
        isFalse);
    await c.endMessageInspection();
    expect(port.edits, 0);
  });
  for (final change in ['content', 'tail', 'line', 'database']) {
    test('concurrent $change change rejects stale edit without overwrite',
        () async {
      final edit = await target();
      if (change == 'content') {
        await api.editMessage(id, edit.messageId, '外部的新正文');
      }
      if (change == 'tail') await append('later', 'assistant');
      if (change == 'line') {
        final line = await api.createStoryLineInSession(id, '其他线');
        await api.switchStoryLineInSession(id, line);
      }
      if (change == 'database') {
        await Engine.instance.db.customStatement(
            'UPDATE conversations SET created_at=created_at+100 WHERE id=?',
            [id]);
      }
      expect(
          await c.saveMessageEdit(edit, '不得写入'), ChatMessageEditResult.stale);
      expect(port.edits, 0);
      expect(
          await actual(), change == 'content' ? '外部的新正文' : '**原文**\n第二行\n\n尾段');
      await c.endMessageInspection();
    });
  }
  test(
      'restart pending permits raw inspection but prevents edit rewrite continue and send',
      () async {
    c.requireRestartConfirmation();
    expect(c.beginMessageInspection(), isTrue);
    final fresh = await c.inspectMessage(c.state.messages.last, 'main');
    expect(c.canEditMessage(fresh), isFalse);
    await expectLater(c.prepareMessageEdit(fresh, 'main'), throwsStateError);
    await c.endMessageInspection();
    c.updateDraft('未确认');
    await c.send();
    await c.continueConversation();
    await c.regenerate(c.state.messages.first);
    await c.switchVersion(c.state.messages.first, 1);
    expect(port.requests, 0);
    expect(port.edits, 0);
    expect(c.state.awaitingConfirmation, isTrue);
  });
  test('in-process unknown result has the same read-only inspection guard',
      () async {
    c.updateDraft('未知发送');
    await c.send();
    expect(port.requests, 1);
    expect(c.state.awaitingConfirmation, isTrue);
    expect(c.beginMessageInspection(), isTrue);
    final fresh = await c.inspectMessage(c.state.messages.last, 'main');
    expect(c.canEditMessage(fresh), isFalse);
    await c.endMessageInspection();
    await c.continueConversation();
    expect(port.requests, 1);
  });
  test('double save and disposed late callback cannot target another workspace',
      () async {
    final edit = await target();
    port.entered = Completer<void>();
    port.release = Completer<void>();
    final saving = c.saveMessageEdit(edit, '旧窗口保存');
    await port.entered!.future;
    expect(await c.saveMessageEdit(edit, '第二次'), ChatMessageEditResult.stale);
    c.dispose();
    port.release!.complete();
    expect(await saving, ChatMessageEditResult.stale);
    expect(await actual(), '**原文**\n第二行\n\n尾段');
  });
  test('backgrounded editor cannot commit or retry a captured old buffer',
      () async {
    final edit = await target();
    c.suspend();
    expect(await c.saveMessageEdit(edit, '不保存'), ChatMessageEditResult.stale);
    expect(port.edits, 0);
    await c.endMessageInspection();
  });
}
