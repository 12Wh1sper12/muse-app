import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_draft_file_store.dart';
import 'package:muse_app/application/chat_draft_store.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/application/chat_verified_draft_store.dart';
import 'package:muse_app/application/chat_recovery_store.dart';
import 'package:muse_app/core/chat/chat_recovery_identity.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/models.dart';
import 'support/session_isolation_fixture.dart';

/// M2-6A：故事线切换安全（F-A1/A2/A3/A4）。真实文件 SQLite、真实文件
/// DraftStore、受控 HTTP/SSE 与网关故障注入；无外部模型服务。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const storage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late Directory dir;
  late HttpServer server;
  late ApiClient api;
  late ChatDraftStore draftStore;
  Completer<void>? holdGate;
  late String a, b, sid, lineB;
  HttpOverrides? previous;
  final bodies = <String>[];
  final workspaces = <ChatWorkspace>[];

  Future<ChatWorkspace> open(
          {ChatGateway? gateway,
          ChatDraftStore? store,
          Future<void> Function(String, String)? switchLineCommand}) async =>
      await ChatWorkspace.open(api, sid, [a, b],
          versionHistory: MessageVersionHistory(Engine.instance.db),
          gateway: gateway,
          switchLineCommand: switchLineCommand,
          draftStore: store ?? draftStore);

  setUp(() async {
    previous = HttpOverrides.current;
    HttpOverrides.global = null;
    dir = await Directory.systemTemp.createTemp('muse-m26a-');
    await Engine.initForTesting(filePath: '${dir.path}/m26a.db');
    api = legacyChatApi(Engine.instance.db);
    bodies.clear();
    holdGate = null;
    draftStore = ChatDraftFileStore('${dir.path}/drafts');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      bodies.add(await utf8.decoder.bind(request).join());
      final gate = holdGate;
      if (gate != null) await gate.future;
      request.response.headers.contentType =
          ContentType('text', 'event-stream');
      request.response.write('data: ${jsonEncode({
            'choices': [
              {
                'delta': {'content': 'M26A_REPLY_${bodies.length}'}
              }
            ]
          })}\n\n');
      request.response.write(
          'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n');
      await request.response.close();
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, (call) async {
      final key = (call.arguments as Map?)?['key'];
      return key == 'base_url_m26alocal'
          ? 'http://127.0.0.1:${server.port}/v1'
          : key == 'default_model'
              ? 'mock:m26a'
              : null;
    });
    Future<String> card(String name) async => (await api.createCard({
          'name': name,
          'description': 'M26A_${name}_REV0',
          'first_mes': '',
          'default_model_id': 'm26alocal:actor'
        }))['id'] as String;
    a = await card('A');
    b = await card('B');
    sid = (await api.createSession(mode: 'group', memberIds: [a, b])).id;
    lineB = await api.createStoryLineInSession(sid, '支线');
  });

  tearDown(() async {
    for (final w in workspaces) {
      w.dispose();
      await w.store?.flush();
    }
    workspaces.clear();
    await draftStore.flush();
    await server.close(force: true);
    await Engine.instance.db.close();
    Engine.reset();
    HttpOverrides.global = previous;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, null);
    await dir.delete(recursive: true);
  });

  Future<ChatDraftRecord?> recordOf(String line) => draftStore
      .load(FormalDraftScope(sessionId: sid, storyLineId: line))
      .then((load) => load.record);

  Future<void> until(Future<bool> Function() predicate) async {
    for (var i = 0; i < 400 && !await predicate(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(await predicate(), isTrue);
  }

  Future<void> saveDraft(String line, String text) async {
    await draftStore.save(ChatDraftRecord(
        scope: FormalDraftScope(sessionId: sid, storyLineId: line),
        text: text,
        editSerial: 10,
        updatedAt: DateTime.now()));
  }

  Future<Map<String, String>> draftBytes() async => {
        for (final f
            in Directory('${dir.path}/drafts').listSync().whereType<File>())
          f.path: base64Encode(await f.readAsBytes()),
      };

  test('两条线消息隔离；A→B→A 草稿逐字符恢复；B 空草稿不残留 A 文本', () async {
    final w = await open();
    workspaces.add(w);
    w.updateDraft('开场第一条');
    await w.send();
    expect(bodies, hasLength(1));
    final mainLine = w.chat!.state.storyLineId;
    expect(w.chat!.state.messages, isNotEmpty);

    w.updateDraft('A线草稿ABC甲乙丙');
    expect(await w.switchStoryLine(lineB), ChatLineSwitchResult.done);
    expect(w.chat!.state.storyLineId, lineB);
    expect(w.draft, '', reason: 'F-A2：B 无草稿时输入框必须为空');
    expect(
        w.chat!.state.messages.where((m) => m.content.contains('M26A_REPLY')),
        isEmpty,
        reason: '主线消息不得出现在支线');
    expect((await recordOf(mainLine))?.text, 'A线草稿ABC甲乙丙');

    w.updateDraft('B线草稿XYZ丁戊己');
    expect(await w.switchStoryLine(mainLine), ChatLineSwitchResult.done);
    expect(w.draft, 'A线草稿ABC甲乙丙', reason: '逐字符恢复 A 线草稿');
    expect(w.chat!.state.messages, isNotEmpty);
    expect((await recordOf(lineB))?.text, 'B线草稿XYZ丁戊己');

    expect(await w.switchStoryLine(lineB), ChatLineSwitchResult.done);
    expect(w.draft, 'B线草稿XYZ丁戊己');
  });

  test('未完成去抖的最新输入在切换前获得可靠回执', () async {
    final w = await open();
    workspaces.add(w);
    final mainLine = w.chat!.state.storyLineId;
    w.updateDraft('尚未去抖的最新输入');
    // 不等待 600ms 去抖，立即切换；预冲刷必须先拿到回执。
    expect(await w.switchStoryLine(lineB), ChatLineSwitchResult.done);
    expect((await recordOf(mainLine))?.text, '尚未去抖的最新输入');
    expect(await w.switchStoryLine(mainLine), ChatLineSwitchResult.done);
    expect(w.draft, '尚未去抖的最新输入');
  });

  test('旧线保存失败中止切换：数据库不动、输入保留、失败可见（F-A1）', () async {
    final failing = _AlwaysFailSaveStore(draftStore);
    final w = await open(store: failing);
    workspaces.add(w);
    w.updateDraft('要保住的输入');
    final before = await api.getStoryLineState(sid);
    expect(await w.switchStoryLine(lineB), ChatLineSwitchResult.draftFailed);
    expect((await api.getStoryLineState(sid)).currentId, before.currentId,
        reason: '切换写从未执行');
    expect(w.chat!.state.storyLineId, before.currentId);
    expect(w.draft, '要保住的输入', reason: '编辑器不清空，文本与状态保留');
    expect(w.draftSaveFailed, isTrue);
    expect(w.error, contains('未能保存'));
  });

  test('数据库已切换、refresh 失败：不确定态反馈与安全重读（F-A4）', () async {
    final flaky = _FlakyGateway(ApiChatGateway(api));
    final w = await open(gateway: flaky);
    workspaces.add(w);
    final mainLine = w.chat!.state.storyLineId;
    w.updateDraft('A文本待迁移');
    flaky.failHistory = true;
    expect(
        await w.switchStoryLine(lineB), ChatLineSwitchResult.refreshUncertain);
    expect((await api.getStoryLineState(sid)).currentId, lineB,
        reason: '数据库事务确已提交');
    expect(w.chat!.state.ready, isFalse, reason: '页面未核实即不可发送');
    // refresh 的 loadStoryLines 已按数据库真相更新线 ID，迁移随之完成：
    // A 文本已带回执落在 A 作用域，输入框收养 B 自己的（空）草稿。
    expect(w.draft, '', reason: '归属正确：显示的是 B 线草稿，不是 A 文本残留');
    expect((await recordOf(mainLine))?.text, 'A文本待迁移', reason: '不确定态不丢 A 草稿');
    expect(w.error, contains('尚未完成核实'));

    flaky.failHistory = false;
    await w.retry(); // Workspace 核实数据库、草稿和群聊锚点，不重复切换写
    expect(w.chat!.state.ready, isTrue);
    expect(w.chat!.state.storyLineId, lineB);
    expect(w.draft, '', reason: '重读收敛后仍为 B 线草稿（空）');
    expect((await recordOf(mainLine))?.text, 'A文本待迁移');
    expect((await api.getStoryLineState(sid)).currentId, lineB);
    expect(w.canSend, isTrue);
    expect(w.groupAnchor?.line, lineB);
  });

  test('迟到的旧序号写不能覆盖新线记录', () async {
    final w = await open();
    workspaces.add(w);
    final mainLine = w.chat!.state.storyLineId;
    w.updateDraft('v1');
    expect(await w.switchStoryLine(lineB), ChatLineSwitchResult.done);
    w.updateDraft('B线内容');
    await until(() async => (await recordOf(lineB))?.text == 'B线内容');
    // 模拟旧线迟到的低序号写（旧作用域、旧序号）。
    await draftStore.save(ChatDraftRecord(
        scope: FormalDraftScope(sessionId: sid, storyLineId: mainLine),
        text: 'v1',
        editSerial: 1,
        updatedAt: DateTime.now()));
    expect((await recordOf(lineB))?.text, 'B线内容', reason: '跨作用域文件隔离，旧写不触达新线');
    expect((await recordOf(mainLine))?.text, 'v1');
  });

  test('正式群聊自动轮次与切换互斥：等待/生成都拒绝，显式停止后才可切换', () async {
    final w = await open();
    workspaces.add(w);
    w.updateDraft('auto 前的首条');
    await w.send();
    final mainLine = w.chat!.state.storyLineId;
    w.updateDraft('自动期间保留的草稿');
    await until(() async => (await recordOf(mainLine))?.text == w.draft);
    final beforeFiles = await draftBytes();
    w.chat!.toggleAutoMode();
    expect(w.chat!.state.autoMode, isTrue);
    // M2-5 lockAutomaticInteractions：正式群聊自动间隔也持锁；
    // 通用旧 Controller.beginInteraction 的暂停语义不在本轮修改范围。
    expect(await w.switchStoryLine(lineB), ChatLineSwitchResult.notAllowed);
    expect(w.chat!.state.storyLineId, mainLine);
    expect((await api.getStoryLineState(sid)).currentId, mainLine);
    expect(w.draft, '自动期间保留的草稿');
    expect(await draftBytes(), beforeFiles);
    expect(w.chat!.state.autoMode, isTrue, reason: '拒绝入口不暂停自动');
    final count = bodies.length;
    holdGate = Completer<void>();
    final inFlight = w.chat!.autoTick();
    await until(() async => bodies.length == count + 1); // 请求已到达并被挂起
    expect(w.chat!.state.busy, isTrue);
    expect(await w.switchStoryLine(lineB), ChatLineSwitchResult.notAllowed,
        reason: '生成中不得切换故事线');
    expect(w.chat!.state.autoMode, isTrue);
    expect((await api.getStoryLineState(sid)).currentId, mainLine);
    expect(w.draft, '自动期间保留的草稿');
    expect(await draftBytes(), beforeFiles);
    w.chat!.stop(); // 用户明确停止
    holdGate!.complete();
    await inFlight;
    expect(bodies.length, count + 1, reason: '仅一次生成请求，切换未触发新请求');
    expect(w.chat!.state.autoMode, isFalse);
    expect(await w.switchStoryLine(lineB), ChatLineSwitchResult.done);
    expect((await recordOf(mainLine))?.text, '自动期间保留的草稿');
  });

  test('目标线读取失败：保留两线原始文件，阻止发送/继续/自动，重试只重读', () async {
    await saveDraft(lineB, 'B原始草稿');
    final fault = _LoadFaultStore(draftStore)..failLine = lineB;
    Map<String, String>? receiptFiles;
    fault.beforeFailure = () async {
      receiptFiles ??= await draftBytes();
    };
    var writes = 0;
    final w = await open(
        store: fault,
        switchLineCommand: (sid, line) async {
          writes++;
          await api.switchStoryLineInSession(sid, line);
        });
    workspaces.add(w);
    final main = w.chat!.state.storyLineId;
    w.updateDraft('A原始草稿');
    await until(() async => (await recordOf(main))?.text == 'A原始草稿');
    final originalB = (await draftBytes())
        .entries
        .singleWhere((e) => e.key.contains(lineB))
        .value;
    expect(
        await w.switchStoryLine(lineB), ChatLineSwitchResult.draftUnverified);
    expect((await api.getStoryLineState(sid)).currentId, lineB);
    expect(w.chat!.state.storyLineId, lineB, reason: '不伪称数据库回滚');
    expect(w.draft, 'A原始草稿', reason: '旧线输入仅保留供核对，不写进 B');
    expect(w.recoveryBlocked, isTrue);
    expect(w.canSend, isFalse);
    expect(w.error, contains('暂不能发送'));
    await w.send();
    await w.chat!.send();
    await w.chat!.continueConversation();
    w.chat!.toggleAutoMode();
    await w.chat!.autoTick();
    expect(bodies, isEmpty);
    await w.retry(); // 故障未解除，重试仍安全失败
    expect(w.canSend, isFalse);
    expect(await draftBytes(), receiptFiles);
    expect(
        receiptFiles!.entries.singleWhere((e) => e.key.contains(lineB)).value,
        originalB);
    expect(writes, 1);
    fault.failLine = null;
    await w.retry();
    expect(w.draft, 'B原始草稿');
    expect(w.canSend, isTrue);
    expect(w.groupAnchor?.line, lineB);
    expect(writes, 1, reason: '不重放已经提交的切换');
    expect(await draftBytes(), receiptFiles);
  });

  test('真实绑定身份不匹配：不删除锚点，恢复数据库身份后可重读 B 草稿', () async {
    final recovery = ChatRecoveryStore('${dir.path}/recovery');
    final verified = ChatVerifiedDraftStore(
        draftStore, recovery, ChatRecoveryIdentity(Engine.instance.db),
        directoryPath: '${dir.path}/drafts');
    final db = Engine.instance.db;
    final original = await (db.select(db.conversations)
          ..where((t) => t.id.equals(sid)))
        .getSingle();
    await verified.save(ChatDraftRecord(
        scope: FormalDraftScope(sessionId: sid, storyLineId: lineB),
        text: 'B绑定原草稿',
        editSerial: 10,
        updatedAt: DateTime.now()));
    final key =
        'binding:${FormalDraftScope(sessionId: sid, storyLineId: lineB).key}';
    final anchorBytes = await recovery.fileFor(key).readAsBytes();
    final w = await open(store: verified);
    workspaces.add(w);
    w.updateDraft('A绑定原草稿');
    Map<String, String>? receiptFiles;
    // 在旧线可靠保存后、目标线读取前模拟外部数据库身份变化。
    final fault = _IdentityMutationStore(verified, () async {
      receiptFiles = await draftBytes();
      await db.customStatement(
          'UPDATE conversations SET created_at = created_at + 1 WHERE id = ?',
          [sid]);
    }, lineB);
    w.dispose();
    workspaces.remove(w);
    final fresh = await open(store: fault);
    workspaces.add(fresh);
    expect(await fresh.switchStoryLine(lineB),
        ChatLineSwitchResult.draftUnverified);
    expect(fresh.recoveryBlocked, isTrue);
    expect(fresh.canSend, isFalse);
    expect((await api.getStoryLineState(sid)).currentId, lineB);
    expect(await draftBytes(), receiptFiles);
    expect(await recovery.fileFor(key).readAsBytes(), anchorBytes);
    // 恢复故障注入修改的数据库身份；锚点始终保留，不人工删锚。
    await db.customStatement(
        'UPDATE conversations SET created_at = ? WHERE id = ?',
        [original.createdAt.millisecondsSinceEpoch ~/ 1000, sid]);
    await fresh.retry();
    expect(fresh.canSend, isTrue);
    expect(fresh.draft, 'B绑定原草稿');
    expect(await recovery.fileFor(key).readAsBytes(), anchorBytes);
    expect(await draftBytes(), receiptFiles);
  });

  test('切换事务提交前失败：核实旧线未变，保留输入并允许新意图重试', () async {
    var fail = true, writes = 0;
    final w = await open(switchLineCommand: (sid, line) async {
      writes++;
      if (fail) {
        await Engine.instance.db.transaction(() async {
          await api.switchStoryLineInSession(sid, line);
          throw StateError('transaction abort before commit');
        });
      } else {
        await api.switchStoryLineInSession(sid, line);
      }
    });
    workspaces.add(w);
    final old = w.chat!.state.storyLineId;
    w.updateDraft('事务失败原输入');
    expect(await w.switchStoryLine(lineB), ChatLineSwitchResult.notApplied);
    expect((await api.getStoryLineState(sid)).currentId, old);
    expect(w.chat!.state.storyLineId, old);
    expect(w.draft, '事务失败原输入');
    expect(w.error, contains('未能保存'));
    expect(w.canSend, isTrue);
    fail = false;
    expect(await w.switchStoryLine(lineB), ChatLineSwitchResult.done);
    expect(writes, 2);
  });

  test('数据库已提交但回执抛错：不得报告成功，核实重试不重复写', () async {
    var writes = 0;
    await saveDraft(lineB, 'B回执丢失草稿');
    final w = await open(switchLineCommand: (sid, line) async {
      writes++;
      await api.switchStoryLineInSession(sid, line);
      throw const SocketException('receipt lost after commit');
    });
    workspaces.add(w);
    w.updateDraft('A回执原输入');
    expect(
        await w.switchStoryLine(lineB), ChatLineSwitchResult.refreshUncertain);
    expect((await api.getStoryLineState(sid)).currentId, lineB);
    expect(w.canSend, isFalse);
    await w.retry();
    expect(w.canSend, isTrue);
    expect(w.draft, 'B回执丢失草稿');
    expect(writes, 1);
  });

  test('数据库已提交但刷新列表为空：阻止发送，列表恢复后只重读', () async {
    final gateway = _FlakyGateway(ApiChatGateway(api));
    var writes = 0;
    final w = await open(
        gateway: gateway,
        switchLineCommand: (sid, line) async {
          writes++;
          await api.switchStoryLineInSession(sid, line);
          gateway.emptyLines = true;
        });
    workspaces.add(w);
    w.updateDraft('A空列表原输入');
    expect(
        await w.switchStoryLine(lineB), ChatLineSwitchResult.refreshUncertain);
    expect(w.chat!.state.storyLines, isEmpty);
    expect(w.canSend, isFalse);
    expect((await api.getStoryLineState(sid)).currentId, lineB);
    gateway.emptyLines = false;
    await w.retry();
    expect(w.canSend, isTrue);
    expect(w.draft, '');
    expect(writes, 1);
  });

  test('已按原协议隔离的 corrupted 草稿可按空记录收养，并保留原始坏文件', () async {
    final w = await open();
    workspaces.add(w);
    await saveDraft(lineB, 'B将损坏的测试草稿');
    final file =
        Directory('${dir.path}/drafts').listSync().whereType<File>().single;
    await file.writeAsString('{invalid draft');
    w.updateDraft('A腐坏场景输入');
    expect(await w.switchStoryLine(lineB), ChatLineSwitchResult.done);
    expect(w.draft, '');
    expect(w.canSend, isTrue);
    expect(w.takeDraftNotice(), contains('原文件已保留'));
    expect(
        await Future.wait(Directory('${dir.path}/drafts')
            .listSync()
            .whereType<File>()
            .map((f) => f.readAsString())),
        contains('{invalid draft'));
  });

  test('群聊切线后身份锚点重导；带外成员变化按新锚拒绝（F-A3）', () async {
    final w = await open();
    workspaces.add(w);
    w.updateDraft('hi');
    await w.send();
    expect(w.groupAnchor?.line, w.chat!.state.storyLineId);
    expect(await w.switchStoryLine(lineB), ChatLineSwitchResult.done);
    expect(w.groupAnchor?.line, lineB, reason: '身份哈希含线ID，锚点须随线更新');

    await api.updateSessionMembers(sid, [a]); // 带外成员变化
    w.updateDraft('should be rejected');
    await w.send();
    expect(bodies, hasLength(1), reason: '被拒请求不新增 HTTP；仅首条 send 的 1 次');
    expect(w.chat!.state.feedback!.error, isTrue);
    expect(w.chat!.state.feedback!.message, contains('成员'));
    expect(w.draft, 'should be rejected');
  });

  test('切线后单成员 group 的原回复 revision 守卫仍有效（M2-5 保持）', () async {
    final w = await open();
    workspaces.add(w);
    expect(await w.switchStoryLine(lineB), ChatLineSwitchResult.done);
    w.updateDraft('line b first');
    await w.send();
    final reply = w.chat!.state.lastAiMessage!;
    final binding = (await api.getSessionBindings(sid))[a]!;
    await api.updateCard(a, {'description': 'M26A_A_REV1'});
    final versions = await api.sessionCardVersions(sid);
    final target = versions.firstWhere((v) => v.cardId == a);
    await api.upgradeSessionCard(sid, a,
        expectedRevisionId: binding,
        targetRevisionId: target.currentRevisionId!);
    w.dispose();
    workspaces.remove(w);

    final fresh = await open();
    workspaces.add(fresh);
    expect(fresh.chat!.state.storyLineId, lineB);
    expect(fresh.chat!.group, isTrue);
    final row =
        (await Engine.instance.db.select(Engine.instance.db.messages).get())
            .firstWhere((r) => r.id == reply.messageId);
    expect(jsonDecode(row.provenance!)['card_revision_id'], binding);
    await fresh.chat!.regenerate(reply);
    expect(bodies, hasLength(1), reason: '失效修订的重写不得发起新请求');
    expect(fresh.chat!.state.feedback!.message, contains('无法核实原回复的角色修订'));
  });

  test('强杀等价（销毁重开）后恢复真实故事线与各线草稿', () async {
    final w = await open();
    final mainLine = w.chat!.state.storyLineId;
    w.updateDraft('主线留存');
    expect(await w.switchStoryLine(lineB), ChatLineSwitchResult.done);
    w.updateDraft('支线留存');
    w.dispose();

    final fresh = await open();
    workspaces.add(fresh);
    expect(fresh.chat!.state.storyLineId, lineB);
    expect(fresh.draft, '支线留存');
    expect((await recordOf(mainLine))?.text, '主线留存');
    expect(await fresh.switchStoryLine(mainLine), ChatLineSwitchResult.done);
    expect(fresh.draft, '主线留存');
  });
}

class _LoadFaultStore extends _AlwaysFailSaveStore {
  String? failLine;
  Future<void> Function()? beforeFailure;
  _LoadFaultStore(super.inner);
  @override
  Future<ChatDraftSaveOutcome> save(ChatDraftRecord r) => inner.save(r);
  @override
  Future<ChatDraftLoad> load(ChatDraftScope scope) async {
    if (scope is FormalDraftScope && scope.storyLineId == failLine) {
      await beforeFailure?.call();
      throw const FileSystemException('injected unavailable storage');
    }
    return inner.load(scope);
  }
}

class _IdentityMutationStore extends _LoadFaultStore {
  final Future<void> Function() mutate;
  final String target;
  bool mutated = false;
  _IdentityMutationStore(super.inner, this.mutate, this.target);
  @override
  Future<ChatDraftLoad> load(ChatDraftScope scope) async {
    if (!mutated && scope is FormalDraftScope && scope.storyLineId == target) {
      mutated = true;
      await mutate();
    }
    return super.load(scope);
  }
}

/// 让全部 save 失败的注入存储（F-A1）。
class _AlwaysFailSaveStore implements ChatDraftStore {
  final ChatDraftStore inner;
  _AlwaysFailSaveStore(this.inner);
  @override
  Future<ChatDraftLoad> load(ChatDraftScope scope) => inner.load(scope);
  @override
  Future<ChatDraftSaveOutcome> save(ChatDraftRecord record) async =>
      throw const FileSystemException('disk full');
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

/// 真实 ApiChatGateway 之上的 refresh 读路径故障注入（F-A4）。
class _FlakyGateway extends ChatGateway {
  final ApiChatGateway inner;
  bool failHistory = false;
  bool emptyLines = false;
  _FlakyGateway(this.inner);
  @override
  Future<ChatMetadata> loadMetadata(String sid, List<String> ids) =>
      inner.loadMetadata(sid, ids);
  @override
  Future<StoryLineState> loadStoryLines(String sid) async {
    final real = await inner.loadStoryLines(sid);
    return emptyLines
        ? StoryLineState(currentId: real.currentId, lines: [])
        : real;
  }

  @override
  Future<ChatHistory> loadHistory(String sid, String line) async {
    if (failHistory) throw const SocketException('refresh path down');
    return inner.loadHistory(sid, line);
  }

  @override
  Future<ChatTurnResult> generate(ChatTurnRequest request, ChatCancellation c,
          void Function(ChatEvent) onEvent) =>
      inner.generate(request, c, onEvent);
  @override
  Future<ChatTurnResult> reconcile(
          ChatTurnRequest request, ChatTurnResult prior) =>
      inner.reconcile(request, prior);
  @override
  Future<void> edit(String sid, String line, String mid, String content) =>
      inner.edit(sid, line, mid, content);
  @override
  Future<void> delete(String sid, String line, String mid) =>
      inner.delete(sid, line, mid);
  @override
  Future<void> switchVersion(String sid, String line, String g, int i) =>
      inner.switchVersion(sid, line, g, i);
  @override
  Future<Trace?> trace(String sid, String line, String mid) =>
      inner.trace(sid, line, mid);
}
