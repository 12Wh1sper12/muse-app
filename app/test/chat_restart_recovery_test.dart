import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_draft_file_store.dart';
import 'package:muse_app/application/chat_draft_store.dart';
import 'package:muse_app/application/chat_recovery_store.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_verified_draft_store.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/application/greeting_start.dart';
import 'package:muse_app/core/chat/chat_recovery_identity.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/models.dart';
import 'support/session_isolation_fixture.dart';

class _HeldGateway extends ApiChatGateway {
  _HeldGateway(super.api, {this.saveUser = false});
  final bool saveUser;
  int requests = 0;
  final entered = Completer<void>();
  final result = Completer<ChatTurnResult>();
  @override
  Future<ChatTurnResult> generate(ChatTurnRequest request,
      ChatCancellation cancellation, void Function(ChatEvent) onEvent) async {
    requests++;
    if (saveUser) {
      final db = Engine.instance.db;
      await db.into(db.messages).insert(MessagesCompanion.insert(
          id: 'injected-user',
          sessionId: request.sessionId,
          role: 'user',
          content: Value(request.content),
          storyLineId: Value(request.storyLineId)));
    }
    entered.complete();
    return result.future;
  }
}

class _UnisolatedDrafts extends ChatDraftFileStore {
  _UnisolatedDrafts(super.directory);
  @override
  Future<ChatDraftLoad> load(ChatDraftScope scope) async =>
      const ChatDraftLoad(corrupted: true);
}

class _FailCorruptEvidence extends ChatRecoveryStore {
  _FailCorruptEvidence(super.path);
  @override
  Future<void> write(String key, Map<String, dynamic> value) async {
    if (key.startsWith('corrupt-draft:')) {
      throw const FileSystemException('injected');
    }
    await super.write(key, value);
  }
}

class _SlowRecovery extends ChatRecoveryStore {
  _SlowRecovery(super.path);
  final entered = Completer<void>(), release = Completer<void>();
  @override
  Future<void> write(String key, Map<String, dynamic> value) async {
    if (key.startsWith('turn:')) {
      entered.complete();
      await release.future;
    }
    await super.write(key, value);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const secure = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late Directory dir;
  late ApiClient api;
  late String card;
  late ChatRecoveryStore recovery;
  late ChatDraftFileStore files;
  late ChatVerifiedDraftStore drafts;
  final workspaces = <ChatWorkspace>[];

  Future<void> connect() async {
    await Engine.initForTesting(filePath: '${dir.path}/persistent.db');
    api = legacyChatApi(Engine.instance.db);
    recovery = ChatRecoveryStore('${dir.path}/recovery');
    files = ChatDraftFileStore('${dir.path}/drafts');
    drafts = ChatVerifiedDraftStore(
        files, recovery, ChatRecoveryIdentity(Engine.instance.db));
  }

  Future<void> restart() async {
    for (final w in workspaces) {
      w.dispose();
    }
    workspaces.clear();
    await drafts.flush();
    Engine.reset();
    await connect(); // closes the previous DB, opens the same SQLite file
  }

  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secure, (_) async => null);
    dir = await Directory.systemTemp.createTemp('muse-m23-');
    await connect();
    card = (await api.createCard({
      'name': '原角色',
      'first_mes': '固定 {{char}}',
      'alternate_greetings': ['备选一', '备选二'],
      'default_model_id': 'mock:m23'
    }))['id'] as String;
  });
  tearDown(() async {
    for (final w in workspaces) {
      w.dispose();
    }
    workspaces.clear();
    await drafts.flush();
    await Engine.instance.db.close();
    Engine.reset();
    await dir.delete(recursive: true);
  });

  Future<ChatWorkspace> prepare(
      {GreetingStartCommand? command, ChatGateway? gateway}) async {
    final w = await ChatWorkspace.prepare(api, card,
        versionHistory: MessageVersionHistory(Engine.instance.db),
        draftStore: drafts,
        recoveryStore: recovery,
        startCommand: command,
        gateway: gateway);
    workspaces.add(w);
    return w;
  }

  Future<ChatWorkspace> open(String id, {ChatGateway? gateway}) async {
    final w = await ChatWorkspace.open(api, id, [card],
        versionHistory: MessageVersionHistory(Engine.instance.db),
        draftStore: drafts,
        recoveryStore: recovery,
        gateway: gateway);
    workspaces.add(w);
    return w;
  }

  Future<String> session({String op = 'existing'}) async =>
      (await api.startGameChat(
              operationId: op,
              cardId: card,
              opening: GameChatOpening.firstMes('开场')))
          .sessionId;

  test(
      'file reopen restores operation, selected expanded opening, draft and cursor without writes',
      () async {
    final first = await prepare();
    final operation = first.preview!.operationId;
    first.selectOpening(2);
    first.updateDraftValue('已确认🙂\n第二行', selectionBase: 2, selectionExtent: 4);
    first.suspend();
    await drafts.flush();
    await restart();
    final next = await prepare();
    expect(next.preview!.operationId, operation);
    expect(next.preview!.index, 2);
    expect(next.preview!.selected.text, '备选二');
    expect(next.draft, '已确认🙂\n第二行');
    expect(next.draftSeed!.selectionBase, 2);
    expect(await api.listGameSessions(), isEmpty);
  });

  for (final committed in [false, true]) {
    test(
        'frozen first-send reopen committed=$committed uses creationRecord without creation or generation',
        () async {
      final first = await prepare(command: (
          {required operationId,
          required cardId,
          required opening,
          required initialUserMessage}) async {
        if (committed) {
          await api.startGameChat(
              operationId: operationId,
              cardId: cardId,
              opening: opening,
              initialUserMessage: initialUserMessage);
        }
        throw StateError('injected lost receipt');
      });
      first.selectOpening(1);
      first.updateDraft('冻结的首句');
      await first.send();
      final operation = first.preview!.operationId;
      await restart();
      final gateway = _HeldGateway(api);
      var creations = 0;
      final next = await prepare(
          gateway: gateway,
          command: (
              {required operationId,
              required cardId,
              required opening,
              required initialUserMessage}) async {
            creations++;
            return api.startGameChat(
                operationId: operationId,
                cardId: cardId,
                opening: opening,
                initialUserMessage: initialUserMessage);
          });
      expect(creations, 0);
      expect(gateway.requests, 0);
      expect(next.isPreview, !committed);
      if (committed) {
        expect(next.chat!.sessionId,
            ChatRecoveryIdentity.creationSessionId(operation));
        expect(next.draft, isEmpty);
      } else {
        expect(next.preview!.frozen, isTrue);
        expect(next.preview!.firstReply, '冻结的首句');
        expect(next.preview!.operationId, operation);
        final pending = next.retry();
        await gateway.entered.future;
        gateway.result
            .complete(const ChatTurnResult(outcome: ChatTurnOutcome.committed));
        await pending;
        expect(creations, 1);
      }
      final rows =
          await Engine.instance.db.select(Engine.instance.db.messages).get();
      expect(rows.where((r) => r.role == 'user'), hasLength(1));
      expect(await api.listGameSessions(), hasLength(1));
    });
  }

  test('creation identity conflict preserves both records and refuses retry',
      () async {
    final w = await prepare(command: (
        {required operationId,
        required cardId,
        required opening,
        required initialUserMessage}) async {
      await api.startGameChat(
          operationId: operationId,
          cardId: cardId,
          opening: GameChatOpening.custom('不同请求'),
          initialUserMessage: initialUserMessage);
      throw StateError('lost');
    });
    w.updateDraft('首句');
    await w.send();
    final file = recovery.fileFor('preview:$card');
    final before = await file.readAsString();
    await restart();
    final next = await prepare();
    expect(next.recoveryBlocked, isTrue);
    await next.retry();
    expect(await file.readAsString(), before);
    expect(await api.listGameSessions(), hasLength(1));
  });

  for (final saved in [false, true]) {
    test(
        'ordinary send reopen saved=$saved stays pending; refresh and acknowledgement never replay',
        () async {
      final id = await session();
      final held = _HeldGateway(api, saveUser: saved);
      final w = await open(id, gateway: held);
      w.updateDraft('提交结果未知');
      final pending = w.send();
      await held.entered.future;
      await restart();
      held.result
          .complete(const ChatTurnResult(outcome: ChatTurnOutcome.unknown));
      await pending;
      final probe = _HeldGateway(api);
      final next = await open(id, gateway: probe);
      expect(next.needsRecoveryConfirmation, isTrue);
      expect(next.chat!.state.awaitingConfirmation, isTrue);
      expect(next.recoveryInput, '提交结果未知');
      await next.chat!.refresh();
      next.updateDraft('新的输入');
      await next.send();
      next.chat!.toggleAutoMode();
      await next.chat!.autoTick();
      expect(next.chat!.state.autoMode, isFalse);
      expect(next.chat!.state.autoTicks, 0);
      expect(probe.requests, 0);
      await next.acknowledgeRecovery();
      expect(next.canSend, isTrue);
      expect(next.draft, '新的输入');
      expect(probe.requests, 0);
      final rows =
          await Engine.instance.db.select(Engine.instance.db.messages).get();
      expect(
          rows.where((r) => r.content == '提交结果未知'), hasLength(saved ? 1 : 0));
      expect(await recovery.read('turn:$id'), isNull);
    });
  }

  test('file reopen uses current line, bound role and selected stopped version',
      () async {
    final id = await session();
    final line = await api.createStoryLineInSession(id, '支线');
    await api.switchStoryLineInSession(id, line);
    final db = Engine.instance.db;
    for (var v = 0; v < 2; v++) {
      await db.into(db.messages).insert(MessagesCompanion.insert(
          id: 'version-$v',
          sessionId: id,
          role: 'assistant',
          characterId: Value(card),
          groupId: const Value('versions'),
          content: Value('版本$v'),
          storyLineId: Value(line),
          version: Value(v),
          isSelected: Value(v == 0),
          provenance: const Value('{"generation_status":"stopped"}')));
    }
    await drafts.save(ChatDraftRecord(
        scope: FormalDraftScope(sessionId: id, storyLineId: line),
        text: '支线草稿',
        editSerial: 5,
        updatedAt: DateTime.now()));
    await drafts.save(ChatDraftRecord(
        scope: FormalDraftScope(sessionId: id, storyLineId: 'main'),
        text: '主线草稿',
        editSerial: 5,
        updatedAt: DateTime.now()));
    await api.updateCard(card, {'name': '卡片新名字'});
    await restart();
    final w = await open(id);
    expect(w.chat!.state.storyLineId, line);
    expect(w.draft, '支线草稿');
    expect(w.chat!.state.names[card], '原角色');
    expect(w.chat!.state.messages.single.content, '版本0');
    expect(w.chat!.state.completions['version-0'], MessageCompletion.stopped);
    expect(w.chat!.state.groups['versions']!.index, 0);
    expect(w.chat!.state.autoMode, isFalse);
  });

  test(
      'orphan session and line drafts remain byte-identical while valid drafts work',
      () async {
    final id = await session();
    final orphanScopes = [
      const FormalDraftScope(sessionId: 'missing', storyLineId: 'main'),
      FormalDraftScope(sessionId: id, storyLineId: 'deleted-line')
    ];
    for (final scope in orphanScopes) {
      await files.save(ChatDraftRecord(
          scope: scope,
          text: '不要删除',
          editSerial: 7,
          updatedAt: DateTime.now()));
    }
    final contents = {
      for (final f
          in Directory('${dir.path}/drafts').listSync().whereType<File>())
        f.path: f.readAsStringSync()
    };
    await restart();
    for (final scope in orphanScopes) {
      await expectLater(drafts.load(scope), throwsStateError);
    }
    final valid = await open(id);
    expect(valid.canSend, isTrue);
    for (final entry in contents.entries) {
      expect(File(entry.key).readAsStringSync(), entry.value);
    }
    await expectLater(drafts.clearAll(), throwsUnsupportedError);
  });

  test('database identity mismatch blocks draft overwrite and disposal clear',
      () async {
    final id = await session();
    final scope = FormalDraftScope(sessionId: id, storyLineId: 'main');
    await drafts.save(ChatDraftRecord(
        scope: scope,
        text: '原数据库草稿',
        editSerial: 8,
        updatedAt: DateTime.now()));
    final file =
        Directory('${dir.path}/drafts').listSync().whereType<File>().single;
    final before = file.readAsStringSync();
    await Engine.instance.db.customStatement(
        'UPDATE conversations SET created_at = created_at + 100 WHERE id = ?',
        [id]);
    await restart();
    final w = await open(id);
    expect(w.recoveryBlocked, isTrue);
    expect(w.canSend, isFalse);
    w.updateDraft('不得覆盖');
    w.dispose();
    await drafts.flush();
    expect(file.readAsStringSync(), before);
  });

  test('unreadable recovery evidence is preserved and cannot be overwritten',
      () async {
    final id = await session();
    final w = await open(id, gateway: _HeldGateway(api));
    final file = recovery.fileFor('turn:$id');
    await file.parent.create(recursive: true);
    await file.writeAsString('{corrupt');
    w.updateDraft('保留输入');
    await w.send();
    expect(w.draft, '保留输入');
    expect(file.readAsStringSync(), '{corrupt');
    await restart();
    final next = await open(id);
    expect(next.recoveryBlocked, isTrue);
    expect(file.readAsStringSync(), '{corrupt');
  });

  test(
      'journal IO failure prevents gateway entry and preserves submitted draft',
      () async {
    final id = await session();
    final gateway = _HeldGateway(api);
    final w = await open(id, gateway: gateway);
    await Directory(recovery.fileFor('turn:$id').path).create(recursive: true);
    w.updateDraft('仍在输入框');
    await w.send();
    expect(gateway.requests, 0);
    expect(w.draft, '仍在输入框');
    expect(w.chat!.state.feedback!.message, contains('未发起请求'));
  });

  for (final fail in [false, true]) {
    test(
        'failed quarantine rename retains exact bytes; backup failure=$fail blocks mutations',
        () async {
      final path = '${dir.path}/drafts';
      final file = File('$path/preview-$card.json');
      await file.parent.create(recursive: true);
      const bytes = [0xff, 0x7b, 0x01];
      await file.writeAsBytes(bytes, flush: true);
      final evidence =
          fail ? _FailCorruptEvidence('${dir.path}/recovery') : recovery;
      final guarded = ChatVerifiedDraftStore(_UnisolatedDrafts(path), evidence,
          ChatRecoveryIdentity(Engine.instance.db),
          directoryPath: path);
      final scope = PreviewDraftScope(cardId: card);
      final next = ChatDraftRecord(
          scope: scope, text: '新输入', editSerial: 9, updatedAt: DateTime.now());
      if (fail) {
        await expectLater(
            guarded.load(scope), throwsA(isA<FileSystemException>()));
        await expectLater(guarded.save(next), throwsStateError);
        await expectLater(guarded.clear(scope, serial: 10), throwsStateError);
        expect(await file.readAsBytes(), bytes);
      } else {
        expect((await guarded.load(scope)).corrupted, isTrue);
        await guarded.save(next);
        final records = await evidence.directory
            .list()
            .where((f) => f is File)
            .cast<File>()
            .asyncMap((f) async =>
                jsonDecode(await f.readAsString()) as Map<String, dynamic>)
            .toList();
        final saved = records.singleWhere(
            (r) => (r['key'] as String).startsWith('corrupt-draft:'));
        expect(base64Decode(saved['value']['rawBase64'] as String), bytes);
        expect((await files.load(scope)).record!.text, '新输入');
      }
    });
  }

  for (final newer in ['', '较新的已确认输入']) {
    test('leaving during recovery evidence write preserves input newer=$newer',
        () async {
      final id = await session();
      final slow = _SlowRecovery('${dir.path}/recovery');
      recovery = slow;
      drafts = ChatVerifiedDraftStore(
          files, recovery, ChatRecoveryIdentity(Engine.instance.db));
      final gateway = _HeldGateway(api);
      final w = await open(id, gateway: gateway);
      w.updateDraft('提交前已保存的输入');
      w.suspend();
      await drafts.flush();
      await w.resume();
      final pending = w.send();
      await slow.entered.future;
      if (newer.isNotEmpty) w.updateDraft(newer);
      w.dispose();
      await drafts.flush();
      final scope = FormalDraftScope(sessionId: id, storyLineId: 'main');
      expect((await files.load(scope)).record!.text,
          newer.isEmpty ? '提交前已保存的输入' : newer);
      slow.release.complete();
      await pending;
      expect(gateway.requests, 0);
    });
  }

  test(
      'group auto turn interruption reopens paused with visible first valid role',
      () async {
    final second = (await api.createCard({'name': '第二角色'}))['id'] as String;
    final id =
        (await api.createSession(mode: 'group', memberIds: [card, second])).id;
    final held = _HeldGateway(api);
    final w = await open(id, gateway: held);
    w.chat!.selectSpeaker(second);
    w.chat!.toggleAutoMode();
    final pending = w.chat!.autoTick();
    await held.entered.future;
    await restart();
    held.result
        .complete(const ChatTurnResult(outcome: ChatTurnOutcome.unknown));
    await pending;
    final gateway = _HeldGateway(api);
    final next = await open(id, gateway: gateway);
    expect(next.chat!.state.selectedSpeaker, card);
    expect(next.chat!.state.names[card], '原角色');
    expect(next.chat!.state.autoMode, isFalse);
    expect(next.chat!.state.autoTicks, 0);
    expect(next.needsRecoveryConfirmation, isTrue);
    await next.chat!.autoTick();
    expect(gateway.requests, 0);
  });
}
