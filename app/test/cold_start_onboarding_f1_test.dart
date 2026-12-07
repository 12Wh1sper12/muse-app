import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/business.dart';
import 'package:muse_app/core/db/app_database.dart' show AppDatabase;
import 'package:muse_app/ui/library/library_navigation.dart';
import 'package:muse_app/ui/library/workspace_tabs.dart';
import 'package:muse_app/ui/muse_theme.dart';
import 'package:muse_app/ui/settings/provider_settings_page.dart';
import 'package:muse_app/ui/settings/settings_hub_page.dart';

import 'support/session_isolation_fixture.dart';

class _Providers extends ProviderSettingsService {
  String model = '';
  bool failRead = false;
  int reads = 0;

  @override
  Future<String> defaultModelStrict() async {
    reads++;
    if (failRead) throw StateError('Model storage unavailable');
    return model;
  }
}

const _empty = ColdStartChecklistStatus(
  hasModel: false,
  hasCharacterOrNovel: false,
  hasSession: false,
);
const _returning = ColdStartChecklistStatus(
  hasModel: true,
  hasCharacterOrNovel: true,
  hasSession: true,
);

Finder _checklist() => find.byKey(const Key('cold-start-checklist'));
Finder _step(String step) => find.byKey(Key('cold-start-step-$step'));
Finder _progress(int count) =>
    find.text('已完成 $count / 3 · 按需准备即可开始');

Future<void> _appears(WidgetTester tester, Finder finder) async {
  for (var attempt = 0; attempt < 60 && finder.evaluate().isEmpty; attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 25));
  }
  expect(finder, findsOneWidget);
}

double _contrast(Color foreground, Color background) {
  final foregroundLuminance = foreground.computeLuminance();
  final backgroundLuminance = background.computeLuminance();
  return foregroundLuminance > backgroundLuminance
      ? (foregroundLuminance + 0.05) / (backgroundLuminance + 0.05)
      : (backgroundLuminance + 0.05) / (foregroundLuminance + 0.05);
}

void main() {
  late AppDatabase db;
  late ApiClient api;
  late _Providers providers;

  setUp(() {
    db = AppDatabase.forValidation();
    api = legacyChatApi(db);
    providers = _Providers();
    addTearDown(db.close);
  });

  Future<ColdStartChecklistStatus> load() =>
      loadColdStartChecklist(api: api, providers: providers);

  test('reads actual workspace progress from zero to an existing session', () async {
    providers.model = '  ';
    final empty = await load();
    expect(empty, _empty);
    expect(empty.hashCode, _empty.hashCode);
    expect(empty.shouldShow, isTrue);
    expect(empty.completedCount, 0);

    providers.model = '  local:fiction  ';
    final configured = await load();
    expect(configured.hasModel, isTrue);
    expect(configured.completedCount, 1);

    final card = await api.createCard({'name': '林砚'});
    final withCharacter = await load();
    expect(withCharacter.hasCharacterOrNovel, isTrue);
    expect(withCharacter.completedCount, 2);

    await api.createSession(mode: 'single', memberIds: [card['id'] as String]);
    final reads = providers.reads;
    final returning = await load();
    expect(returning, _returning);
    expect(returning.shouldShow, isFalse);
    expect(returning.completedCount, 3);
    expect(providers.reads, reads);

    final snapshot = await ApiWorkspaceQueries(api).loadConversations();
    await db.close();
    expect(
      await loadColdStartChecklist(
        api: api,
        providers: providers,
        snapshot: snapshot,
      ),
      _returning,
    );
    expect(providers.reads, reads);
  });

  test('a snapshot with a novel skips all API reads', () async {
    await api.createNovel(name: '潮痕', data: {});
    final snapshot = await ApiWorkspaceQueries(api).loadConversations();
    await db.close();
    final status = await loadColdStartChecklist(
      api: api,
      providers: providers,
      snapshot: snapshot,
    );
    expect(status.hasCharacterOrNovel, isTrue);
    expect(status.shouldShow, isTrue);
    expect(status.completedCount, 1);
  });

  test('a failed model read still reports available materials', () async {
    await api.createNovel(name: '潮痕', data: {});
    providers.failRead = true;
    final status = await load();
    expect(status.hasModel, isFalse);
    expect(status.modelReadFailed, isTrue);
    expect(status.hasCharacterOrNovel, isTrue);
    expect(status.shouldShow, isTrue);
    expect(status.completedCount, 1);
  });

  for (final brightness in Brightness.values) {
    group('${brightness.name}, 320×740, 150%, reduced motion', () {
      Future<void> mount(WidgetTester tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 740);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        await tester.runAsync(api.listNovelSummaries);
        await tester.pumpWidget(MaterialApp(
          theme: museTheme(brightness: brightness),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(1.5),
              disableAnimations: true,
            ),
            child: child!,
          ),
          home: WorkspaceTabs(
            api: api,
            providerSettings: providers,
            navigation: LibraryNavigation(
              api: api,
              versionHistory: MessageVersionHistory(db),
            ),
            showResume: false,
          ),
        ));
      }

      final palette = brightness == Brightness.dark
          ? MusePaletteTheme.dark
          : MusePaletteTheme.light;

      testWidgets('empty checklist is borderless and accessible', (tester) async {
        await mount(tester);
        await _appears(tester, _progress(0));
        for (final target in [
          _step('model'),
          _step('material'),
          _step('start'),
          find.byKey(const Key('cold-start-dismiss')),
        ]) {
          final size = tester.getSize(target);
          expect(size.width, greaterThanOrEqualTo(44));
          expect(size.height, greaterThanOrEqualTo(44));
        }
        final text = find.descendant(of: _checklist(), matching: find.byType(Text));
        expect(text, findsNWidgets(8));
        for (final label in tester.widgetList<Text>(text)) {
          expect(label.style?.fontSize, greaterThanOrEqualTo(12));
        }
        final boxes = tester.widgetList<DecoratedBox>(find.descendant(
          of: _checklist(),
          matching: find.byType(DecoratedBox),
        ));
        expect(boxes, isNotEmpty);
        for (final box in boxes) {
          if (box.decoration case BoxDecoration(:final border)) {
            if (border case final Border b) {
              expect(b.top, BorderSide.none);
              expect(b.left, BorderSide.none);
              expect(b.right, BorderSide.none);
              expect(b.bottom.width, lessThanOrEqualTo(0.5));
            } else {
              expect(border, isNull);
            }
          }
        }
        expect(find.byType(BackdropFilter, skipOffstage: false), findsNothing);
        expect(tester.takeException(), isNull);
      });

      testWidgets('completed steps use the accessible success tokens', (tester) async {
        providers.model = 'local:fiction';
        await tester.runAsync(() => api.createCard({'name': '林砚'}));
        await mount(tester);
        await _appears(tester, _progress(2));
        for (final row in [_step('model'), _step('material')]) {
          final icon = tester.widget<Icon>(find.descendant(
            of: row,
            matching: find.byIcon(Icons.check_circle_outline),
          ));
          final label = tester.widget<Text>(find.descendant(
            of: row,
            matching: find.text('已完成'),
          ));
          expect(icon.color, palette.ok.mark);
          expect(label.style?.color, palette.ok.fg);
          expect(_contrast(label.style!.color!, palette.surface), greaterThanOrEqualTo(4.5));
        }
        expect(tester.takeException(), isNull);
      });

      testWidgets('model settings return refreshes progress', (tester) async {
        providers.failRead = true;
        await mount(tester);
        await _appears(tester, _progress(0));
        final warning = tester.widget<Icon>(find.descendant(
          of: _step('model'),
          matching: find.byIcon(Icons.warning_amber_rounded),
        ));
        final label = tester.widget<Text>(find.text('待检查'));
        expect(warning.color, palette.warn.mark);
        expect(label.style?.color, palette.warn.fg);
        expect(_contrast(palette.warn.fg, palette.surface), greaterThanOrEqualTo(4.5));
        await tester.tap(_step('model'));
        final page = find.byType(ProviderSettingsPage);
        await _appears(tester, page);
        expect(tester.widget<ProviderSettingsPage>(page).service, same(providers));
        final route = ModalRoute.of(tester.element(page))!;
        expect(route.settings.name, '/settings/providers');
        expect(route.transitionDuration, Duration.zero);
        providers.failRead = false;
        providers.model = 'local:fiction';
        route.navigator!.pop();
        await _appears(tester, _progress(1));
        expect(tester.takeException(), isNull);
      });

      testWidgets('the settings gear also refreshes progress on return', (tester) async {
        await mount(tester);
        await _appears(tester, _progress(0));
        await tester.tap(find.byTooltip('设置').hitTestable());
        final page = find.byType(SettingsHubPage);
        await _appears(tester, page);
        expect(tester.widget<SettingsHubPage>(page).service, same(providers));
        providers.model = 'local:fiction';
        Navigator.of(tester.element(page)).pop();
        await _appears(tester, _progress(1));
        expect(tester.takeException(), isNull);
      });

      testWidgets('material chooser links to the library from a cold start', (tester) async {
        await mount(tester);
        await _appears(tester, _progress(0));
        final library = find.byKey(const Key('cold-start-action-library'));
        await tester.ensureVisible(_step('start'));
        await tester.tap(_step('start'));
        await _appears(tester, library);
        Navigator.of(tester.element(library)).pop();
        await tester.pumpAndSettle();

        await tester.ensureVisible(_step('material'));
        await tester.tap(_step('material'));
        await _appears(tester, library);
        expect(find.byKey(const Key('cold-start-action-new-novel')), findsOneWidget);
        await tester.tap(library);
        await _appears(tester, find.text('角色卡').hitTestable());
        expect(tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex, 2);
        expect(tester.takeException(), isNull);
      });

      testWidgets('dismissal restores the original empty copy', (tester) async {
        await mount(tester);
        await _appears(tester, _progress(0));
        await tester.tap(find.byKey(const Key('cold-start-dismiss')));
        await tester.pump();
        expect(_checklist(), findsNothing);
        expect(find.text('这里还没有对话。'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      testWidgets('returning users see the original filtered empty state', (tester) async {
        final sessionId = (await tester.runAsync(() async {
          // The novel enables the archive filter alongside the independent chat.
          await api.createNovel(name: '潮痕', data: {});
          final card = await api.createCard({'name': '林砚'});
          final session = await api.createSession(
            mode: 'single',
            memberIds: [card['id'] as String],
            name: '灯下夜谈',
          );
          return session.id;
        }))!;
        await mount(tester);
        final row = find.byKey(ValueKey('workspace-session-$sessionId'));
        await _appears(tester, row);
        expect(_checklist(), findsNothing);
        expect(providers.reads, 0);
        await tester.tap(find.text('作品存档'));
        await tester.pumpAndSettle();
        expect(row, findsNothing);
        expect(find.text('这里还没有对话。'), findsOneWidget);
        expect(_checklist(), findsNothing);
        expect(tester.takeException(), isNull);
      });
    });
  }
}
