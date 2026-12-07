import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/ui/characters/card_image.dart';
import 'package:muse_app/ui/components/muse_components.dart';
import 'package:muse_app/ui/muse_theme.dart';

void main() {
  for (final (brightness, palette) in [
    (Brightness.dark, MusePaletteTheme.dark),
    (Brightness.light, MusePaletteTheme.light),
  ]) {
    test('${brightness.name} V3.1 text and composed tints meet WCAG AA', () {
      final surfaces = {
        'canvas': palette.canvas,
        'surface': palette.surface,
        'surface2': palette.surface2,
        'surfaceHover': palette.surfaceHover,
        'backstageCanvas': palette.backstageCanvas,
      };
      for (final surface in surfaces.entries) {
        for (final text in {
          'ink': palette.ink,
          'narration': palette.narration,
          'ink2': palette.ink2,
          'dialogue': palette.dialogue,
          'warn.fg': palette.warn.fg,
          'ok.fg': palette.ok.fg,
          'danger.fg': palette.danger.fg,
        }.entries) {
          _expectContrast(text.value, surface.value, '${text.key}/${surface.key}');
        }
      }
      _expectContrast(palette.ink3, palette.canvas, 'ink3/canvas');
      _expectContrast(palette.ink3, palette.surface, 'ink3/surface');
      expect(palette.mutedOnSurface2, palette.ink2);
      _expectContrast(palette.mutedOnSurface2, palette.surface2, 'muted/surface2');

      for (final tone in {
        'warn': palette.warn,
        'ok': palette.ok,
        'danger': palette.danger,
      }.entries) {
        // Hover is reserved for the unlayered list-row press state.
        for (final background in [
          'canvas',
          'surface',
          'surface2',
          'backstageCanvas',
        ]) {
          _expectContrast(
            tone.value.fg,
            Color.alphaBlend(tone.value.tint, surfaces[background]!),
            '${tone.key}.fg on tint over $background',
          );
        }
      }
      _expectContrast(palette.canvas, palette.ink, 'primary CTA');
      _expectContrast(
        brightness == Brightness.dark ? museOnDanger : Colors.white,
        palette.danger.mark,
        'destructive CTA',
      );
    });

    testWidgets('${brightness.name} ThemeData installs the V3.1 bridge', (
      tester,
    ) async {
      final theme = museTheme(brightness: brightness);
      MusePaletteTheme? inherited;
      await _pumpPage(
        tester,
        Builder(builder: (context) {
          inherited = MusePaletteTheme.of(context);
          return const SizedBox.shrink();
        }),
        brightness: brightness,
      );
      expect(inherited, same(palette));
      expect(theme.scaffoldBackgroundColor, palette.canvas);
      expect(theme.colorScheme.surface, palette.surface);
      expect(theme.colorScheme.primary, palette.ink);
      expect(theme.colorScheme.onPrimary, palette.canvas);
      expect(theme.appBarTheme.shape, isNull);
      final card = theme.cardTheme.shape! as RoundedRectangleBorder;
      expect(card.side, BorderSide.none);
      expect(card.borderRadius, MuseRadii.cardBorder);
      expect(palette.cardDecoration().border, isNull);
      expect(palette.cardDecoration().boxShadow, palette.cardShadows);
      expect(
        palette.cardDecoration().gradient,
        brightness == Brightness.dark ? isA<LinearGradient>() : isNull,
      );
      final sheet = theme.bottomSheetTheme;
      expect(sheet.showDragHandle, isTrue);
      expect(sheet.backgroundColor, palette.surface);
      expect(
        (sheet.shape! as RoundedRectangleBorder).borderRadius,
        MuseRadii.sheetTop,
      );
      final input = theme.inputDecorationTheme;
      expect(input.filled, isTrue);
      expect(input.fillColor, palette.surface2);
      expect((input.border! as OutlineInputBorder).borderSide, BorderSide.none);
      expect((input.border! as OutlineInputBorder).borderRadius,
          MuseRadii.fieldBorder);
      expect(input.hintStyle?.color, palette.mutedOnSurface2);
      expect(input.focusedBorder?.borderSide.width, 1.5);
      expect(
        input.errorBorder?.borderSide,
        BorderSide(color: palette.danger.mark, width: 1.5),
      );
      expect(input.focusedErrorBorder, input.errorBorder);
      expect(theme.textTheme.bodyMedium?.fontFamily, 'NotoSansSC');
      expect(theme.textTheme.bodyMedium?.locale, const Locale('zh', 'CN'));
      expect(theme.textTheme.bodyMedium?.leadingDistribution,
          TextLeadingDistribution.even);
      expect(theme.textTheme.labelSmall?.fontSize, greaterThanOrEqualTo(12));
    });
  }

  test('semantic colors have value equality and palette lerp preserves ends', () {
    const dark = MusePaletteTheme.dark;
    const light = MusePaletteTheme.light;
    final warn = MuseSemanticColor(
      fg: dark.warn.fg,
      mark: dark.warn.mark,
      tint: dark.warn.tint,
    );
    expect(warn, dark.warn);
    expect(warn.hashCode, dark.warn.hashCode);
    expect(dark.lerp(light, 0), same(dark));
    expect(dark.lerp(light, 1), same(light));
    expect(dark.copyWith(canvas: light.canvas).canvas, light.canvas);
    final middle = dark.lerp(light, 0.5);
    expect(middle.warn.fg, Color.lerp(dark.warn.fg, light.warn.fg, 0.5));
    expect(middle.cardShadows, hasLength(2));
    expect(MuseTypography.reading.fontSize, 17);
    expect(MuseTypography.reading.height, 1.7);
    expect(MuseTypography.dialogue.fontWeight, FontWeight.w500);
    expect(MuseTypography.dialogue.fontVariations,
        [const ui.FontVariation('wght', 500)]);
  });

  test('cover writes replace the exact file and clean up sibling temps', () async {
    final root = await Directory.systemTemp.createTemp('muse-a1-atomic-');
    addTearDown(() => root.delete(recursive: true));
    final store = CardArtStore(root.path, subdir: novelCoverDir);
    const relativePath = 'covers/novel-1.jpeg';
    final before = Uint8List.fromList([1, 2, 3]);
    final after = Uint8List.fromList([4, 5]);
    expect(await store.saveForCard('novel-1', before, ext: 'jpeg'), relativePath);
    expect(await store.fileFor(relativePath).readAsBytes(), before);
    expect(await store.saveForCard('novel-1', after, ext: 'jpeg'), relativePath);
    expect(await store.fileFor(relativePath).readAsBytes(), after);
    final file = store.fileFor(relativePath);
    final entries = await file.parent.list().toList();
    expect(entries, hasLength(1));
    expect(
      await FileSystemEntity.identical(file.path, entries.single.path),
      isTrue,
    );
  });

  test('concurrent cover writes publish whole files and clean failed temps',
      () async {
    final root = await Directory.systemTemp.createTemp('muse-a1-concurrent-');
    addTearDown(() => root.delete(recursive: true));
    final store = CardArtStore(root.path, subdir: novelCoverDir);
    final before = Uint8List.fromList(List.filled(256, 3));
    final after = Uint8List.fromList(List.filled(128, 7));
    expect(await Future.wait([
      store.saveForCard('shared', before),
      store.saveForCard('shared', after),
    ]), ['covers/shared.png', 'covers/shared.png']);
    expect(
      await store.fileFor('covers/shared.png').readAsBytes(),
      anyOf(orderedEquals(before), orderedEquals(after)),
    );

    final blocked = Directory(store.fileFor('covers/blocked.png').path);
    await blocked.create();
    await expectLater(
      store.saveForCard('blocked', after),
      throwsA(isA<FileSystemException>()),
    );
    expect(await blocked.exists(), isTrue);
    final entries = await blocked.parent.list().toList();
    expect(entries.where((entry) => entry.path.contains('.tmp.')), isEmpty);
  });

  test('file stat versions invalidate FileImage and ResizeImage keys', () async {
    final root = await Directory.systemTemp.createTemp('muse-a1-cache-');
    addTearDown(() => root.delete(recursive: true));
    final file = File('${root.path}/cover.png');
    expect(await resolveFileVersionTag(file), 'missing');
    await file.writeAsBytes([1, 2]);
    final first = VersionedFileImage(file, version: await resolveFileVersionTag(file));
    final stat = await file.stat();
    expect(first.version, '${stat.modified.microsecondsSinceEpoch}:${stat.size}');
    final equivalent = VersionedFileImage(File(file.path), version: first.version);
    expect(first, equivalent);
    expect(first.hashCode, equivalent.hashCode);
    expect(first, isNot(FileImage(file)));
    expect(FileImage(file), isNot(first));
    expect(first, isNot(VersionedFileImage(file, version: first.version, scale: 2)));
    await file.writeAsBytes([1, 2, 3]);
    final second = VersionedFileImage(file, version: await resolveFileVersionTag(file));
    expect(first, isNot(second));
    Future<Object> key(VersionedFileImage provider) =>
        ResizeImage(provider, width: 120).obtainKey(ImageConfiguration.empty);
    expect(await key(first), await key(equivalent));
    expect(await key(first), isNot(await key(second)));
  });

  testWidgets('cloth cover renders six stable gradients in both themes', (
    tester,
  ) async {
    final ids = List.generate(6, (index) => 'novel-$index');
    expect(ids.map(MuseBookCover.clothPaletteIndexFor).toSet(), hasLength(6));
    expect(
      MuseBookCover.verticalizeChineseTitle('「《（甲，。）》」'),
      '﹁\n︽\n︵\n甲\n︐\n︒\n︶\n︾\n﹂',
    );
    final covers = Wrap(
      children: [
        for (var index = 0; index < ids.length; index++)
          SizedBox(
            width: 120,
            child: MuseBookCover(
              novelId: ids[index],
              title: index == 0 ? '「月」' : '这本小说书名共有九字',
              subtitle: index == 0 ? '第一章' : null,
              mediaRetryPending: index == 0,
            ),
          ),
      ],
    );
    List<List<Color>> gradients() => tester
        .widgetList<DecoratedBox>(find.descendant(
          of: find.byType(MuseBookCover),
          matching: find.byType(DecoratedBox),
        ))
        .map((widget) => (widget.decoration as BoxDecoration).gradient)
        .whereType<LinearGradient>()
        .map((gradient) => gradient.colors)
        .toList();
    await _pumpPage(tester, covers);
    final dark = gradients();
    expect(dark.map((colors) => colors.first).toSet(), hasLength(6));
    expect(find.text('﹁\n月\n﹂'), findsOneWidget);
    expect(find.text('这本小说书名共有九字'), findsNWidgets(5));
    expect(find.text('第一章'), findsOneWidget);
    expect(find.textContaining('MANUSCRIPT'), findsNothing);
    expect(find.byIcon(Icons.refresh), findsOneWidget);
    await _pumpPage(tester, covers, brightness: Brightness.light);
    expect(gradients(), dark);
  });

  testWidgets('illustrated cover uses a resized provider with no title overlay',
      (tester) async {
    final root = Directory.systemTemp.createTempSync('muse-a1-cover-');
    addTearDown(() => root.deleteSync(recursive: true));
    final file = File('${root.path}/cover.jpg')..writeAsBytesSync(_jpeg);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    await _pumpPage(
      tester,
      Center(
        child: SizedBox(
          width: 120,
          child: MuseBookCover(
            novelId: 'novel',
            title: '独一无二的插图封面标题',
            subtitle: '第一章',
            file: file,
            fileVersion: 'v1',
          ),
        ),
      ),
    );
    await _pumpUntil(
      tester,
      () => tester.widgetList<RawImage>(find.byType(RawImage))
          .any((raw) => raw.image != null),
    );
    final image = tester.widget<Image>(find.byType(Image));
    final provider = image.image as ResizeImage;
    expect(provider.width, 120);
    expect(provider.imageProvider, VersionedFileImage(file, version: 'v1'));
    expect(image.fit, BoxFit.cover);
    expect(find.text('独一无二的插图封面标题'), findsNothing);
    expect(find.text('第一章'), findsNothing);

    await _pumpPage(
      tester,
      Center(
        child: SizedBox(
          width: 120,
          child: MuseBookCover(
            novelId: 'novel',
            title: '独一无二的插图封面标题',
            file: File('${root.path}/missing.jpg'),
            fileVersion: 'missing',
          ),
        ),
      ),
    );
    expect(find.text('独一无二的插图封面标题'), findsOneWidget);
  });

  test('avatar monograms use graphemes and the size-specific CJK rules', () {
    const monogram = MuseCharacterAvatar.avatarMonogramFor;
    expect(monogram('  沈乔  '), '沈乔');
    expect(monogram('欧阳修'), '阳修');
    expect(monogram('司马相如', size: 32), '如');
    expect(monogram('沈乔', size: 32), '沈');
    expect(monogram('乔'), '乔');
    expect(monogram('𠮷田'), '𠮷田');
    expect(monogram('  alice  '), 'A');
    expect(monogram('éclair'), 'É');
    expect(monogram(' '), isNull);
    expect(monogram('。!? 🐈🧑‍🎨 1️⃣'), isNull);
  });

  testWidgets('eight deterministic circular avatar colors meet contrast', (
    tester,
  ) async {
    final ids = List.generate(8, (index) => 'card-$index');
    final indices = ids.map(MuseCharacterAvatar.avatarPaletteIndexFor).toList();
    expect(indices.toSet(), hasLength(8));
    expect(ids.map(MuseCharacterAvatar.avatarPaletteIndexFor), indices);
    final avatars = Wrap(children: [
      for (final id in ids)
        MuseCharacterAvatar(cardId: id, name: id == ids.first ? '🐈' : '沈乔'),
    ]);
    for (final brightness in Brightness.values) {
      await _pumpPage(tester, avatars, brightness: brightness);
      expect(find.byType(ClipOval), findsNWidgets(8));
      expect(find.byIcon(Icons.person_outline), findsOneWidget);
      expect(find.text('沈乔'), findsNWidgets(7));
      final backgrounds = tester
          .widgetList<DecoratedBox>(find.descendant(
            of: find.byType(MuseCharacterAvatar),
            matching: find.byType(DecoratedBox),
          ))
          .map((box) => box.decoration as BoxDecoration)
          .toList();
      expect(backgrounds.map((box) => box.color).toSet(), hasLength(8));
      final palette = brightness == Brightness.dark
          ? MusePaletteTheme.dark
          : MusePaletteTheme.light;
      for (final box in backgrounds) {
        expect(box.shape, BoxShape.circle);
        expect(box.color, isNot(palette.dialogue));
        _expectContrast(palette.ink, box.color!, 'avatar foreground');
      }
      for (final hit in find.byType(ClipOval).evaluate()) {
        expect((hit.renderObject! as RenderBox).size, const Size.square(40));
      }
    }
  });

  testWidgets('avatar fades on a cold load and shows a warm cache hit instantly',
      (tester) async {
    final root = Directory.systemTemp.createTempSync('muse-a1-portrait-');
    addTearDown(() => root.deleteSync(recursive: true));
    final file = File('${root.path}/portrait.jpg')..writeAsBytesSync(_jpeg);
    final tag = (await tester.runAsync(() => resolveFileVersionTag(file)))!;
    Widget avatar(String id) => MuseCharacterAvatar(
          key: ValueKey(id),
          cardId: id,
          name: '沈乔',
          file: file,
          fileVersion: tag,
        );
    await _pumpPage(tester, avatar('cold'));
    expect(find.text('沈乔'), findsOneWidget);
    final fade = find.byWidgetPredicate(
      (widget) => widget is TweenAnimationBuilder<double>,
    );
    await _pumpUntil(tester, () => fade.evaluate().isNotEmpty);
    expect(
      tester.widget<TweenAnimationBuilder<double>>(fade).duration,
      const Duration(milliseconds: 150),
    );
    await tester.pumpAndSettle();
    expect(find.text('沈乔'), findsNothing);

    await _pumpPage(tester, avatar('warm'));
    expect(fade, findsNothing);
    expect(_decoded(tester), isNotNull);
    expect(find.text('沈乔'), findsNothing);
  });

  testWidgets('dark backdrop uses a 24px image and light omits the image', (
    tester,
  ) async {
    final root = Directory.systemTemp.createTempSync('muse-a1-backdrop-');
    addTearDown(() => root.deleteSync(recursive: true));
    final file = File('${root.path}/cover.jpg')..writeAsBytesSync(_jpeg);
    final backdrop = SizedBox(
      width: 120,
      height: 80,
      child: MuseCoverBackdrop(file: file, fileVersion: 'v1'),
    );
    await _pumpPage(tester, backdrop);
    final image = tester.widget<Image>(find.byType(Image));
    expect((image.image as ResizeImage).width, 24);
    expect(image.filterQuality, FilterQuality.medium);
    expect(image.gaplessPlayback, isTrue);
    final opacity = find.descendant(
      of: find.byType(MuseCoverBackdrop),
      matching: find.byType(Opacity),
    );
    expect(tester.widget<Opacity>(opacity).opacity, 0.35);
    await _pumpUntil(tester, () => _decoded(tester) != null);
    await _pumpPage(tester, backdrop, brightness: Brightness.light);
    expect(find.byType(Image), findsNothing);
    final box = tester.widget<DecoratedBox>(find.descendant(
      of: find.byType(MuseCoverBackdrop),
      matching: find.byType(DecoratedBox),
    ));
    final gradient = (box.decoration as BoxDecoration).gradient as LinearGradient;
    expect(gradient.colors, [
      MusePaletteTheme.light.dialogue.withValues(alpha: 0.14),
      MusePaletteTheme.light.canvas,
    ]);
  });

  testWidgets('short sheet scrolls its body and pins the tappable footer', (
    tester,
  ) async {
    _shortViewport(tester);
    bool? confirmed;
    await _pumpPage(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            confirmed = await showMuseBottomSheet<bool>(
              context: context,
              title: '确认删除作品',
              subtitle: '请查看下列章节后确认',
              builder: (_) => Column(
                children: [
                  for (var index = 0; index < 24; index++)
                    SizedBox(height: 48, child: Text('章节 $index')),
                ],
              ),
              footer: Builder(
                builder: (context) => FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('确认'),
                ),
              ),
            );
          },
          child: const Text('打开'),
        ),
      ),
      textScale: 1.5,
      disableAnimations: true,
      keyboardInset: 120,
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    final footer = find.widgetWithText(FilledButton, '确认');
    final footerRect = tester.getRect(footer);
    final scrollable = find.byType(Scrollable);
    expect(footerRect.bottom, lessThanOrEqualTo(480 - 120));
    expect(scrollable, findsOneWidget);
    expect(tester.state<ScrollableState>(scrollable).position.maxScrollExtent,
        greaterThan(0));
    await tester.drag(scrollable, const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(tester.state<ScrollableState>(scrollable).position.pixels, greaterThan(0));
    expect(tester.getRect(footer), footerRect);
    await tester.tap(footer);
    await tester.pumpAndSettle();
    expect(confirmed, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('blocking sheet closes only through an explicit action', (
    tester,
  ) async {
    bool? choice;
    await _pumpPage(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            choice = await showMuseBottomSheet<bool>(
              context: context,
              isDismissible: false,
              enableDrag: false,
              builder: (_) => const Text('授权'),
              footer: Builder(
                builder: (context) => FilledButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('拒绝'),
                ),
              ),
            );
          },
          child: const Text('打开'),
        ),
      ),
      disableAnimations: true,
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    await navigator.maybePop();
    await tester.pumpAndSettle();
    final sheet = find.byType(BottomSheet);
    final handle = tester.getRect(sheet).topCenter + const Offset(0, 24);
    await tester.dragFrom(handle, const Offset(0, 200));
    await tester.pumpAndSettle();
    expect(find.text('授权'), findsOneWidget);
    await tester.tap(find.text('拒绝'));
    await tester.pumpAndSettle();
    expect(choice, isFalse);
  });

  testWidgets('status, field, backstage, group and action bar expose states', (
    tester,
  ) async {
    _shortViewport(tester);
    var retries = 0;
    var rowTaps = 0;
    var saves = 0;
    await _pumpPage(
      tester,
      SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const MuseBackstageHeaderBar(scopeLabel: '仅作者可见'),
            const MuseAmbientStatusText('已保存'),
            MuseInlineStatusBanner(
              message: '封面待重传',
              tone: MuseStatusTone.warn,
              icon: Icons.warning_amber_outlined,
              actionLabel: '重试',
              onAction: () => retries++,
            ),
            const MuseLabeledField(label: '作品名称', errorText: '请填写名称'),
            MuseSectionGroup(
              title: '分组',
              children: [
                MuseListTileRow(
                  title: '单行',
                  trailingValue: '值',
                  showChevron: true,
                  onTap: () => rowTaps++,
                ),
                const MuseListTileRow(title: '双行', subtitle: '辅助文字'),
              ],
            ),
            MuseBottomActionBar(primaryLabel: '保存', onPrimary: () => saves++),
          ],
        ),
      ),
      textScale: 1.5,
      disableAnimations: true,
    );
    expect(find.text('作者视角 · 角色不可见'), findsOneWidget);
    expect(find.text('仅作者可见'), findsOneWidget);
    expect(find.byIcon(Icons.lock_outline), findsOneWidget);
    expect(tester.widget<Text>(find.text('已保存')).style?.fontSize, 12);
    expect(find.byIcon(Icons.warning_amber_outlined), findsOneWidget);
    final bannerSize = tester.widget<AnimatedSize>(find.descendant(
      of: find.byType(MuseInlineStatusBanner),
      matching: find.byType(AnimatedSize),
    ));
    expect(bannerSize.duration, Duration.zero);
    final retry = find.widgetWithText(FilledButton, '重试');
    expect(tester.getSize(retry).height, greaterThanOrEqualTo(44));
    await tester.tap(retry);
    expect(retries, 1);
    final field = find.byType(TextField);
    final decoration = tester.widget<TextField>(field).decoration!;
    expect(decoration.labelText, isNull);
    expect(tester.getRect(find.text('作品名称')).bottom,
        lessThan(tester.getRect(field).top));
    expect(tester.getSize(field).height, greaterThanOrEqualTo(52));
    expect(decoration.enabledBorder?.borderSide,
        BorderSide(color: MusePaletteTheme.dark.danger.mark, width: 1.5));
    expect(find.byIcon(Icons.error_outline), findsOneWidget);
    expect(find.text('请填写名称'), findsOneWidget);

    final rows = find.byType(MuseListTileRow);
    expect(tester.getSize(rows.first).height, greaterThanOrEqualTo(56));
    expect(tester.getSize(rows.last).height, greaterThanOrEqualTo(72));
    expect(find.byType(Divider), findsOneWidget);
    await tester.ensureVisible(rows.first);
    await tester.tap(rows.first);
    expect(rowTaps, 1);
    final save = find.widgetWithText(FilledButton, '保存');
    await tester.ensureVisible(save);
    expect(tester.getSize(save).height, greaterThanOrEqualTo(48));
    await tester.tap(save);
    expect(saves, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('touch target uses its full bounds and respects reduced motion', (
    tester,
  ) async {
    var taps = 0;
    Duration? duration;
    await _pumpPage(
      tester,
      Center(
        child: Builder(
          builder: (context) {
            duration = MuseMotion.resolve(context, MuseMotion.enter);
            return MuseTouchTarget(
              semanticLabel: '关闭',
              tooltip: '关闭',
              onTap: () => taps++,
              child: const Icon(Icons.close, size: 16),
            );
          },
        ),
      ),
      disableAnimations: true,
    );
    final rect = tester.getRect(find.byType(MuseTouchTarget));
    expect(rect.width, greaterThanOrEqualTo(44));
    expect(rect.height, greaterThanOrEqualTo(44));
    expect(duration, Duration.zero);
    await tester.tapAt(rect.topLeft + const Offset(3, 3));
    expect(taps, 1);
  });

  testWidgets('form action bar rises by only the local keyboard inset', (
    tester,
  ) async {
    _shortViewport(tester);
    var saves = 0;
    final bar = MuseBottomActionBar(
      primaryLabel: '保存',
      onPrimary: () => saves++,
      secondaryLabel: '取消',
      onSecondary: () {},
    );
    await _pumpPage(
      tester,
      const SizedBox.shrink(),
      bottomBar: bar,
      disableAnimations: true,
      textScale: 1.5,
    );
    final save = find.widgetWithText(FilledButton, '保存');
    final restingPosition = tester.getRect(save);
    await _pumpPage(
      tester,
      const SizedBox.shrink(),
      bottomBar: bar,
      disableAnimations: true,
      textScale: 1.5,
      keyboardInset: 180,
    );
    await tester.pumpAndSettle();
    expect(tester.getRect(save), restingPosition.shift(const Offset(0, -180)));
    expect(tester.getSize(save).height, greaterThanOrEqualTo(48));
    await tester.tap(save);
    expect(saves, 1);
  });

  testWidgets('segmented pill fits narrow large text and handles tap and drag', (
    tester,
  ) async {
    _shortViewport(tester);
    var value = 0;
    const segments = {
      0: '正在编辑的手稿',
      1: '历史版本与记录',
      2: '全部可见的章节',
    };
    await _pumpPage(
      tester,
      StatefulBuilder(
        builder: (context, setState) => Center(
          child: MuseSegmentedPill<int>(
            segments: segments,
            value: value,
            onChanged: (next) => setState(() => value = next),
          ),
        ),
      ),
      textScale: 1.5,
      disableAnimations: true,
    );
    expect(find.byTooltip(segments[1]!), findsOneWidget);
    expect(tester.widget<Text>(find.text(segments[1]!)).overflow, TextOverflow.ellipsis);
    final second = find.widgetWithText(TextButton, segments[1]!);
    expect(tester.getSize(second).height, greaterThanOrEqualTo(44));
    await tester.tap(second);
    await tester.pump();
    expect(value, 1);
    final thumb = find.byType(AnimatedPositionedDirectional);
    expect(tester.widget<AnimatedPositionedDirectional>(thumb).duration, Duration.zero);
    await tester.drag(second, const Offset(98, 0));
    await tester.pump();
    expect(value, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('PNG and JPEG use header dimensions for downsampling', (
    tester,
  ) async {
    for (final (bytes, width, height) in [(_png, 3, 4), (_jpeg, 4, 2)]) {
      await _pumpPage(
        tester,
        DownsampledCardImage(bytes: bytes, maxDimension: 4),
      );
      await _pumpUntil(tester, () => _decoded(tester)?.width == width);
      final image = _decoded(tester)!;
      expect(image.height, height);
      expect(image.debugDisposed, isFalse);
    }
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  testWidgets('same-path key changes retain the old frame and release handles',
      (tester) async {
    final file = _DeferredFile();
    final created = <ui.Image>[];
    final previousOnCreate = ui.Image.onCreate;
    ui.Image.onCreate = (image) {
      previousOnCreate?.call(image);
      created.add(image);
    };
    addTearDown(() => ui.Image.onCreate = previousOnCreate);

    Future<void> show(String key) => _pumpPage(
          tester,
          DownsampledCardImage(file: file, cacheKey: key, maxDimension: 4),
        );
    await show('v1');
    file.reads[0].complete(_png);
    await _pumpUntil(tester, () => _decoded(tester) != null);
    final first = _decoded(tester)!;

    await show('v2');
    await show('v3');
    expect(file.reads, hasLength(3));
    expect(_decoded(tester), same(first));
    expect(first.debugDisposed, isFalse);
    file.reads[2].complete(_jpeg);
    await _pumpUntil(tester, () => _decoded(tester)?.width == 4);
    final latest = _decoded(tester)!;
    expect(first.debugDisposed, isTrue);
    file.reads[1].complete(_png);
    await tester.pump();
    expect(_decoded(tester), same(latest));

    await show('v4');
    file.reads[3].complete(_png);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();
    expect(latest.debugDisposed, isTrue);
    expect(created, isNotEmpty);
    expect(created.every((image) => image.debugDisposed), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('MuseSectionGroup stretches narrow children and MuseSegmentedPill lifts thumb in dark mode',
      (tester) async {
    for (final brightness in Brightness.values) {
      await _pumpPage(
        tester,
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              const MuseSectionGroup(
                children: [
                  Padding(
                    padding: EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [Text('左对齐标题')],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              MuseSegmentedPill<int>(
                segments: const {0: '全部', 1: '作品'},
                value: 0,
                onChanged: (_) {},
              ),
            ],
          ),
        ),
        brightness: brightness,
      );
      final groupRect = tester.getRect(find.byType(MuseSectionGroup));
      final labelRect = tester.getRect(find.text('左对齐标题'));
      expect(labelRect.left, closeTo(groupRect.left + 16, 1));

      final palette = brightness == Brightness.dark
          ? MusePaletteTheme.dark
          : MusePaletteTheme.light;
      final thumbBox = tester.widget<DecoratedBox>(find.descendant(
        of: find.byKey(const ValueKey('segmented-thumb')),
        matching: find.byType(DecoratedBox),
      ));
      final trackBox = tester.widget<DecoratedBox>(find.descendant(
        of: find.byType(MuseSegmentedPill<int>),
        matching: find.byType(DecoratedBox),
      ).first);
      expect(
        (thumbBox.decoration as BoxDecoration).color,
        brightness == Brightness.dark ? palette.surface2 : palette.surface,
      );
      expect(
        (trackBox.decoration as BoxDecoration).color,
        brightness == Brightness.dark ? palette.surface : palette.surface2,
      );
    }
  });
}

void _expectContrast(Color foreground, Color background, String pair) {
  final a = foreground.computeLuminance() + 0.05;
  final b = background.computeLuminance() + 0.05;
  expect(math.max(a, b) / math.min(a, b), greaterThanOrEqualTo(4.5), reason: pair);
}

void _shortViewport(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 480);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

Future<void> _pumpPage(
  WidgetTester tester,
  Widget body, {
  Brightness brightness = Brightness.dark,
  double textScale = 1,
  bool disableAnimations = false,
  double keyboardInset = 0,
  Widget? bottomBar,
}) =>
    tester.pumpWidget(MaterialApp(
      theme: museTheme(brightness: brightness),
      themeAnimationDuration: Duration.zero,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
          disableAnimations: disableAnimations,
          viewInsets: EdgeInsets.only(bottom: keyboardInset),
        ),
        child: child!,
      ),
      home: Scaffold(body: body, bottomNavigationBar: bottomBar),
    ));

Future<void> _pumpUntil(WidgetTester tester, bool Function() condition) async {
  for (var attempt = 0; attempt < 200; attempt++) {
    if (condition()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  expect(condition(), isTrue, reason: 'image frame did not arrive');
}

ui.Image? _decoded(WidgetTester tester) =>
    tester.widgetList<RawImage>(find.byType(RawImage)).singleOrNull?.image;

class _DeferredFile implements File {
  final reads = <Completer<Uint8List>>[];

  @override
  String get path => 'same-path.png';

  @override
  Future<Uint8List> readAsBytes() {
    final read = Completer<Uint8List>();
    reads.add(read);
    return read.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAgAAAAMCAYAAABfnvydAAAAAXNSR0IArs4c6QAAAARnQU1B'
  'AACxjwv8YQUAAAAJcEhZcwAADsMAAA7DAcdvqGQAAAAOSURBVChTY2AYBYMFAAABjAABHLuK'
  'igAAAABJRU5ErkJggg==',
);

final _jpeg = base64Decode(
  '/9j/4AAQSkZJRgABAQEAYABgAAD/2wBDAAMCAgMCAgMDAwMEAwMEBQgFBQQEBQoHBwYIDAoM'
  'DAsKCwsNDhIQDQ4RDgsLEBYQERMUFRUVDA8XGBYUGBIUFRT/2wBDAQMEBAUEBQkFBQkUDQsN'
  'FBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBT/wAAR'
  'CAAEAAgDASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAA'
  'AgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkK'
  'FhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWG'
  'h4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl'
  '5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREA'
  'AgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYk'
  'NOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOE'
  'hYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk'
  '5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwD8qqKKKAP/2Q==',
);
