// 游戏模式（阶段 5）：副本页、新故事线、从角色库添加角色、主持席位。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/game_workspace.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/chat/message_version_history.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/core/services/key_store.dart';
import 'package:muse_app/ui/game/game_page.dart';
import 'package:muse_app/ui/library/library_navigation.dart';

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

    Future<List<(String, List<String>)>> pumpGame(WidgetTester t) async {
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
                  chatOpener: (_, id, members) async =>
                      opened.add((id, members)),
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
