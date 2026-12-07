import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_configuration.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'support/session_isolation_fixture.dart';

class FaultConfigurationAccess extends ChatConfigurationAccess {
  ConfigurationField? failBefore, loseReceipt;
  int readFailures = 0;
  List<String>? thirdState;
  final writes = <ConfigurationField, int>{};
  Completer<void>? entered, releaseWrite;
  FaultConfigurationAccess(super.api);
  Future<void> before(ConfigurationField f) async {
    writes[f] = (writes[f] ?? 0) + 1;
    if (failBefore == f) {
      throw const FileSystemException('injected before write');
    }
    if (releaseWrite != null) {
      entered!.complete();
      await releaseWrite!.future;
    }
  }

  void read() {
    if (readFailures > 0) {
      readFailures--;
      throw const FileSystemException('injected read unavailable');
    }
  }

  @override
  Future<List<String>> worldbooks(String sid) async {
    read();
    return super.worldbooks(sid);
  }

  @override
  Future<String> model(String sid) async {
    read();
    return super.model(sid);
  }

  @override
  Future<ChatParams> params(String sid) async {
    read();
    return super.params(sid);
  }

  @override
  Future<void> writeWorldbooks(String sid, List<String> ids) async {
    await before(ConfigurationField.worldbooks);
    await super.writeWorldbooks(sid, ids);
  }

  @override
  Future<void> writeModel(String sid, String id) async {
    await before(ConfigurationField.model);
    await super.writeModel(sid, id);
  }

  @override
  Future<void> writeParams(String sid, ChatParams p) async {
    await before(ConfigurationField.params);
    await super.writeParams(sid, p);
  }

  @override
  Future<void> committed(ConfigurationField field) async {
    if (field == ConfigurationField.worldbooks && thirdState != null) {
      await api.updateSessionWorldbookIds(mountBase!.sessionId, thirdState!);
      throw const SocketException('third state after commit');
    }
    if (loseReceipt == field) {
      loseReceipt = null;
      readFailures = 1;
      throw const SocketException('committed receipt unavailable');
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late Directory dir;
  late ApiClient api;
  late Map<String, String> secure;
  late String card, sid, novel, other, globalBook, ownBook, privateBook;
  final workspaces = <ChatWorkspace>[];
  final editors = <ChatConfiguration>[];
  setUp(() async {
    secure = {
      'default_model': 'mock:global',
      'model_entries': jsonEncode([
        {
          'id': 'mock:global',
          'provider': 'mock',
          'model': 'global',
          'enabled': true
        },
        {
          'id': 'mock:card',
          'provider': 'mock',
          'model': 'card',
          'enabled': false
        },
        {
          'id': 'mock:session',
          'provider': 'mock',
          'model': 'session',
          'enabled': false
        },
        {
          'id': 'missing:model',
          'provider': 'missing',
          'model': 'model',
          'enabled': false
        },
      ])
    };
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments as Map;
      final key = args['key'] as String;
      if (call.method == 'read') return secure[key];
      if (call.method == 'write') secure[key] = args['value'] as String;
      if (call.method == 'delete') secure.remove(key);
      return null;
    });
    dir = await Directory.systemTemp.createTemp('m26b-config-');
    await Engine.initForTesting(filePath: '${dir.path}/config.db');
    api = legacyChatApi(Engine.instance.db);
    novel = await api.createNovel(name: '本作品', data: {});
    other = await api.createNovel(name: '其他作品', data: {});
    card = (await api.createCard({
      'name': '绑定角色',
      'description': 'M26B',
      'default_model_id': 'mock:card'
    }))['id'] as String;
    sid = (await api.createSession(
            mode: 'group', memberIds: [card], novelId: novel, name: 'M26B'))
        .id;
    globalBook = await api.saveWorldbook(name: '全局书', entries: [
      {'content': 'GLOBAL'}
    ]);
    ownBook = await api.saveWorldbook(name: '本作品书', novelId: novel, entries: [
      {'content': 'OWN'}
    ]);
    privateBook =
        await api.saveWorldbook(name: '其他作品私有秘密', novelId: other, entries: [
      {'content': 'PRIVATE'}
    ]);
  });
  tearDown(() async {
    for (final e in editors) {
      await e.close();
    }
    editors.clear();
    for (final w in workspaces) {
      w.dispose();
    }
    workspaces.clear();
    await Engine.instance.db.close();
    Engine.reset();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await dir.delete(recursive: true);
  });
  Future<ChatWorkspace> workspace([String? session]) async {
    final w = await ChatWorkspace.open(api, session ?? sid, [card],
        versionHistory: MessageVersionHistory(Engine.instance.db));
    workspaces.add(w);
    return w;
  }

  Future<ChatConfiguration> editor(
      {bool books = false,
      ChatWorkspace? w,
      FaultConfigurationAccess? access,
      bool Function()? owns}) async {
    final e = (await (w ?? await workspace()).openConfiguration(
        worldbooksOnly: books, access: access, ownsWorkspace: owns))!;
    editors.add(e);
    await e.load();
    expect(e.error, isNull);
    return e;
  }

  Future<int> messages() async =>
      (await Engine.instance.db.select(Engine.instance.db.messages).get())
          .length;

  test('作品/全局/会话作用域：其他作品私有书不可见，无作品会话只见全局', () async {
    final e = await editor(books: true);
    expect(e.books.map((b) => b['id']), [ownBook]);
    expect(e.books.toString(), isNot(contains('其他作品私有秘密')));
    await e.close();
    final globalSid =
        (await api.createSession(mode: 'single', memberIds: [card])).id;
    final global = await editor(books: true, w: await workspace(globalSid));
    expect(global.novelId, isNull);
    expect(global.books.map((b) => b['id']), [globalBook]);
    expect(global.embedded, isEmpty);
  });
  test('挂载明确保存并回读；内嵌未知字段与sticky及成员绑定保持原样，无新消息', () async {
    await api.updateSessionWorldbook(sid, [
      {
        'comment': '内嵌',
        'content': '只读',
        'future': {
          'nested': [null, 1]
        }
      }
    ]);
    final db = Engine.instance.db;
    await (db.update(db.conversations)..where((t) => t.id.equals(sid))).write(
        const ConversationsCompanion(
            worldbookState: Value('{"sticky":{"x":7}}')));
    final before = await (db.select(db.conversations)
          ..where((t) => t.id.equals(sid)))
        .getSingle();
    final e = await editor(books: true);
    e.selectBook(ownBook, true);
    expect(await api.getSessionWorldbookIds(sid), isEmpty, reason: '勾选不是持久化成功');
    expect(
        await e.save(ConfigurationField.worldbooks), ConfigurationResult.saved);
    expect(await api.getSessionWorldbookIds(sid), [ownBook]);
    final after = await (db.select(db.conversations)
          ..where((t) => t.id.equals(sid)))
        .getSingle();
    expect(after.worldbook, before.worldbook);
    expect(after.worldbookState, before.worldbookState);
    expect(after.memberIds, before.memberIds);
    expect(after.memberRevisions, before.memberRevisions);
    expect(await messages(), 0);
  });
  test('未知及跨作品挂载ID保留且阻止有损写回，不泄露其书名', () async {
    await api.updateSessionWorldbookIds(sid, ['unknown-id', privateBook]);
    final e = await editor(books: true);
    expect(e.unresolvedBooks, unorderedEquals(['unknown-id', privateBook]));
    e.selectBook(globalBook, true);
    expect(await e.save(ConfigurationField.worldbooks),
        ConfigurationResult.notAllowed);
    expect(await api.getSessionWorldbookIds(sid), ['unknown-id', privateBook]);
    expect(e.books.toString(), isNot(contains('其他作品私有秘密')));
  });
  test('世界书写前失败保留勾选，成功明确重试仅保存此项', () async {
    final access = FaultConfigurationAccess(api)
      ..failBefore = ConfigurationField.worldbooks;
    final e = await editor(books: true, access: access);
    e.selectBook(ownBook, true);
    expect(await e.save(ConfigurationField.worldbooks),
        ConfigurationResult.failed);
    expect(e.selectedBooks, {ownBook});
    expect(await api.getSessionWorldbookIds(sid), isEmpty);
    access.failBefore = null;
    expect(
        await e.save(ConfigurationField.worldbooks), ConfigurationResult.saved);
    expect(await api.getSessionWorldbookIds(sid), [ownBook]);
  });
  test('已提交后丢回执且回读失败：只重读核实，不重复写入', () async {
    final access = FaultConfigurationAccess(api)
      ..loseReceipt = ConfigurationField.worldbooks;
    final e = await editor(books: true, access: access);
    e.selectBook(ownBook, true);
    expect(await e.save(ConfigurationField.worldbooks),
        ConfigurationResult.uncertain);
    expect(await api.getSessionWorldbookIds(sid), [ownBook]);
    expect(e.canSave, isFalse);
    expect(await e.save(ConfigurationField.worldbooks),
        ConfigurationResult.notAllowed);
    await e.recheck();
    expect(e.results[ConfigurationField.worldbooks], ConfigurationResult.saved);
    expect(access.writes[ConfigurationField.worldbooks], 1);
    expect(e.canSave, isTrue);
  });
  test('挂载提交后第三种状态保持未核实，重读转冲突且不重复写入', () async {
    final access = FaultConfigurationAccess(api)..thirdState = [globalBook];
    final e = await editor(books: true, access: access);
    e.selectBook(ownBook, true);
    expect(await e.save(ConfigurationField.worldbooks),
        ConfigurationResult.uncertain);
    expect(e.selectedBooks, {ownBook});
    expect(await api.getSessionWorldbookIds(sid), [globalBook]);
    await e.recheck();
    expect(
        e.results[ConfigurationField.worldbooks], ConfigurationResult.conflict);
    expect(e.selectedBooks, {ownBook});
    expect(e.canSave, isFalse);
    expect(access.writes[ConfigurationField.worldbooks], 1);
  });
  test('挂载基值并发变化拒绝覆盖，合法选择和聊天草稿保留', () async {
    final w = await workspace();
    w.updateDraft('B1 保留的中文草稿');
    final e = await editor(books: true, w: w);
    e.selectBook(ownBook, true);
    await api.updateSessionWorldbookIds(sid, ['old-invalid']);
    expect(await e.save(ConfigurationField.worldbooks),
        ConfigurationResult.conflict);
    expect(e.selectedBooks, {ownBook});
    expect(await api.getSessionWorldbookIds(sid), ['old-invalid']);
    expect(w.draft, 'B1 保留的中文草稿');
  });
  test('异常手动逐项移除并回读，其余异常仍保留且不写其他状态', () async {
    await api
        .updateSessionWorldbookIds(sid, ['first-invalid', 'second-invalid']);
    final e = await editor(books: true);
    e.removeManualBook('first-invalid');
    expect(e.removedBooks, ['first-invalid']);
    expect(
        await e.save(ConfigurationField.worldbooks), ConfigurationResult.saved);
    expect(await api.getSessionWorldbookIds(sid), ['second-invalid']);
    expect(e.references.where((r) => !r.legal).map((r) => r.id),
        ['second-invalid']);
    expect(await messages(), 0);
  });
  test('模型继承链、会话覆盖与清除只改当前会话，不改全局或卡', () async {
    final e = await editor();
    expect(e.modelSources.single.effective, 'mock:card');
    expect(e.modelSources.single.source, '角色卡默认');
    final global = secure['default_model'];
    final bindings = await api.getSessionBindings(sid);
    e.selectModel('mock:session');
    expect(await e.save(ConfigurationField.model), ConfigurationResult.saved);
    expect(e.modelSources.single.source, '会话覆盖');
    expect(await api.getModelOverride(sid), 'mock:session');
    e.selectModel('');
    expect(e.notices[ConfigurationField.model], isNull,
        reason: '新编辑不沿用旧的保存成功提示');
    expect(await e.save(ConfigurationField.model), ConfigurationResult.saved);
    expect(e.modelSources.single.effective, 'mock:card');
    expect(secure['default_model'], global);
    expect(await api.getSessionBindings(sid), bindings);
    expect(await messages(), 0);
  });
  test('模型列表为空/失效覆盖/卡默认失效/全局不可用/provider缺失明确提示', () async {
    await api.updateModelOverride(sid, 'gone:model');
    secure['model_entries'] = '[]';
    secure['default_model'] = '';
    final e = await editor();
    expect(e.models, isEmpty);
    expect(e.modelBase, 'gone:model');
    expect(e.modelSources.single.issue, contains('注册表'));
    expect(e.modelIssues['mock:card'], contains('注册表'));
    expect(e.modelIssues[''], contains('未配置'));
    await e.close();
    secure['model_entries'] = jsonEncode([
      {'id': 'missing:model'}
    ]);
    final e2 = await editor();
    e2.selectModel('missing:model');
    expect(e2.modelIssues['missing:model'], contains('配置缺失'));
    expect(await e2.save(ConfigurationField.model),
        ConfigurationResult.notAllowed);
    expect(await api.getModelOverride(sid), 'gone:model');
  });
  test('卡无默认模型时使用真实全局来源', () async {
    final emptyCard = (await api.createCard({'name': '无卡模型'}))['id'] as String;
    final emptySid =
        (await api.createSession(mode: 'single', memberIds: [emptyCard])).id;
    final e = await editor(w: await workspace(emptySid));
    expect(e.modelSources.single.effective, 'mock:global');
    expect(e.modelSources.single.source, '全局默认');
  });
  test('弹层打开后provider配置缺失：保存前重新验证并保留缓冲', () async {
    secure['model_entries'] = jsonEncode([
      {'id': 'configured:actor'}
    ]);
    secure['api_key_configured'] = 'synthetic-test';
    secure['base_url_configured'] = 'http://localhost:1234/v1';
    final e = await editor();
    e.selectModel('configured:actor');
    expect(e.modelIssues['configured:actor'], isNull);
    secure.remove('api_key_configured');
    expect(await e.save(ConfigurationField.model), ConfigurationResult.failed);
    expect(e.modelDraft, 'configured:actor');
    expect(await api.getModelOverride(sid), '');
    expect(e.modelIssues['configured:actor'], contains('provider'));
  });
  test('仅保存编辑参数，从最新值合并未编辑字段与extras', () async {
    await api.updateChatParams(
        sid,
        ChatParams.fromJson(
            '{"temperature":0.4,"top_p":0.7,"max_tokens":800,"future":{"v":[1,null]}}'));
    final e = await editor();
    e.editParam('temperature', 0.6);
    await api.updateChatParams(sid,
        (await api.getChatParams(sid)).copyWith(topP: 0.9, maxTokens: 999));
    expect(await e.save(ConfigurationField.params), ConfigurationResult.saved);
    final actual = jsonDecode((await api.getChatParams(sid)).toJson()) as Map;
    expect(actual['temperature'], 0.6);
    expect(actual['top_p'], 0.9);
    expect(actual['max_tokens'], 999);
    expect(actual['future'], {
      'v': [1, null]
    });
    expect(e.paramEdits, isEmpty);
    expect(await messages(), 0);
  });
  test('参数按既有读取规则核对：首次数值保存与清除枚举不产生虚假冲突', () async {
    final first = await editor();
    first.editParam('temperature', 0.6);
    expect(
        await first.save(ConfigurationField.params), ConfigurationResult.saved);
    expect(first.paramsBase.reasoning, ReasoningLevel.off);
    expect(first.paramsBase.storyScale, StoryScale.off);
    await first.close();
    await api.updateChatParams(
        sid,
        ChatParams.fromJson(
            '{"temperature":0.6,"reasoning":"high","story_scale":"standard","future":{"v":[null,true]}}'));
    final e = await editor();
    e.editParam('reasoning', null);
    e.editParam('story_scale', null);
    expect(await e.save(ConfigurationField.params), ConfigurationResult.saved);
    expect(e.paramsBase.reasoning, ReasoningLevel.off);
    expect(e.paramsBase.storyScale, StoryScale.off);
    final actual = jsonDecode((await api.getChatParams(sid)).toJson()) as Map;
    expect(actual['temperature'], 0.6);
    expect(actual['future'], {
      'v': [null, true]
    });
    expect(e.paramEdits, isEmpty);
    expect(await messages(), 0);
  });
  test('编辑字段并发变化拒绝覆盖，原编辑缓冲保留', () async {
    await api.updateChatParams(sid, const ChatParams(temperature: 0.4));
    final e = await editor();
    e.editParam('temperature', 0.6);
    await api.updateChatParams(sid, const ChatParams(temperature: 0.8));
    expect(
        await e.save(ConfigurationField.params), ConfigurationResult.conflict);
    expect((await api.getChatParams(sid)).temperature, 0.8);
    expect(e.paramEdits['temperature'], 0.6);
  });
  test('模型成功而参数失败：按项报告真实状态并保留失败缓冲', () async {
    final access = FaultConfigurationAccess(api);
    final e = await editor(access: access);
    e.selectModel('mock:session');
    e.editParam('max_tokens', 900);
    expect(await e.save(ConfigurationField.model), ConfigurationResult.saved);
    access.failBefore = ConfigurationField.params;
    expect(await e.save(ConfigurationField.params), ConfigurationResult.failed);
    expect(e.results[ConfigurationField.model], ConfigurationResult.saved);
    expect(await api.getModelOverride(sid), 'mock:session');
    expect((await api.getChatParams(sid)).maxTokens, isNull);
    expect(e.paramEdits['max_tokens'], 900);
  });
  test('自动等待/生成敏感入口互斥；编辑器持锁时发送与自动均不可启动', () async {
    final w = await workspace();
    w.chat!.toggleAutoMode();
    expect(await w.openConfiguration(), isNull);
    expect(w.chat!.state.autoMode, isTrue);
    w.chat!.stop();
    final e = await editor(w: w);
    w.updateDraft('保留草稿');
    await w.send();
    w.chat!.toggleAutoMode();
    expect(w.draft, '保留草稿');
    expect(w.chat!.state.autoMode, isFalse);
    expect(await messages(), 0);
    await e.close();
    expect(w.canSend, isTrue);
  });
  test('弹层后Workspace撤销/真实novel或故事线身份变化均不得保存到新作用域', () async {
    var current = true;
    final e = await editor(books: true, owns: () => current);
    e.selectBook(globalBook, true);
    current = false;
    expect(await e.save(ConfigurationField.worldbooks),
        ConfigurationResult.notAllowed);
    expect(await api.getSessionWorldbookIds(sid), isEmpty);
    await e.close();
    final e2 = await editor(books: true);
    e2.selectBook(ownBook, true);
    final line = await api.createStoryLineInSession(sid, '外部线');
    await api.switchStoryLineInSession(sid, line);
    expect(await e2.save(ConfigurationField.worldbooks),
        ConfigurationResult.uncertain);
    expect(await api.getSessionWorldbookIds(sid), isEmpty);
    expect(e2.scopeInvalid, isTrue);
  });
  test('写入await期间Workspace替换：事务回滚，不把旧弹层写到新会话', () async {
    var current = true;
    final access = FaultConfigurationAccess(api)
      ..entered = Completer<void>()
      ..releaseWrite = Completer<void>();
    final e = await editor(access: access, owns: () => current);
    e.selectModel('mock:session');
    final saving = e.save(ConfigurationField.model);
    await access.entered!.future;
    current = false;
    access.releaseWrite!.complete();
    await saving;
    expect(await api.getModelOverride(sid), '');
    expect(await messages(), 0);
  });
  test('弹层后真实novel归属变化：不写入其他作品会话作用域', () async {
    final e = await editor(books: true);
    e.selectBook(ownBook, true);
    final db = Engine.instance.db;
    await (db.update(db.conversations)..where((t) => t.id.equals(sid)))
        .write(ConversationsCompanion(novelId: Value(other)));
    expect(await e.save(ConfigurationField.worldbooks),
        ConfigurationResult.uncertain);
    expect(e.scopeInvalid, isTrue);
    expect(await api.getSessionWorldbookIds(sid), isEmpty);
    expect(e.selectedBooks, {ownBook});
  });
}
