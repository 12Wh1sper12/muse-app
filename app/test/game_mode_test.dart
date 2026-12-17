// 游戏模式（阶段 5）：副本页、新故事线、从角色库添加角色、主持席位。
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/game_backstage.dart';
import 'package:muse_app/application/game_rules.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/application/game_workspace.dart';
import 'package:muse_app/application/greeting_preview.dart';
import 'package:muse_app/application/web_mode.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/chat/message_version_history.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/effective_history.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/core/services/key_store.dart';
import 'package:muse_app/ui/chat/chat_reading_view.dart';
import 'package:muse_app/ui/game/game_chat_page.dart';
import 'package:muse_app/ui/game/game_page.dart';
import 'package:muse_app/ui/library/library_navigation.dart';
import 'package:muse_app/ui/theme/muse_tokens.dart';
import 'package:muse_app/ui/web/web_mode_host.dart';
import 'package:muse_app/ui/web/web_view_host.dart';

class _MemoryKeys implements KeyStoreBackend {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

Map<String, dynamic> _worldCard(String name) => {
      'name': name,
      'description': '雾港的街巷和来往的人。',
      'first_mes': '雾从海上漫进来。',
      'extensions': {
        'muse': {'multi_character': true, 'seat': 'host'},
      },
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const storage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late AppDatabase db;
  late ApiClient api;
  late Directory root;
  late String gameId, linYan, world;

  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, (_) async => null);
    KeyStore.setBackendsForTesting(
        secret: _MemoryKeys(), preferences: _MemoryKeys());
    root = await Directory.systemTemp.createTemp('muse-game-');
    db = (await Engine.initForTesting()).db;
    api = ApiClient.forDatabase(db,
        cardArtStore: CardArtStore(root.path),
        strictSessionAllowed: (_) => false);
    gameId = await api
        .createNovel(name: '雾港', kind: NovelKind.game, data: {'mode': 'group'});
    linYan = (await api.createCard({
      'name': '林砚',
      'description': '守灯人。',
      'first_mes': '灯亮了，{{user}}。',
    }))['id'] as String;
    world = (await api.createCard(_worldCard('雾港世界')))['id'] as String;
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storage, null);
    KeyStore.resetBackendsForTesting();
    Engine.reset();
    await root.delete(recursive: true);
  });

  group('副本 controller', () {
    test('a library card is copied in once and the original stays', () async {
      final game = GameWorkspaceController(api: api, gameId: gameId);
      addTearDown(game.dispose);
      expect(await game.addFromLibrary(linYan), GameCharacterAdd.added);
      expect(await game.addFromLibrary(linYan), GameCharacterAdd.alreadyInGame);
      final member = game.snapshot!.members.single;
      expect(member.sourceCardId, linYan);
      expect(member.id, isNot(linYan), reason: 'the 副本 has a copy');
      expect(member.isHost, isFalse);
      expect((await api.getCardDetail(linYan))!.novelId, isNull);
    });

    test('a world card hosts; a second one is seated as a member', () async {
      final other = (await api.createCard(_worldCard('另一座城')))['id'] as String;
      final game = GameWorkspaceController(api: api, gameId: gameId);
      addTearDown(game.dispose);
      expect(await game.addFromLibrary(world), GameCharacterAdd.added);
      expect(game.snapshot!.host?.sourceCardId, world);
      expect(await game.addFromLibrary(other), GameCharacterAdd.addedAsMember);
      final members = game.snapshot!.members;
      expect(members.where((m) => m.isHost).single.sourceCardId, world);
      final second = members.singleWhere((m) => m.sourceCardId == other);
      expect(second.multiCharacter,
          const MultiCharacterMark.multi(seat: CardSeat.member));
      // The library card keeps its own seat.
      final library = await api.getCard(other);
      expect(readMultiCharacterMark(library)?.seat, CardSeat.host);
    });

    test('taking the host seat moves the previous host', () async {
      final other = (await api.createCard(_worldCard('另一座城')))['id'] as String;
      final game = GameWorkspaceController(api: api, gameId: gameId);
      addTearDown(game.dispose);
      await game.addFromLibrary(world);
      await game.addFromLibrary(other);
      final second =
          game.snapshot!.members.singleWhere((m) => m.sourceCardId == other);
      await game.setSeat(second.id, CardSeat.host);
      expect(game.snapshot!.host?.id, second.id);
      expect(game.snapshot!.members.where((m) => m.isHost), hasLength(1));

      await game.addFromLibrary(linYan);
      final plain =
          game.snapshot!.members.singleWhere((m) => m.sourceCardId == linYan);
      await expectLater(game.setSeat(plain.id, CardSeat.host), throwsStateError,
          reason: 'only a multi-character card can host');
    });

    test('a group story line lets the cast take turns naturally', () async {
      final game = GameWorkspaceController(api: api, gameId: gameId);
      addTearDown(game.dispose);
      await game.addFromLibrary(linYan);
      await game.addFromLibrary(world);
      final ids = [for (final m in game.snapshot!.members) m.id];
      final host = game.snapshot!.host!;
      final group = await game.createStoryLine(
        memberIds: ids,
        name: '起雾',
        opening: GameChatOpening.firstMes('雾从海上漫进来。'),
        openingCardId: host.id,
      );
      expect(await api.getSessionSpeakerStrategy(group), 'natural');
      expect(game.snapshot!.storyLines.single.name, '起雾');
      final messages = await api.getMessages(group);
      expect(messages.single.characterId, host.id);

      final solo = await game.createStoryLine(
        memberIds: [ids.first],
        name: '独白',
        opening: GameChatOpening.none,
      );
      expect(await api.getSessionSpeakerStrategy(solo), 'manual');

      final chosen = await game.createStoryLine(
        memberIds: ids,
        name: '轮流',
        opening: GameChatOpening.none,
        speakerStrategy: 'round_robin',
      );
      expect(await api.getSessionSpeakerStrategy(chosen), 'round_robin');
    });
  });

  group('saved openings', () {
    Future<(String, String)> start(ApiClient client) async {
      final game = GameWorkspaceController(api: client, gameId: gameId);
      addTearDown(game.dispose);
      await game.addFromLibrary(linYan);
      final member = game.snapshot!.members.single.id;
      final versions = [
        GameChatOpening.firstMes('灯亮了。'),
        GameChatOpening.alternate(0, '雨停了。'),
        GameChatOpening.custom('潮水退了。'),
      ];
      final line = await game.createStoryLine(
        memberIds: [member],
        name: '起雾',
        opening: versions[1],
        openingVersions: versions,
        openingCardId: member,
      );
      return (line, member);
    }

    test('are versions of the first message; the chat swipes them', () async {
      final (line, member) = await start(api);
      expect((await api.getMessages(line)).single.content, '雨停了。');

      final workspace = await ChatWorkspace.open(api, line, [member],
          versionHistory: MessageVersionHistory(db), coordinator: false);
      addTearDown(workspace.dispose);
      final chat = workspace.chat!;
      final opening = chat.state.messages.single;
      expect(chat.state.versionOf(opening), (count: 3, index: 1));
      expect(chat.state.canSwitchVersion(opening), isTrue);
      expect(workspace.savedOpening.text, '雨停了。');

      await chat.switchVersion(opening, 1);
      expect(chat.state.messages.single.content, '潮水退了。');
      expect(workspace.savedOpening.text, '潮水退了。');
      expect((await api.getMessages(line)).single.content, '潮水退了。');
      expect(
          (await readEffectiveHistory(db, line, defaultStoryLineId))
              .map((m) => m.content),
          ['潮水退了。']);

      // Once the player answers, the opening is history and stays put.
      await db.into(db.messages).insert(MessagesCompanion.insert(
          id: 'me-1', sessionId: line, role: 'user', content: const Value('你好')));
      await chat.refresh();
      expect(chat.state.canSwitchVersion(chat.state.messages.first), isFalse);
    });

    test('the preview hands over its openings unless one was written', () {
      final preview = GreetingPreview(cardId: 'c', name: '林砚', openings: [
        GameChatOpening.firstMes('灯亮了。'),
        GameChatOpening.alternate(0, '雨停了。'),
      ]);
      expect(preview.savedVersions, preview.openings);
      preview.useOpening(GameChatOpening.custom('我写的开场。'));
      expect(preview.savedVersions, isEmpty);
      expect(
          GreetingPreview(cardId: 'c', name: '林砚', openings: [
            GameChatOpening.firstMes('灯亮了。'),
          ]).savedVersions,
          isEmpty);
    });

    test('a custom opening that replaced the choices is saved alone',
        () async {
      final game = GameWorkspaceController(api: api, gameId: gameId);
      addTearDown(game.dispose);
      await game.addFromLibrary(linYan);
      final member = game.snapshot!.members.single.id;
      final line = await game.createStoryLine(
        memberIds: [member],
        name: '自定',
        opening: GameChatOpening.custom('我写的开场。'),
        openingVersions: [
          GameChatOpening.firstMes('灯亮了。'),
          GameChatOpening.alternate(0, '雨停了。'),
        ],
        openingCardId: member,
      );
      final rows = await (db.select(db.messages)
            ..where((t) => t.sessionId.equals(line)))
          .get();
      expect(rows.single.content, '我写的开场。');
      expect(rows.single.groupId, isNull);
    });

    test('strict story lines switch openings too', () async {
      final strict = ApiClient.forDatabase(db,
          cardArtStore: CardArtStore(root.path),
          strictSessionAllowed: (_) => true);
      final (line, _) = await start(strict);
      final versions = await strict.getMessageVersions(line,
          (await strict.getMessages(line)).single.groupId!);
      expect(versions.map((m) => m.content), ['灯亮了。', '雨停了。', '潮水退了。']);
      await strict.selectMessageVersion(line,
          (await strict.getMessages(line)).single.groupId!,
          versions.first.messageId!);
      expect((await strict.getMessages(line)).single.content, '灯亮了。');
    });
  });

  group('幕后', () {
    test('reads secrets, state, suspicion and truths per character', () {
      final snapshot = GameBackstageSnapshot.fromContext({
        'cards': [
          {'id': 'a', 'name': '林砚', 'private': '他守着一封信。'},
          {'id': 'b', 'name': '阿澄', 'private': ''},
          {'id': 'c', 'name': '路人', 'private': ''},
        ],
        'director_enabled': true,
        'author_notes': '今晚有人敲门。',
        'director_plan': '',
        'world_state': '风暴将至',
        'current_location': '灯塔',
        'current_event': '',
        'suspicion': {
          'suspicion': [
            {
              'target_id': 'a',
              'target_name': '林砚',
              'value': 50,
              'stage': 'gossip',
              'reason': '信封露了一角',
            },
          ],
        },
        'revealed_truths': [
          {
            'charId': 'a',
            'text': '他守着一封信。',
            'how': '',
            'knowers': ['阿澄'],
            'at': 1,
          },
        ],
      }, {
        'actor_state': {
          'actors': {
            'b': {
              'state': {'mood': '紧张', 'note': ''},
            },
          },
        },
      });
      expect(snapshot.directorEnabled, isTrue);
      expect(snapshot.directives, '今晚有人敲门。');
      expect(snapshot.hasScene, isTrue);
      final lin = snapshot.characters[0];
      expect(lin.secret, '他守着一封信。');
      expect(lin.suspicion, 50);
      expect(lin.suspicionStage, '流言');
      expect(lin.suspicionReason, '信封露了一角');
      expect(lin.truth, '他守着一封信。');
      expect(lin.knowers, ['阿澄']);
      expect(snapshot.characters[1].state, {'mood': '紧张'},
          reason: 'empty fields are left out');
      expect(snapshot.characters[2].isEmpty, isTrue);
    });

    test('directives and the director switch are saved per story line',
        () async {
      final game = GameWorkspaceController(api: api, gameId: gameId);
      addTearDown(game.dispose);
      await game.addFromLibrary(linYan);
      final line = await game.createStoryLine(
          memberIds: [game.snapshot!.members.single.id],
          name: '雨夜',
          opening: GameChatOpening.none);
      final backstage = GameBackstageController(api: api, sessionId: line);
      addTearDown(backstage.dispose);
      await backstage.refresh();
      expect(backstage.snapshot!.directives, isEmpty);
      await backstage.saveDirectives('  让雨下大一点。 ');
      expect(backstage.snapshot!.directives, '让雨下大一点。');
      expect((await api.getAuthorDeskContext(line))['author_notes'], '让雨下大一点。');
      final was = backstage.snapshot!.directorEnabled;
      await backstage.setDirectorEnabled(!was);
      expect(backstage.snapshot!.directorEnabled, !was);
      await backstage.saveDirectives('');
      expect(backstage.snapshot!.directives, isEmpty);
    });
  });

  group('玩法', () {
    test('story lines follow the 副本 unless they changed a rule', () async {
      final game = GameWorkspaceController(api: api, gameId: gameId);
      addTearDown(game.dispose);
      await game.addFromLibrary(linYan);
      final member = game.snapshot!.members.single.id;
      final line = await game.createStoryLine(
          memberIds: [member], name: '起雾', opening: GameChatOpening.none);

      final rules = GameRulesController(api: api, gameId: gameId);
      addTearDown(rules.dispose);
      await rules.load();
      expect(rules.rules, const GameRules());
      expect(rules.overriddenStoryLines, 0);

      await rules.save(const GameRules(director: true, actorState: true));
      expect(rules.rules, const GameRules(director: true, actorState: true));
      final engine = await api.getGameEngineConfig(line);
      expect(engine['actor_state_enabled'], isTrue);
      expect((engine['director'] as Map)['enabled'], isTrue);

      // The story line turns the director off on its own; the 副本 page says
      // so, and that story line keeps its own value.
      await api.updateDirector(line, {'enabled': false});
      await rules.load();
      expect(rules.overriddenStoryLines, 1);
      await rules.save(rules.rules!.copyWith(choices: true));
      final after = await api.getGameEngineConfig(line);
      expect((after['director'] as Map)['enabled'], isFalse);
      expect(after['choices_enabled'], isTrue);
    });

    test('saving keeps the director\'s events', () async {
      await api.updateNovelGameEngineConfig(gameId, {
        'director': {
          'enabled': false,
          'events': [
            {'id': 'e1', 'title': '起雾'}
          ],
        },
      });
      final rules = GameRulesController(api: api, gameId: gameId);
      addTearDown(rules.dispose);
      await rules.load();
      await rules.save(rules.rules!.copyWith(director: true));
      final director =
          (await api.getNovelGameEngineConfig(gameId))['director'] as Map;
      expect(director['enabled'], isTrue);
      expect(director['events'], hasLength(1));
    });
  });

  group('副本 page', () {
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

    Future<List<(String, List<String>)>> pumpGame(WidgetTester t,
        {bool realChat = false}) async {
      final opened = <(String, List<String>)>[];
      t.view.physicalSize = const Size(1080, 2340);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => GamePage(
                  api: api,
                  gameId: gameId,
                  navigation: LibraryNavigation(
                      api: api, versionHistory: MessageVersionHistory(db)),
                  chatOpener: realChat
                      ? null
                      : (_, id, members) async => opened.add((id, members)),
                ),
              )),
              child: const Text('open-game'),
            ),
          ),
        ),
      ));
      await t.tap(find.text('open-game'));
      await settle(t);
      return opened;
    }

    testWidgets('adds characters from the library and marks the host',
        (t) async {
      await pumpGame(t);
      expect(find.byKey(const Key('game-title')), findsOneWidget);

      await tap(t, find.byKey(const Key('game-add-character')));
      await tap(t, find.byKey(Key('game-add-card-$world')));
      expect(find.text('已把雾港世界加进这个副本。'), findsOneWidget);
      final members = await t.runAsync(() => api.listNovelMembers(gameId));
      final host = members!.single;
      expect(find.text('主持 · 负责旁白和卡里的其他角色'), findsOneWidget);
      expect(find.textContaining('主持：雾港世界'), findsOneWidget);

      // The seat can be given up from the row.
      await tap(t, find.byKey(Key('game-member-seat-${host.id}')));
      await tap(t, find.byKey(Key('game-seat-member-${host.id}')));
      expect(find.text('多角色卡 · 只演卡名这一位'), findsOneWidget);
      expect(find.textContaining('主持：'), findsNothing);

      await tap(t, find.byKey(const Key('game-add-character')));
      expect(find.text('已在副本里'), findsOneWidget);
    });

    testWidgets('a new story line with everyone opens the chat', (t) async {
      await t.runAsync(() async {
        final game = GameWorkspaceController(api: api, gameId: gameId);
        await game.addFromLibrary(linYan);
        await game.addFromLibrary(world);
        game.dispose();
      });
      final opened = await pumpGame(t);
      await tap(t, find.byKey(const Key('game-new-story-line')));
      // Everyone takes part; the host opens.
      expect(find.byKey(const Key('game-story-line-strategy')), findsOneWidget);
      expect(find.text('雾从海上漫进来。'), findsOneWidget);
      await t.enterText(find.byKey(const Key('game-story-line-name')), '起雾');
      await tap(t, find.byKey(const Key('game-story-line-create')));
      await settle(t, rounds: 20);
      expect(opened, hasLength(1));
      expect(opened.single.$2, hasLength(2));
      expect(find.byKey(Key('game-story-line-${opened.single.$1}')),
          findsOneWidget);

      // 继续上次 opens the same story line again.
      await tap(t, find.byKey(const Key('game-continue')));
      expect(opened.last.$1, opened.first.$1);
    });

    testWidgets('without characters a new story line asks for one first',
        (t) async {
      await pumpGame(t);
      await tap(t, find.byKey(const Key('game-new-story-line')));
      expect(find.text('先给这个副本添加角色。'), findsOneWidget);
    });

    testWidgets('a story line opens the game chat with its backstage',
        (t) async {
      final line = await t.runAsync(() async {
        final secret = (await api.createCard({
          'name': '阿澄',
          'description': '码头的船工。',
          'private': '她替走私船望风。',
        }))['id'] as String;
        final game = GameWorkspaceController(api: api, gameId: gameId);
        await game.addFromLibrary(linYan);
        await game.addFromLibrary(secret);
        final id = await game.createStoryLine(
          memberIds: [for (final m in game.snapshot!.members) m.id],
          name: '起雾',
          opening: GameChatOpening.firstMes('灯亮了。'),
          openingCardId: game.snapshot!.members.first.id,
        );
        game.dispose();
        return id;
      });
      await pumpGame(t, realChat: true);
      await tap(t, find.byKey(Key('game-story-line-$line')));
      await settle(t, rounds: 40);
      expect(find.byType(GameChatPage), findsOneWidget);
      expect(find.text('起雾'), findsWidgets);
      expect(find.text('雾港 · 林砚、阿澄与你'), findsOneWidget);
      // The messages are drawn in the chat page's own palette, in the
      // portrait (SillyTavern) layout.
      final reader = find.byType(ChatReadingView);
      expect(t.widget<ChatReadingView>(reader).pagePalette, isTrue);
      expect(t.widget<ChatReadingView>(reader).look, ChatReadingLook.portrait);
      expect(Theme.of(t.element(reader)).extension<MusePaletteTheme>()?.canvas,
          GameChatPage.palette.canvas);
      // 重写 / 继续写 for the latest reply live in the composer's ☰ menu,
      // not on the page.
      for (final key in const ['msg-regenerate', 'msg-continue']) {
        expect(find.byKey(Key(key)), findsNothing);
      }
      // The ☰ menu follows SillyTavern's options menu, top to bottom.
      await tap(t, find.byKey(const Key('game-chat-options')));
      final rows = [
        'game-chat-close',
        'game-chat-options-notes',
        'game-chat-options-story-lines',
        'msg-regenerate',
        'msg-continue',
      ];
      final tops = [
        for (final key in rows) t.getTopLeft(find.byKey(Key(key))).dy,
      ];
      expect([...tops]..sort(), tops);
      // 管理故事线 opens the story lines.
      await tap(t, find.byKey(const Key('game-chat-options-story-lines')));
      final create = find.byKey(const Key('story-line-create'));
      expect(create, findsOneWidget);
      Navigator.of(t.element(create)).pop();
      await settle(t);
      expect(create, findsNothing);
      // The reply's byline has a pencil beside its "…"; the "…" keeps
      // 复制 and 删除, as SillyTavern's does.
      final pencil = find.byTooltip('编辑消息');
      expect(pencil, findsWidgets);
      await tap(t, find.byTooltip('消息操作').last);
      expect(find.text('复制'), findsOneWidget);
      expect(find.text('删除消息'), findsOneWidget);
      expect(find.text('编辑消息'), findsNothing);
      await t.tapAt(const Offset(10, 10));
      await settle(t);

      // 幕后: the secret is shown to the player, directives are saved.
      await tap(t, find.byKey(const Key('game-chat-backstage')));
      expect(find.byKey(const Key('game-backstage')), findsOneWidget);
      expect(
          find.textContaining('她替走私船望风。', findRichText: true), findsOneWidget);
      await tap(t, find.byKey(const Key('game-backstage-directives-edit')));
      await t.enterText(
          find.byKey(const Key('game-backstage-directives')), '今晚有人敲门。');
      await tap(t, find.byKey(const Key('game-backstage-directives-save')));
      expect(find.text('今晚有人敲门。'), findsOneWidget);
      final desk = await t.runAsync(() => api.getAuthorDeskContext(line!));
      expect(desk!['author_notes'], '今晚有人敲门。');
      await t.tapAt(const Offset(10, 10));
      await settle(t);

      // 发言方式 is changed from the menu and saved on the story line.
      await tap(t, find.byKey(const Key('game-chat-menu')));
      await tap(t, find.byKey(const Key('game-chat-strategy')));
      await tap(t, find.byKey(const Key('game-chat-strategy-round_robin')));
      expect(await t.runAsync(() => api.getSessionSpeakerStrategy(line!)),
          'round_robin');

      await tap(t, find.byKey(const Key('game-chat-back')));
      await settle(t, rounds: 20);
      expect(find.byType(GameChatPage), findsNothing);
      expect(find.byKey(const Key('game-page')), findsOneWidget);
    });

    testWidgets('a swipe on the latest reply switches its version',
        (t) async {
      final line = await t.runAsync(() async {
        final game = GameWorkspaceController(api: api, gameId: gameId);
        await game.addFromLibrary(linYan);
        final member = game.snapshot!.members.single.id;
        final versions = [
          GameChatOpening.firstMes('灯亮了。'),
          GameChatOpening.custom('灯又灭了。'),
        ];
        final id = await game.createStoryLine(
          memberIds: [member],
          name: '起雾',
          opening: versions.first,
          openingVersions: versions,
          openingCardId: member,
        );
        game.dispose();
        return id;
      });
      await pumpGame(t, realChat: true);
      await tap(t, find.byKey(Key('game-story-line-$line')));
      await settle(t, rounds: 40);
      expect(find.text('1/2'), findsOneWidget);
      final reply = find.byKey(const Key('chat-swipe-versions'));
      expect(reply, findsOneWidget);
      await t.fling(reply, const Offset(-300, 0), 1000);
      await settle(t, rounds: 20);
      expect(find.text('2/2'), findsOneWidget);
      expect(find.textContaining('灯又灭了。', findRichText: true), findsWidgets);
      await t.fling(reply, const Offset(300, 0), 1000);
      await settle(t, rounds: 20);
      expect(find.text('1/2'), findsOneWidget);
    });

    testWidgets('a card with web mode on shows its page in the game chat',
        (t) async {
      final views = <WebViewSpec>[];
      debugWebViewBuilder = (context, spec) {
        views.add(spec);
        return const SizedBox(key: Key('fake-web-view'), height: 80);
      };
      debugWebModeEnvironment = WebModeEnvironment(
        loadManifestText: () async => '{"libraries": []}',
        loadLibrary: (_) async => Uint8List(0),
        cacheRoot: () async => null,
        originStyle: WebOriginStyle.https,
      );
      addTearDown(() {
        debugWebViewBuilder = null;
        debugWebModeEnvironment = null;
      });
      const page = '```html\n<html><body>状态栏</body></html>\n```';
      final line = await t.runAsync(() async {
        final webCard = (await api.createCard({
          'name': '面板',
          'first_mes': page,
          'extensions': {
            'muse': {
              'web': const WebCardSettings(enabled: true).toJson(),
            },
          },
        }))['id'] as String;
        final plainCard = (await api.createCard(
            {'name': '旁观', 'first_mes': page}))['id'] as String;
        final game = GameWorkspaceController(api: api, gameId: gameId);
        await game.addFromLibrary(webCard);
        await game.addFromLibrary(plainCard);
        final members = game.snapshot!.members;
        final id = await game.createStoryLine(
          memberIds: [for (final m in members) m.id],
          name: '面板线',
          opening: GameChatOpening.firstMes(page),
          openingCardId:
              members.singleWhere((m) => m.sourceCardId == webCard).id,
        );
        game.dispose();
        return id;
      });
      await pumpGame(t, realChat: true);
      await tap(t, find.byKey(Key('game-story-line-$line')));
      await settle(t, rounds: 40);
      expect(find.byType(GameChatPage), findsOneWidget);
      expect(find.byKey(const Key('fake-web-view')), findsOneWidget);
      expect(views.single.entryUrl, endsWith('.muse.invalid/index.html'));
      final entry =
          await t.runAsync(() => views.single.respond('GET', views.single.entryUrl));
      expect(utf8.decode(entry!.body), contains('状态栏'));
    });

    testWidgets('玩法 is set from the 副本 page', (t) async {
      await pumpGame(t);
      await tap(t, find.byKey(const Key('game-rules-entry')));
      expect(find.byKey(const Key('game-rules')), findsOneWidget);
      await tap(t, find.byKey(const Key('game-rule-actor-state')));
      final config = await t.runAsync(() => api.getNovelGameEngineConfig(gameId));
      expect(config!['actor_state_enabled'], isTrue);
      expect(find.byKey(const Key('game-rules-error')), findsNothing);
    });

    testWidgets('deleting the 副本 leaves the page', (t) async {
      await pumpGame(t);
      await tap(t, find.byKey(const Key('game-menu')));
      await tap(t, find.byKey(const Key('game-menu-delete')));
      await tap(t, find.byKey(const Key('confirm-delete-game')));
      expect(find.byType(GamePage), findsNothing);
      expect(await t.runAsync(() => api.listNovelSummaries()), isEmpty);
    });
  });
}
