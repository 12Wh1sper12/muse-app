import 'dart:async';
import 'dart:convert';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/models.dart';
import 'package:muse_app/application/chat_configuration.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/ui/chat/chat_configuration_sheet.dart';
import 'package:muse_app/ui/chat/chat_host.dart';
import 'package:muse_app/ui/chat/chat_page.dart';
import 'package:muse_app/ui/worldbooks/worldbook_management_page.dart';
import 'support/session_isolation_fixture.dart';

// Only generation is fake. Metadata, navigation, copy, mount, receipts and reads
// use the existing application/API and a fresh in-memory database.
class _Generation extends ApiChatGateway {
  final AppDatabase db;
  int calls = 0;
  String? failure = 'worldbook_scope_invalid: 世界书授权已失效，请检查本会话挂载后重试。';
  Completer<void>? gate;
  _Generation(super.api, this.db);
  @override
  Future<ChatTurnResult> generate(ChatTurnRequest request,
      ChatCancellation cancellation, void Function(ChatEvent) emit) async {
    calls++;
    await gate?.future;
    if (failure != null) {
      return ChatTurnResult(
          outcome: ChatTurnOutcome.failed,
          error: failure,
          errorCode: failure!.startsWith('worldbook_scope_invalid:')
              ? 'worldbook_scope_invalid'
              : null);
    }
    await db.transaction(() async {
      await db.into(db.messages).insert(MessagesCompanion.insert(
          id: 'c01-player-$calls',
          sessionId: request.sessionId,
          role: 'user',
          content: Value(request.content),
          storyLineId: Value(request.storyLineId)));
      await db.into(db.messages).insert(MessagesCompanion.insert(
          id: 'c01-reply-$calls',
          sessionId: request.sessionId,
          role: 'assistant',
          characterId: Value(request.cards.keys.first),
          content: const Value('C01 合成回复已保存'),
          storyLineId: Value(request.storyLineId)));
    });
    return const ChatTurnResult(
        outcome: ChatTurnOutcome.committed, userSaved: true);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const secure = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late ApiClient api;
  late AppDatabase db;
  ChatWorkspace? workspace;
  late _Generation generator;
  late String sid, member;
  setUp(() async {
    await Engine.initForTesting();
    db = Engine.instance.db;
    api = legacyChatApi(db);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secure, (_) async => null);
  });
  tearDown(() async {
    workspace?.dispose();
    workspace = null;
    Engine.reset();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secure, null);
  });
  Finder key(String value) => find.byKey(Key(value));
  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 12; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 2)));
      await t.pump(const Duration(milliseconds: 50));
    }
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  }

  Future<void> tap(WidgetTester t, Finder target) async {
    await t.pump();
    await t.ensureVisible(target);
    await t.tap(target);
    await settle(t);
  }

  Future<void> reveal(WidgetTester t, Finder target,
      {double delta = 260}) async {
    final scroller = find
        .descendant(
            of: key('chat-configuration-scroll'),
            matching: find.byType(Scrollable))
        .first;
    if (target.evaluate().isEmpty) {
      await t.scrollUntilVisible(target, delta, scrollable: scroller);
    }
    await t.ensureVisible(target);
    await settle(t);
  }

  Future<void> seed(WidgetTester t,
      {String? novel,
      Map<String, dynamic> cardData = const {},
      List<String> manual = const [],
      List<Object?> embedded = const []}) async {
    await t.runAsync(() async {
      member = (await api.createCard({'name': '固定角色 C01', ...cardData},
          novelId: novel))['id'] as String;
      sid = (await api.createSession(
              mode: 'single',
              memberIds: [member],
              novelId: novel,
              name: '当前 C01 会话',
              worldbookIds: manual))
          .id;
      // Malformed synthetic payloads bypass typed fixture input only, never UI.
      await (db.update(db.conversations)..where((r) => r.id.equals(sid))).write(
          ConversationsCompanion(worldbook: Value(jsonEncode(embedded))));
      generator = _Generation(api, db);
      workspace = await ChatWorkspace.open(api, sid, [member],
          gateway: generator, versionHistory: MessageVersionHistory(db));
    });
    t.view.physicalSize = const Size(800, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(MaterialApp(
        theme: ThemeData.dark(), home: ChatPage(workspace: workspace!)));
    await settle(t);
  }

  Future<ChatConfiguration> inspect(WidgetTester t,
      {bool fromError = false}) async {
    if (fromError) {
      await tap(t, key('inspect-worldbook-sources'));
    } else {
      await tap(t, find.byTooltip('对话工具'));
      await tap(t, key('chat-worldbooks'));
    }
    final sheet =
        t.widget<ChatConfigurationSheet>(find.byType(ChatConfigurationSheet));
    expect(sheet.editor.sessionId, sid);
    expect(sheet.editor.error, isNull);
    expect(find.text('当前会话：当前 C01 会话'), findsOneWidget);
    return sheet.editor;
  }

  Future<void> failGeneration(WidgetTester t) async {
    await t.enterText(key('chat-draft'), '保留玩家输入 C01');
    await tap(t, key('chat-send'));
    expect(generator.calls, 1);
    expect(workspace!.chat!.state.draft, '保留玩家输入 C01');
    expect(find.textContaining('世界书授权已失效'), findsOneWidget);
    expect(key('inspect-worldbook-sources'), findsOneWidget);
    expect(await db.select(db.messages).get(), isEmpty);
  }

  Future<void> remove(WidgetTester t, String id) async {
    await reveal(t, key('worldbook-remove-$id'));
    await tap(t, key('worldbook-remove-$id'));
    expect(find.textContaining('确认后仍需保存挂载'), findsOneWidget);
    await tap(t, find.text('确认移除'));
    expect(await api.getSessionWorldbookIds(sid), contains(id));
  }

  Future<void> save(WidgetTester t, ChatConfiguration e) async {
    await reveal(t, key('config-save-worldbooks'), delta: -260);
    await tap(t, key('config-save-worldbooks'));
    expect(e.results[ConfigurationField.worldbooks], ConfigurationResult.saved);
    expect(find.text('已保存并重新读取确认。'), findsOneWidget);
  }

  Future<void> retrySuccess(WidgetTester t) async {
    await reveal(t, key('config-cancel'));
    await tap(t, key('config-cancel'));
    expect(workspace!.chat!.state.draft, '保留玩家输入 C01');
    generator.failure = null;
    generator.gate = Completer<void>();
    await t.ensureVisible(key('chat-feedback-action'));
    await t.tap(key('chat-feedback-action'));
    await t.pump();
    await t
        .tap(key('chat-send')); // Busy => stop intent, never a second submit.
    generator.gate!.complete();
    await settle(t);
    expect(generator.calls, 2);
    expect(workspace!.chat!.state.feedback?.message, '本轮已保存');
    expect(await db.select(db.messages).get(), hasLength(2));
    expect((await db.select(db.messages).get()).where((m) => m.role == 'user'),
        hasLength(1));
    expect(
        workspace!.chat!.state.messages.any((m) => m.content == 'C01 合成回复已保存'),
        isTrue);
    expect(key('inspect-worldbook-sources'), findsNothing);
  }

  testWidgets(
      'C01 A error to existing diagnosis, explicit manual removal, readback, retry; readonly retained',
      (t) async {
    await seed(t, manual: [
      'manual-missing'
    ], cardData: {
      'worldbook_ids': ['bound-missing'],
      'character_book': {
        'entries': [
          {'comment': '固定内嵌', 'worldbook_id': 'card-inner-missing'}
        ]
      }
    }, embedded: [
      {'comment': '会话内嵌', 'worldbook_id': 'session-inner-missing'}
    ]);
    final before = await (db.select(db.conversations)
          ..where((r) => r.id.equals(sid)))
        .getSingle();
    final page = t.state<ChatHostState>(find.byType(ChatHost));
    await failGeneration(t);
    final e = await inspect(t, fromError: true);
    expect(generator.calls, 1);
    expect(e.novelId, isNull);
    expect(key('open-novel-worldbooks'), findsNothing);
    expect(e.references.where((r) => !r.legal), hasLength(4));
    await remove(t, 'manual-missing');
    await save(t, e);
    expect(await api.getSessionWorldbookIds(sid), isEmpty);
    expect(e.references.where((r) => !r.legal), hasLength(3));
    expect(
        e.references.map((r) => r.id),
        containsAll(
            ['bound-missing', 'card-inner-missing', 'session-inner-missing']));
    await tap(
        t, key('reference-diagnostics-session.worldbook[0].worldbook_id'));
    await reveal(t, find.text('外部 ID：session-inner-missing'));
    expect(find.text('引用位置：session.worldbook[0].worldbook_id'), findsOneWidget);
    await reveal(t, key('worldbook-issues'), delta: -260);
    expect(key('worldbook-issues'), findsOneWidget);
    final after = await (db.select(db.conversations)
          ..where((r) => r.id.equals(sid)))
        .getSingle();
    expect(after.memberRevisions, before.memberRevisions);
    expect(after.worldbook, before.worldbook);
    await retrySuccess(t);
    expect(t.state<ChatHostState>(find.byType(ChatHost)), same(page));
    expect(await api.getSessionWorldbookIds(sid), isEmpty);
    expect(
        (await api.inspectSessionWorldbooks(sid))
            .references
            .where((r) => !r.legal),
        hasLength(3));
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'C01 B novel diagnosis to existing B2 copy cancel and success, return, explicit mount and retry',
      (t) async {
    final novel = await api.createNovel(name: '目标小说 C01', data: {});
    final other = await api.createNovel(name: '其他小说 C01', data: {});
    final original = await api.saveWorldbook(name: '待复制原件', entries: []);
    final foreign =
        await api.saveWorldbook(name: '其他小说秘密', entries: [], novelId: other);
    await seed(t, novel: novel, manual: [original]);
    final page = t.state<ChatHostState>(find.byType(ChatHost));
    await failGeneration(t);
    final e = await inspect(t, fromError: true);
    expect(e.novelId, novel);
    expect(find.textContaining('小说：目标小说 C01'), findsOneWidget);
    expect(e.books, isEmpty);
    await tap(t, key('open-novel-worldbooks'));
    final management =
        t.widget<WorldbookManagementPage>(find.byType(WorldbookManagementPage));
    expect(management.scope.novelId, novel);
    expect(find.textContaining('目标小说 C01'), findsWidgets);
    expect(generator.calls, 1);
    await tap(t, key('worldbooks-copy'));
    expect(key('copy-source-$foreign'), findsNothing);
    await tap(t, key('copy-source-$original'));
    await tap(t, key('worldbook-copy-submit'));
    expect(find.textContaining('不会自动修改游戏会话挂载'), findsWidgets);
    await tap(t, find.text('取消').last);
    expect(
        await api
            .inspectManagedWorldbooks(WorldbookManagementScope.novel(novel)),
        isEmpty);
    expect(await api.getSessionWorldbookIds(sid), [original]);
    await tap(t, key('worldbook-copy-submit'));
    await tap(t, key('worldbook-copy-confirm'));
    final copies = await api
        .inspectManagedWorldbooks(WorldbookManagementScope.novel(novel));
    expect(copies, hasLength(1));
    final copy = copies.single.id;
    expect(copy, isNot(original));
    expect(copies.single.novelId, novel);
    expect(await api.getSessionWorldbookIds(sid), [original]);
    await t.pageBack();
    await settle(t);
    expect(find.byType(ChatConfigurationSheet), findsOneWidget);
    expect(
        t
            .widget<ChatConfigurationSheet>(find.byType(ChatConfigurationSheet))
            .editor,
        same(e));
    expect(e.selectedBooks, {original});
    expect(e.books.map((b) => b['id']), [copy]);
    expect(key('worldbook-$foreign'), findsNothing);
    expect(e.references.single.issue, WorldbookReferenceIssue.novelGlobal);
    await reveal(t, key('worldbook-$copy'));
    await tap(t, key('worldbook-$copy'));
    expect(await api.getSessionWorldbookIds(sid), [original]);
    await remove(t, original);
    await save(t, e);
    expect(await api.getSessionWorldbookIds(sid), [copy]);
    await retrySuccess(t);
    expect(t.state<ChatHostState>(find.byType(ChatHost)), same(page));
    expect(await api.getSessionWorldbookIds(sid), [copy]);
    expect(
        await api
            .inspectManagedWorldbooks(WorldbookManagementScope.novel(other)),
        hasLength(1));
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('C01 ordinary generation error has no worldbook action',
      (t) async {
    await seed(t);
    generator.failure = '普通合成网络错误';
    await t.enterText(key('chat-draft'), '普通输入');
    await tap(t, key('chat-send'));
    expect(find.textContaining('普通合成网络错误'), findsOneWidget);
    expect(key('inspect-worldbook-sources'), findsNothing);
    expect(workspace!.chat!.state.draft, '普通输入');
    expect(generator.calls, 1);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'C01 stale novel session context blocks management before navigation',
      (t) async {
    final a = await api.createNovel(name: '旧小说', data: {});
    final b = await api.createNovel(name: '新小说', data: {});
    await seed(t, novel: a);
    final e = await inspect(t);
    await (db.update(db.conversations)..where((r) => r.id.equals(sid)))
        .write(ConversationsCompanion(novelId: Value(b)));
    await tap(t, key('open-novel-worldbooks'));
    expect(find.byType(WorldbookManagementPage), findsNothing);
    expect(e.scopeInvalid, isTrue);
    expect(find.textContaining('当前小说上下文已失效'), findsOneWidget);
    expect(
        await api.inspectManagedWorldbooks(WorldbookManagementScope.novel(a)),
        isEmpty);
    expect(
        await api.inspectManagedWorldbooks(WorldbookManagementScope.novel(b)),
        isEmpty);
    await t.pumpWidget(const SizedBox.shrink());
  });

  for (final kind in [
    'bound-missing',
    'bound-foreign',
    'session-missing',
    'character-foreign',
    'no-external'
  ]) {
    testWidgets(
        'C01 C readonly $kind uses actual pinned revision and path, manual save preserves sources',
        (t) async {
      final novel = await api.createNovel(name: '他人小说', data: {});
      final foreign = await api.saveWorldbook(
          name: '禁止泄漏名称 C01', entries: [], novelId: novel);
      final bad = kind.contains('foreign') ? foreign : 'readonly-missing';
      final cardData = <String, dynamic>{
        if (kind.startsWith('bound')) 'worldbook_ids': [bad],
        'character_book': {
          'entries': [
            {
              'comment': '固定旧条目',
              if (kind.startsWith('character')) 'nested': {'worldbook_id': bad}
            }
          ]
        }
      };
      await seed(t,
          manual: ['manual-missing'],
          cardData: cardData,
          embedded: [
            {
              'comment': '会话只读条目',
              if (kind.startsWith('session')) 'worldbook_id': bad
            }
          ]);
      final before = await (db.select(db.conversations)
            ..where((r) => r.id.equals(sid)))
          .getSingle();
      final pinned = (await api.getSessionBindings(sid))[member]!;
      await api.updateCard(member, {
        'name': '最新卡不能替代 C01',
        'worldbook_ids': [],
        'character_book': {
          'entries': [
            {'comment': '最新卡内容不能出现 C01'}
          ]
        }
      });
      final e = await inspect(t);
      await tap(t, key('bound-diagnostics-$member'));
      await reveal(t, find.text('实际绑定修订：$pinned'));
      expect(find.text('绑定角色：固定角色 C01 · $member'), findsOneWidget);
      expect(find.text('实际绑定修订：$pinned'), findsOneWidget);
      await reveal(t, find.text('固定旧条目'));
      expect(find.text('最新卡内容不能出现 C01'), findsNothing);
      expect(find.textContaining('只读原因：固定修订'), findsOneWidget);
      final readonly = e.references
          .where((r) => r.source != WorldbookReferenceSource.manual)
          .toList();
      if (kind == 'no-external') {
        expect(readonly, isEmpty);
        await reveal(t, find.text('未发现此类外部引用。').last);
        expect(find.text('未发现此类外部引用。'), findsWidgets);
      } else {
        expect(readonly, hasLength(1));
        expect(readonly.single.id, bad);
        expect(
            readonly.single.issue,
            kind.contains('foreign')
                ? WorldbookReferenceIssue.independentPrivate
                : WorldbookReferenceIssue.missing);
        final path = kind.startsWith('bound')
            ? 'card.worldbook_ids[0]'
            : kind.startsWith('character')
                ? 'card.character_book.entries[0].nested.worldbook_id'
                : 'session.worldbook[0].worldbook_id';
        await tap(t, key('reference-diagnostics-$path'));
        await reveal(t, find.text('引用位置：$path'));
        expect(find.text('外部 ID：$bad'), findsOneWidget);
        expect(find.text('引用位置：$path'), findsOneWidget);
        expect(find.textContaining('禁止泄漏名称 C01'), findsNothing);
      }
      await reveal(t, key('worldbook-remove-manual-missing'), delta: -260);
      expect(
          find.byWidgetPredicate((w) =>
              w is TextButton &&
              w.key is ValueKey<String> &&
              (w.key as ValueKey<String>)
                  .value
                  .startsWith('worldbook-remove-')),
          findsOneWidget);
      expect(find.widgetWithText(TextButton, '重绑'), findsNothing);
      expect(find.widgetWithText(TextButton, '迁移'), findsNothing);
      await remove(t, 'manual-missing');
      await save(t, e);
      expect(
          e.references
              .where((r) => r.source != WorldbookReferenceSource.manual)
              .map((r) => (r.id, r.path, r.issue)),
          readonly.map((r) => (r.id, r.path, r.issue)));
      if (kind != 'no-external') {
        await reveal(t, key('worldbook-issues'), delta: -260);
        expect(key('worldbook-issues'), findsOneWidget);
      }
      final after = await (db.select(db.conversations)
            ..where((r) => r.id.equals(sid)))
          .getSingle();
      expect(after.memberRevisions, before.memberRevisions);
      expect(after.worldbook, before.worldbook);
      expect(await api.getSessionWorldbookIds(sid), isEmpty);
      await t.pumpWidget(const SizedBox.shrink());
    });
  }

  final goodA = {'uid': 1, 'comment': '正常条目 A', 'content': '正常内容 A'};
  final goodB = {'uid': 2, 'comment': '正常条目 B', 'content': '正常内容 B'};
  final cases = <String, List<Object?>>{
    'only number': [1],
    'only null': [null],
    'only strings': ['invalid', 'bad'],
    'map number': [goodA, 1, goodB],
    'map null': [goodA, null, goodB],
    'map string': [goodA, 'invalid', goodB],
    'map list': [goodA, [], goodB],
    'interleaved': [goodA, 1, goodB, null, 'invalid', []],
  };
  for (final entry in cases.entries) {
    testWidgets(
        'C01 D mounted embedded ${entry.key}: ordered placeholders, siblings and bytes unchanged, zero writes',
        (t) async {
      await seed(t, embedded: entry.value);
      final before = await (db.select(db.conversations)
            ..where((r) => r.id.equals(sid)))
          .getSingle();
      final changes =
          (await db.customSelect('SELECT total_changes() AS n').getSingle())
              .read<int>('n');
      final e = await inspect(t);
      expect(e.embedded, entry.value);
      double previousY = -double.infinity;
      for (var i = 0; i < entry.value.length; i++) {
        final target = key('session-entry-$i');
        await reveal(t, target);
        final item = entry.value[i];
        if (item is Map) {
          expect(find.text(item['comment'] as String), findsOneWidget);
          await tap(t, target);
          expect(find.text(item['content'] as String), findsOneWidget);
        } else {
          expect(
              find.descendant(
                  of: target,
                  matching:
                      find.textContaining('条目 ${i + 1}：数据结构异常，无法安全读取（只读）')),
              findsOneWidget);
        }
      }
      // Every item stays mounted in the existing list and has increasing content
      // coordinates (screen y + scroll offset), independent of auto scrolling.
      final scroll = t
          .state<ScrollableState>(find
              .descendant(
                  of: key('chat-configuration-scroll'),
                  matching: find.byType(Scrollable))
              .first)
          .position;
      for (var i = 0; i < entry.value.length; i++) {
        final y = t.getTopLeft(key('session-entry-$i')).dy + scroll.pixels;
        expect(y, greaterThan(previousY));
        previousY = y;
      }
      final after = await (db.select(db.conversations)
            ..where((r) => r.id.equals(sid)))
          .getSingle();
      expect(after.worldbook, before.worldbook);
      expect(after.memberRevisions, before.memberRevisions);
      expect(
          (await db.customSelect('SELECT total_changes() AS n').getSingle())
              .read<int>('n'),
          changes);
      expect(generator.calls, 0);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
    });
  }
}
