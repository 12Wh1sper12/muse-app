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

Future<void> _mount(WidgetTester tester, Widget page) async {
  await tester.pumpWidget(
    MaterialApp(
      key: UniqueKey(),
      theme: museTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: true),
        child: MuseAppearanceScope(
          mode: ThemeModePreference.dark,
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

Future<void> _reveal(WidgetTester tester, Finder finder) async {
  if (finder.evaluate().isEmpty) {
    await tester.scrollUntilVisible(finder, 160,
        scrollable: find.byType(Scrollable).first);
  }
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
}

void _expectSecretField(WidgetTester tester, String key) {
  final finder = _key(key);
  final field = tester.widget<TextFormField>(finder);
  expect(field.controller!.text, isEmpty);
  final input = tester.widget<TextField>(
      find.descendant(of: finder, matching: find.byType(TextField)));
  expect(input.obscureText, isTrue);
  expect(input.autocorrect, isFalse);
  expect(input.enableSuggestions, isFalse);
  expect(input.enableIMEPersonalizedLearning, isFalse);
  expect(find.textContaining(_secret), findsNothing);
}

void main() {
  group('backstage and settings', () {
    late AppDatabase db;
    late ApiClient api;
    late _ProviderFixture service;

    setUp(() {
      db = AppDatabase.forValidation();
      api = legacyChatApi(db);
      service = _ProviderFixture();
    });
    tearDown(() async => db.close());

    testWidgets('author desk shows the ledger, revealed truths and private history',
        (tester) async {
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
      await _mount(tester, ChatAuthorDeskPage(api: api, sessionId: sessionId));
      expect(find.text('怀疑台账'), findsOneWidget);
      expect(find.text('已揭示真相'), findsOneWidget);
      await _reveal(tester, find.text('先让守灯人出场。'));
      expect(find.text('编剧对话 · 角色不可见'), findsWidgets);
      expect(find.byTooltip('发送给编剧'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('author notes saves by key, reports leak warnings and dismisses the keyboard',
        (tester) async {
      final editor = _NotesFixture(db, api);
      addTearDown(editor.dispose);
      await _mount(tester, Scaffold(body: ChatAuthorNotesSheet(editor: editor)));
      expect(find.text('幕后调度 · 不会写入公开聊天'), findsOneWidget);
      final input = _key('author-notes-input');
      expect(tester.widget<TextField>(input).maxLines, isNull);
      await tester.enterText(input, '下一幕保持悬念。');
      expect(tester.testTextInput.isVisible, isTrue);
      final save = _key('author-notes-save');
      await _reveal(tester, save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(_key('author-notes-result'), findsOneWidget);
      expect(_key('author-warning-$_warning'), findsOneWidget);
      expect(tester.testTextInput.isVisible, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('summary hides private memory until expanded and keys the avatar to the card',
        (tester) async {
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
      );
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
      expect(find.text(_privateSummary), findsNothing);
      await tester.tap(tile);
      await tester.pumpAndSettle();
      await _reveal(tester, find.text(_privateSummary));
      expect(find.text(_privateSummary), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('chat configuration saves params, shows notices and clears field focus',
        (tester) async {
      final editor = _ConfigurationFixture(db, api);
      addTearDown(editor.dispose);
      await _mount(tester, Scaffold(body: ChatConfigurationSheet(editor: editor)));

      expect(_key('config-notice-model'), findsOneWidget);
      final input = _key('config-temperature');
      await _reveal(tester, input);
      await tester.enterText(input, '1.1');
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isTrue);
      final save = _key('config-save-params');
      await _reveal(tester, save);
      await tester.tap(save);
      await tester.pumpAndSettle();

      expect(_key('config-notice-params'), findsOneWidget);
      expect(tester.testTextInput.isVisible, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('settings hub keeps all four entry rows tappable', (tester) async {
      await _mount(tester, SettingsHubPage(service: service));
      for (final name in ['model-service', 'global-params', 'reading', 'backup']) {
        expect(tester.widget<DenovaGroupedRow>(_key('settings-$name')).onTap, isNotNull);
      }
      expect(_key('settings-about'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('provider setup shows every field and never echoes a stored key',
        (tester) async {
      await _mount(tester, ProviderSettingsPage(service: service));
      await tester.tap(_key('provider-preset-openai'));
      await tester.pumpAndSettle();
      for (final (name, label) in [
        ('id', 'Provider ID'),
        ('label', '显示名（可空）'),
        ('url', 'Base URL'),
        ('key', 'API key'),
        ('model', '模型 ID'),
      ]) {
        await _reveal(tester, _key('provider-$name'));
        expect(find.text(label), findsOneWidget);
      }
      _expectSecretField(tester, 'provider-key');
      expect(_key('provider-fetch-models'), findsOneWidget);
      expect(_key('provider-save'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('provider list exposes add, edit, test and delete actions',
        (tester) async {
      await _mount(tester, ProviderListPage(service: service));
      for (final name in ['provider-add', 'provider-edit-openai',
        'provider-test-openai', 'provider-delete-openai']) {
        expect(_key(name), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('provider editor keeps the replacement key private',
        (tester) async {
      await _mount(tester, ProviderEditorPage(provider: 'openai', service: service));
      _expectSecretField(tester, 'provider-edit-key');
      expect(_key('provider-edit-save'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('model list marks the default and exposes its actions', (tester) async {
      await _mount(tester, ModelListPage(service: service));
      expect(_key('model-row-openai:sample'), findsOneWidget);
      expect(find.byIcon(Icons.check_circle_outline), findsOneWidget);
      for (final name in ['model-manual-add', 'model-discover-import',
        'model-enabled-openai:sample', 'model-delete-openai:sample']) {
        expect(_key(name), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('global params loads the saved temperature and offers save',
        (tester) async {
      await _mount(tester, GlobalParamsPage(service: service));
      expect(tester.widget<TextFormField>(_key('global-temperature')).controller!.text, '0.7');
      expect(_key('global-save'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('reading preferences shows theme, writing and reading controls',
        (tester) async {
      final preferences = ChatReadingPreferences(
        read: () async => '',
        write: (_) async {},
      );
      addTearDown(preferences.dispose);
      await _mount(tester, ReadingPreferencesPage(preferences: preferences));
      expect(find.byType(DropdownButtonFormField<ThemeModePreference>), findsOneWidget);
      expect(find.text('手稿字号'), findsOneWidget);
      expect(find.text('聊天字号'), findsOneWidget);
      for (final name in ['reading-plain-toggle', 'reading-factor-1.5',
        'reading-preferences-save']) {
        expect(_key(name), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('backup shows status and a preview before the overwrite step',
        (tester) async {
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
      );
      final status = _key('backup-status');
      expect(tester.widget<Text>(status).data, '未选');
      await tester.tap(_key('backup-pick'));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(status).data, '待确认');
      expect(tester.widget<Text>(_key('backup-summary')).data, contains('cards：1'));
      await tester.tap(_key('backup-confirm'));
      await tester.pumpAndSettle();
      expect(_key('backup-overwrite'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
