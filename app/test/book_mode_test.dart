// 写作模式（阶段 4）：书页、书里的对话页、收进章节、从角色库添加角色。
import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/book_workspace.dart';
import 'package:muse_app/application/chapter_collect.dart';
import 'package:muse_app/application/chat_reading_preferences.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/chat/message_version_history.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/core/services/key_store.dart';
import 'package:muse_app/models.dart';
import 'package:muse_app/ui/book/book_chat_page.dart';
import 'package:muse_app/ui/book/book_page.dart';
import 'package:muse_app/ui/library/library_navigation.dart';
import 'package:muse_app/ui/settings/player_persona_page.dart';
import 'package:muse_app/ui/settings/settings_hub_page.dart';

import 'support/chat_m27_fixture.dart';

class _MemoryKeys implements KeyStoreBackend {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

/// Loads only the newest message, as a long chat keeps only its tail.
class _TailGateway extends ApiChatGateway {
  _TailGateway(super.api);
  @override
  Future<ChatHistory> loadHistory(String sid, String line) async {
    final messages = await api.getMessages(sid, storyLineId: line);
    return ChatHistory(messages.sublist(messages.length - 1), const {});
  }
}

ChatMessage _ai(String text, {String? variant, String visibility = 'public'}) =>
    ChatMessage(
        role: 'assistant',
        content: text,
        variant: variant,
        visibility: visibility);

ChatMessage _me(String text) => ChatMessage(role: 'user', content: text);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('收进章节的正文', () {
    test('keeps the prose, drops panels, code, checks and blocked replies', () {
      final text = collectedChapterText([
        _ai('雨下了一夜。\n\n*她推开门*，"你来了。"'),
        _ai('<div class="status">好感 10</div>'),
        _ai('```\nlog\n```\n\n灯灭了。'),
        _ai('检定 15', variant: 'dice_check'),
        _ai('串戏的话', visibility: 'quarantined'),
      ], includePlayer: false);
      expect(text, '雨下了一夜。\n\n她推开门，"你来了。"\n\n灯灭了。');
    });

    test('tags left inside a line go, their words stay', () {
      expect(
          collectedChapterText(
              [_ai('她笑了。<span class="mood">开心</span>')],
              includePlayer: false),
          '她笑了。开心');
    });

    test("the player's lines go in only when asked", () {
      final messages = [_ai('门开了。'), _me('我走进去。'), _ai('屋里很暗。')];
      expect(collectedChapterText(messages, includePlayer: false),
          '门开了。\n\n屋里很暗。');
      expect(collectedChapterText(messages, includePlayer: true),
          '门开了。\n\n我走进去。\n\n屋里很暗。');
    });
  });

  group('with the app', () {
    const storage =
        MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    late AppDatabase db;
    late ApiClient api;
    late Directory root;
    late String bookId, libraryCard;

    setUp(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(storage, (_) async => null);
      KeyStore.setBackendsForTesting(
          secret: _MemoryKeys(), preferences: _MemoryKeys());
      root = await Directory.systemTemp.createTemp('muse-book-');
      db = (await Engine.initForTesting()).db;
      api = ApiClient.forDatabase(db,
          cardArtStore: CardArtStore(root.path),
          strictSessionAllowed: (_) => false);
      bookId = await api.createNovel(
          name: '灯塔手记', kind: NovelKind.book, data: {'mode': 'group'});
      libraryCard = (await api.createCard({
        'name': '林砚',
        'description': '守灯人。',
        'first_mes': '灯亮了，{{user}}。',
      }))['id'] as String;
    });

    tearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(storage, null);
      KeyStore.resetBackendsForTesting();
      Engine.reset();
      await root.delete(recursive: true);
    });

    group('book controller', () {
      test('a library card is copied in once and the original stays', () async {
        final book = BookWorkspaceController(api: api, bookId: bookId);
        addTearDown(book.dispose);
        expect(await book.addFromLibrary(libraryCard), BookCharacterAdd.added);
        expect(await book.addFromLibrary(libraryCard),
            BookCharacterAdd.alreadyInBook);
        final member = book.snapshot!.members.single;
        expect(member.name, '林砚');
        expect(member.sourceCardId, libraryCard);
        expect(member.id, isNot(libraryCard), reason: 'the book has a copy');
        expect((await api.getCardDetail(libraryCard))!.novelId, isNull);
      });

      test('a new conversation saves the chosen opening', () async {
        final book = BookWorkspaceController(api: api, bookId: bookId);
        addTearDown(book.dispose);
        await book.addFromLibrary(libraryCard);
        final member = book.snapshot!.members.single;
        final id = await book.createConversation(
          memberIds: [member.id],
          name: '雨夜',
          opening: GameChatOpening.firstMes('灯亮了，你。'),
          openingCardId: member.id,
        );
        expect(book.snapshot!.conversations.single.id, id);
        expect(book.snapshot!.conversations.single.name, '雨夜');
        final messages = await api.getMessages(id);
        expect(messages.single.content, '灯亮了，你。');
        expect(messages.single.characterId, member.id);
      });

      test('collecting writes a new chapter or appends to one', () async {
        final first = await collectIntoChapter(api,
            bookId: bookId,
            target: const NewChapterTarget('第一章'),
            text: '雨下了一夜。');
        var chapter = (await api.getChapter(first))!;
        expect(chapter['title'], '第一章');
        expect(chapter['content'], '雨下了一夜。');

        await collectIntoChapter(api,
            bookId: bookId,
            target: AppendChapterTarget(first),
            text: '灯灭了。');
        chapter = (await api.getChapter(first))!;
        expect(chapter['content'], '雨下了一夜。\n\n灯灭了。');
        expect(chapter['revision'], 1);

        final other = await api.createNovel(
            name: '另一本', kind: NovelKind.book, data: {'mode': 'group'});
        await expectLater(
            collectIntoChapter(api,
                bookId: other,
                target: AppendChapterTarget(first),
                text: '不该写进去'),
            throwsStateError,
            reason: 'a chapter of another book is refused');
        expect((await api.getChapter(first))!['content'],
            '雨下了一夜。\n\n灯灭了。');
      });
    });

    Future<void> settle(WidgetTester t, {int rounds = 30}) async {
      for (var i = 0; i < rounds; i++) {
        await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)));
        await t.pump(const Duration(milliseconds: 30));
      }
    }

    Future<void> tap(WidgetTester t, Finder target) async {
      if (target.evaluate().isEmpty) {
        await t.scrollUntilVisible(target, 200,
            scrollable: find.byType(Scrollable).first);
      }
      if (target.hitTestable().evaluate().isEmpty) {
        await Scrollable.ensureVisible(t.element(target), alignment: 0.5);
        await t.pump();
      }
      await t.tap(target);
      await settle(t);
    }

    group('book page', () {
      Future<void> pumpBook(WidgetTester t,
          {Widget Function(ApiClient)? importPage}) async {
        t.view.physicalSize = const Size(1080, 2340);
        t.view.devicePixelRatio = 3;
        addTearDown(t.view.reset);
        await t.pumpWidget(MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => BookPage(
                    api: api,
                    bookId: bookId,
                    navigation: LibraryNavigation(
                        api: api, versionHistory: MessageVersionHistory(db)),
                    deskBuilder: (_, __, ___, chapter) =>
                        Scaffold(body: Text('desk:$chapter')),
                    importPageBuilder: importPage,
                  ),
                )),
                child: const Text('open-book'),
              ),
            ),
          ),
        ));
        await t.tap(find.text('open-book'));
        await settle(t);
      }

      testWidgets('shows the book and adds a character from the library',
          (t) async {
        await pumpBook(t);
        expect(find.byKey(const Key('book-title')), findsOneWidget);
        expect(find.text('灯塔手记'), findsOneWidget);

        await tap(t, find.byKey(const Key('book-add-character')));
        await tap(t, find.byKey(Key('book-add-card-$libraryCard')));
        expect(find.text('已把林砚加进这本书。'), findsOneWidget);
        final members = await t.runAsync(() => api.listNovelMembers(bookId));
        expect(members!.single.sourceCardId, libraryCard);
        expect(find.byKey(Key('book-member-${members.single.id}')),
            findsOneWidget);

        // Already in the book: shown, but not offered again.
        await tap(t, find.byKey(const Key('book-add-character')));
        expect(find.text('已在书里'), findsOneWidget);
      });

      testWidgets('an imported card goes to the library and into the book',
          (t) async {
        String? imported;
        await pumpBook(t,
            importPage: (api) => Builder(
                  builder: (context) => Scaffold(
                    body: TextButton(
                      onPressed: () async {
                        final card = await api.createCard({'name': '阿澄'});
                        imported = card['id'] as String;
                        if (context.mounted) {
                          Navigator.of(context).pop(imported);
                        }
                      },
                      child: const Text('fake-import'),
                    ),
                  ),
                ));
        await tap(t, find.byKey(const Key('book-add-character')));
        await tap(t, find.byKey(const Key('book-add-import')));
        await tap(t, find.text('fake-import'));
        expect(find.text('已加进这本书，已同时存入角色库。'), findsOneWidget);
        final library = await t.runAsync(api.listGameCards);
        expect(library!.map((c) => c.id), contains(imported));
        final members = await t.runAsync(() => api.listNovelMembers(bookId));
        expect(members!.single.sourceCardId, imported);
      });

      testWidgets('a chapter opens the writing desk at that chapter',
          (t) async {
        final chapter = (await t.runAsync(() =>
            api.createChapter(novelId: bookId, title: '第一章')))!;
        await pumpBook(t);
        await tap(t, find.byKey(Key('book-chapter-$chapter')));
        expect(find.text('desk:$chapter'), findsOneWidget);
      });

      testWidgets('a new conversation opens the book chat page', (t) async {
        await t.runAsync(() => BookWorkspaceController(
                api: api, bookId: bookId)
            .addFromLibrary(libraryCard));
        await pumpBook(t);
        await tap(t, find.byKey(const Key('book-new-conversation')));
        expect(find.byKey(const Key('book-conversation-opening')),
            findsOneWidget);
        await t.enterText(
            find.byKey(const Key('book-conversation-name')), '雨夜');
        await tap(t, find.byKey(const Key('book-conversation-create')));
        await settle(t, rounds: 40);
        expect(find.byType(BookChatPage), findsOneWidget);
        expect(find.text('雨夜'), findsOneWidget);
        expect(find.text('林砚与你 · 开场'), findsOneWidget);

        await tap(t, find.byKey(const Key('book-chat-back')));
        await settle(t, rounds: 20);
        expect(find.byType(BookChatPage), findsNothing);
        expect(find.byKey(const Key('book-page')), findsOneWidget);
        expect(find.text('雨夜'), findsOneWidget,
            reason: 'the list shows the new conversation');
      });

      testWidgets('a second member brings the group-only openings', (t) async {
        final controller = BookWorkspaceController(api: api, bookId: bookId);
        await t.runAsync(() async {
          final lin = await api.createCard({
            'name': '阿灯',
            'first_mes': '灯亮了。',
            'group_only_greetings': ['阿灯看了看在场的每个人。'],
          });
          await controller.addFromLibrary(lin['id'] as String);
          await controller.addFromLibrary(libraryCard);
        });
        final members = (await t.runAsync(() => api.listNovelMembers(bookId)))!;
        final other = members.firstWhere((m) => m.name == '林砚');
        await pumpBook(t);
        await tap(t, find.byKey(const Key('book-new-conversation')));
        expect(find.text('1 / 2'), findsNothing,
            reason: 'alone, only the solo opening');
        await tap(t, find.byKey(Key('book-conversation-member-${other.id}')));
        expect(find.text('1 / 2'), findsOneWidget);
        await tap(t, find.byKey(Key('book-conversation-member-${other.id}')));
        expect(find.text('1 / 2'), findsNothing);
      });

      testWidgets('without characters a new conversation asks for one first',
          (t) async {
        await pumpBook(t);
        await tap(t, find.byKey(const Key('book-new-conversation')));
        expect(find.text('先给这本书添加角色。'), findsOneWidget);
      });

      testWidgets('deleting the book leaves the page', (t) async {
        await pumpBook(t);
        await tap(t, find.byKey(const Key('book-menu')));
        await tap(t, find.byKey(const Key('book-menu-delete')));
        await tap(t, find.byKey(const Key('confirm-delete-book')));
        expect(find.byType(BookPage), findsNothing);
        expect(await t.runAsync(() => api.listNovelSummaries()), isEmpty);
      });

      testWidgets('settings has a player persona row', (t) async {
        await t.pumpWidget(MaterialApp(home: SettingsHubPage(api: api)));
        await settle(t, rounds: 10);
        await tap(t, find.byKey(const Key('settings-persona')));
        expect(find.byType(PlayerPersonaPage), findsOneWidget);
      });

      testWidgets('the persona entry opens the player settings', (t) async {
        await pumpBook(t);
        await tap(t, find.byKey(const Key('book-persona')));
        expect(find.byType(PlayerPersonaPage), findsOneWidget);
        await t.enterText(find.byKey(const Key('persona-name')), '阿澄');
        await tap(t, find.byKey(const Key('persona-save')));
        expect((await t.runAsync(api.playerPersona))!.name, '阿澄');
      });

      testWidgets('the player settings save a global instruction with a depth',
          (t) async {
        await t.pumpWidget(MaterialApp(home: PlayerPersonaPage(api: api)));
        await settle(t, rounds: 10);
        await t.enterText(find.byKey(const Key('global-instruction')), '保持简短');
        await t.enterText(
            find.byKey(const Key('global-instruction-depth')), '2');
        await tap(t, find.byKey(const Key('persona-save')));
        final prefs = (await t.runAsync(api.promptPreferences))!;
        expect(prefs.instruction,
            const GlobalInstruction(content: '保持简短', depth: 2));

        await t.enterText(
            find.byKey(const Key('global-instruction-depth')), '深');
        await tap(t, find.byKey(const Key('persona-save')));
        expect(find.byKey(const Key('persona-error')), findsOneWidget);
        expect((await t.runAsync(api.promptPreferences))!.instruction.depth, 2);
      });
    });

    group('book chat page', () {
      late ChatReadingPreferences reading;
      late String member, session;

      setUp(() async {
        reading = ChatReadingPreferences(
            key: 'book_mode_test', read: () async => '', write: (_) async {});
        await reading.load();
      });

      Future<ChatWorkspace> open(WidgetTester t, {bool tailOnly = false}) async =>
          (await t.runAsync(() async {
            final book = BookWorkspaceController(api: api, bookId: bookId);
            await book.addFromLibrary(libraryCard);
            member = book.snapshot!.members.single.id;
            session = await book.createConversation(
              memberIds: [member],
              name: '雨夜',
              opening: GameChatOpening.firstMes('雨下了一夜。'),
              openingCardId: member,
            );
            book.dispose();
            await db.into(db.messages).insert(MessagesCompanion.insert(
                  id: 'me-1',
                  sessionId: session,
                  role: 'user',
                  content: const Value('我推开门。'),
                ));
            await db.into(db.messages).insert(MessagesCompanion.insert(
                  id: 'ai-1',
                  sessionId: session,
                  role: 'assistant',
                  characterId: Value(member),
                  content: const Value(
                      '屋里很暗。\n<div class="status">好感 10</div>'),
                ));
            return ChatWorkspace.open(api, session, [member],
                versionHistory: MessageVersionHistory(db),
                gateway:
                    tailOnly ? _TailGateway(api) : M27HistoryGateway(api),
                coordinator: false);
          }))!;

      Future<void> pumpChat(WidgetTester t, ChatWorkspace workspace) async {
        t.view.physicalSize = const Size(1080, 2340);
        t.view.devicePixelRatio = 3;
        addTearDown(t.view.reset);
        final navigator = GlobalKey<NavigatorState>();
        await t.pumpWidget(MaterialApp(
          navigatorKey: navigator,
          home: const Scaffold(body: Text('书页')),
        ));
        unawaited(navigator.currentState!.push<void>(MaterialPageRoute(
          builder: (_) => BookChatPage(
            workspace: workspace,
            api: api,
            bookId: bookId,
            bookName: '灯塔手记',
            readingPreferences: reading,
          ),
        )));
        await settle(t);
      }

      testWidgets('reads like a page and collects into a chapter', (t) async {
        final workspace = await open(t);
        await pumpChat(t, workspace);
        expect(find.byKey(const Key('book-chat-heading')), findsOneWidget);
        expect(find.text('林砚与你 · 第1回合'), findsOneWidget);
        expect(find.byKey(const Key('book-player-mark-me-1')), findsOneWidget,
            reason: "the player's turn is a › line");

        await tap(t, find.byKey(const Key('book-chat-menu')));
        await tap(t, find.byKey(const Key('book-chat-collect')));
        final preview =
            t.widget<Text>(find.byKey(const Key('collect-preview'))).data!;
        expect(preview, isNot(contains('我推开门')),
            reason: "the player's lines stay out by default");
        await t.enterText(find.byKey(const Key('collect-title')), '第一章');
        await tap(t, find.byKey(const Key('collect-confirm')));
        expect(find.text('已收进《第一章》。'), findsOneWidget);

        final chapters =
            await t.runAsync(() => api.listChapterMetadata(bookId));
        final chapter =
            (await t.runAsync(() => api.getChapter(chapters!.single.id)))!;
        expect(chapter['title'], '第一章');
        expect(chapter['content'], '雨下了一夜。\n\n屋里很暗。',
            reason: 'the status panel is not prose');
      });

      testWidgets('collecting reads the whole line, not just what is loaded',
          (t) async {
        final workspace = await open(t, tailOnly: true);
        await pumpChat(t, workspace);
        expect(find.textContaining('雨下了一夜'), findsNothing,
            reason: 'the chat shows only its newest message');
        await tap(t, find.byKey(const Key('book-chat-menu')));
        await tap(t, find.byKey(const Key('book-chat-collect')));
        await tap(t, find.byKey(const Key('collect-confirm')));
        final chapters =
            await t.runAsync(() => api.listChapterMetadata(bookId));
        final chapter =
            (await t.runAsync(() => api.getChapter(chapters!.single.id)))!;
        expect(chapter['title'], '雨夜', reason: 'named after the conversation');
        expect(chapter['content'], '雨下了一夜。\n\n屋里很暗。');
      });

      testWidgets('collecting can append to a chapter with the player lines',
          (t) async {
        final workspace = await open(t);
        final chapter = (await t.runAsync(() => api.createChapter(
            novelId: bookId, title: '序章', content: '很久以前。')))!;
        await pumpChat(t, workspace);
        await tap(t, find.byKey(const Key('book-chat-menu')));
        await tap(t, find.byKey(const Key('book-chat-collect')));
        await tap(t, find.text('接在已有章节后'));
        await tap(t, find.byKey(const Key('collect-chapter')));
        await tap(t, find.text('序章').last);
        await tap(t, find.byKey(const Key('collect-include-player')));
        await tap(t, find.byKey(const Key('collect-confirm')));
        expect(find.text('已收进《序章》。'), findsOneWidget);
        final saved = (await t.runAsync(() => api.getChapter(chapter)))!;
        expect(saved['content'], '很久以前。\n\n雨下了一夜。\n\n我推开门。\n\n屋里很暗。');
      });
    });
  });
}
