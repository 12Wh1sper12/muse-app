import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/core/turn_repository.dart';
import 'package:muse_app/core/turn_run_protocol.dart';
import 'package:muse_app/models.dart';

import 'support/turn_live_fixture.dart';

// Independent acceptance: use the production API gateway and real in-memory
// SQLite. Mock is the local provider, not a synthetic successful gateway.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const storage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late AppDatabase db;
  late ApiChatGateway gateway;

  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, (call) async {
      final key = (call.arguments as Map?)?['key'];
      return key == 'default_model' ? 'mock:task6-primary' : null;
    });
    await Engine.initForTesting();
    db = Engine.instance.db;
    await seedTurnLiveFixture(db);
    gateway = ApiChatGateway(ApiClient());
  });

  tearDown(() {
    Engine.reset();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, null);
  });

  ChatTurnRequest request({bool coordinator = true, String line = 'main'}) =>
      ChatTurnRequest(
        sessionId: 's1',
        storyLineId: line,
        content: 'primary isolated input',
        cards: const {
          'c1': {'name': 'c1'},
          'c2': {'name': 'c2'},
        },
        coordinator: coordinator,
      );

  test('stop after committed Done reports actual saved outcome', () async {
    final cancellation = ChatCancellation();
    final events = <ChatEvent>[];
    final result = await gateway.generate(request(), cancellation, (event) {
      events.add(event);
      if (event is Done) cancellation.cancel();
    });
    expect(cancellation.isCancelled, isTrue);
    expect(result.outcome, ChatTurnOutcome.committed);
    expect(result.runId, isNotNull);
    expect((await TurnRepository(db).getRun(result.runId!))!.phase,
        TurnRunPhase.committed);
    final history = await gateway.loadHistory('s1', 'main');
    expect(history.messages, hasLength(3));
    expect(history.messages.where((m) => m.isUser), hasLength(1));
    expect(history.messages.where((m) => m.isAssistant), hasLength(2));
    expect(events.whereType<SpeakerEnd>(), hasLength(2));
    expect(events.whereType<Done>(), hasLength(1));
  });

  test('gated late assistant SQL failure rolls back and fresh retry saves once',
      () async {
    await db.customStatement(
        "CREATE TRIGGER task6_primary_reject_second BEFORE INSERT ON messages "
        "WHEN NEW.role = 'assistant' AND NEW.character_id = 'c2' "
        "BEGIN SELECT RAISE(ABORT, 'primary second assistant fault'); END");
    final first = await gateway.generate(request(), ChatCancellation(), (_) {});
    expect(first.outcome, ChatTurnOutcome.failed);
    expect(await db.select(db.messages).get(), isEmpty);
    await db.customStatement('DROP TRIGGER task6_primary_reject_second');
    final retry = await gateway.generate(request(), ChatCancellation(), (_) {});
    expect(retry.outcome, ChatTurnOutcome.committed);
    expect(retry.runId, isNot(first.runId));
    final rows = await db.select(db.messages).get();
    expect(rows.where((r) => r.sessionId == 's1' && r.role == 'user'),
        hasLength(1));
    expect(rows.where((r) => r.role == 'assistant'), hasLength(2));
    expect(rows.where((r) => r.sessionId != 's1'), isEmpty);
  });

  test('legacy group failure identifies failed role and retains prior success',
      () async {
    await db.customStatement(
        "CREATE TRIGGER task6_primary_legacy_second BEFORE INSERT ON messages "
        "WHEN NEW.role = 'assistant' AND NEW.character_id = 'c2' "
        "BEGIN SELECT RAISE(ABORT, 'primary legacy second assistant fault'); END");
    final result = await gateway.generate(
        request(coordinator: false), ChatCancellation(), (_) {});
    expect(result.outcome, ChatTurnOutcome.failed);
    expect(result.userSaved, isTrue);
    expect(result.failedSpeakerId, 'c2');
    expect(result.partialMessageId, isNull);
    final rows = await db.select(db.messages).get();
    expect(rows.where((r) => r.role == 'user'), hasLength(1));
    final assistant = rows.where((r) => r.role == 'assistant').single;
    expect(assistant.characterId, 'c1');
    expect(assistant.content, isNotEmpty);
    expect(assistant.isSelected, isTrue);
  });

  test('stale main request cannot be redirected to another active story line',
      () async {
    await (db.update(db.conversations)..where((t) => t.id.equals('s1')))
        .write(const ConversationsCompanion(
      storyLines: Value(
          '{"current_id":"alternate","lines":[{"id":"main","name":"Main"},'
          '{"id":"alternate","name":"Alternate"}]}'),
    ));
    final result =
        await gateway.generate(request(), ChatCancellation(), (_) {});
    expect(result.outcome, ChatTurnOutcome.failed);
    expect(await db.select(db.messages).get(), isEmpty);
    final selectedLine = await gateway.loadStoryLines('s1');
    expect(selectedLine.currentId, 'alternate');
  });

  test('initial history failure blocks generation until successful reload',
      () async {
    final port = _PrimaryFaultGateway()..failHistory = true;
    final controller = ChatController(
        gateway: port,
        sessionId: 's1',
        memberIds: ['c1', 'c2'],
        coordinator: true);
    addTearDown(controller.dispose);
    await controller.initialize();
    controller.updateDraft('keep input until history loads');
    expect(controller.state.canSend, isFalse);
    await controller.send();
    expect(port.generateCalls, 0);
    expect(controller.state.draft, 'keep input until history loads');
    port.failHistory = false;
    await controller.retry();
    expect(controller.state.canSend, isTrue);
    expect(controller.state.draft, 'keep input until history loads');
  });

  test('confirmed cancel retracts optimistic rows even if history read fails',
      () async {
    final port = _PrimaryFaultGateway()
      ..cancelAtSpeaker = true
      ..failAfterGenerate = true;
    final controller = ChatController(
        gateway: port,
        sessionId: 's1',
        memberIds: ['c1', 'c2'],
        coordinator: true);
    addTearDown(controller.dispose);
    await controller.initialize();
    controller.updateDraft('cancelled original input');
    await controller.send();
    expect(await db.select(db.messages).get(), isEmpty);
    expect(controller.state.messages, isEmpty);
    expect(controller.state.draft, 'cancelled original input');
    expect(controller.state.busy, isFalse);
    expect(controller.state.feedback, isNotNull);
  });

  test('committed history failure retry only reloads and never regenerates',
      () async {
    final port = _PrimaryFaultGateway()..failAfterGenerate = true;
    final controller = ChatController(
        gateway: port,
        sessionId: 's1',
        memberIds: ['c1', 'c2'],
        coordinator: true);
    addTearDown(controller.dispose);
    await controller.initialize();
    controller.updateDraft('saved exactly once');
    await controller.send();
    expect(port.generateCalls, 1);
    expect(controller.state.feedback!.message, contains('已保存'));
    port.failHistory = false;
    await controller.retry();
    expect(port.generateCalls, 1);
    expect(controller.state.messages, hasLength(3));
    final rows = await db.select(db.messages).get();
    expect(rows.where((m) => m.role == 'user'), hasLength(1));
    expect(rows.where((m) => m.role == 'assistant'), hasLength(2));
  });

  test('cancelled original draft restoration never overwrites a newer draft',
      () async {
    final port = _PrimaryFaultGateway()..cancelAtSpeaker = true;
    final controller = ChatController(
        gateway: port,
        sessionId: 's1',
        memberIds: ['c1', 'c2'],
        coordinator: true);
    addTearDown(controller.dispose);
    port.onSpeaker = () => controller.updateDraft('new draft while waiting');
    await controller.initialize();
    controller.updateDraft('original request');
    await controller.send();
    expect(await db.select(db.messages).get(), isEmpty);
    expect(controller.state.draft, 'new draft while waiting');
  });

  test('group retry preserves successful role and newer draft without new user',
      () async {
    final controller = ChatController(
        gateway: gateway,
        sessionId: 's1',
        memberIds: ['c1', 'c2'],
        group: true,
        coordinator: false);
    addTearDown(controller.dispose);
    await controller.initialize();
    controller.selectSpeaker('c1');
    await db.customStatement(
        "CREATE TRIGGER task6_primary_retry_second BEFORE INSERT ON messages "
        "WHEN NEW.role = 'assistant' AND NEW.character_id = 'c2' "
        "BEGIN SELECT RAISE(ABORT, 'primary role retry fault'); END");
    controller.updateDraft('original group input');
    await controller.send();
    final firstRows = await db.select(db.messages).get();
    final successful = firstRows.singleWhere((r) => r.role == 'assistant');
    expect(successful.characterId, 'c1');
    expect(controller.state.feedback!.error, isTrue);
    controller.updateDraft('keep this newer draft');
    controller.selectSpeaker('c1');
    await db.customStatement('DROP TRIGGER task6_primary_retry_second');
    await controller.retry();
    final finalRows = await db.select(db.messages).get();
    expect(finalRows.where((r) => r.role == 'user'), hasLength(1));
    expect(finalRows.where((r) => r.role == 'assistant'), hasLength(2));
    expect(
        finalRows.where((r) => r.role == 'assistant' && r.characterId == 'c1'),
        hasLength(1));
    final preserved = finalRows.singleWhere((r) => r.id == successful.id);
    expect(preserved.content, successful.content);
    expect(preserved.isSelected, isTrue);
    expect(
        finalRows.where((r) => r.role == 'assistant' && r.characterId == 'c2'),
        hasLength(1));
    expect(controller.state.draft, 'keep this newer draft');
  });

  test('successful delete with failed display reload retries only the reload',
      () async {
    await db.into(db.messages).insert(MessagesCompanion.insert(
        id: 'primary-delete-target',
        sessionId: 's1',
        role: 'user',
        content: const Value('delete exactly once')));
    final port = _PrimaryFaultGateway()..failAfterDelete = true;
    final controller =
        ChatController(gateway: port, sessionId: 's1', memberIds: ['c1', 'c2']);
    addTearDown(controller.dispose);
    await controller.initialize();
    final target = controller.state.messages.single;
    await controller.delete(target, 'main');
    expect(await db.select(db.messages).get(), isEmpty);
    expect(port.deleteCalls, 1);
    port.failHistory = false;
    await controller.retry();
    expect(port.deleteCalls, 1);
    expect(controller.state.messages, isEmpty);
    expect(controller.state.feedback?.error ?? false, isFalse);
  });

  test('unknown then confirmed cancellation restores untouched original input',
      () async {
    final port = _PrimaryFaultGateway()
      ..cancelAtSpeaker = true
      ..hideOutcomeOnce = true;
    final controller = ChatController(
      gateway: port,
      sessionId: 's1',
      memberIds: ['c1', 'c2'],
      coordinator: true,
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    controller.updateDraft('recover after confirmed cancellation');
    await controller.send();
    expect(controller.state.awaitingConfirmation, isTrue);
    expect(controller.state.canSend, isFalse);
    await controller.retry();
    expect(controller.state.awaitingConfirmation, isFalse);
    expect(controller.state.draft, 'recover after confirmed cancellation');
    expect(controller.state.feedback!.error, isFalse);
    expect(port.generateCalls, 1);
    expect(await db.select(db.messages).get(), isEmpty);
  });
}

class _PrimaryFaultGateway extends ApiChatGateway {
  _PrimaryFaultGateway() : super(ApiClient());
  bool failHistory = false;
  bool failAfterGenerate = false;
  bool cancelAtSpeaker = false;
  bool failAfterDelete = false;
  bool hideOutcomeOnce = false;
  int generateCalls = 0;
  int deleteCalls = 0;
  void Function()? onSpeaker;

  @override
  Future<ChatHistory> loadHistory(String sid, String line) async {
    if (failHistory) throw StateError('primary isolated history read fault');
    return super.loadHistory(sid, line);
  }

  @override
  Future<void> delete(String sid, String line, String mid) async {
    deleteCalls++;
    await super.delete(sid, line, mid);
    if (failAfterDelete) failHistory = true;
  }

  @override
  Future<ChatTurnResult> generate(ChatTurnRequest request,
      ChatCancellation cancellation, void Function(ChatEvent) onEvent) async {
    generateCalls++;
    final result = await super.generate(request, cancellation, (event) {
      onEvent(event);
      if (event is SpeakerStart) {
        onSpeaker?.call();
        if (cancelAtSpeaker) cancellation.cancel();
      }
    });
    if (failAfterGenerate) failHistory = true;
    if (hideOutcomeOnce) {
      hideOutcomeOnce = false;
      return ChatTurnResult(
        outcome: ChatTurnOutcome.unknown,
        runId: result.runId,
        error: 'primary isolated journal read fault',
      );
    }
    return result;
  }
}
