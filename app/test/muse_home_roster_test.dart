// Phase 3: the new home (游戏 | 写作 | 角色), the character library and its
// import page with the multi-character choice. Behaviour only; colours and
// sizes are not asserted.
import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/ui/book/book_page.dart';
import 'package:muse_app/ui/game/game_page.dart';
import 'package:muse_app/ui/muse_app.dart';
import 'package:muse_app/ui/roster/roster_detail_page.dart';
import 'package:muse_app/ui/roster/roster_import_page.dart';
import 'package:muse_app/ui/theme/muse_shell_theme_data.dart';
import 'package:muse_app/ui/theme/muse_shell_tokens.dart';
import 'package:muse_app/ui/worldbooks/worldbook_management_page.dart';

Map<String, dynamic> worldCard() => {
      'spec': 'chara_card_v2',
      'spec_version': '2.0',
      'data': {
        'name': 'Harbor Watch',
        'description': 'A night shift on the docks.',
        'first_mes': 'The fog horn sounds twice.',
        'system_prompt': 'You are the narrator. You run the docks and voice '
            'every NPC; never speak for {{user}}.',
        'tags': ['multi-npc', 'docks'],
      },
    };

Map<String, dynamic> plainCard(String name, {List<String> tags = const []}) => {
      'spec': 'chara_card_v2',
      'spec_version': '2.0',
      'data': {
        'name': name,
        'description': '$name keeps the ferry ledger.',
        'first_mes': '"Ticket or complaint?"',
        'tags': tags,
      },
    };

List<int> bytesOf(Map<String, dynamic> card) => utf8.encode(jsonEncode(card));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late ApiClient api;
  late Directory root;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('muse-home-');
    db = AppDatabase.forTesting(NativeDatabase.memory());
    api = ApiClient.forDatabase(db, cardArtStore: CardArtStore(root.path));
  });
  tearDown(() async {
    await db.close();
    await root.delete(recursive: true);
  });

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 200; i++) {
      await t.pump(const Duration(milliseconds: 30));
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)));
      // Saving does real file I/O, which only moves during runAsync.
      if (find.byType(CircularProgressIndicator).evaluate().isEmpty &&
          find.byType(LinearProgressIndicator).evaluate().isEmpty &&
          find.text('正在保存…').evaluate().isEmpty &&
          find.text('正在建立…').evaluate().isEmpty &&
          i > 8) {
        break;
      }
    }
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, Finder target) async {
    if (target.evaluate().isEmpty) {
      // Lazily built lists only build what is near the viewport.
      await t.scrollUntilVisible(target, 200,
          scrollable: find.byType(Scrollable).first);
    }
    if (target.hitTestable().evaluate().isEmpty) {
      // Centre it: a pinned app bar can cover the top of the viewport.
      await Scrollable.ensureVisible(t.element(target), alignment: 0.5);
      await t.pumpAndSettle();
    }
    await t.tap(target);
    await settle(t);
  }

  Future<void> pumpHome(WidgetTester t) async {
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(
        MuseApp(api: api, versionHistory: MessageVersionHistory(db)));
    await settle(t);
  }

  group('home', () {
    testWidgets('three tabs; each starts with its own empty state', (t) async {
      await pumpHome(t);
      for (final key in ['home-tab-game', 'home-tab-book', 'home-tab-roster']) {
        expect(find.byKey(Key(key)), findsOneWidget);
      }
      expect(find.byKey(const Key('game-empty')), findsOneWidget);
      expect(find.text('还没有副本'), findsOneWidget);

      await tap(t, find.byKey(const Key('home-tab-book')));
      expect(find.text('还没有书').hitTestable(), findsOneWidget);

      await tap(t, find.byKey(const Key('home-tab-roster')));
      expect(
          find.byKey(const Key('roster-empty')).hitTestable(), findsOneWidget);
      // The library is the only import entry in the new home.
      expect(find.byKey(const Key('roster-import')), findsOneWidget);
    });

    testWidgets('游戏 and 写作 each list only their kind and open the work',
        (t) async {
      await t.runAsync(() async {
        await api.createNovel(
            name: '雾港', kind: NovelKind.game, data: {'mode': 'group'});
        await api.createNovel(
            name: '灯塔手记', kind: NovelKind.book, data: {'mode': 'group'});
      });
      await pumpHome(t);
      expect(find.text('雾港'), findsOneWidget);
      expect(find.text('灯塔手记'), findsNothing);
      expect(find.text('1 个副本'), findsOneWidget);

      await tap(t, find.byKey(const Key('home-tab-book')));
      expect(find.text('灯塔手记').hitTestable(), findsOneWidget);
      expect(find.text('雾港').hitTestable(), findsNothing);

      await tap(t, find.text('灯塔手记'));
      // A book opens the book page, a 副本 the 副本 page.
      expect(find.byType(BookPage), findsOneWidget);
      expect(find.byType(GamePage), findsNothing);
    });

    testWidgets('a new 副本 from the 游戏 tab is a game work', (t) async {
      await pumpHome(t);
      await tap(t, find.byKey(const Key('create-game-work')));
      await t.enterText(find.byKey(const Key('work-name')), '午夜集市');
      await tap(t, find.byKey(const Key('confirm-create-work')));
      final games =
          await t.runAsync(() => api.listNovelSummaries(kind: NovelKind.game));
      expect(games!.single.name, '午夜集市');
      expect(
          await t.runAsync(() => api.listNovelSummaries(kind: NovelKind.book)),
          isEmpty);
      // The new work opens right away, on the 副本 page.
      expect(find.byType(GamePage), findsOneWidget);
      expect(find.text('午夜集市'), findsWidgets);
    });

    testWidgets('an empty name is refused', (t) async {
      await pumpHome(t);
      await tap(t, find.byKey(const Key('create-game-work')));
      await tap(t, find.byKey(const Key('confirm-create-work')));
      expect(find.text('请填写副本的名字。'), findsOneWidget);
      expect(await t.runAsync(() => api.listNovelSummaries()), isEmpty);
    });
  });

  group('roster', () {
    late String multiId, maraId;

    Future<void> seed(WidgetTester t) async {
      await t.runAsync(() async {
        multiId = (await api.importCardFile(bytesOf(worldCard()), 'w.json',
                mark: const MultiCharacterMark.multi()))
            .id;
        maraId = (await api.importCardFile(
                bytesOf(plainCard('Mara', tags: ['ferry'])), 'm.json'))
            .id;
        await api.importCardFile(bytesOf(plainCard('Ivo')), 'i.json');
      });
    }

    testWidgets('portraits, the multi-character filter and search', (t) async {
      await seed(t);
      await pumpHome(t);
      await tap(t, find.byKey(const Key('home-tab-roster')));
      expect(find.text('角色库 · 3 张卡'), findsOneWidget);
      expect(find.byKey(Key('roster-card-$multiId')), findsOneWidget);
      expect(find.text('多角色 · 主持'), findsOneWidget);

      await tap(t, find.byKey(const Key('roster-filter-multi')));
      expect(find.byKey(Key('roster-card-$multiId')), findsOneWidget);
      expect(find.byKey(Key('roster-card-$maraId')), findsNothing);

      await tap(t, find.byKey(const Key('roster-filter-all')));
      await tap(t, find.byKey(const Key('roster-search-toggle')));
      await t.enterText(find.byKey(const Key('roster-search')), 'ferry');
      await settle(t);
      expect(find.byKey(Key('roster-card-$maraId')), findsOneWidget);
      expect(find.byKey(Key('roster-card-$multiId')), findsNothing);
    });

    testWidgets('the worldbook section sits beside the cards', (t) async {
      await pumpHome(t);
      await tap(t, find.byKey(const Key('home-tab-roster')));
      await tap(t, find.byKey(const Key('roster-section-worldbooks')));
      expect(
          find.byType(WorldbookManagementPage).hitTestable(), findsOneWidget);
      expect(find.text('全局世界书'), findsOneWidget);
    });

    testWidgets('details: the mark can be changed and is saved', (t) async {
      await seed(t);
      await pumpHome(t);
      await tap(t, find.byKey(const Key('home-tab-roster')));
      await tap(t, find.byKey(Key('roster-card-$maraId')));
      expect(find.byType(RosterDetailPage), findsOneWidget);
      expect(find.byKey(const Key('roster-detail-name')), findsOneWidget);

      await tap(t, find.byKey(const Key('multi-character-switch')));
      await tap(t, find.byKey(const Key('seat-member')));
      final card = await t.runAsync(() => api.getCard(maraId));
      expect(readMultiCharacterMark(card!),
          const MultiCharacterMark.multi(seat: CardSeat.member));
      expect(find.text('多角色 · 普通'), findsOneWidget);
    });
  });

  group('import page', () {
    Future<Future<String?> Function()> launch(
        WidgetTester t, Map<String, dynamic> card, String name) async {
      String? popped;
      var done = false;
      await t.pumpWidget(MaterialApp(
        home: MuseShellScope(
          palette: MuseShellPalette.library,
          child: Builder(
            builder: (context) => Center(
              child: TextButton(
                key: const Key('launch'),
                onPressed: () async {
                  popped = await Navigator.of(context).push<String>(
                      museShellRoute(
                          context,
                          (_) => RosterImportPage(
                              api: api,
                              pickFile: () async =>
                                  (bytes: bytesOf(card), name: name))));
                  done = true;
                },
                child: const Text('go'),
              ),
            ),
          ),
        ),
      ));
      return () async {
        expect(done, isTrue, reason: 'the import page did not pop');
        return popped;
      };
    }

    testWidgets('a world card is preset to host; the choice is saved',
        (t) async {
      final result = await launch(t, worldCard(), 'harbor.json');
      await settle(t);
      await tap(t, find.byKey(const Key('launch')));
      await tap(t, find.byKey(const Key('roster-pick-file')));
      expect(find.byKey(const Key('roster-import-name')), findsOneWidget);
      final toggle =
          t.widget<Switch>(find.byKey(const Key('multi-character-switch')));
      expect(toggle.value, isTrue);
      expect(find.textContaining('标签：multi-npc'), findsOneWidget);
      expect(t.getSemantics(find.byKey(const Key('seat-host'))),
          containsSemantics(isChecked: true));

      await tap(t, find.byKey(const Key('seat-member')));
      await tap(t, find.byKey(const Key('confirm-roster-import')));
      final id = await result();
      expect(id, isNotNull);
      final saved = await t.runAsync(() => api.getCard(id!));
      expect(readMultiCharacterMark(saved!),
          const MultiCharacterMark.multi(seat: CardSeat.member));
    });

    testWidgets('a plain card starts off and stays unmarked', (t) async {
      final result = await launch(t, plainCard('Mara'), 'mara.json');
      await settle(t);
      await tap(t, find.byKey(const Key('launch')));
      await tap(t, find.byKey(const Key('roster-pick-file')));
      final toggle =
          t.widget<Switch>(find.byKey(const Key('multi-character-switch')));
      expect(toggle.value, isFalse);
      expect(find.byKey(const Key('seat-host')).hitTestable(), findsNothing);
      await tap(t, find.byKey(const Key('confirm-roster-import')));
      final id = await result();
      final saved = await t.runAsync(() => api.getCard(id!));
      expect(readMultiCharacterMark(saved!), isNull);
    });

    testWidgets('a wrong suggestion can be switched off', (t) async {
      final result = await launch(t, worldCard(), 'harbor.json');
      await settle(t);
      await tap(t, find.byKey(const Key('launch')));
      await tap(t, find.byKey(const Key('roster-pick-file')));
      await tap(t, find.byKey(const Key('multi-character-switch')));
      await tap(t, find.byKey(const Key('confirm-roster-import')));
      final id = await result();
      final saved = await t.runAsync(() => api.getCard(id!));
      expect(readMultiCharacterMark(saved!), const MultiCharacterMark.single());
    });

    testWidgets('a file that is not a card shows an error', (t) async {
      await launch(t, {'hello': 'world'}, 'note.json');
      await settle(t);
      await tap(t, find.byKey(const Key('launch')));
      await tap(t, find.byKey(const Key('roster-pick-file')));
      expect(find.byKey(const Key('roster-import-error')), findsOneWidget);
      expect(find.byKey(const Key('confirm-roster-import')), findsNothing);
    });
  });
}
