import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/backup_transfer.dart';
import 'package:muse_app/application/chat_author_notes.dart';
import 'package:muse_app/application/chat_configuration.dart';
import 'package:muse_app/application/chat_reading_preferences.dart';
import 'package:muse_app/application/provider_settings.dart';
import 'package:muse_app/application/theme_preferences.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/ui/chat/chat_agent_summary_sheet.dart';
import 'package:muse_app/ui/chat/chat_author_desk_page.dart';
import 'package:muse_app/ui/chat/chat_author_notes_sheet.dart';
import 'package:muse_app/ui/chat/chat_configuration_sheet.dart';
import 'package:muse_app/ui/components/muse_components.dart';
import 'package:muse_app/ui/muse_theme.dart';
import 'package:muse_app/ui/settings/appearance_preferences.dart';
import 'package:muse_app/ui/settings/backup_page.dart';
import 'package:muse_app/ui/settings/provider_settings_page.dart';
import 'package:muse_app/ui/settings/settings_hub_page.dart';

import 'support/session_isolation_fixture.dart';

const _secret = 'synthetic-e1-key';
const _privateSummary = '守灯人记得暗门的位置。';
const _warning = '笔记含私有线索';

class _ProviderFixture extends ProviderSettingsService {
  @override
  Future<({String key, String url, String label})> config(String provider) async =>
      (key: _secret, url: 'https://fixture.invalid/v1', label: '示例接入点');

  @override
  Future<List<String>> customProvidersStrict() async => ['openai'];

  @override
  Future<String> defaultModelStrict() async => 'openai:sample';

  @override
  Future<List<Map<String, dynamic>>> modelsStrict() async => [
        {
          'id': 'openai:sample',
          'model': 'sample',
          'provider': 'openai',
          'enabled': true,
        },
      ];

  @override
  Future<Map<String, dynamic>> globalParams() async =>
      {'temperature': 0.7, 'top_p': 0.9, 'max_tokens': 2048};
}

class _PreviewFixture extends BackupTransfer {
  _PreviewFixture(super.api);

  @override
  Future<BackupPackagePreview> preview(String text) async =>
      const BackupPackagePreview(
        formatVersion: 6,
        packageVersion: 1,
        tableRowCounts: {'cards': 1},
        resourceCount: 0,
        resourceBytes: 0,
        includesTurnJournal: false,
        targetLibraryNonEmpty: true,
      );
}

class _NotesFixture extends ChatAuthorNotes {
  _NotesFixture(AppDatabase db, ApiClient api)
      : super(
          db: db,
          api: api,
          sessionId: 'fixture',
          lineId: 'main',
          ownsWorkspace: () => true,
          release: () async {},
        );

  @override
  Future<void> load() async {
    loading = false;
    base = draft = '在开场保留悬念。';
    notifyListeners();
  }

  @override
  Future<void> save() async {
    result = AuthorNotesResult.saved;
    notice = '作者笔记已保存。';
    warnings = [_warning];
    base = draft;
    notifyListeners();
  }
}

class _ConfigurationFixture extends ChatConfiguration {
  _ConfigurationFixture(AppDatabase db, ApiClient api)
      : super(
          db: db,
          api: api,
          sessionId: 'fixture',
          storyLineId: 'main',
          ownsWorkspace: () => true,
          release: () async {},
          metadata: () async => throw StateError('Unused fixture metadata'),
        );

  @override
  Future<void> load() async {
    loading = false;
    notices[ConfigurationField.model] = '模型覆盖待确认。';
    results[ConfigurationField.model] = ConfigurationResult.failed;
    notifyListeners();
  }

  @override
  Future<ConfigurationResult> save(ConfigurationField field) async {
    notices[field] = '会话参数已保存。';
    results[field] = ConfigurationResult.saved;
    notifyListeners();
    return ConfigurationResult.saved;
  }
}

Finder _key(String key) => find.byKey(Key(key));

Future<void> _mount(WidgetTester tester, Widget page, Brightness brightness) async {
  await tester.pumpWidget(
    MaterialApp(
      key: UniqueKey(),
      theme: museTheme(brightness: brightness),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: const TextScaler.linear(1.5),
          disableAnimations: true,
        ),
        child: MuseAppearanceScope(
          mode: brightness == Brightness.dark
              ? ThemeModePreference.dark
              : ThemeModePreference.light,
          changeMode: (_) async {},
          writingScale: 1,
          changeWritingScale: (_) async {},
          child: child!,
        ),
      ),
      home: page,
    ),
  );
  await tester.pumpAndSettle();
}

void _narrow(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 740);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

Future<void> _reveal(WidgetTester tester, Finder finder) async {
  if (finder.evaluate().isEmpty) {
    await tester.scrollUntilVisible(finder, 160,
        scrollable: find.byType(Scrollable).first);
  }
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
}

void _expectNoBlurOrLayoutError(WidgetTester tester) {
  expect(find.byType(BackdropFilter), findsNothing);
  expect(tester.takeException(), isNull);
}

void _expectBackstage(WidgetTester tester, Color canvas, {required bool sheet}) {
  expect(find.byType(MuseBackstageHeaderBar), findsOneWidget);
  expect(find.text('作者视角 · 角色不可见'), findsOneWidget);
  expect(find.byIcon(Icons.lock_outline), findsAtLeastNWidgets(2));
  if (sheet) {
    expect(
      find.byWidgetPredicate((widget) =>
          widget is ClipRRect &&
          widget.borderRadius == MuseRadii.sheetTop &&
          widget.child is ColoredBox &&
          (widget.child as ColoredBox).color == canvas),
      findsOneWidget,
    );
  } else {
    expect(tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor, canvas);
    expect(tester.widget<AppBar>(find.byType(AppBar)).backgroundColor, canvas);
  }

  final forbidden = {
    const Color(0xFFE0BD82),
    const Color(0xFF8A5420),
    MusePaletteTheme.of(tester.element(find.byType(MuseBackstageHeaderBar))).dialogue,
  };
  for (final element in find.byType(Text).evaluate()) {
    final widget = element.widget as Text;
    final inherited = DefaultTextStyle.of(element).style;
    expect(forbidden, isNot(contains(widget.style?.color ?? inherited.color)));
  }
  for (final element in find.byType(Icon).evaluate()) {
    final widget = element.widget as Icon;
    expect(forbidden, isNot(contains(widget.color ?? IconTheme.of(element).color)));
  }
  for (final widget in tester.widgetList<DecoratedBox>(find.byType(DecoratedBox))) {
    final decoration = widget.decoration;
    if (decoration is BoxDecoration) {
      expect(forbidden, isNot(contains(decoration.color)));
      if (decoration.gradient case final gradient?) {
        expect(gradient.colors.where(forbidden.contains), isEmpty);
      }
    }
  }
  for (final widget in tester.widgetList<ColoredBox>(find.byType(ColoredBox))) {
    expect(forbidden, isNot(contains(widget.color)));
  }
  _expectNoBlurOrLayoutError(tester);
}

void _expectSettings(WidgetTester tester, MusePaletteTheme palette) {
  _expectNoBlurOrLayoutError(tester);
  final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
  final bar = tester.widget<AppBar>(find.byType(AppBar));
  expect(scaffold.backgroundColor, palette.canvas);
  expect(bar.backgroundColor, palette.canvas);
  expect((bar.title as Text).style!.fontSize, 17);
  for (final element in find.byType(Text).evaluate()) {
    final widget = element.widget as Text;
    final inherited = DefaultTextStyle.of(element).style;
    expect(widget.style?.fontSize ?? inherited.fontSize,
        greaterThanOrEqualTo(12), reason: widget.data);
  }
}

void _expectNotice(
  WidgetTester tester,
  Finder finder,
  MuseSemanticColor colors,
  MusePaletteTheme palette,
) {
  final foreground = tester.widget<Text>(finder).style!.color!;
  final box = tester.element(finder).findAncestorWidgetOfExactType<DecoratedBox>()!;
  final background = (box.decoration as BoxDecoration).color!;
  expect(foreground, colors.fg);
  expect(background, Color.alphaBlend(colors.tint, palette.surface));
  final fgLuminance = foreground.computeLuminance();
  final bgLuminance = background.computeLuminance();
  final contrast = fgLuminance > bgLuminance
      ? (fgLuminance + 0.05) / (bgLuminance + 0.05)
      : (bgLuminance + 0.05) / (fgLuminance + 0.05);
  expect(contrast, greaterThanOrEqualTo(4.5));
}

void _expectTouchTarget(WidgetTester tester, Finder target) {
  final size = tester.getSize(target);
  expect(size.width, greaterThanOrEqualTo(44));
  expect(size.height, greaterThanOrEqualTo(44));
}

void _expectSecretField(WidgetTester tester, String key, MusePaletteTheme palette) {
  final finder = _key(key);
  final field = tester.widget<TextFormField>(finder);
  expect(field.controller!.text, isEmpty);
  final input = tester.widget<TextField>(
      find.descendant(of: finder, matching: find.byType(TextField)));
  expect(input.obscureText, isTrue);
  expect(input.autocorrect, isFalse);
  expect(input.enableSuggestions, isFalse);
  expect(input.enableIMEPersonalizedLearning, isFalse);
  expect(input.decoration!.filled, isTrue);
  expect(input.decoration!.fillColor, palette.surface2);
  expect(input.decoration!.labelText, isNull);
  expect(input.decoration!.constraints!.minHeight, 52);
  expect(find.textContaining(_secret), findsNothing);
}

void main() {
  for (final brightness in Brightness.values) {
    final dark = brightness == Brightness.dark;
    final palette = dark ? MusePaletteTheme.dark : MusePaletteTheme.light;
    final backstage = dark ? const Color(0xFF17191C) : const Color(0xFFEFEBE3);

    group(brightness.name, () {
      late AppDatabase db;
      late ApiClient api;
      late _ProviderFixture service;

      setUp(() {
        db = AppDatabase.forValidation();
        api = legacyChatApi(db);
        service = _ProviderFixture();
      });
      tearDown(() async => db.close());

      testWidgets('author desk pins perspective above ledger and private history',
          (tester) async {
        _narrow(tester);
        final sessionId = (await tester.runAsync(() async {
          final card = await api.createCard({'name': '守灯人'});
          final session = await api.createSession(
              mode: 'single', memberIds: [card['id'] as String]);
          await api.appendAuthorChat(session.id, [
            {'role': 'user', 'content': '讨论下一幕。'},
            {'role': 'assistant', 'content': '先让守灯人出场。'},
          ]);
          return session.id;
        }))!;
        await _mount(tester, ChatAuthorDeskPage(api: api, sessionId: sessionId), brightness);
        _expectBackstage(tester, backstage, sheet: false);
        expect(find.text('怀疑台账'), findsOneWidget);
        expect(find.text('已揭示真相'), findsOneWidget);
        await _reveal(tester, find.text('先让守灯人出场。'));
        expect(find.text('作者视角 · 角色不可见').hitTestable(), findsOneWidget);
        expect(find.text('编剧对话 · 角色不可见'), findsWidgets);
        _expectTouchTarget(tester, find.byTooltip('发送给编剧'));
      });

      testWidgets('author notes marks scope and keyed save and leak feedback',
          (tester) async {
        _narrow(tester);
        final editor = _NotesFixture(db, api);
        addTearDown(editor.dispose);
        await _mount(tester,
            Scaffold(body: ChatAuthorNotesSheet(editor: editor)), brightness);
        _expectBackstage(tester, backstage, sheet: true);
        expect(find.text('幕后调度 · 不会写入公开聊天'), findsOneWidget);
        final input = _key('author-notes-input');
        expect(tester.widget<TextField>(input).maxLines, isNull);
        await tester.enterText(input, '下一幕保持悬念。');
        expect(tester.testTextInput.isVisible, isTrue);
        final save = _key('author-notes-save');
        await _reveal(tester, save);
        _expectTouchTarget(tester, save);
        await tester.tap(save);
        await tester.pumpAndSettle();
        _expectNotice(tester, _key('author-notes-result'), palette.ok, palette);
        _expectNotice(tester, _key('author-warning-$_warning'), palette.warn, palette);
        expect(tester.testTextInput.isVisible, isFalse);
        await _reveal(tester, find.byType(MuseBackstageHeaderBar));
        _expectBackstage(tester, backstage, sheet: true);
      });

      testWidgets('summary marks private memory and uses the card identity for its avatar',
          (tester) async {
        _narrow(tester);
        final (sessionId, cardId) = (await tester.runAsync(() async {
          final card = await api.createCard({'name': '守灯人'});
          final cardId = card['id'] as String;
          final session = await api.createSession(mode: 'single', memberIds: [cardId]);
          await markFixtureStrict(db, session.id);
          final now = DateTime.utc(2026);
          await db.into(db.conversationPublicSummaries).insert(
            ConversationPublicSummariesCompanion.insert(
              sessionId: session.id,
              storyLineId: 'main',
              summary: const Value('众人抵达港口。'),
              createdAt: now,
              updatedAt: now,
            ),
          );
          await db.into(db.characterPrivateSummaries).insert(
            CharacterPrivateSummariesCompanion.insert(
              sessionId: session.id,
              storyLineId: 'main',
              characterId: cardId,
              privateSummary: const Value(_privateSummary),
              createdAt: now,
              updatedAt: now,
            ),
          );
          return (session.id, cardId);
        }))!;
        await _mount(
          tester,
          Scaffold(
            body: ChatAgentSummarySheet(
              api: api,
              sessionId: sessionId,
              storyLineId: 'main',
              storyLineName: '港口',
            ),
          ),
          brightness,
        );
        _expectBackstage(tester, backstage, sheet: true);
        final tile = _key('agent-summary-$cardId');
        await _reveal(tester, tile);
        expect(find.text('故事线 · 港口'), findsOneWidget);
        expect(find.text('独立角色代理 · Strict'), findsOneWidget);
        expect(find.text('众人抵达港口。'), findsOneWidget);
        expect(find.text('仅本人可见'), findsOneWidget);
        final avatar = find.descendant(
          of: find.byKey(ValueKey(cardId)),
          matching: find.byType(MuseCharacterAvatar),
        );
        expect(tester.widget<MuseCharacterAvatar>(avatar).cardId, cardId);
        expect(find.descendant(of: avatar, matching: find.byType(ClipOval)),
            findsOneWidget);
        expect(find.text(_privateSummary), findsNothing);
        await tester.tap(tile);
        await tester.pumpAndSettle();
        await _reveal(tester, find.text(_privateSummary));
        expect(find.text(_privateSummary), findsOneWidget);
        await _reveal(tester, find.byType(MuseBackstageHeaderBar));
        _expectBackstage(tester, backstage, sheet: true);
      });

      testWidgets('chat configuration uses semantic notice colors and clears field focus',
          (tester) async {
        _narrow(tester);
        final editor = _ConfigurationFixture(db, api);
        addTearDown(editor.dispose);
        await _mount(tester,
            Scaffold(body: ChatConfigurationSheet(editor: editor)), brightness);

        _expectNotice(tester, _key('config-notice-model'), palette.warn, palette);
        final input = _key('config-temperature');
        await _reveal(tester, input);
        await tester.enterText(input, '1.1');
        await tester.pumpAndSettle();
        expect(tester.testTextInput.isVisible, isTrue);
        final save = _key('config-save-params');
        await _reveal(tester, save);
        _expectTouchTarget(tester, save);
        await tester.tap(save);
        await tester.pumpAndSettle();

        _expectNotice(tester, _key('config-notice-params'), palette.ok, palette);
        expect(tester.testTextInput.isVisible, isFalse);
        final legacy = [Colors.lightGreen.shade200, Colors.orange.shade200];
        expect(tester.widgetList<Text>(find.byType(Text))
            .where((text) => legacy.contains(text.style?.color)), isEmpty);
        _expectNoBlurOrLayoutError(tester);
      });

      testWidgets('settings hub keeps all four grouped rows', (tester) async {
        _narrow(tester);
        await _mount(tester, SettingsHubPage(service: service), brightness);
        for (final name in ['model-service', 'global-params', 'reading', 'backup']) {
          final row = _key('settings-$name');
          expect(tester.widget<DenovaGroupedRow>(row).onTap, isNotNull);
          expect(find.ancestor(of: row, matching: find.byType(MuseSectionGroup)),
              findsOneWidget);
          _expectTouchTarget(tester, row);
        }
        expect(tester.widget<ListTile>(_key('settings-about')).title, isA<Text>());
        _expectSettings(tester, palette);
      });

      testWidgets('provider setup has above-field labels and never echoes a stored key',
          (tester) async {
        _narrow(tester);
        await _mount(tester, ProviderSettingsPage(service: service), brightness);
        await tester.tap(_key('provider-preset-openai'));
        await tester.pumpAndSettle();
        for (final (name, label) in [
          ('id', 'Provider ID'),
          ('label', '显示名（可空）'),
          ('url', 'Base URL'),
          ('key', 'API key'),
          ('model', '模型 ID'),
        ]) {
          final field = _key('provider-$name');
          await _reveal(tester, field);
          final input = tester.widget<TextField>(
              find.descendant(of: field, matching: find.byType(TextField)));
          expect(input.decoration!.filled, isTrue);
          expect(input.decoration!.fillColor, palette.surface2);
          expect(input.decoration!.labelText, isNull);
          expect(tester.getBottomLeft(find.text(label)).dy,
              lessThanOrEqualTo(tester.getTopLeft(field).dy));
        }
        _expectSecretField(tester, 'provider-key', palette);
        expect(tester.widget<OutlinedButton>(_key('provider-fetch-models')),
            isA<OutlinedButton>());
        expect(tester.widget<FilledButton>(_key('provider-save')).child, isA<Text>());
        _expectTouchTarget(tester, _key('provider-save'));
        _expectSettings(tester, palette);
      });

      testWidgets('provider list keeps a flat card with reachable actions',
          (tester) async {
        _narrow(tester);
        await _mount(tester, ProviderListPage(service: service), brightness);
        final card = tester.widget<Card>(find.byType(Card));
        expect(card.elevation, 0);
        expect(card.color, palette.surface);
        expect(card.surfaceTintColor, Colors.transparent);
        for (final name in ['provider-add', 'provider-edit-openai',
          'provider-test-openai', 'provider-delete-openai']) {
          _expectTouchTarget(tester, _key(name));
        }
        _expectSettings(tester, palette);
      });

      testWidgets('provider editor keeps the replacement key private',
          (tester) async {
        _narrow(tester);
        await _mount(tester, ProviderEditorPage(provider: 'openai', service: service),
            brightness);
        _expectSecretField(tester, 'provider-edit-key', palette);
        expect(tester.widget<FilledButton>(_key('provider-edit-save')).child, isA<Text>());
        _expectSettings(tester, palette);
      });

      testWidgets('model list marks the default and sizes the actions', (tester) async {
        _narrow(tester);
        await _mount(tester, ModelListPage(service: service), brightness);
        final row = _key('model-row-openai:sample');
        expect(tester.widget<ListTile>(row), isA<ListTile>());
        expect(find.ancestor(of: row, matching: find.byType(MuseSurfaceBox)), findsOneWidget);
        expect(find.byIcon(Icons.check_circle_outline), findsOneWidget);
        for (final name in ['model-manual-add', 'model-discover-import',
          'model-enabled-openai:sample', 'model-delete-openai:sample']) {
          _expectTouchTarget(tester, _key(name));
        }
        _expectSettings(tester, palette);
      });

      testWidgets('global params retains keyed input and a direct save label',
          (tester) async {
        _narrow(tester);
        await _mount(tester, GlobalParamsPage(service: service), brightness);
        expect(tester.widget<TextFormField>(_key('global-temperature')).controller!.text, '0.7');
        expect(tester.widget<FilledButton>(_key('global-save')).child, isA<Text>());
        _expectTouchTarget(tester, _key('global-save'));
        _expectSettings(tester, palette);
      });

      testWidgets('reading preferences shows palette, writing and reading controls',
          (tester) async {
        _narrow(tester);
        final preferences = ChatReadingPreferences(
          read: () async => '',
          write: (_) async {},
        );
        addTearDown(preferences.dispose);
        await _mount(tester, ReadingPreferencesPage(preferences: preferences), brightness);
        expect(find.byType(DropdownButtonFormField<ThemeModePreference>), findsOneWidget);
        expect(find.text('手稿字号'), findsOneWidget);
        expect(find.text('聊天字号'), findsOneWidget);
        expect(tester.widget<SwitchListTile>(_key('reading-plain-toggle')), isA<SwitchListTile>());
        _expectTouchTarget(tester, _key('reading-factor-1.5'));
        _expectTouchTarget(tester, _key('reading-preferences-save'));
        _expectSettings(tester, palette);
      });

      testWidgets('backup keeps status and preview on keyed text at large scale',
          (tester) async {
        _narrow(tester);
        await _mount(
          tester,
          BackupPage(
            transfer: _PreviewFixture(api),
            pickFile: () async => BackupSelectedFile(
              name: 'fixture.json',
              length: 2,
              read: () async => const [123, 125],
            ),
          ),
          brightness,
        );
        final status = _key('backup-status');
        expect(tester.widget<Text>(status).data, '未选');
        await tester.tap(_key('backup-pick'));
        await tester.pumpAndSettle();
        expect(tester.widget<Text>(status).data, '待确认');
        final summary = _key('backup-summary');
        expect(tester.widget<Text>(summary).data, contains('cards：1'));
        expect(find.ancestor(of: summary, matching: find.byType(MuseSurfaceBox)),
            findsOneWidget);
        final confirm = _key('backup-confirm');
        _expectTouchTarget(tester, confirm);
        await tester.tap(confirm);
        await tester.pumpAndSettle();
        final overwrite = _key('backup-overwrite');
        expect(tester.widget<FilledButton>(overwrite).style!.backgroundColor!
            .resolve({}), palette.danger.mark);
        _expectTouchTarget(tester, overwrite);
        _expectSettings(tester, palette);
      });
    });
  }
}
