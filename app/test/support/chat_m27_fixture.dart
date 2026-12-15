// M2-7 independent synthetic workloads. Never imported by production main.
import 'dart:convert';
import 'package:drift/drift.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'p0c_lab_fixture.dart' show p0cParagraph;

const m27Eighty = 'eighty';
String m27LongText(int count) =>
    List.generate(count, (i) => '第$i段。$p0cParagraph Mixed English 123；「灯仍然亮着。」')
        .join('\n\n');
String get m27OriginalEighty => List.filled(80, p0cParagraph).join('\n\n');

/// Stress-only projection. Production gateway intentionally retains limit=100.
class M27HistoryGateway extends ApiChatGateway {
  M27HistoryGateway(super.api);
  @override
  Future<ChatHistory> loadHistory(String sid, String line) async {
    final messages = await api.getMessages(sid, limit: 2000, storyLineId: line);
    final groups = messages.map((m) => m.groupId).whereType<String>().toSet();
    return ChatHistory(
        messages,
        groups.isEmpty
            ? const {}
            : await api.getGroupInfos(sid, groups.toList(), storyLineId: line));
  }
}

Future<Map<String, String>> seedM27(ApiClient api, AppDatabase db) async {
  final existing = await db.select(db.conversations).get();
  if (existing.isNotEmpty) {
    if (existing.any((r) => !r.name.startsWith('chat_m27_'))) {
      throw StateError('M27 refuses a database containing other data');
    }
    return {for (final row in existing) row.name.substring(9): row.id};
  }
  final members = <String>[];
  for (final name in ['守灯人', '引路人']) {
    members.add((await api.createCard({
      'name': 'M27 $name',
      'default_model_id': 'm27local:actor',
      'first_mes': p0cParagraph,
      'alternate_greetings': [m27OriginalEighty, '“第三个开场。”'],
    }))['id'] as String);
  }
  final result = <String, String>{};
  for (final scenario in [
    'normal',
    'history300',
    'history1200',
    m27Eighty,
    'long30k',
    'paragraphs500'
  ]) {
    final sid = (await api.createSession(
            mode: 'group',
            memberIds: members,
            name: 'chat_m27_$scenario',
            modelOverride: 'm27local:actor'))
        .id;
    result[scenario] = sid;
    final bindings = await api.getSessionBindings(sid);
    final count = scenario == 'history1200'
        ? 1200
        : scenario == 'history300'
            ? 300
            : scenario == 'normal'
                ? 20
                : 2;
    final rows = <MessagesCompanion>[];
    for (var i = 0; i < count; i++) {
      final user = i % 3 == 0;
      final actor = members[i % 2];
      var text = user
          ? 'M27 用户第$i条：请接着讲述，保留中文、English及标点。'
          : 'M27 消息$i\n\n${m27LongText(2)}';
      if (i == 1) {
        if (scenario == m27Eighty) text = m27OriginalEighty;
        if (scenario == 'long30k') text = List.filled(500, p0cParagraph).join();
        if (scenario == 'paragraphs500') text = m27LongText(500);
      }
      final versioned = !user && i % 20 == 19;
      final group = versioned ? 'm27-$sid-g$i' : null;
      MessagesCompanion row(
              String id, String content, int version, bool selected) =>
          MessagesCompanion.insert(
            id: id,
            sessionId: sid,
            role: user ? 'user' : 'assistant',
            content: Value(content),
            characterId: user ? const Value.absent() : Value(actor),
            groupId: Value(group),
            version: Value(version),
            isSelected: Value(selected),
            provenance: Value(jsonEncode({
              'generation_status': 'complete',
              if (!user) 'card_revision_id': bindings[actor]
            })),
            createdAt:
                Value(DateTime.utc(2026, 1, 1).add(Duration(seconds: i))),
          );
      if (versioned) {
        rows.add(row('m27-$sid-$i-v0', 'M27 旧版本$i。*她转过身。*“请看旧页。”', 0, false));
      }
      rows.add(row('m27-$sid-$i', text, versioned ? 1 : 0, true));
      if (i % 100 == 99) {
        rows.add(MessagesCompanion.insert(
            id: 'm27-$sid-event$i',
            sessionId: sid,
            role: 'assistant',
            content: Value('M27 旁路事件$i'),
            variant: const Value('director_ledger'),
            createdAt: Value(DateTime.utc(2026, 1, 1)
                .add(Duration(seconds: i, milliseconds: 1)))));
      }
    }
    await db.batch((batch) => batch.insertAll(db.messages, rows));
    final line = await api.createStoryLineInSession(sid, 'M27 庭院B');
    await db.into(db.messages).insert(MessagesCompanion.insert(
        id: 'm27-$sid-B',
        sessionId: sid,
        storyLineId: Value(line),
        role: 'assistant',
        characterId: Value(members.last),
        content: const Value('M27 B独立正文。“庭院里没有回声。”')));
  }
  return result;
}
