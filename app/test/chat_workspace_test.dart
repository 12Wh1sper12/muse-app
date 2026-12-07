import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/models.dart';
import 'support/session_isolation_fixture.dart';

class _HoldingGateway extends ApiChatGateway {
  _HoldingGateway(super.api);
  final requests = <ChatTurnRequest>[];
  final entered = Completer<void>();
  final done = Completer<ChatTurnResult>();
  @override
  Future<ChatTurnResult> generate(ChatTurnRequest request,
      ChatCancellation cancellation, void Function(ChatEvent) onEvent) {
    requests.add(request);
    if (!entered.isCompleted) entered.complete();
    return done.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const storage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late ApiClient api;
  late String cardId;
  late _HoldingGateway gateway;
  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, (_) async => null);
    await Engine.initForTesting();
    api = legacyChatApi(Engine.instance.db);
    cardId = (await api.createCard({
      'name': '角色',
      'first_mes': '主开场',
      'alternate_greetings': ['长开场\n\n第二段', '第三个开场'],
      'default_model_id': 'mock:m1'
    }))['id'] as String;
    gateway = _HoldingGateway(api);
  });
  tearDown(() {
    Engine.reset();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, null);
  });
  Future<ChatWorkspace> workspace({bool loseReceipt = false}) async {
    var first = true;
    final w = await ChatWorkspace.prepare(api, cardId,
        versionHistory: MessageVersionHistory(Engine.instance.db),
        gateway: gateway,
        startCommand: loseReceipt
            ? (
                {required operationId,
                required cardId,
                required opening,
                required initialUserMessage}) async {
                final receipt = await api.startGameChat(
                    operationId: operationId,
                    cardId: cardId,
                    opening: opening,
                    initialUserMessage: initialUserMessage);
                if (first) {
                  first = false;
                  throw StateError('lost creation receipt');
                }
                return receipt;
              }
            : null);
    addTearDown(w.dispose);
    return w;
  }

  test(
      'preview boundaries and changes retain draft without saving messages or sessions',
      () async {
    final w = await workspace();
    w.updateDraft('keep draft');
    w.selectOpening(-1);
    expect(w.preview!.index, 0);
    w.selectOpening(1);
    expect(w.preview!.selected.text, '长开场\n\n第二段');
    w.selectOpening(20);
    expect(w.preview!.index, 1);
    expect(w.draft, 'keep draft');
    expect(await api.listGameSessions(), isEmpty);
    expect(await Engine.instance.db.select(Engine.instance.db.messages).get(),
        isEmpty);
  });

  test(
      'first send freezes selected opening, saves user exactly once and uses sendSavedUser',
      () async {
    final w = await workspace();
    w.selectOpening(2);
    w.updateDraft('第一句');
    final pending = w.send();
    await gateway.entered.future;
    w.selectOpening(0);
    await w.send();
    expect(w.preview!.index, 2);
    expect(gateway.requests, hasLength(1));
    expect(gateway.requests.single.userAlreadySaved, isTrue);
    expect(gateway.requests.single.skipUserSave, isFalse);
    final rows =
        await Engine.instance.db.select(Engine.instance.db.messages).get();
    expect(rows.map((m) => m.content), ['第三个开场', '第一句']);
    gateway.done
        .complete(const ChatTurnResult(outcome: ChatTurnOutcome.committed));
    await pending;
    expect(w.isPreview, isFalse);
    expect(w.draft, isEmpty);
  });

  test(
      'lost first-send receipt retries the same operation and frozen text, preserving newer draft',
      () async {
    final w = await workspace(loseReceipt: true);
    w.selectOpening(1);
    w.updateDraft('frozen first reply');
    final operation = w.preview!.operationId;
    await w.send();
    expect(w.error, contains('冻结'));
    w.updateDraft('new draft after failure');
    w.selectOpening(0);
    final pending = w.retry();
    await gateway.entered.future;
    expect(w.preview!.operationId, operation);
    expect(gateway.requests.single.content, 'frozen first reply');
    expect(w.draft, 'new draft after failure');
    expect(await api.listGameSessions(), hasLength(1));
    final rows =
        await Engine.instance.db.select(Engine.instance.db.messages).get();
    expect(rows.where((m) => m.role == 'user').single.content,
        'frozen first reply');
    gateway.done
        .complete(const ChatTurnResult(outcome: ChatTurnOutcome.committed));
    await pending;
    expect(w.draft, 'new draft after failure');
  });

  test(
      'background preview rejects send and resume does not generate implicitly',
      () async {
    final w = await workspace();
    w.updateDraft('retained');
    w.suspend();
    await w.send();
    expect(await api.listGameSessions(), isEmpty);
    await w.resume();
    expect(gateway.requests, isEmpty);
    expect(w.draft, 'retained');
    expect(w.canSend, isTrue);
  });
}
