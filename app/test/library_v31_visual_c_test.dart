import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_draft_store.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/main_bookshelf_candidate.dart' show BookshelfCandidateApi;
import 'package:muse_app/ui/characters/character_detail_page.dart';
import 'package:muse_app/ui/characters/character_library_page.dart';
import 'package:muse_app/ui/components/muse_components.dart';
import 'package:muse_app/ui/library/bookshelf_candidate_page.dart';
import 'package:muse_app/ui/library/library_navigation.dart';
import 'package:muse_app/ui/library/library_widgets.dart';
import 'package:muse_app/ui/library/new_novel_page.dart';
import 'package:muse_app/ui/library/novel_detail_page.dart';
import 'package:muse_app/ui/library/workspace_tabs.dart';
import 'package:muse_app/ui/muse_theme.dart';
import 'package:muse_app/ui/worldbooks/worldbook_management_page.dart';

// One red and one blue pixel, with identical PNG byte lengths.
final _red = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC',
);
final _blue = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNgYPgPAAEDAQAIicLsAAAAAElFTkSuQmCC',
);

class _SamePathMediaApi extends BookshelfCandidateApi {
  _SamePathMediaApi(super.db, super.resourceRoot);

  static final _timestamp = DateTime.utc(2026, 1, 1);
  final _publishedAvatars = <String, Future<File>>{};

  @override
  Future<File?> novelCoverFile(String? relativePath) async {
    final file = await super.novelCoverFile(relativePath);
    if (file != null && await file.exists()) {
      await file.setLastModified(_timestamp);
    }
    return file;
  }

  @override
  Future<File?> cardAvatarFile(String? relativePath) async {
    final source = await super.cardAvatarFile(relativePath);
    if (source == null) return null;
    // Keep the real revisioned writes and simulate a resolver whose local
    // portrait file stays at the same path across published revisions.
    return _publishedAvatars.putIfAbsent(source.path, () async {
      final file = File('$resourceRoot${Platform.pathSeparator}portrait.png');
      await file.writeAsBytes(await source.readAsBytes(), flush: true);
      await file.setLastModified(_timestamp);
      return file;
    });
  }
}

Finder _key(String value, {bool skipOffstage = true}) =>
    find.byKey(Key(value), skipOffstage: skipOffstage);

Finder _within<T extends Widget>(Finder parent, {bool skipOffstage = true}) =>
    find.descendant(
      of: parent,
      matching: find.byType(T, skipOffstage: skipOffstage),
      skipOffstage: skipOffstage,
    );

ResizeImage _image(WidgetTester tester, Finder parent, {bool offstage = false}) =>
    tester.widget<Image>(_within<Image>(parent, skipOffstage: !offstage)).image
        as ResizeImage;

VersionedFileImage _fileKey(ResizeImage image) =>
    image.imageProvider as VersionedFileImage;

Future<void> _until(WidgetTester tester, bool Function() ready) async {
  for (var attempt = 0; attempt < 100 && !ready(); attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 25));
  }
  expect(ready(), isTrue);
}

Future<void> _appears(WidgetTester tester, Finder finder) =>
    _until(tester, () => finder.evaluate().isNotEmpty);

Future<void> _mount(
  WidgetTester tester,
  Widget home, {
  Brightness brightness = Brightness.dark,
  double scale = 1,
  bool reducedMotion = false,
}) =>
    tester.pumpWidget(MaterialApp(
      key: ObjectKey(home),
      theme: museTheme(brightness: brightness),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(scale),
          disableAnimations: reducedMotion,
        ),
        child: child!,
      ),
      home: home,
    ));

void _viewport(WidgetTester tester, Size size, {double dpr = 1}) {
  tester.view.devicePixelRatio = dpr;
  tester.view.physicalSize = size * dpr;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void _expectTypographyAndNoBlur(WidgetTester tester) {
  expect(find.byType(BackdropFilter), findsNothing);
  for (final element in find.byType(Text).evaluate()) {
    final text = element.widget as Text;
    final style = DefaultTextStyle.of(element).style.merge(text.style);
    expect(
      style.fontSize,
      greaterThanOrEqualTo(12.0),
      reason: text.data ?? text.textSpan?.toPlainText(),
    );
  }
  for (final text in tester.widgetList<SelectableText>(
    find.byType(SelectableText),
  )) {
    expect(text.style?.fontSize, greaterThanOrEqualTo(12.0));
  }
  expect(tester.takeException(), isNull);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late Directory root;
  late BookshelfCandidateApi api;
  late LibraryNavigation navigation;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('muse-library-v31-c-');
    db = AppDatabase.forTesting(NativeDatabase.memory());
    api = BookshelfCandidateApi(db, root.path);
    navigation = LibraryNavigation(
      api: api,
      versionHistory: MessageVersionHistory(db),
      draftStore: MemoryChatDraftStore(),
    );
  });

  tearDown(() async {
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    await db.close();
    for (var attempt = 0; attempt < 10; attempt++) {
      try {
        if (await root.exists()) {
          await root.delete(recursive: true);
        }
        break;
      } on FileSystemException {
        if (attempt == 9) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
  });

  Future<(String, String)> illustratedNovel(ApiClient api) async {
    final id = await api.createNovel(name: '春日插画', data: {});
    return (id, await api.setNovelCover(id, _red, 'png'));
  }

  Future<String> createCard(ApiClient api, {String? novelId}) async =>
      (await api.createCard({
        'name': '顾听雨',
        'description': '来自北方的钟表匠。',
        'first_mes': '你听见钟声了吗？',
        'creator_notes': '角色作者说明',
      }, novelId: novelId))['id'] as String;

  testWidgets('illustrated shelf covers are full bleed and cloth uses six colors',
      (tester) async {
    _viewport(tester, const Size(560, 1000));
    const longTitle = '一封写给远航者的信';
    final (book, shortBook, longBook) = (await tester.runAsync(() async {
      final shortBook = await api.createNovel(name: '雾港', data: {});
      final longBook = await api.createNovel(name: longTitle, data: {});
      final (book, _) = await illustratedNovel(api);
      return (book, shortBook, longBook);
    }))!;

    await _mount(tester, BookshelfCandidatePage(api: api, navigation: navigation));
    final illustrated = _key('candidate-cover-$book');
    await _until(tester, () => tester.widgetList<RawImage>(
      _within<RawImage>(illustrated),
    ).any((image) => image.image != null));
    final cover = _within<MuseBookCover>(illustrated);
    expect(cover, findsOneWidget);
    final image = tester.widget<Image>(_within<Image>(cover));
    expect(image.fit, BoxFit.cover);
    expect(tester.getRect(_within<Image>(cover)), tester.getRect(illustrated));
    expect(_within<Text>(cover), findsNothing);
    expect(_within<Opacity>(cover), findsNothing);
    expect(_within<ShaderMask>(cover), findsNothing);
    expect(_within<ColorFiltered>(cover), findsNothing);
    expect(_within<DecoratedBox>(cover), findsNothing);
    expect(find.text('春日插画'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('春日插画')).dy,
      greaterThan(tester.getBottomLeft(illustrated).dy),
    );
    final short = _key('candidate-cover-$shortBook');
    final long = _key('candidate-cover-$longBook');
    expect(_within<Image>(short), findsNothing);
    expect(_within<Image>(long), findsNothing);
    expect(find.descendant(of: short, matching: find.text('雾\n港')), findsOneWidget);
    expect(find.descendant(of: long, matching: find.text(longTitle)), findsOneWidget);
    expect(find.textContaining('MANUSCRIPT'), findsNothing);
    _expectTypographyAndNoBlur(tester);

    final ids = List.generate(6, (index) => 'cloth-$index');
    final colors = ids.map(MuseBookCover.clothAccentColorFor).toList();
    expect(colors.toSet(), hasLength(6));
    for (final brightness in Brightness.values) {
      await _mount(
        tester,
        Scaffold(
          body: Wrap(
            children: [
              for (final id in ids)
                SizedBox(
                  width: 96,
                  child: MinimalistBookCoverArt(seed: id, title: '山海'),
                ),
            ],
          ),
        ),
        brightness: brightness,
      );
      final gradients = tester
          .widgetList<DecoratedBox>(_within<DecoratedBox>(find.byType(MuseBookCover)))
          .map((box) => (box.decoration as BoxDecoration).gradient)
          .whereType<LinearGradient>();
      expect(gradients.map((gradient) => gradient.colors.first), colors);
      expect(find.byType(Hero), findsNothing);
      _expectTypographyAndNoBlur(tester);
    }
  });

  testWidgets('cover Hero shares the provider and refreshes both routes',
      (tester) async {
    _viewport(tester, const Size(411, 800), dpr: 2.5);
    final stableApi = _SamePathMediaApi(db, root.path);
    final (book, path) = (await tester.runAsync(() => illustratedNovel(stableApi)))!;
    final file = (await tester.runAsync(() => stableApi.novelCoverFile(path)))!;
    final base = (await tester.runAsync(() => resolveFileVersionTag(file)))!;
    final oldRevision = MuseMediaRevisions.revisionForPath(file.path);
    await _mount(
      tester,
      BookshelfCandidatePage(
        api: stableApi,
        navigation: navigation,
        pickCover: () async => (bytes: _blue, ext: 'png'),
      ),
    );

    final shelfCover = _key('candidate-cover-$book');
    await _appears(tester, _within<Image>(shelfCover));
    final shelfImage = _image(tester, shelfCover);
    final expectedWidth = MuseBookCover.heroCacheWidthFor(
      tester.element(shelfCover),
    );
    final tag = 'novel-cover-$book';
    expect(tester.widget<Hero>(_within<Hero>(shelfCover)).tag, tag);
    expect(shelfImage.width, expectedWidth);
    expect(_fileKey(shelfImage).version, base);

    await tester.tap(_key('candidate-book-$book'));
    await tester.pump();
    final firstFrame = find.byType(NovelCover, skipOffstage: false);
    expect(firstFrame, findsOneWidget);
    final loadedCover = tester.widget<NovelCover>(firstFrame);
    expect(loadedCover.preResolvedFile?.path, file.path);
    expect(loadedCover.preResolvedVersion, base);
    final firstImage = _image(tester, firstFrame, offstage: true);
    expect(firstImage.width, expectedWidth);
    expect(_fileKey(firstImage), _fileKey(shelfImage));
    await _appears(tester, _key('novel-open-writing'));
    await tester.pumpAndSettle();
    final detailCover = find.byType(NovelCover);
    final detailImage = _image(tester, detailCover);
    expect(tester.widget<Hero>(_within<Hero>(detailCover)).tag, tag);
    expect(detailImage.width, expectedWidth);
    expect(_fileKey(detailImage), _fileKey(shelfImage));
    expect(
      await detailImage.obtainKey(ImageConfiguration.empty),
      await shelfImage.obtainKey(ImageConfiguration.empty),
    );
    expect(find.byType(MuseCoverBackdrop), findsOneWidget);

    await tester.tap(_key('novel-more-menu'));
    await tester.pumpAndSettle();
    await tester.runAsync(() => tester.tap(find.text('更换封面')));
    await _until(tester, () => _within<Image>(detailCover).evaluate().isNotEmpty &&
        _fileKey(_image(tester, detailCover)).version == '$base#r${oldRevision + 1}');
    final updated = _fileKey(_image(tester, detailCover));
    expect(MuseMediaRevisions.revisionForPath(file.path), oldRevision + 1);
    expect(updated.file.path, file.path);
    expect(await tester.runAsync(() => resolveFileVersionTag(file)), base);
    expect(await tester.runAsync(file.readAsBytes), _blue);
    final offstageShelf = _key('candidate-cover-$book', skipOffstage: false);
    expect(_fileKey(_image(tester, offstageShelf, offstage: true)), updated);
    _expectTypographyAndNoBlur(tester);

    await _until(tester, () => tester.widget<PopupMenuButton<String>>(
      _key('novel-more-menu'),
    ).enabled);
    await tester.pageBack();
    await _appears(tester, _within<Image>(shelfCover));
    await _until(tester, () => tester
        .widgetList<RawImage>(_within<RawImage>(shelfCover))
        .any((image) => image.image != null));
    await tester.pumpAndSettle();
    expect(_fileKey(_image(tester, shelfCover)), updated);
  });

  testWidgets('path revisions refresh explicit and implicit providers only for that path',
      (tester) async {
    final a = File('${root.path}${Platform.pathSeparator}a.png');
    final b = File('${root.path}${Platform.pathSeparator}b.png');
    await tester.runAsync(() async {
      await a.writeAsBytes(_red);
      await b.writeAsBytes(_red);
    });
    await _mount(tester, Scaffold(
      body: Row(
        children: [
          SizedBox(width: 96, child: MuseBookCover(
            key: const Key('explicit'),
            novelId: 'explicit',
            title: '明示',
            file: a,
            fileVersion: 'pinned',
          )),
          SizedBox(width: 96, child: MuseBookCover(
            key: const Key('implicit'),
            novelId: 'implicit',
            title: '读取',
            file: a,
          )),
          MuseCharacterAvatar(
            key: const Key('unrelated'),
            cardId: 'other',
            name: '其他',
            file: b,
            fileVersion: 'unchanged',
          ),
        ],
      ),
    ));
    await _appears(tester, _within<Image>(_key('implicit')));
    final implicit = _fileKey(_image(tester, _key('implicit'))).version;
    expect(_fileKey(_image(tester, _key('explicit'))).version, 'pinned');
    final other = tester.widget<Image>(_within<Image>(_key('unrelated')));

    expect(MuseMediaRevisions.bumpPath(a.path), 1);
    expect(MuseMediaRevisions.bumpPath(a.path), 2);
    await tester.pump();
    expect(_fileKey(_image(tester, _key('explicit'))).version, 'pinned#r2');
    await _appears(tester, _within<Image>(_key('implicit')));
    expect(_fileKey(_image(tester, _key('implicit'))).version, '$implicit#r2');
    expect(tester.widget<Image>(_within<Image>(_key('unrelated'))), same(other));
    expect(MuseMediaRevisions.applyRevision(a.path, 'missing'), 'missing');

    await _until(tester, () => tester
        .widgetList<RawImage>(_within<RawImage>(_key('implicit')))
        .any((image) => image.image != null));
    await tester.pumpWidget(const SizedBox.shrink());
    MuseMediaRevisions.bumpPath(a.path);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('workspace Library pill switches character and worldbook lists',
      (tester) async {
    final card = (await tester.runAsync(() => createCard(api)))!;
    final book = (await tester.runAsync(() => api.saveWorldbook(name: '雾港设定')))!;
    await _mount(tester, WorkspaceTabs(
      api: api,
      navigation: navigation,
      showResume: false,
    ));
    await tester.tap(find.widgetWithText(NavigationDestination, '资料库'));
    await _appears(tester, _key('character-$card'));
    final pill = find.byType(MuseSegmentedPill<int>);
    expect(tester.widget<MuseSegmentedPill<int>>(pill).value, 0);
    expect(find.byType(SegmentedButton<int>), findsNothing);

    await tester.tap(find.descendant(of: pill, matching: find.text('世界书')));
    await _appears(tester, _key('worldbook-$book'));
    expect(tester.widget<MuseSegmentedPill<int>>(pill).value, 1);
    expect(find.byType(WorldbookManagementPage), findsOneWidget);
    expect(_key('character-$card'), findsNothing);
    await tester.tap(find.descendant(of: pill, matching: find.text('角色卡')));
    await _appears(tester, _key('character-$card'));
    expect(_key('worldbook-$book'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('circular character portraits share card identity and update in place',
      (tester) async {
    final stableApi = _SamePathMediaApi(db, root.path);
    final (card, relativePath) = (await tester.runAsync(() async {
      final card = await createCard(stableApi);
      return (card, await stableApi.setCardAvatar(card, _red, 'png'));
    }))!;
    final file = (await tester.runAsync(() => stableApi.cardAvatarFile(relativePath)))!;
    final base = (await tester.runAsync(() => resolveFileVersionTag(file)))!;
    await _mount(tester, CharacterLibraryPage(api: stableApi));
    final libraryRow = _key('character-$card');
    await _appears(tester, _within<Image>(libraryRow));
    final libraryAvatar = tester.widget<MuseCharacterAvatar>(
      _within<MuseCharacterAvatar>(libraryRow),
    );
    expect(_within<ClipOval>(libraryRow), findsOneWidget);
    expect(libraryAvatar.cardId, card);
    expect(_fileKey(_image(tester, libraryRow)).version, base);

    // Keep the real library mounted while injecting only the detail picker.
    final navigator = Navigator.of(tester.element(libraryRow));
    Future<({Uint8List bytes, String ext})?> pick() async =>
        (bytes: _blue, ext: 'png');
    unawaited(navigator.push<void>(MaterialPageRoute(
      builder: (_) => CharacterDetailPage(
        api: stableApi,
        cardId: card,
        pickImage: pick,
      ),
    )));
    final avatar = _key('detail-avatar-0');
    await _appears(tester, _within<Image>(avatar));
    await tester.pumpAndSettle();
    final detailAvatar = tester.widget<MuseCharacterAvatar>(
      _within<MuseCharacterAvatar>(avatar),
    );
    expect(_within<ClipOval>(avatar), findsOneWidget);
    expect(detailAvatar.cardId, card);
    expect(MuseCharacterAvatar.avatarPaletteIndexFor(detailAvatar.cardId),
        MuseCharacterAvatar.avatarPaletteIndexFor(libraryAvatar.cardId));
    expect(find.byIcon(Icons.photo_camera_outlined), findsOneWidget);
    final pill = find.byType(MuseSegmentedPill<int>);
    expect(tester.widget<MuseSegmentedPill<int>>(pill).segments,
        {0: '资料', 1: '开场', 2: '设定'});
    await tester.tap(find.text('开场'));
    await tester.pumpAndSettle();
    expect(find.text('你听见钟声了吗？'), findsOneWidget);
    await tester.tap(find.text('设定'));
    await tester.pumpAndSettle();
    expect(find.text('角色作者说明'), findsOneWidget);
    expect(_fileKey(_image(tester, avatar)).version, base);

    await tester.runAsync(() => tester.tap(avatar));
    final updatedAvatar = _key('detail-avatar-1');
    await _appears(tester, _within<Image>(updatedAvatar));
    final updated = _fileKey(_image(tester, updatedAvatar));
    expect(updated.version, '$base#r1');
    expect(updated.file.path, file.path);
    expect(MuseMediaRevisions.revisionForPath(file.path), 1);
    expect(await tester.runAsync(() => resolveFileVersionTag(file)), base);
    expect(await tester.runAsync(file.readAsBytes), _blue);
    _expectTypographyAndNoBlur(tester);

    await tester.pageBack();
    await _appears(tester, _within<Image>(libraryRow));
    await _until(tester, () => tester
        .widgetList<RawImage>(_within<RawImage>(libraryRow))
        .any((image) => image.image != null));
    await tester.pumpAndSettle();
    expect(_fileKey(_image(tester, libraryRow)), updated);
  });

  for (final brightness in Brightness.values) {
    testWidgets('320dp / 150% / reduced motion in ${brightness.name}',
        (tester) async {
      _viewport(tester, const Size(320, 740));
      final (novel, card) = (await tester.runAsync(() async {
        final novel = await api.createNovel(
          name: '书架上那本尚未写完的未命名故事',
          description: '雾港的冬夜格外漫长。这是一段用于检验小屏幕换行的作品简介。',
          data: {},
        );
        final member = await createCard(api, novelId: novel);
        await api.createSessionFromNovel(novel, memberIds: [member]);
        return (novel, await createCard(api));
      }))!;
      final pages = <(Widget, Finder)>[
        (
          BookshelfCandidatePage(api: api, navigation: navigation),
          _key('candidate-book-$novel'),
        ),
        (
          NovelDetailPage(api: api, novelId: novel, navigation: navigation),
          _key('novel-open-writing'),
        ),
        (NewNovelPage(api: api), _key('novel-name')),
        (CharacterLibraryPage(api: api), _key('character-$card')),
        (
          CharacterDetailPage(api: api, cardId: card, navigation: navigation),
          _key('detail-avatar-0'),
        ),
      ];

      for (final (page, ready) in pages) {
        await _mount(
          tester, page, brightness: brightness, scale: 1.5, reducedMotion: true,
        );
        await _appears(tester, ready);
        await tester.pumpAndSettle();
        final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
        expect(scaffold.backgroundColor,
            MusePaletteTheme.of(tester.element(ready)).canvas);
        _expectTypographyAndNoBlur(tester);
      }

      await _mount(tester, NewNovelPage(
        api: api, pickCover: () async => (bytes: _red, ext: 'png'),
      ), brightness: brightness, scale: 1.5, reducedMotion: true);
      await tester.tap(_key('save-novel'));
      await tester.pumpAndSettle();
      expect(find.text('请填写书名'), findsOneWidget);
      await tester.enterText(_key('novel-name'), '雾港');
      await tester.pump();
      expect(tester.widget<MuseBookCover>(find.byType(MuseBookCover)).title, '雾港');
      await tester.ensureVisible(_key('novel-cover-upload'));
      await tester.tap(_key('novel-cover-upload'));
      await tester.pumpAndSettle();
      final remove = find.ancestor(
        of: find.text('移除'), matching: find.byType(MuseTouchTarget),
      );
      expect(tester.getSize(remove).width, greaterThanOrEqualTo(44));
      expect(tester.getSize(remove).height, greaterThanOrEqualTo(44));
      await tester.ensureVisible(remove);
      await tester.tap(remove);
      await tester.pumpAndSettle();
      expect(find.byType(MuseBookCover), findsOneWidget);
      _expectTypographyAndNoBlur(tester);
    });
  }
}
