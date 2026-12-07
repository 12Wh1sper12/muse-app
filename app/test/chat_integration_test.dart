import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_author_notes.dart';
import 'package:muse_app/application/chat_configuration.dart';
import 'package:muse_app/application/chat_draft_store.dart';
import 'package:muse_app/application/chat_reading_preferences.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'support/chat_integration_harness.dart';
import 'support/session_isolation_fixture.dart';

class HeldConfiguration extends ChatConfigurationAccess {
  final entered = Completer<void>(), gate = Completer<void>();
  HeldConfiguration(super.api);
  @override
  Future<void> writeParams(String sid, ChatParams params) async {
    entered.complete();
    await gate.future;
    await super.writeParams(sid, params);
  }
}

class FaultConfig extends ChatConfigurationAccess {
  ConfigurationField? fail, lost;
  bool unreadable = false;
  final attempts = <ConfigurationField>[];
  FaultConfig(super.api);
  @override
  Future<String> model(String sid) async {
    if (unreadable) throw const FileSystemException('M26D read unavailable');
    return super.model(sid);
  }

  @override
  Future<void> writeModel(String sid, String value) async {
    attempts.add(ConfigurationField.model);
    if (fail == ConfigurationField.model) throw StateError('M26D before write');
    await super.writeModel(sid, value);
  }

  @override
  Future<void> writeParams(String sid, ChatParams value) async {
    attempts.add(ConfigurationField.params);
    if (fail == ConfigurationField.params) {
      throw StateError('M26D before write');
    }
    await super.writeParams(sid, value);
  }

  @override
  Future<void> committed(ConfigurationField f) async {
    if (lost == f) {
      lost = null;
      unreadable = true;
      throw StateError('M26D committed receipt missing');
    }
  }
}

class FailedNotes extends ChatAuthorNotesAccess {
  FailedNotes(super.api);
  @override
  Future<List<String>> write(String sid, String value) async =>
      throw StateError('M26D notes before write');
}

class UnavailableDraft implements ChatDraftStore {
  final ChatDraftStore inner;
  String? failLine;
  UnavailableDraft(this.inner);
  @override
  Future<ChatDraftLoad> load(ChatDraftScope s) {
    if (s is FormalDraftScope && s.storyLineId == failLine) {
      throw StateError('M26D disk unavailable');
    }
    return inner.load(s);
  }

  @override
  Future<ChatDraftSaveOutcome> save(ChatDraftRecord r) => inner.save(r);
  @override
  Future<void> clear(ChatDraftScope s, {required int serial}) =>
      inner.clear(s, serial: serial);
  @override
  Future<void> clearSession(String s, {required int serial}) =>
      inner.clearSession(s, serial: serial);
  @override
  Future<void> clearCard(String s, {required int serial}) =>
      inner.clearCard(s, serial: serial);
  @override
  Future<void> clearAll() => inner.clearAll();
  @override
  Future<void> flush() => inner.flush();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late IntegrationHarness h;
  setUp(() async {
    h = IntegrationHarness();
    await h.integrate();
  });
  tearDown(() async => h.close());
  test('D1 在途配置关闭不能提前释放原锁让切线或作者编辑穿入事务窗口', () async {
    h.w.updateDraft('M26D A unsaved draft');
    final access = HeldConfiguration(h.api);
    h.gates.add(access.gate);
    final editor = (await h.w.openConfiguration(access: access))!;
    await editor.load();
    editor.editParam('temperature', .72);
    final saving = editor.save(ConfigurationField.params);
    await access.entered.future;
    expect(await editor.save(ConfigurationField.params),
        ConfigurationResult.notAllowed,
        reason: '被拒绝的重入save不能覆盖原在途Future');
    var released = false;
    final closing = editor.close().then((_) => released = true);
    await Future<void>.delayed(Duration.zero);
    try {
      expect(released, isFalse, reason: '原事务未结算，关闭仍应持原Controller锁');
      expect(h.w.canSend, isFalse);
      expect(
          await h.w.switchStoryLine(h.lineB), ChatLineSwitchResult.notAllowed);
      expect(await h.w.openAuthorNotes(), isNull);
    } finally {
      access.gate.complete();
      await saving;
      await closing;
    }
    expect((await h.api.getChatParams(h.sid)).temperature, isNull);
    expect(h.w.draft, 'M26D A unsaved draft');
    expect((await h.api.getStoryLineState(h.sid)).currentId, 'main');
    expect(h.bodies, isEmpty);
  });

  test('D1 A未落盘草稿经世界书和模型保存后B往返隔离，消息与绑定保持', () async {
    h.w.updateDraft('A尚未去抖保存的中文草稿');
    final books = (await h.w.openConfiguration(worldbooksOnly: true))!;
    await books.load();
    books.selectBook(h.book, true);
    expect(await h.w.switchStoryLine(h.lineB), ChatLineSwitchResult.notAllowed);
    expect(await books.save(ConfigurationField.worldbooks),
        ConfigurationResult.saved);
    await books.close();
    final models = (await h.w.openConfiguration())!;
    await models.load();
    models.selectModel('m26cwire:alternate');
    expect(
        await models.save(ConfigurationField.model), ConfigurationResult.saved);
    await models.close();
    expect(h.w.draft, 'A尚未去抖保存的中文草稿');
    expect(await h.w.switchStoryLine(h.lineB), ChatLineSwitchResult.done);
    expect(h.w.draft, isEmpty);
    h.w.updateDraft('B独立草稿');
    expect(await h.w.switchStoryLine('main'), ChatLineSwitchResult.done);
    expect(h.w.draft, 'A尚未去抖保存的中文草稿');
    expect((await h.draft(h.lineB))!.text, 'B独立草稿');
    expect(await h.api.getModelOverride(h.sid), 'm26cwire:alternate');
    expect(await h.api.getSessionWorldbookIds(h.sid), [h.book]);
    expect(h.w.groupAnchor!.line, 'main');
    expect(h.bodies, isEmpty);
    expect(await h.userMessages(), isEmpty);
  });

  test('D2 笔记失败不改世界书sticky和未知模型参数，后续粒度保存互不覆盖', () async {
    final db = Engine.instance.db;
    await (db.update(db.conversations)..where((t) => t.id.equals(h.sid))).write(
        const ConversationsCompanion(
            worldbookState: Value('{"sticky":{"x":3}}'),
            params:
                Value('{"future":{"nested":[null,true,7]},"temperature":0.4}'),
            gameEngineConfig: Value(
                '{"config_overrides":{"choices_enabled":true},"runtime":{"director":{"world_state":"D WORLD","future":7,"author_notes":"D BASE"},"sibling":{"keep":true}}}')));
    h.w.updateDraft('D2保留草稿');
    final notes = (await h.w.openAuthorNotes(access: FailedNotes(h.api)))!;
    await notes.load();
    notes.edit('D2失败编辑');
    await notes.save();
    expect(notes.result, AuthorNotesResult.failed);
    expect(await h.w.openConfiguration(), isNull);
    await notes.close();
    final books = (await h.w.openConfiguration(worldbooksOnly: true))!;
    await books.load();
    books.selectBook(h.book, true);
    await books.save(ConfigurationField.worldbooks);
    await books.close();
    final config = (await h.w.openConfiguration())!;
    await config.load();
    config.editParam('max_tokens', 333);
    await config.save(ConfigurationField.params);
    await config.close();
    final next = (await h.w.openAuthorNotes())!;
    await next.load();
    next.edit('D SAVED');
    await next.save();
    await next.close();
    final row = await (db.select(db.conversations)
          ..where((t) => t.id.equals(h.sid)))
        .getSingle();
    expect(row.worldbookState, '{"sticky":{"x":3}}');
    expect(jsonDecode(row.params!)['future'], {
      'nested': [null, true, 7]
    });
    expect((jsonDecode(row.gameEngineConfig!)['runtime'] as Map), {
      'director': {
        'world_state': 'D WORLD',
        'future': 7,
        'author_notes': 'D SAVED'
      },
      'sibling': {'keep': true}
    });
    expect(h.w.draft, 'D2保留草稿');
    expect(await h.userMessages(), isEmpty);
    expect(h.bodies, isEmpty);
  });

  test('D2 模型成功参数写前失败分别反馈，回执未知只读核对不重写', () async {
    final fault = FaultConfig(h.api);
    final editor = (await h.w.openConfiguration(access: fault))!;
    await editor.load();
    editor.selectModel('m26cwire:alternate');
    expect(
        await editor.save(ConfigurationField.model), ConfigurationResult.saved);
    fault.fail = ConfigurationField.params;
    editor.editParam('temperature', .67);
    expect(await editor.save(ConfigurationField.params),
        ConfigurationResult.failed);
    expect(editor.results[ConfigurationField.model], ConfigurationResult.saved);
    expect(await h.api.getModelOverride(h.sid), 'm26cwire:alternate');
    expect((await h.api.getChatParams(h.sid)).temperature, isNull);
    fault.fail = null;
    await editor.close();
    final other = (await h.w.openConfiguration(access: fault))!;
    await other.load();
    other.selectModel('m26cwire:actor');
    fault.lost = ConfigurationField.model;
    expect(await other.save(ConfigurationField.model),
        ConfigurationResult.uncertain);
    expect(await h.w.openAuthorNotes(), isNull);
    expect(await h.w.switchStoryLine(h.lineB), ChatLineSwitchResult.notAllowed);
    final count = fault.attempts.length;
    fault.unreadable = false;
    await other.recheck();
    expect(other.results[ConfigurationField.model], ConfigurationResult.saved);
    expect(fault.attempts.length, count);
    await other.close();
    expect(h.bodies, isEmpty);
  });

  test('D3 当前choices在笔记或模型锁内不可消费，关闭后仍只发送一次且草稿保留', () async {
    await h.seedChoices();
    final choice = h.w.chat!.state.choices.first;
    h.w.updateDraft('另写的输入');
    final notes = (await h.w.openAuthorNotes())!;
    await notes.load();
    await h.w.choose(choice);
    expect(h.bodies.length, 1);
    expect(await h.w.openConfiguration(), isNull);
    await notes.close();
    final config = (await h.w.openConfiguration())!;
    await config.load();
    await h.w.choose(choice);
    expect(h.bodies.length, 1);
    await config.close();
    await Future.wait([h.w.choose(choice), h.w.choose(choice)]);
    expect(h.bodies.length, 2);
    expect(h.w.draft, '另写的输入');
    expect(
        (await h.userMessages()).where((x) => x.startsWith('【选择：')).length, 1);
  });

  test('D3 choices经重写Swipe配置切线后旧快照不复用，实际用户行与请求一致', () async {
    await h.seedChoices();
    final old = h.w.chat!.state.choices.first;
    await h.w.chat!.regenerate(h.w.chat!.state.lastAiMessage!);
    final newer = h.w.chat!.state.choices.first;
    await h.w.choose(old);
    expect(h.bodies.length, 2);
    await h.w.chat!.swipeLeft(h.w.chat!.state.lastAiMessage!);
    await h.w.choose(newer);
    expect(h.bodies.length, 2);
    h.w.updateDraft('D3A');
    expect(await h.w.switchStoryLine(h.lineB), ChatLineSwitchResult.done);
    final editor = (await h.w.openAuthorNotes())!;
    await editor.load();
    await editor.close();
    await h.w.choose(newer);
    expect(h.bodies.length, 2);
    expect((await h.userMessages()).length, 1);
    expect((await h.draft('main'))!.text, 'D3A');
  });

  test('D3 HTTP失败后配置不改变重试意图，未知结果阻止配置并只核实一次', () async {
    await h.seedChoices();
    h.w.updateDraft('D3保留');
    final choice = h.w.chat!.state.choices.first;
    h.failHttp = true;
    await h.w.choose(choice);
    expect(h.w.chat!.state.choices, isEmpty);
    final editor = (await h.w.openConfiguration())!;
    await editor.load();
    await editor.close();
    h.failHttp = false;
    await h.w.chat!.retry();
    expect((await h.userMessages()).length, 2);
    final next = h.w.chat!.state.choices.first;
    h.gateway.unknownNext = true;
    await h.w.choose(next);
    final count = h.bodies.length;
    expect(h.w.chat!.state.awaitingConfirmation, isTrue);
    expect(await h.w.openAuthorNotes(), isNull);
    expect(await h.w.openConfiguration(), isNull);
    expect(await h.w.switchStoryLine(h.lineB), ChatLineSwitchResult.notAllowed);
    await h.w.choose(next);
    expect(h.bodies.length, count);
    h.gateway.resolve = true;
    await h.w.retry();
    expect(h.bodies.length, count);
    expect((await h.userMessages()).length, 3);
    expect(h.w.draft, 'D3保留');
  });

  test('D4 自动等待及真实生成窗口所有业务入口拒绝且不暂停，停止后恢复', () async {
    await h.seedChoices();
    final old = h.w.chat!.state.choices.first;
    final reply = h.w.chat!.state.lastAiMessage!;
    h.w.updateDraft('自动期间的原稿');
    Future<void> denied() async {
      expect(await h.w.openConfiguration(), isNull);
      expect(await h.w.openAuthorNotes(), isNull);
      expect(
          await h.w.switchStoryLine(h.lineB), ChatLineSwitchResult.notAllowed);
      await h.w.choose(old);
      await h.w.chat!.continueConversation();
      await h.w.chat!.regenerate(reply);
      await h.w.chat!.swipeLeft(reply);
      expect(h.w.chat!.state.autoMode, isTrue);
    }

    h.w.chat!.toggleAutoMode();
    await denied();
    expect(h.bodies.length, 1);
    h.hold = Completer<void>();
    h.arrived = Completer<void>();
    final tick = h.w.chat!.autoTick();
    await h.arrived!.future;
    try {
      await denied();
      expect(h.bodies.length, 2);
    } finally {
      h.hold!.complete();
      await tick;
      h.hold = null;
    }
    h.w.chat!.stop();
    expect(h.w.chat!.state.autoMode, isFalse);
    final editor = (await h.w.openConfiguration())!;
    await editor.load();
    await editor.close();
    expect(h.w.draft, '自动期间的原稿');
  });

  test('D4 自动三轮上限和后台前台不重启，换线冷库重开无临时choices', () async {
    h.w.updateDraft('冷恢复草稿');
    h.w.chat!.toggleAutoMode();
    for (var i = 0; i < 3; i++) {
      await h.w.chat!.autoTick();
    }
    expect(h.w.chat!.state.autoMode, isFalse);
    expect(h.bodies.length, 3);
    h.w.chat!.toggleAutoMode();
    h.w.suspend();
    await h.w.store!.flush();
    await h.w.resume();
    expect(h.w.chat!.state.autoMode, isFalse);
    expect(h.bodies.length, 3);
    await h.w.switchStoryLine(h.lineB);
    h.w.updateDraft('B冷恢复稿');
    h.w.dispose();
    await h.w.store!.flush();
    await Engine.instance.db.close();
    Engine.reset();
    await Engine.initForTesting(filePath: '${h.dir.path}/choices.db');
    h.api = legacyChatApi(Engine.instance.db);
    await h.openIntegrated();
    expect(h.w.chat!.state.storyLineId, h.lineB);
    expect(h.w.draft, 'B冷恢复稿');
    expect(h.w.chat!.state.choices, isEmpty);
    expect(h.w.chat!.state.autoMode, isFalse);
    expect(h.bodies.length, 3);
  });

  test('D6 切线DB提交而目标稿读取失败时配置与生成阻塞，回读后恢复两线原稿', () async {
    h.w.updateDraft('D6 A原稿');
    await h.w.switchStoryLine(h.lineB);
    h.w.updateDraft('D6 B原稿');
    await h.w.switchStoryLine('main');
    final original = h.w.store!;
    h.w.dispose();
    await original.flush();
    final fault = UnavailableDraft(original);
    await h.openIntegrated(draftOverride: fault);
    fault.failLine = h.lineB;
    expect(await h.w.switchStoryLine(h.lineB),
        ChatLineSwitchResult.draftUnverified);
    expect((await h.api.getStoryLineState(h.sid)).currentId, h.lineB);
    expect(await h.w.openConfiguration(), isNull);
    expect(await h.w.openAuthorNotes(), isNull);
    await h.w.send();
    expect(h.bodies, isEmpty);
    expect((await h.draft('main'))!.text, 'D6 A原稿');
    expect((await h.draft(h.lineB))!.text, 'D6 B原稿');
    fault.failLine = null;
    await h.w.retry();
    expect(h.w.draft, 'D6 B原稿');
    expect(h.w.recoveryBlocked, isFalse);
    final editor = (await h.w.openConfiguration())!;
    await editor.load();
    await editor.close();
  });

  test('D5 全局偏好跨Workspace和冷加载不改两会话草稿或消息，损坏原件不清理', () async {
    h.w.updateDraft('全局偏好不属于A稿');
    final other = await h.openIntegrated(session: h.otherSession);
    other.updateDraft('另一会话草稿');
    var raw = '';
    final prefs = ChatReadingPreferences(
        key: 'm26d_global',
        read: () async => raw,
        write: (v) async {
          raw = v;
        });
    await prefs.load();
    for (final factor in [1.0, 1.25, 1.5]) {
      expect(
          (await prefs
                  .save(ChatReadingValue(factor: factor, plain: factor != 1)))
              .verified,
          isTrue);
    }
    final cold = ChatReadingPreferences(
        key: 'm26d_global',
        read: () async => raw,
        write: (v) async {
          raw = v;
        });
    await cold.load();
    expect(cold.value.factor, 1.5);
    expect(cold.value.plain, isTrue);
    raw = '{M26D corrupt';
    await cold.load();
    expect(raw, '{M26D corrupt');
    expect(cold.value.factor, 1);
    expect(h.w.draft, '全局偏好不属于A稿');
    expect(other.draft, '另一会话草稿');
    expect(h.bodies, isEmpty);
  });

  test('D2 旧配置写入等待时撤销Workspace，回滚后新会话笔记配置与草稿不受污染', () async {
    var owner = true;
    h.w.updateDraft('原会话缓冲');
    final access = HeldConfiguration(h.api);
    h.gates.add(access.gate);
    final editor = (await h.w
        .openConfiguration(access: access, ownsWorkspace: () => owner))!;
    await editor.load();
    editor.editParam('temperature', .9);
    final saved = editor.save(ConfigurationField.params);
    await access.entered.future;
    owner = false;
    access.gate.complete();
    await saved;
    await editor.close();
    final other = await h.openIntegrated(session: h.otherSession);
    other.updateDraft('新会话缓冲');
    final notes = (await other.openAuthorNotes())!;
    await notes.load();
    notes.edit('新会话笔记');
    await notes.save();
    await notes.close();
    expect((await h.api.getChatParams(h.sid)).temperature, isNull);
    expect((await h.api.getChatParams(h.otherSession)).temperature, isNull);
    expect(h.w.draft, '原会话缓冲');
    expect(other.draft, '新会话缓冲');
    expect((await h.api.getAuthorDeskContext(h.sid))['author_notes'], '');
    expect((await h.api.getAuthorDeskContext(h.otherSession))['author_notes'],
        '新会话笔记');
    expect(h.bodies, isEmpty);
  });

  test('D3 成员修订身份变化后旧choice和继续均拒绝，原草稿及绑定锚点不清除', () async {
    await h.seedChoices();
    final old = h.w.chat!.state.choices.first;
    h.w.updateDraft('身份变化前草稿');
    h.w.suspend();
    await h.w.store!.flush();
    await h.w.resume();
    final anchor = await h.recovery.read('binding:formal:${h.sid}:main');
    await h.api.updateSessionMembers(h.sid, [h.second]);
    await h.w.choose(old);
    await h.w.chat!.continueConversation();
    expect(h.bodies.length, 1);
    expect((await h.userMessages()).length, 1);
    expect(h.w.chat!.state.feedback!.error, isTrue);
    expect(h.w.chat!.state.feedback!.message, contains('成员、绑定'));
    expect(h.w.draft, '身份变化前草稿');
    expect(await h.recovery.read('binding:formal:${h.sid}:main'), anchor);
    await h.w.chat!.continueConversation();
    expect(h.bodies.length, 1);
  });

  test('D6 草稿绑定冲突后配置笔记选择全部阻塞，旧文件与冲突锚点保持', () async {
    h.w.updateDraft('身份未核实不得覆盖');
    h.w.suspend();
    await h.w.store!.flush();
    final file = File('${h.files.rootDir}/formal-${h.sid}-main.json');
    final key = 'binding:formal:${h.sid}:main';
    h.w.dispose();
    await h.w.store!.flush();
    final bytes = await file.readAsBytes();
    await h.recovery
        .write(key, {'identity': 'M26D_INJECTED_IDENTITY_MISMATCH'});
    await h.openIntegrated();
    expect(h.w.recoveryBlocked, isTrue);
    expect(await h.w.openConfiguration(), isNull);
    expect(await h.w.openAuthorNotes(), isNull);
    await h.w.send();
    expect(h.bodies, isEmpty);
    expect(await file.readAsBytes(), bytes);
    expect((await h.recovery.read(key))!['identity'],
        'M26D_INJECTED_IDENTITY_MISMATCH');
  });

  test('D6 已提交未知选择冷库重开只恢复待确认，笔记配置不能解除或自动重放', () async {
    await h.seedChoices();
    h.w.updateDraft('未知结果后的下一句');
    h.gateway.unknownNext = true;
    await h.w.choose(h.w.chat!.state.choices.first);
    final count = h.bodies.length;
    final users = await h.userMessages();
    h.w.dispose();
    await h.w.store!.flush();
    await Engine.instance.db.close();
    Engine.reset();
    await Engine.initForTesting(filePath: '${h.dir.path}/choices.db');
    h.api = legacyChatApi(Engine.instance.db);
    await h.openIntegrated();
    expect(h.w.needsRecoveryConfirmation, isTrue);
    expect(h.w.chat!.state.choices, isEmpty);
    expect(await h.w.openConfiguration(), isNull);
    expect(await h.w.openAuthorNotes(), isNull);
    expect(h.w.draft, '未知结果后的下一句');
    expect(h.bodies.length, count);
    expect(await h.userMessages(), users);
  });
}
