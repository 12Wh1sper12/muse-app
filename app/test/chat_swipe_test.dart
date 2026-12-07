import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/models.dart' as model;

import 'support/turn_live_fixture.dart';

class FaultGateway extends ApiChatGateway {
  FaultGateway(super.api);
  int switches = 0, generations = 0, reads = 0;
  bool failBefore = false, failAfter = false, failRead = false;
  bool failReadAfterSwitch = false;
  Completer<void>? holdSwitch;
  Completer<void>? switchEntered;
  Completer<ChatHistory>? holdHistory;
  @override
  Future<void> switchVersion(
      String sid, String line, String group, int index) async {
    switches++;
    switchEntered?.complete();
    if (holdSwitch != null) await holdSwitch!.future;
    if (failBefore) throw StateError('before write');
    await super.switchVersion(sid, line, group, index);
    if (failReadAfterSwitch) failRead = true;
    if (failAfter) throw StateError('lost acknowledgement');
  }

  @override
  Future<ChatHistory> loadHistory(String sid, String line) {
    reads++;
    if (failRead) throw StateError('read unavailable');
    if (holdHistory != null) return holdHistory!.future;
    return super.loadHistory(sid, line);
  }

  @override
  Future<ChatTurnResult> generate(ChatTurnRequest request,
      ChatCancellation cancellation, void Function(model.ChatEvent) onEvent) {
    generations++;
    return super.generate(request, cancellation, onEvent);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const storage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late AppDatabase db;
  late ApiClient api;
  late FaultGateway gateway;
  late ChatController c;

  Future<void> insert(String id,
      {String? group = 'tail',
      int version = 0,
      bool selected = true,
      String role = 'assistant',
      String? variant,
      String line = 'main',
      String session = 's1',
      String? status}) async {
    await db.into(db.messages).insert(MessagesCompanion.insert(
          id: id,
          sessionId: session,
          role: role,
          content: Value('正文 $id'),
          characterId:
              role == 'assistant' ? const Value('c1') : const Value.absent(),
          groupId: Value(group),
          version: Value(version),
          isSelected: Value(selected),
          storyLineId: Value(line),
          variant: Value(variant),
          provenance: Value(status == null
              ? null
              : jsonEncode({'generation_status': status})),
          createdAt: Value(DateTime.utc(2026, 1, 1)),
        ));
  }

  Future<void> start({bool gate = false}) async {
    c = ChatController(
        gateway: gateway,
        sessionId: 's1',
        memberIds: ['c1'],
        coordinator: gate,
        versionHistory: MessageVersionHistory(db));
    addTearDown(c.dispose);
    await c.initialize();
  }

  model.ChatMessage getTail() => c.state.lastAiMessage!;

  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, (_) async => null);
    await Engine.initForTesting();
    db = Engine.instance.db;
    api = ApiClient();
    await seedTurnLiveFixture(db);
    await api.updateCard('c1', {'name': '甲', 'default_model_id': 'mock:p0c'});
    await insert('history0', group: 'history', selected: false);
    await insert('history1', group: 'history', version: 1);
    await insert('user', role: 'user', group: null);
    await insert('v0', selected: false, status: 'stopped');
    await insert('v1', version: 1, status: 'complete');
    await insert('ledger', group: null, variant: 'dice_check');
    gateway = FaultGateway(api);
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, null);
    Engine.reset();
  });

  test(
      'SQLite selection updates body/count/status atomically, never wraps or generates',
      () async {
    await start();
    c.updateDraft('保留草稿');
    expect(c.state.messages.last.variant, 'dice_check');
    expect(c.state.isVersionTarget(getTail()), isTrue);
    await c.swipeLeft(getTail());
    expect(getTail().messageId, 'v0');
    expect(getTail().content, '正文 v0');
    expect(c.state.versionOf(getTail()), (count: 2, index: 0));
    expect(c.state.completions['v0'], MessageCompletion.stopped);
    expect(c.state.canSwipeLeft(getTail()), isFalse);
    await c.swipeLeft(getTail());
    expect(gateway.switches, 1);
    expect(c.state.feedback!.message, contains('第一个'));
    await c.swipeRight(getTail());
    await c.swipeRight(getTail());
    expect(gateway.switches, 2);
    expect(gateway.generations, 0);
    expect(c.state.feedback!.message, contains('明确点击重写'));
    expect(c.state.draft, '保留草稿');
    final rows = await (db.select(db.messages)
          ..where((t) => t.groupId.equals('tail')))
        .get();
    expect(rows.where((r) => r.isSelected).single.id, 'v1');
    expect(rows, hasLength(2));
  });

  test(
      'older AI, trailing public user, forged or stale identity cannot mutate story',
      () async {
    await start();
    final history = c.state.messages.first;
    await c.swipeLeft(history);
    await c.regenerate(history);
    await c.swipeLeft(model.ChatMessage(
        role: 'assistant', content: '', messageId: 'v1', groupId: 'forged'));
    expect(gateway.switches, 0);
    expect(gateway.generations, 0);
    final stale = getTail();
    await c.swipeLeft(stale);
    await c.swipeRight(stale);
    expect(gateway.switches, 1);
    await insert('next-user', role: 'user', group: null);
    await c.refresh();
    expect(c.state.lastAiMessage!.messageId, 'v0');
    expect(c.state.isVersionTarget(getTail()), isFalse);
    await c.swipeRight(getTail());
    await c.regenerate(getTail());
    expect(gateway.switches, 1);
    expect(gateway.generations, 0);
  });

  test('single version has 1/1 and explicit rewrite only', () async {
    await (db.delete(db.messages)..where((t) => t.id.equals('v0'))).go();
    await start();
    expect(c.state.versionOf(getTail()), (count: 1, index: 0));
    await c.swipeLeft(getTail());
    await c.swipeRight(getTail());
    expect(gateway.switches, 0);
    expect(gateway.generations, 0);
  });

  test('preflight refuses a saved tail or active line changed by another view',
      () async {
    await start();
    final cached = getTail();
    await insert('external-user', role: 'user', group: null);
    await c.swipeLeft(cached);
    expect(gateway.switches, 0);
    expect(c.state.messages.last.messageId, 'external-user');
    await (db.delete(db.messages)..where((t) => t.id.equals('external-user')))
        .go();
    await c.refresh();
    await (db.update(db.conversations)..where((t) => t.id.equals('s1'))).write(
        const ConversationsCompanion(
            storyLines: Value(
                '{"current_id":"alt","lines":[{"id":"alt","name":"Alt","created_at":""}]}')));
    await c.regenerate(getTail());
    expect(gateway.generations, 0);
    expect(c.state.canSend, isFalse);
    await c.retry();
    expect(c.state.storyLineId, 'alt');
  });

  test(
      'preflight refreshes externally selected version without applying old delta',
      () async {
    await start();
    await api.selectMessageVersion('s1', 'tail', 'v0');
    await c.swipeLeft(getTail());
    expect(getTail().messageId, 'v0');
    expect(gateway.switches, 0);
  });

  test('no-token cancellation adds no version and keeps original selection',
      () async {
    await start();
    void stopImmediately() {
      if (c.state.phase == ChatPhase.generating) c.stop();
    }

    c.addListener(stopImmediately);
    await c.regenerate(getTail());
    c.removeListener(stopImmediately);
    expect(c.state.versionOf(getTail()), (count: 2, index: 1));
    expect(getTail().messageId, 'v1');
    expect(c.state.completions['v1'], MessageCompletion.complete);
  });

  test('reconciling excludes switches even after terminal stream callback',
      () async {
    await start();
    final reconciling = Completer<void>();
    void listen() {
      if (c.state.phase == ChatPhase.reconciling && !reconciling.isCompleted) {
        gateway.holdHistory = Completer<ChatHistory>();
        reconciling.complete();
      }
    }

    c.addListener(listen);
    final pending = c.regenerate(getTail());
    await reconciling.future;
    await c.swipeLeft(c.state.messages.firstWhere((m) => m.messageId == 'v1'));
    expect(gateway.switches, 0);
    gateway.holdHistory!
        .complete(await ApiChatGateway(api).loadHistory('s1', 'main'));
    await pending;
    c.removeListener(listen);
    expect(c.state.canSend, isTrue);
  });

  test(
      'switch lock blocks generation, second switch, refresh and automatic turns',
      () async {
    await start();
    c.toggleAutoMode();
    gateway.holdSwitch = Completer<void>();
    gateway.switchEntered = Completer<void>();
    final pending = c.swipeLeft(getTail());
    await gateway.switchEntered!.future;
    expect(c.state.interaction, isTrue);
    expect(c.state.autoMode, isFalse);
    c.updateDraft('draft');
    final reads = gateway.reads;
    await c.send();
    await c.regenerate(getTail());
    await c.swipeLeft(getTail());
    await c.refresh();
    await c.autoTick();
    expect(gateway.reads, reads);
    expect(gateway.switches, 1);
    expect(gateway.generations, 0);
    gateway.holdSwitch!.complete();
    await pending;
    expect(c.state.canSend, isTrue);
  });

  for (final after in [false, true]) {
    test('write fault restores actual selection and releases lock after=$after',
        () async {
      await start();
      gateway.failBefore = !after;
      gateway.failAfter = after;
      await c.swipeLeft(getTail());
      expect(getTail().messageId, after ? 'v0' : 'v1');
      expect(c.state.interaction, isFalse);
      expect(c.state.canSend, isTrue);
      expect(c.state.feedback!.error, isTrue);
      await c.retry();
      expect(gateway.switches, 1, reason: 'never replay uncertain write');
    });
  }

  test('SQLite failure midway through selection rolls back all selected flags', () async {
    await start();
    await db.customStatement("CREATE TRIGGER p0c_selection_fault BEFORE UPDATE ON messages "
        "WHEN OLD.id = 'v1' AND NEW.is_selected = 0 "
        "BEGIN SELECT RAISE(FAIL, 'p0c controlled selection failure'); END");
    await c.swipeLeft(getTail());
    final rows = await (db.select(db.messages)..where((t) => t.groupId.equals('tail'))).get();
    expect(rows.where((r) => r.isSelected).single.id, 'v1');
    expect(getTail().messageId, 'v1');
    expect(c.state.feedback!.error, isTrue);
    expect(c.state.canSend, isTrue);
    expect(gateway.generations, 0);
  });

  test('saved switch plus failed read fails closed and retry reloads only',
      () async {
    await start();
    gateway.failReadAfterSwitch = true;
    await c.swipeLeft(getTail());
    expect(getTail().messageId, 'v1',
        reason: 'last confirmed display retained');
    expect(c.state.canSend, isFalse);
    expect(c.state.interaction, isFalse);
    await c.swipeLeft(getTail());
    gateway.failRead = false;
    await c.retry();
    expect(getTail().messageId, 'v0');
    expect(c.state.canSend, isTrue);
    expect(gateway.switches, 1);
    expect(gateway.generations, 0);
  });

  test('read-only history preserves selected flags and keeps sends excluded',
      () async {
    await start();
    expect(c.beginInteraction(), isTrue);
    final versions = await c.readVersions(c.state.messages.first);
    expect(versions.map((v) => v.id), ['history0', 'history1']);
    expect(versions.where((v) => v.selected).single.id, 'history1');
    await c.regenerate(getTail());
    expect(gateway.generations, 0);
    await c.endInteraction();
    expect(gateway.switches, 0);
    expect((await api.getGroupInfo('s1', 'history'))!.index, 1);
  });

  for (final gate in [false, true]) {
    test(
        'rewrite from older selected version retains siblings and appends max+1 gate=$gate',
        () async {
      await start(gate: gate);
      await c.swipeLeft(getTail());
      await c.regenerate(getTail());
      final versions =
          await MessageVersionHistory(db).read('s1', 'main', 'tail');
      expect(versions.map((v) => v.version), [0, 1, 2]);
      expect(versions.map((v) => v.id), containsAll(['v0', 'v1']));
      expect(versions.where((v) => v.selected).single.version, 2);
      expect(versions.first.completion, MessageCompletion.stopped);
      expect(versions.last.completion, MessageCompletion.complete);
      await api.importAll(await api.exportAll());
      await c.refresh();
      final reopened =
          await MessageVersionHistory(db).read('s1', 'main', 'tail');
      expect(reopened.first.completion, MessageCompletion.stopped);
      expect(c.state.versionOf(getTail()), (count: 3, index: 2));
    });
  }

  test(
      'real mock streaming stop persists version marker, excludes switching until reconciliation',
      () async {
    await start();
    final started = Completer<void>();
    void listen() {
      if (c.state.streamingMessage?.content.isNotEmpty == true &&
          !started.isCompleted) {
        started.complete();
      }
    }

    c.addListener(listen);
    final pending = c.regenerate(getTail());
    await started.future.timeout(const Duration(seconds: 10));
    await c.swipeLeft(c.state.messages.firstWhere((m) => m.messageId == 'v1'));
    c.stop();
    expect(c.state.phase, ChatPhase.stopping);
    await c.swipeLeft(c.state.messages.firstWhere((m) => m.messageId == 'v1'));
    expect(gateway.switches, 0);
    await pending;
    c.removeListener(listen);
    final stopped = getTail();
    expect(stopped.content, isNotEmpty);
    expect(c.state.completions[stopped.messageId], MessageCompletion.stopped);
    expect(c.state.canSend, isTrue);
    await c.swipeLeft(stopped);
    expect(
        c.state.completions[getTail().messageId], MessageCompletion.complete);
    await c.swipeRight(getTail());
    expect(c.state.completions[getTail().messageId], MessageCompletion.stopped);
    await c.refresh();
    expect(c.state.completions[getTail().messageId], MessageCompletion.stopped);
  });

  test('gateway out-of-range rollback and session/line isolation', () async {
    await insert('other-line', line: 'alt', version: 20, status: 'failed');
    await insert('other-session', session: 's2', version: 21, status: 'failed');
    await expectLater(
        gateway.switchVersion('s1', 'main', 'tail', 2), throwsStateError);
    expect((await api.getGroupInfo('s1', 'tail'))!.index, 1);
    await gateway.switchVersion('s1', 'main', 'tail', 0);
    final foreign = await (db.select(db.messages)
          ..where((t) => t.id.isIn(['other-line', 'other-session'])))
        .get();
    expect(foreign.every((m) => m.isSelected), isTrue);
    final versions = await MessageVersionHistory(db).read('s1', 'main', 'tail');
    expect(versions.map((v) => v.id), ['v0', 'v1']);
  });
}
