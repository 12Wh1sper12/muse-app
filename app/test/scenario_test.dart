// 剧本包（Scenario）测试：采集 → 保存 → 列表 → 克隆开局 → 配置回写。
import 'dart:convert';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/api.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/engine.dart';
import 'test_ids.dart';

class _ScenarioWriteFault extends QueryInterceptor {
  bool fail = false;
  @override
  Future<int> runUpdate(
      QueryExecutor executor, String sql, List<Object?> args) {
    if (fail && sql.startsWith('UPDATE "conversations"')) {
      throw StateError('acceptance injected final config write failure');
    }
    return executor.runUpdate(sql, args);
  }
}

void main() {
  late AppDatabase db;
  late ApiClient api;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    api = ApiClient();
    // 替换 Engine 单例的 db，让 ApiClient 走测试库
    Engine.instance.db = db;
  });

  tearDown(() async {
    await db.close();
  });

  test('剧本包 CRUD：新建 → 列表 → 读取 → 删除', () async {
    final id = await api.saveScenario(
      name: '测试剧本',
      description: 'desc',
      data: {
        'version': 1,
        'mode': 'single',
        'cards': [
          {'name': '角色A'}
        ],
        'worldbooks': [],
      },
    );
    expect(id, isNotEmpty);

    final list = await api.listScenarios();
    expect(list.length, 1);
    expect(list.first['name'], '测试剧本');
    expect(list.first['card_count'], 1);

    final full = await api.getScenario(id);
    expect(full, isNotNull);
    expect(full!['name'], '测试剧本');
    expect((full['data'] as Map)['mode'], 'single');

    await api.deleteScenario(id);
    expect((await api.listScenarios()).length, 0);
  });

  test('小说与剧本包列表分离，剧本包入口不能读取或删除小说', () async {
    final novelId = await api.createNovel(name: '小说', data: {});
    final packId = await api.saveScenario(
      name: '剧本包',
      data: {'version': 1, 'cards': []},
    );
    final legacyId = await api.saveScenario(
      name: '无版本旧包',
      data: {'cards': []},
    );
    expect((await api.listNovels()).map((e) => e['id']), [novelId]);
    expect((await api.listScenarios()).map((e) => e['id']),
        unorderedEquals([packId, legacyId]));
    expect(await api.getScenario(novelId), isNull);
    await api.deleteScenario(novelId);
    expect(await api.getNovel(novelId), isNotNull);
    await api.deleteScenario(packId);
    expect((await api.listScenarios()).map((e) => e['id']), [legacyId]);
    expect((await api.listNovels()).map((e) => e['id']), [novelId]);
  });

  test('从会话采集剧本包：含卡/世界书/会话级条目/导演配置', () async {
    // 准备：1 张角色卡 + 1 本独立世界书 + 会话级内嵌条目 + 导演配置
    final cardId = await _insertCard(db, {'name': '艾拉', 'description': '女巫'});
    final wbId = await _insertWorldbook(db, '深渊设定', [
      {
        'keys': ['深渊'],
        'content': '深渊三层',
        'enabled': true
      },
    ]);
    final sid = await _insertSession(
      db,
      mode: 'single',
      memberIds: [cardId],
      worldbookIds: [wbId],
      sessionWorldbook: [
        {
          'keys': ['城堡'],
          'content': '古老城堡',
          'enabled': true
        },
      ],
      gameEngineConfig: {
        'director': {'enabled': true, 'content': '制造冲突'},
      },
    );

    final data = await api.collectScenarioFromSession(sid);
    expect(data['mode'], 'single');
    expect((data['cards'] as List).length, 1);
    expect((data['cards'][0] as Map)['name'], '艾拉');
    expect((data['worldbooks'] as List).length, 1);
    expect((data['worldbooks'][0] as Map)['name'], '深渊设定');
    expect((data['sessionWorldbook'] as List).length, 1);
    final gameCfg = data['gameEngineConfig'] as Map<String, dynamic>;
    expect((gameCfg['director'] as Map)['enabled'], true);
  });

  test('从剧本包创建会话：克隆卡/世界书/配置到新会话', () async {
    // 先采集一份
    final cardId = await _insertCard(db, {'name': '旁白', 'description': 'GM'});
    final wbId = await _insertWorldbook(db, '世界规则', [
      {
        'keys': ['魔法'],
        'content': '魔法体系',
        'enabled': true
      }
    ]);
    final sid = await _insertSession(
      db,
      mode: 'single',
      memberIds: [cardId],
      worldbookIds: [wbId],
      gameEngineConfig: {
        'director': {'enabled': true, 'content': '升级冲突'},
      },
    );
    final data = await api.collectScenarioFromSession(sid);
    final scenarioId = await api.saveScenario(name: '开局包', data: data);

    // 从剧本包创建新会话
    final result = await api.createSessionFromScenario(scenarioId);
    expect(result.sessionId, isNot(sid)); // 新会话 ID
    expect(result.mode, 'single');
    expect(result.memberIds.length, 1);
    expect(result.memberIds.first, isNot(cardId)); // 克隆出新卡 ID

    // 验证新会话有世界书挂载
    final newConv = await (db.select(db.conversations)
          ..where((t) => t.id.equals(result.sessionId)))
        .getSingle();
    final newWbIds = jsonDecode(newConv.worldbookIds) as List;
    expect(newWbIds.length, 1);
    expect(newWbIds.first, isNot(wbId)); // 克隆出新世界书 ID

    // 验证导演配置写入
    final gameCfg = await api.getGameEngineConfig(result.sessionId);
    expect((gameCfg['director'] as Map)['enabled'], true);
    expect((gameCfg['director'] as Map)['content'], '升级冲突');
  });

  test('导入剧本包 JSON：标准格式 {name, description, data}', () async {
    final json = jsonEncode({
      'name': '导入剧本',
      'description': 'desc',
      'data': {
        'version': 1,
        'mode': 'group',
        'cards': [],
        'worldbooks': [],
      },
    });
    final id = await api.importScenarioFile(utf8.encode(json), 'import.json');
    final full = await api.getScenario(id);
    expect(full!['name'], '导入剧本');
    expect((full['data'] as Map)['mode'], 'group');
  });

  test('导入剧本包 JSON：裸 data 格式', () async {
    final json = jsonEncode({
      'version': 1,
      'mode': 'single',
      'cards': [],
      'worldbooks': [],
    });
    final id = await api.importScenarioFile(utf8.encode(json), 'bare.json');
    final full = await api.getScenario(id);
    expect(full!['name'], 'bare'); // 用文件名作 name
    expect((full['data'] as Map)['mode'], 'single');
  });

  test('开局末段配置写入失败回滚克隆和会话，同一个剧本可重试', () async {
    await db.close();
    final fault = _ScenarioWriteFault();
    db = AppDatabase.forTesting(NativeDatabase.memory().interceptWith(fault));
    Engine.instance.db = db;
    final id = await api.saveScenario(name: 'ACCEPT_LIB_剧本', data: {
      'version': 1,
      'cards': [
        {'name': 'ACCEPT_LIB_角色'}
      ],
      'worldbooks': [
        {'name': 'ACCEPT_LIB_世界', 'entries': []}
      ],
      'gameEngineConfig': {'choices_enabled': true},
    });
    fault.fail = true;
    await expectLater(api.createSessionFromScenario(id), throwsStateError);
    expect(await api.listCards(), isEmpty);
    expect(await api.listWorldbooks(), isEmpty);
    expect(await api.listSessions(), isEmpty);
    expect(await api.getScenario(id), isNotNull);
    fault.fail = false;
    final result = await api.createSessionFromScenario(id);
    expect(result.memberIds, hasLength(1));
    expect(await api.listCards(), hasLength(1));
    expect(await api.listWorldbooks(), hasLength(1));
    expect(await api.listSessions(), hasLength(1));
    expect((await api.getGameEngineConfig(result.sessionId))['choices_enabled'],
        true);
  });
}

/// 测试工具：直接插卡到 DB（绕过 ApiClient.createCard 的 newId）。
Future<String> _insertCard(AppDatabase db, Map<String, dynamic> card) async {
  final id = testId('card');
  await db.into(db.characterCards).insert(CharacterCardsCompanion.insert(
        id: id,
        name: card['name']?.toString() ?? id,
        data: Value(jsonEncode(card)),
      ));
  return id;
}

/// 测试工具：直接插世界书到 DB。
Future<String> _insertWorldbook(
    AppDatabase db, String name, List<Map<String, dynamic>> entries) async {
  final id = testId('wb');
  await db.into(db.worldbooks).insert(WorldbooksCompanion.insert(
        id: id,
        name: name,
        entries: Value(jsonEncode(entries)),
      ));
  return id;
}

/// 测试工具：直接插会话到 DB。
/// [gameEngineConfig] 为纯用户配置（v11 新结构：整体作为 config_overrides 写入）。
Future<String> _insertSession(
  AppDatabase db, {
  String mode = 'single',
  List<String> memberIds = const [],
  List<String> worldbookIds = const [],
  List<Map<String, dynamic>> sessionWorldbook = const [],
  Map<String, dynamic>? gameEngineConfig,
}) async {
  final id = testId('s');
  await db.into(db.conversations).insert(ConversationsCompanion.insert(
        id: id,
        mode: Value(mode),
        memberIds: Value(jsonEncode(memberIds)),
        worldbook: Value(jsonEncode(sessionWorldbook)),
        worldbookIds: Value(jsonEncode(worldbookIds)),
        gameEngineConfig: gameEngineConfig != null
            ? Value(jsonEncode({
                'config_overrides': gameEngineConfig,
                'runtime': <String, dynamic>{},
              }))
            : const Value.absent(),
      ));
  return id;
}
