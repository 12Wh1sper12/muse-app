// Acceptance bootstrap only. Production main never imports or seeds this data.
import 'dart:convert';
import 'package:drift/drift.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/application/bootstrap.dart';
import 'p0c_lab_fixture.dart' show p0cParagraph;

const m1ShortOpening = '雨停在你推门的那一刻。陆知遥从旧书里抬起头，将一封没有署名的信推到灯下。\n\n'
    '“你终于来了。”\n\n*他看了一眼窗外的雾港，声音放轻。*\n\n“这封信，已经等了你七年。”';
const m1LongOpening = '雾港的雨已经下了整整七天。\n\n'
    '你沿着海堤走来，鞋底带着细碎的砂。远处的灯塔每隔十二秒亮一次，把整座港口短暂地从黑暗中捞起，又轻轻放回去。旧书店的招牌在风里摇晃，门上那只铜铃却没有发出声音。\n\n'
    '*陆知遥坐在窗边。他面前摊着一本空白的航海日志，墨水瓶的盖子没有合上，像是有人刚刚停下一个没能写完的句子。*\n\n'
    '“别急着关门。”他说。\n\n'
    '你回过头。巷子里空无一人，只有水沿着石阶一级一级往下流。可他仍旧看着门外，好像在等另一个迟到的人。\n\n'
    '书店里有一种旧纸张和海盐混在一起的气味。靠墙的木柜上放着几张褪色的照片，其中一张拍的是夏天的码头：白色的渡轮，一群举着帽子的人，还有一个站在画面边缘、看不清面容的孩子。\n\n'
    '你认出了那件外套。那是你七岁那年最喜欢的外套。\n\n'
    '“照片不是我拍的。”陆知遥终于站起来，将一封信推到灯下，“但寄信的人说，如果你看到它，就会记起一些事情。”\n\n'
    '信封很轻。封口处的蜡印已经裂开，压出的图案是一只衔着钥匙的海鸟。你的名字写在正面，笔画有些颤抖，像是在一艘摇晃的船上完成的。\n\n'
    '*窗外传来脚步声。闻笙摘下沾满雨水的帽子，站在门口。她是灯塔的守夜人，也是这座城里唯一从不谈论七年前那场风暴的人。*\n\n'
    '“灯要灭了。”她说。\n\n'
    '陆知遥的手停在半空。他们对视了一眼，那是你看不懂的一眼。几秒钟后，远处的光如约扫过窗户，照亮三个人的影子。\n\n'
    '你忽然发现，照片里的那个孩子，手里也拿着这封信。\n\n'
    '“我们还有十二秒。”陆知遥把灯移近了一点，“你可以先拆信，也可以先问我一个问题。”\n\n'
    '海风翻过空白的日志。最末一页上，一行墨迹正在慢慢浮现。\n\n那是你的字。';
const m1ThirdOpening = '最后一班渡轮比时刻表晚了十七分钟。\n\n'
    '*陆知遥站在检票口，手中不是船票，而是一张折了两次的旧地图。*码头的广播响了又停，远处有人喊你的名字。\n\n'
    '“如果现在上船，”他把地图递给你，“明天早上，你就不会记得这座城。”\n\n'
    '闻笙提着灯从栈桥上走下来。她看了你一眼，没有催促，只把还在滴水的灯放在你们中间。\n\n'
    '“但如果留下，”她说，“你可能会想起不该想起的事。”\n\n船笛响了。你手里的信封微微发热。';

/// [dbPath] 传入时使用独立持久验收库：重启后 ID 稳定，已种子化则直接复用。
Future<ApiClient> createChatM1Fixture({String? dbPath}) async {
  final engine = await Engine.initForTesting(filePath: dbPath);
  final api = ApiClient.forDatabase(engine.db, strictSessionAllowed: (_) => false);
  await recoverBusinessFiles(api);
  if (dbPath != null && (await api.listGameCards()).isNotEmpty) {
    return api;
  }
  Future<String> card(String description, String opening,
      List<String> alternates, List<String> titles) async {
    final result = await api.createCard({
      'name': '陆知遥',
      'description': description,
      'first_mes': opening,
      'alternate_greetings': alternates,
      'default_model_id': 'mock:chat-m1',
      'extensions': {
        'muse_chat': {
          'title': '雾港来信',
          'subtitle': '雾港 · 旧书店 / 今夜，故事由你续写',
          'caption': '旧书店的守信人',
          'opening_titles': titles
        }
      },
    });
    return result['id'] as String;
  }

  final lu = await card('短开场 · 雾港来信', m1ShortOpening, [], ['雨夜的来信']);
  await card('长开场 · 灯塔熄灭之前', m1LongOpening, [], ['灯塔熄灭之前']);
  await card('多开场 · 三种开始', m1ShortOpening, [m1LongOpening, m1ThirdOpening],
      ['雨夜的来信', '灯塔熄灭之前', '最后一班渡轮']);
  // Exactly the same paragraph and count as P0-c; do not shorten the workload.
  await card('80段长文 · Profile压力资料', List.filled(80, p0cParagraph).join('\n\n'),
      [], ['雾港长夜']);
  final wen = await api.createCard({
    'name': '闻笙',
    'description': '灯塔的守夜人',
    'default_model_id': 'mock:chat-m1'
  });
  final session = await api.createSession(
      mode: 'group',
      memberIds: [lu, wen['id'] as String],
      name: '雾港来信',
      modelOverride: 'mock:chat-m1');
  final db = engine.db;
  // Synthetic replies are authored here against this exact bound card. Keep
  // their provenance explicit as production generation now does; do not infer
  // or backfill revisions on existing device/user messages.
  final bindings = await api.getSessionBindings(session.id);
  var sequence = 0;
  Future<void> message(String id, String role, String content,
      {String? group,
      int version = 0,
      bool selected = true,
      String status = 'complete'}) async {
    await db.into(db.messages).insert(MessagesCompanion.insert(
        id: id,
        sessionId: session.id,
        role: role,
        content: Value(content),
        characterId: role == 'assistant' ? Value(lu) : const Value.absent(),
        groupId: Value(group),
        version: Value(version),
        isSelected: Value(selected),
        provenance: Value(jsonEncode({
          'generation_status': status,
          if (role == 'assistant') 'card_revision_id': bindings[lu]
        })),
        createdAt: Value(
            DateTime.utc(2026, 1, 1).add(Duration(seconds: sequence++)))));
  }

  await message('m1-opening', 'assistant', m1ShortOpening);
  await message('m1-user', 'user', '为什么是七年？写这封信的人，现在在哪里？');
  await message('m1-old', 'assistant', '*他合上旧书。*\n\n“先别急着相信我。”',
      group: 'm1-reply', selected: false, status: 'stopped');
  await message(
      'm1-current',
      'assistant',
      '*陆知遥没有立刻回答。* 他将信翻过来，露出蜡封下的一小片蓝色。\n\n'
          '“有人希望你忘记，也有人一直等着你想起来。”\n\n*他把信轻轻推近。* 窗外，灯塔又亮了一次。',
      group: 'm1-reply',
      version: 1);
  return api;
}
