import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/application/provider_settings.dart';
import 'package:muse_app/core/services/key_store.dart';
import 'package:muse_app/ui/muse_theme.dart';
import 'package:muse_app/ui/settings/provider_settings_page.dart';
import 'package:muse_app/ui/settings/settings_hub_page.dart';

/// P2-2: after a real save inside 模型服务设置, the settings hub's
/// 「当前默认模型」must show what is actually persisted, not the value read
/// before the save. A cancelled save must not show a new value, and a read
/// failure must keep its own real failure text.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  Future<void> settle(WidgetTester t) async {
    await t
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
    await t.pumpAndSettle();
  }

  Finder field(String id) => find.byKey(Key('provider-$id'));

  Future<void> enter(WidgetTester t, String id, String text) async {
    await t.ensureVisible(field(id));
    await t.enterText(field(id), text);
    await t.pump();
  }

  Future<void> fill(WidgetTester t,
      {required String provider, required String model}) async {
    await enter(t, 'id', provider);
    await enter(t, 'url', 'https://$provider.invalid/v1');
    await enter(t, 'key', 'synthetic-only-not-a-credential');
    await enter(t, 'model', model);
  }

  Future<void> mountHub(WidgetTester t,
      {ProviderSettingsService? service}) async {
    await t.pumpWidget(MaterialApp(
        theme: museTheme(), home: SettingsHubPage(service: service)));
    await settle(t);
  }

  Future<void> openProvider(WidgetTester t) async {
    await t.tap(find.byKey(const Key('settings-model-service')));
    await settle(t);
    expect(find.byType(ProviderSettingsPage), findsOneWidget);
  }

  Future<void> save(WidgetTester t, String expectedModel) async {
    await t.tap(field('save'));
    await settle(t);
    expect(find.text('已保存，默认模型：$expectedModel'), findsOneWidget);
  }

  testWidgets('P2-2 unset default refreshes after a saved round trip',
      (t) async {
    await mountHub(t);
    expect(find.text('当前默认模型：未设置'), findsOneWidget);

    await openProvider(t);
    await fill(t, provider: 'fixture', model: 'model-a');
    await save(t, 'fixture:model-a');
    expect(await KeyStore.readDefaultModel(), 'fixture:model-a');

    await t.pageBack();
    await settle(t);
    expect(find.text('当前默认模型：fixture:model-a'), findsOneWidget);
    expect(find.text('当前默认模型：未设置'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('P2-2 an existing default refreshes to the newly saved value',
      (t) async {
    FlutterSecureStorage.setMockInitialValues({'default_model': 'old:model'});
    await mountHub(t);
    expect(find.text('当前默认模型：old:model'), findsOneWidget);

    await openProvider(t);
    await fill(t, provider: 'fixture', model: 'model-b');
    await save(t, 'fixture:model-b');
    expect(await KeyStore.readDefaultModel(), 'fixture:model-b');

    await t.pageBack();
    await settle(t);
    expect(find.text('当前默认模型：fixture:model-b'), findsOneWidget);
    expect(find.text('当前默认模型：old:model'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('P2-2 leaving without saving does not show a draft value',
      (t) async {
    await mountHub(t);
    expect(find.text('当前默认模型：未设置'), findsOneWidget);

    await openProvider(t);
    await fill(t, provider: 'fixture', model: 'model-a');
    await t.pageBack();
    await settle(t);
    expect(await KeyStore.readDefaultModel(), isEmpty);
    expect(find.text('当前默认模型：未设置'), findsOneWidget);
    expect(find.textContaining('fixture:model-a'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('P2-2 a failed save keeps the persisted value and real failure',
      (t) async {
    FlutterSecureStorage.setMockInitialValues({'default_model': 'old:model'});
    await mountHub(t);
    expect(find.text('当前默认模型：old:model'), findsOneWidget);

    await openProvider(t);
    await enter(t, 'id', 'fixture');
    await t.ensureVisible(field('save'));
    await t.tap(field('save'));
    await settle(t);
    expect(find.text('请填写此项'), findsWidgets);

    await t.pageBack();
    await settle(t);
    expect(await KeyStore.readDefaultModel(), 'old:model');
    expect(find.text('当前默认模型：old:model'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
