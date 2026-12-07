import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_draft_store.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/db/app_database.dart' show MessagesCompanion;
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/models.dart';
import 'package:muse_app/ui/chat/chat_page.dart';
import 'support/session_isolation_fixture.dart';

/// M2-2 接入层回归：Workspace×Store 的恢复播种、去抖合并、发送清稿竞争、
/// 失败恢复、离页冲刷与损坏提示。存储语义本身见 chat_draft_store_test。
class _PendingSave {
  _PendingSave(this.record);
  final ChatDraftRecord record;
  final Completer<ChatDraftSaveOutcome> completer =
      Completer<ChatDraftSaveOutcome>();
  void commit() =>
      completer.isCompleted ? null : completer.complete(
          ChatDraftSaveOutcome.committed);
  void supersede() => completer.isCompleted ? null : completer.complete(
          ChatDraftSaveOutcome.superseded);
  void fail() => completer.isCompleted
      ? null
      : completer.completeError(const _InjectedSaveFailure());
}

class _InjectedSaveFailure implements Exception {
  const _InjectedSaveFailure();
}

/// 保存可控的 store：save 挂起直到测试显式 commit/supersede/fail，
/// 用于驱动乱序回执与失败注入。
class _ScriptedStore implements ChatDraftStore {
  _ScriptedStore(this.inner);
  final ChatDraftStore inner;
  final pending = <_PendingSave>[];

  @override
  Future<ChatDraftLoad> load(ChatDraftScope scope) => inner.load(scope);

  @override
  Future<ChatDraftSaveOutcome> save(ChatDraftRecord record) {
    final entry = _PendingSave(record);
    pending.add(entry);
    return entry.completer.future;
  }

  @override
  Future<void> clear(ChatDraftScope scope, {required int serial}) =>
      inner.clear(scope, serial: serial);

  @override
  Future<void> clearSession(String sessionId, {required int serial}) =>
      inner.clearSession(sessionId, serial: serial);

  @override
  Future<void> clearCard(String cardId, {required int serial}) =>
      inner.clearCard(cardId, serial: serial);

  @override
  Future<void> clearAll() => inner.clearAll();

  @override
  Future<void> flush() => inner.flush();
}

class _CountingStore implements ChatDraftStore {
  _CountingStore(this.inner);
  final ChatDraftStore inner;
  int saves = 0, clears = 0;
  final saved = <ChatDraftRecord>[];

  @override
  Future<ChatDraftLoad> load(ChatDraftScope scope) => inner.load(scope);

  @override
  Future<ChatDraftSaveOutcome> save(ChatDraftRecord record) {
    saves++;
    saved.add(record);
    return inner.save(record);
  }

  @override
  Future<void> clear(ChatDraftScope scope, {required int serial}) {
    clears++;
    return inner.clear(scope, serial: serial);
  }

  @override
  Future<void> clearSession(String sessionId, {required int serial}) =>
      inner.clearSession(sessionId, serial: serial);

  @override
  Future<void> clearCard(String cardId, {required int serial}) =>
      inner.clearCard(cardId, serial: serial);

  @override
  Future<void> clearAll() => inner.clearAll();

  @override
  Future<void> flush() => inner.flush();
}

class _HeldGateway extends ApiChatGateway {
  _HeldGateway(super.api);
  final requests = <ChatTurnRequest>[];
  final results = <Completer<ChatTurnResult>>[];
  final entered = StreamController<int>.broadcast();
  Future<void> waitFor(int count) async {
    if (requests.length >= count) return;
    await entered.stream.firstWhere((n) => n >= count);
  }

  @override
  Future<ChatTurnResult> generate(ChatTurnRequest request,
      ChatCancellation cancellation, void Function(ChatEvent) onEvent) {
    requests.add(request);
    final result = Completer<ChatTurnResult>();
    results.add(result);
    entered.add(requests.length);
    return result.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const storage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late ApiClient api;
  late String card;
  late _HeldGateway gateway;
  late MemoryChatDraftStore memory;
  late _CountingStore store;
  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, (_) async => null);
    await Engine.initForTesting();
    api = legacyChatApi(Engine.instance.db);
    card = (await api.createCard({
      'name': '陆知遥',
      'first_mes': '开场文本。',
      'default_model_id': 'mock:draft'
    }))['id'] as String;
    gateway = _HeldGateway(api);
    memory = MemoryChatDraftStore();
    store = _CountingStore(memory);
  });
  tearDown(() async {
    await gateway.entered.close();
    Engine.reset();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, null);
  });

  Future<ChatWorkspace> preparePreview(WidgetTester tester) async {
    final w = await tester.runAsync(() => ChatWorkspace.prepare(api, card,
        versionHistory: MessageVersionHistory(Engine.instance.db),
        gateway: gateway,
        draftStore: store));
    return w!;
  }

  Future<ChatWorkspace> openExisting(WidgetTester tester,
      {ChatDraftStore? draftStore}) async {
    final w = await tester.runAsync(() async {
      final receipt = await api.startGameChat(
          operationId: 'draft-existing',
          cardId: card,
          opening: GameChatOpening.firstMes('开场'),
          initialUserMessage: '已保存首句');
      await Engine.instance.db.into(Engine.instance.db.messages).insert(
          MessagesCompanion.insert(id: 'draft-existing-answer',
              sessionId: receipt.sessionId, role: 'assistant',
              characterId: Value(card), content: const Value('首句已有回复')));
      return ChatWorkspace.open(api, receipt.sessionId, receipt.memberIds,
          versionHistory: MessageVersionHistory(Engine.instance.db),
          gateway: gateway,
          draftStore: draftStore ?? store);
    });
    return w!;
  }

  Future<ChatWorkspace> openSession(
      WidgetTester tester, String sessionId, List<String> memberIds) async {
    final w = await tester.runAsync(() => ChatWorkspace.open(api, sessionId,
        memberIds,
        versionHistory: MessageVersionHistory(Engine.instance.db),
        gateway: gateway,
        draftStore: store));
    return w!;
  }

  Future<void> mount(WidgetTester tester, ChatWorkspace w) async {
    await tester.pumpWidget(MaterialApp(
        theme: ThemeData.dark(),
        home: MediaQuery(
            data: const MediaQueryData(size: Size(320, 640)),
            child: ChatPage(workspace: w))));
    await tester.pumpAndSettle();
  }

  void edit(WidgetTester t, TextEditingValue value) =>
      t.testTextInput.updateEditingValue(value);

  PreviewDraftScope previewScope() => PreviewDraftScope(cardId: card);

  testWidgets('preview draft is restored with selection before editor builds',
      (t) async {
    await t.runAsync(() => store.save(ChatDraftRecord(
        scope: previewScope(),
        text: '你好世界',
        selectionBase: 2,
        selectionExtent: 4,
        editSerial: 5,
        updatedAt: DateTime.now())));
    final w = await preparePreview(t);
    expect(w.draft, '你好世界');
    await mount(t, w);
    final editor = t.widget<TextField>(find.byKey(const Key('chat-draft'))).controller!;
    expect(editor.text, '你好世界');
    expect(editor.value.selection.baseOffset, 2);
    expect(editor.value.selection.extentOffset, 4);
    expect(w.draftSeed, isNotNull, reason: '种子保留到编辑器构造');
  });

  testWidgets('rapid edits coalesce into one debounced save', (t) async {
    final w = await preparePreview(t);
    await mount(t, w);
    await t.showKeyboard(find.byKey(const Key('chat-draft')));
    edit(t, const TextEditingValue(
        text: '一', selection: TextSelection.collapsed(offset: 1)));
    await t.pump(const Duration(milliseconds: 100));
    edit(t, const TextEditingValue(
        text: '一二', selection: TextSelection.collapsed(offset: 2)));
    await t.pump(const Duration(milliseconds: 100));
    edit(t, const TextEditingValue(
        text: '一二三', selection: TextSelection.collapsed(offset: 3)));
    await t.pump(ChatWorkspace.draftSaveDebounce);
    await t.pump();
    expect(store.saves, 1);
    expect(store.saved.single.text, '一二三');
    expect(store.saved.single.scope.key, previewScope().key);
    final load = await t.runAsync(() => store.load(previewScope()));
    expect(load!.record!.editSerial, greaterThanOrEqualTo(1));
    expect(w.takeDraftNotice(), isNull);
  });

  testWidgets('dispose before the debounce still persists the last input',
      (t) async {
    final w = await preparePreview(t);
    await mount(t, w);
    await t.showKeyboard(find.byKey(const Key('chat-draft')));
    edit(t, const TextEditingValue(
        text: '离页草稿', selection: TextSelection.collapsed(offset: 4)));
    await t.pump();
    w.dispose();
    await t.pump();
    final load = await t.runAsync(() async {
      await store.flush();
      return store.load(previewScope());
    });
    expect(load!.record!.text, '离页草稿');
  });

  testWidgets('suspend flushes immediately without waiting for the debounce',
      (t) async {
    final w = await preparePreview(t);
    await mount(t, w);
    await t.showKeyboard(find.byKey(const Key('chat-draft')));
    edit(t, const TextEditingValue(
        text: '后台前保存', selection: TextSelection.collapsed(offset: 5)));
    await t.pump();
    w.suspend();
    await t.pump();
    final load = await t.runAsync(() => store.load(previewScope()));
    expect(load!.record!.text, '后台前保存');
  });

  testWidgets('selection metadata rides the next save snapshot', (t) async {
    final w = await preparePreview(t);
    await mount(t, w);
    await t.showKeyboard(find.byKey(const Key('chat-draft')));
    edit(t, const TextEditingValue(
        text: '光标保留',
        selection: TextSelection(baseOffset: 1, extentOffset: 3)));
    await t.pump(ChatWorkspace.draftSaveDebounce);
    await t.pump();
    // 仅选区变化（同文本）也应推进编辑序号，但不新增保存
    final savesAfterText = store.saves;
    edit(t, const TextEditingValue(
        text: '光标保留',
        selection: TextSelection(baseOffset: 2, extentOffset: 4)));
    await t.pump(ChatWorkspace.draftSaveDebounce);
    await t.pump();
    expect(store.saves, savesAfterText,
        reason: '仅选区变化不触发独立保存');
    final load = await t.runAsync(() => store.load(previewScope()));
    expect(load!.record!.editSerial, greaterThanOrEqualTo(2),
        reason: '选区交互推进编辑序号');
  });

  testWidgets('formal draft restores on reopen with cursor seed', (t) async {
    final first = await openExisting(t);
    final sessionId = first.chat!.sessionId;
    final members = first.chat!.memberIds;
    await t.runAsync(() async {
      await store.save(ChatDraftRecord(
          scope: FormalDraftScope(
              sessionId: sessionId, storyLineId: defaultStoryLineId),
          text: '重启前的输入',
          selectionBase: 2,
          selectionExtent: 2,
          editSerial: 9,
          updatedAt: DateTime.now()));
      await store.flush();
    });
    final w = await openSession(t, sessionId, members);
    expect(w.draft, '重启前的输入');
    await mount(t, w);
    final editor = t.widget<TextField>(find.byKey(const Key('chat-draft'))).controller!;
    expect(editor.value.selection.baseOffset, 2);
  });

  testWidgets('successful send clears its revision; newer input survives',
      (t) async {
    final w = await openExisting(t);
    await mount(t, w);
    await t.showKeyboard(find.byKey(const Key('chat-draft')));
    edit(t, const TextEditingValue(
        text: '要发送的句子', selection: TextSelection.collapsed(offset: 6)));
    await t.pump(ChatWorkspace.draftSaveDebounce);
    await t.pump();
    expect(store.saves, 1);
    late Future<void> pending;
    await t.runAsync(() async {
      pending = w.send();
      await gateway.waitFor(1);
    });
    // 发送进行中用户输入新内容（含组合区语义）
    edit(t, const TextEditingValue(
        text: '新的nihao',
        selection: TextSelection.collapsed(offset: 7),
        composing: TextRange(start: 2, end: 7)));
    await t.pump();
    expect(w.draft, '新的nihao');
    gateway.results.single
        .complete(const ChatTurnResult(outcome: ChatTurnOutcome.committed));
    await t.runAsync(() => pending);
    await t.pumpAndSettle();
    // 完成回调在 runAsync 真实区内调度去抖 Timer（真实时钟），
    // 用生产生命周期挂点 suspend 做确定性冲刷。
    w.suspend();
    await t.pump();
    final scope = FormalDraftScope(
        sessionId: w.chat!.sessionId, storyLineId: defaultStoryLineId);
    final load = await t.runAsync(() => store.load(scope));
    expect(load!.record, isNotNull, reason: '较新输入不得被发送清稿删除');
    expect(load.record!.text, '新的nihao');
    expect(store.clears, greaterThanOrEqualTo(1));
  });

  testWidgets('failed send restores the draft text into the store', (t) async {
    final w = await openExisting(t);
    await mount(t, w);
    await t.showKeyboard(find.byKey(const Key('chat-draft')));
    edit(t, const TextEditingValue(
        text: '失败也要保住', selection: TextSelection.collapsed(offset: 6)));
    await t.pump(ChatWorkspace.draftSaveDebounce);
    await t.pump();
    late Future<void> pending;
    await t.runAsync(() async {
      pending = w.send();
      await gateway.waitFor(1);
    });
    gateway.results.single.complete(const ChatTurnResult(
        outcome: ChatTurnOutcome.failed, error: 'controlled failure'));
    await t.runAsync(() => pending);
    await t.pumpAndSettle();
    w.suspend();
    await t.pump();
    expect(w.draft, '失败也要保住');
    final scope = FormalDraftScope(
        sessionId: w.chat!.sessionId, storyLineId: defaultStoryLineId);
    final load = await t.runAsync(() => store.load(scope));
    expect(load!.record!.text, '失败也要保住');
  });

  testWidgets('preview-to-formal handoff clears the preview scope', (t) async {
    final w = await preparePreview(t);
    await mount(t, w);
    await t.showKeyboard(find.byKey(const Key('chat-draft')));
    edit(t, const TextEditingValue(
        text: '将成为首句', selection: TextSelection.collapsed(offset: 5)));
    await t.pump(ChatWorkspace.draftSaveDebounce);
    await t.pump();
    expect(store.saves, 1);
    late Future<void> pending;
    await t.runAsync(() async {
      pending = w.send();
      await gateway.waitFor(1);
    });
    gateway.results.single
        .complete(const ChatTurnResult(outcome: ChatTurnOutcome.committed));
    await t.runAsync(() => pending);
    await t.pumpAndSettle();
    expect(w.isPreview, isFalse);
    final load = await t.runAsync(() => store.load(previewScope()));
    expect(load!.record, isNull, reason: '预览草稿已固化为首句，作用域应清除');
  });

  testWidgets('save failure keeps text, flags state and shows inline hint',
      (t) async {
    final scripted = _ScriptedStore(memory);
    final w = await openExisting(t, draftStore: scripted);
    await mount(t, w);
    await t.showKeyboard(find.byKey(const Key('chat-draft')));
    edit(t, const TextEditingValue(
        text: '失败也要看得见', selection: TextSelection.collapsed(offset: 7)));
    await t.pump(ChatWorkspace.draftSaveDebounce);
    await t.pump();
    expect(scripted.pending.length, 1);
    scripted.pending.single.fail();
    await t.pump();
    expect(w.draft, '失败也要看得见', reason: '失败不清空草稿');
    expect(w.draftSaveFailed, isTrue);
    expect(find.textContaining('草稿未保存'), findsOneWidget);
    expect(w.takeDraftNotice(), isNull);
  });

  testWidgets('stale committed receipt cannot clear the unsaved state',
      (t) async {
    final scripted = _ScriptedStore(memory);
    final w = await openExisting(t, draftStore: scripted);
    await mount(t, w);
    await t.showKeyboard(find.byKey(const Key('chat-draft')));
    edit(t, const TextEditingValue(
        text: '版本一', selection: TextSelection.collapsed(offset: 3)));
    await t.pump(ChatWorkspace.draftSaveDebounce);
    await t.pump();
    edit(t, const TextEditingValue(
        text: '版本一之二', selection: TextSelection.collapsed(offset: 5)));
    await t.pump(ChatWorkspace.draftSaveDebounce);
    await t.pump();
    expect(scripted.pending.length, 2);
    // 新版本写入失败置位；随后旧版本成功回执到达——不得撤销状态。
    scripted.pending[1].fail();
    await t.pump();
    expect(w.draftSaveFailed, isTrue);
    scripted.pending[0].commit();
    await t.pump();
    expect(w.draftSaveFailed, isTrue,
        reason: '过期成功回执不能认定当前版本已保存');
    expect(find.textContaining('草稿未保存'), findsOneWidget);
  });

  testWidgets('current-version commit after recovery clears the hint',
      (t) async {
    final scripted = _ScriptedStore(memory);
    final w = await openExisting(t, draftStore: scripted);
    await mount(t, w);
    await t.showKeyboard(find.byKey(const Key('chat-draft')));
    edit(t, const TextEditingValue(
        text: '恢复后重试', selection: TextSelection.collapsed(offset: 5)));
    await t.pump(ChatWorkspace.draftSaveDebounce);
    await t.pump();
    scripted.pending.single.fail();
    await t.pump();
    expect(w.draftSaveFailed, isTrue);
    // 用户继续编辑 → 去抖重试 → 当前版本 committed → 状态撤销。
    edit(t, const TextEditingValue(
        text: '恢复后重试成功', selection: TextSelection.collapsed(offset: 7)));
    await t.pump(ChatWorkspace.draftSaveDebounce);
    await t.pump();
    expect(scripted.pending.length, 2);
    scripted.pending.last.commit();
    await t.pump();
    expect(w.draftSaveFailed, isFalse);
    // 状态翻转的 notify 触发的重建排在微任务之后，补一帧等渲染。
    await t.pump();
    expect(find.textContaining('草稿未保存'), findsNothing);
  });

  testWidgets('corrupted preview record surfaces a one-time notice',
      (t) async {
    await t.runAsync(() async => memory.injectCorruption(previewScope()));
    final w = await preparePreview(t);
    expect(w.draft, isEmpty);
    expect(w.takeDraftNotice(), isNotNull);
    expect(w.takeDraftNotice(), isNull, reason: '提示只出现一次');
  });

  testWidgets('corrupt-entry notice renders as a SnackBar on mount',
      (t) async {
    await t.runAsync(() async => memory.injectCorruption(previewScope()));
    final w = await preparePreview(t);
    await mount(t, w);
    await t.pump();
    expect(find.byType(SnackBar), findsOneWidget,
        reason: '挂载后主动消费的提示应进入组件树');
    expect(find.textContaining('无法读取'), findsOneWidget);
  });
}
