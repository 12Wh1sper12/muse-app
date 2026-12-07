// 内置只读工具集（阶段 2）。
//
// 对齐 denova 的只读工具：read_file/grep 等文件操作工具。
// muse 简化为 DB 操作工具：
// - ReadHistoryTool：读会话最近 N 条消息
// - ReadCardTool：读角色卡
// - ReadLoreTool：读世界书条目
// - GrepTool：正则检索文本（对齐 denova reviewer grep 检查禁用句式）
//
// 所有工具都是 readonly capability，reviewer 子 Agent 可用。
library;

import 'dart:convert';

import 'package:drift/drift.dart';

import '../../effective_history.dart';
import '../../session_contract.dart';
import '../../chat/worldbook_scope.dart';
import '../tool.dart';
import '../projection.dart';

Future<void> _requireHistoryScope(
    ToolContext context, AgentProjection projection, String storyLineId) async {
  context.requireIdentity();
  projection.requireStoryLine(storyLineId);
  if (projection.allowedHistoryIds.isEmpty) {
    if (projection.historySnapshotIsEmpty) return;
    throw const CapabilityScopeViolation('scope 未授权历史 ID');
  }
  final db = context.db;
  final rows = await (db.select(db.messages)
        ..where((t) => t.id.isIn(projection.allowedHistoryIds)))
      .get();
  if (rows.length != projection.allowedHistoryIds.length ||
      rows.any((row) =>
          row.sessionId != context.sessionId ||
          row.storyLineId != storyLineId ||
          !isEffectiveHistoryMessage(row))) {
    throw const CapabilityScopeViolation('history allowlist 与当前作用域或快照不符');
  }
}

/// 读会话最近 N 条消息。
///
/// 参数：
/// - limit（可选，默认 10）：读取条数，上限 50
/// - story_line_id（可选，默认当前故事线）：故事线过滤
class ReadHistoryTool extends Tool {
  @override
  String get name => 'read_history';

  @override
  String get description => '读取当前会话的最近消息历史。用于审查时对照上下文，'
      '或导演规划时回顾剧情走向。';

  @override
  Map<String, dynamic> get parameters => {
        'type': 'object',
        'properties': {
          'limit': {
            'type': 'integer',
            'description': '读取条数（默认 10，上限 50）',
          },
        },
      };

  @override
  ToolCapability get capability => ToolCapability.readonly;

  @override
  Future<ToolExecutionResult> execute(
    Map<String, dynamic> args,
    ToolContext context,
  ) async {
    final limit = ((args['limit'] as num?)?.toInt() ?? 10).clamp(1, 50);
    final storyLineId =
        (args['story_line_id'] as String?) ?? context.storyLineId;
    final db = context.db;

    final projection = context.projection;
    if (projection != null) {
      await _requireHistoryScope(context, projection, storyLineId);
      if (projection.historySnapshotIsEmpty) {
        return ToolExecutionResult.success('无历史消息');
      }
    }

    final query = db.select(db.messages)
      ..where((t) => t.sessionId.equals(context.sessionId))
      ..where((t) => t.storyLineId.equals(storyLineId))
      ..where((t) => t.visibility.equals('public'))
      ..where((t) =>
          t.groupId.isNull() | t.groupId.equals('') | t.isSelected.equals(true))
      ..where((t) => t.variant.isNull()) // B10：只渲染旁路行不进工具检索
      ..orderBy([
        (t) => OrderingTerm.desc(t.createdAt),
        (_) => OrderingTerm.desc(const CustomExpression<int>('rowid')),
      ])
      ..limit(limit);
    if (projection != null) {
      query.where((t) => t.id.isIn(projection.allowedHistoryIds));
    }
    final rows = await query.get();

    if (rows.isEmpty) {
      return ToolExecutionResult.success('无历史消息');
    }

    // 倒序变正序，便于阅读
    final buf = StringBuffer();
    for (final m in rows.reversed) {
      final role = m.role;
      final charId = m.characterId ?? '';
      final content = m.content;
      if (role == 'user') {
        buf.writeln('[用户] $content');
      } else if (role == 'assistant') {
        buf.writeln('[${charId.isEmpty ? "AI" : charId}] $content');
      } else {
        buf.writeln('[$role] $content');
      }
    }
    return ToolExecutionResult.success(buf.toString().trim());
  }
}

/// 读角色卡。
///
/// 参数：
/// - card_id（必填）：角色卡 ID
class ReadCardTool extends Tool {
  @override
  String get name => 'read_card';

  @override
  String get description => '读取指定角色卡的完整内容（人设、背景、对话风格等）。'
      '用于审查角色行为是否符合人设，或导演规划时参考角色信息。'
      '全知视角下另含🔒私密卡；不知情（剧场）视角只有公开字段。';

  @override
  Map<String, dynamic> get parameters => {
        'type': 'object',
        'properties': {
          'card_id': {
            'type': 'string',
            'description': '角色卡 ID',
          },
        },
        'required': ['card_id'],
      };

  @override
  ToolCapability get capability => ToolCapability.readonly;

  @override
  Future<ToolExecutionResult> execute(
    Map<String, dynamic> args,
    ToolContext context,
  ) async {
    final cardId = args['card_id'] as String?;
    if (cardId == null || cardId.isEmpty) {
      return ToolExecutionResult.error('缺少参数 card_id');
    }

    final projection = context.projection;
    if (projection != null) {
      context.requireIdentity();
      projection.requireCard(cardId);
    }

    final db = context.db;
    final row = await (db.select(db.characterCards)
          ..where((t) => t.id.equals(cardId)))
        .getSingleOrNull();
    final session = await (db.select(db.conversations)
          ..where((t) => t.id.equals(context.sessionId)))
        .getSingleOrNull();
    bool hasBinding;
    try {
      if (session != null) activeBindings(session);
      hasBinding = session != null &&
          decodeBindings(session.memberRevisions).containsKey(cardId);
    } catch (_) {
      if (projection != null) {
        throw const CapabilityScopeViolation('会话资料绑定无效');
      }
      return ToolExecutionResult.error('读取被拒绝：会话资料绑定无效');
    }
    // The ID set is necessary but not sufficient when a scope is assembled by
    // another layer.  Re-check session membership and novel ownership at the
    // read boundary so a forged projection cannot cross stories.
    if (projection != null) {
      if (session == null) {
        throw const CapabilityScopeViolation('session 不存在');
      }
      final List<String> members;
      try {
        members = sessionMemberIds(session);
      } on FormatException {
        throw const CapabilityScopeViolation('session 成员 scope 无效');
      }
      if (!members.contains(cardId)) {
        throw CapabilityScopeViolation('card $cardId 不是当前 session 成员');
      }
      if (row?.novelId != null && row!.novelId != session.novelId) {
        throw CapabilityScopeViolation('card $cardId 不属于当前 novel');
      }
    }
    if (row == null && !hasBinding) {
      if (projection != null) {
        throw CapabilityScopeViolation('card $cardId 不存在于当前快照');
      }
      return ToolExecutionResult.error('角色卡不存在：$cardId');
    }

    String data;
    try {
      data = session != null &&
              (session.memberRevisions != null ||
                  session.memoryScope == 'independent')
          ? jsonEncode(await boundCard(db, context.sessionId, cardId))
          : row!.data;
    } catch (_) {
      if (projection != null) {
        throw const CapabilityScopeViolation('角色卡绑定或归属无效');
      }
      return ToolExecutionResult.error('读取被拒绝：角色卡绑定或归属无效');
    }
    if (data.isEmpty) {
      return ToolExecutionResult.success('角色卡为空：${row?.name ?? cardId}');
    }

    dynamic decoded;
    try {
      decoded = jsonDecode(data);
    } catch (_) {
      // Never echo malformed card data: private fields may be present in the
      // raw payload even when the JSON envelope cannot be parsed.
      return ToolExecutionResult.error('读取被拒绝：角色卡数据格式无效');
    }
    if (decoded is! Map) {
      // A JSON list/string/number is not a card object. Returning the raw
      // value would bypass public/private field filtering.
      return ToolExecutionResult.error('读取被拒绝：角色卡数据格式无效');
    }

    try {
      final json = Map<String, dynamic>.from(decoded);
      // 提取关键字段（兼容多种卡格式）
      final buf = StringBuffer();
      buf.writeln('角色卡：${json['name'] ?? row?.name ?? cardId}');
      final name = json['name'] ?? json['data']?['name'];
      if (name != null && name.toString().isNotEmpty) {
        buf.writeln('名称：$name');
      }
      final description = json['description'] ?? json['data']?['description'];
      if (description != null && description.toString().isNotEmpty) {
        buf.writeln('描述：$description');
      }
      final personality = json['personality'] ?? json['data']?['personality'];
      if (personality != null && personality.toString().isNotEmpty) {
        buf.writeln('性格：$personality');
      }
      final scenario = json['scenario'] ?? json['data']?['scenario'];
      if (scenario != null && scenario.toString().isNotEmpty) {
        buf.writeln('场景：$scenario');
      }
      final firstMes = json['first_mes'] ?? json['data']?['first_mes'];
      if (firstMes != null && firstMes.toString().isNotEmpty) {
        buf.writeln('开场白：$firstMes');
      }
      final mesExample = json['mes_example'] ?? json['data']?['mes_example'];
      if (mesExample != null && mesExample.toString().isNotEmpty) {
        buf.writeln('对话示例：$mesExample');
      }
      // A5 补账（3a）：全知视角读私密卡（做实「全知」口径）；theater
      // 不放开（exposePrivateCard 由导演轮按 knowledgeMode 传入），
      // 私密对不知情导演不存在——隔离不变式不变。
      if (context.permitsPrivateCard) {
        final privateText = json['private'];
        if (privateText is String && privateText.trim().isNotEmpty) {
          buf.writeln('🔒私密卡（仅全知视角可见，角色不会主动说破）：'
              '${privateText.trim()}');
        }
      }
      return ToolExecutionResult.success(buf.toString().trim());
    } catch (_) {
      // A partially malformed object must fail closed as well; never expose
      // the unfiltered source string as a compatibility fallback.
      return ToolExecutionResult.error('读取被拒绝：角色卡数据格式无效');
    }
  }
}

/// 读世界书条目。
///
/// 参数：
/// - worldbook_id（可选）：指定世界书 ID，不传则读会话挂载的所有世界书
/// - keyword（可选）：关键词过滤，只返回含关键词的条目
class ReadLoreTool extends Tool {
  @override
  String get name => 'read_lore';

  @override
  String get description => '读取世界书条目（设定资料、世界观、物品、地点等）。'
      '用于审查时对照设定一致性，或导演规划时参考世界观。';

  @override
  Map<String, dynamic> get parameters => {
        'type': 'object',
        'properties': {
          'worldbook_id': {
            'type': 'string',
            'description': '指定世界书 ID（可选，不传则读当前授权的所有世界书）',
          },
          'keyword': {
            'type': 'string',
            'description': '关键词过滤（可选，只返回含关键词的条目）',
          },
        },
      };

  @override
  ToolCapability get capability => ToolCapability.readonly;

  @override
  Future<ToolExecutionResult> execute(
    Map<String, dynamic> args,
    ToolContext context,
  ) async {
    try {
      final keyword = args['keyword'] as String?;
      final specifiedId = args['worldbook_id'] as String?;
      final projection = context.projection;
      context.requireIdentity();
      if (specifiedId != null && specifiedId.isNotEmpty) {
        projection?.requireWorldbook(specifiedId);
      }
      final scope = context.worldbookScope ??
          await GenerationWorldbookScope.resolve(context.db, context.sessionId);
      if (scope.sessionId != context.sessionId) {
        throw const WorldbookScopeException();
      }
      final worldbookIds = specifiedId != null && specifiedId.isNotEmpty
          ? <String>{specifiedId}
          : projection?.allowedWorldbookIds ?? scope.sessionWorldbookIds;
      if (worldbookIds.isEmpty) {
        return ToolExecutionResult.success('无挂载的世界书');
      }

      final books = scope.booksFor(worldbookIds);
      final buf = StringBuffer();
      var entryCount = 0;
      for (final book in books) {
        for (final entry in scope.entriesForBook(book.id)) {
          final keys = entry['keys'] ?? '';
          final content = entry['content'] ?? '';
          final comment = entry['comment'] ?? '';
          if (keyword != null && keyword.isNotEmpty) {
            final text = '$keys $content $comment'.toLowerCase();
            if (!text.contains(keyword.toLowerCase())) continue;
          }
          buf.writeln('---');
          buf.writeln('世界书：${book.name}');
          buf.writeln('关键词：$keys');
          if (comment.toString().isNotEmpty) {
            buf.writeln('备注：$comment');
          }
          buf.writeln('内容：$content');
          entryCount++;
        }
      }

      if (entryCount == 0) {
        return ToolExecutionResult.success(
            keyword == null ? '世界书无条目' : '未找到含关键词"$keyword"的条目');
      }
      return ToolExecutionResult.success(buf.toString().trim());
    } on WorldbookScopeException catch (error) {
      if (context.isScoped) {
        throw const CapabilityScopeViolation('世界书未挂载或不属于当前投影');
      }
      return ToolExecutionResult.fatal(error, '$error（未挂载）');
    }
  }
}

/// 正则检索文本（对齐 denova reviewer grep 检查禁用句式）。
///
/// 参数：
/// - pattern（必填）：正则表达式
/// - text（可选）：要检索的文本，不传则检索最近 20 条历史
class GrepTool extends Tool {
  @override
  String get name => 'grep';

  @override
  String get description => '用正则表达式检索文本，返回匹配的行。'
      '用于检查禁用句式（如破折号"——"、"不是...是..."句式）或查找特定内容。';

  @override
  Map<String, dynamic> get parameters => {
        'type': 'object',
        'properties': {
          'pattern': {
            'type': 'string',
            'description': '正则表达式',
          },
          'text': {
            'type': 'string',
            'description': '要检索的文本（可选，不传则检索最近 20 条历史消息）',
          },
        },
        'required': ['pattern'],
      };

  @override
  ToolCapability get capability => ToolCapability.readonly;

  @override
  Future<ToolExecutionResult> execute(
    Map<String, dynamic> args,
    ToolContext context,
  ) async {
    context.requireIdentity();
    final patternStr = args['pattern'] as String?;
    if (patternStr == null || patternStr.isEmpty) {
      return ToolExecutionResult.error('缺少参数 pattern');
    }

    RegExp regex;
    try {
      regex = RegExp(patternStr);
    } catch (e) {
      return ToolExecutionResult.error('正则表达式无效：$e');
    }

    String text;
    final textArg = args['text'] as String?;
    if (textArg != null && textArg.isNotEmpty) {
      context.projection?.requireStoryLine(
          (args['story_line_id'] as String?) ?? context.storyLineId);
      text = textArg;
    } else {
      // 检索最近 20 条历史
      final db = context.db;
      final storyLineId =
          (args['story_line_id'] as String?) ?? context.storyLineId;
      final projection = context.projection;
      if (projection != null) {
        await _requireHistoryScope(context, projection, storyLineId);
        if (projection.historySnapshotIsEmpty) {
          return ToolExecutionResult.success('无匹配');
        }
      }
      final query = db.select(db.messages)
        ..where((t) => t.sessionId.equals(context.sessionId))
        ..where((t) => t.storyLineId.equals(context.storyLineId))
        ..where((t) => t.visibility.equals('public'))
        ..where((t) =>
            t.groupId.isNull() |
            t.groupId.equals('') |
            t.isSelected.equals(true))
        ..where((t) => t.variant.isNull()) // B10：只渲染旁路行不进工具检索
        ..orderBy([
          (t) => OrderingTerm.desc(t.createdAt),
          (_) => OrderingTerm.desc(const CustomExpression<int>('rowid')),
        ])
        ..limit(20);
      if (projection != null) {
        query.where((t) => t.id.isIn(projection.allowedHistoryIds));
      }
      final rows = await query.get();
      text = rows.reversed.map((m) => m.content).join('\n');
    }

    final lines = text.split('\n');
    final matches = <String>[];
    for (var i = 0; i < lines.length; i++) {
      if (regex.hasMatch(lines[i])) {
        matches.add('${i + 1}: ${lines[i]}');
      }
    }

    if (matches.isEmpty) {
      return ToolExecutionResult.success('无匹配');
    }
    return ToolExecutionResult.success(
        '找到 ${matches.length} 处匹配：\n${matches.join('\n')}');
  }
}

/// 内置只读工具集工厂：返回所有内置只读工具。
List<Tool> builtinReadonlyTools() => [
      ReadHistoryTool(),
      ReadCardTool(),
      ReadLoreTool(),
      GrepTool(),
    ];
