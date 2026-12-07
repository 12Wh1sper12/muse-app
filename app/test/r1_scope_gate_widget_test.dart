import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/ui/characters/character_import_page.dart';
import 'package:muse_app/ui/muse_theme.dart';

import 'support/r1_scope_gate_harness.dart';

void main() {
  late ScopeGateHarness h;
  setUp(() async {
    h = ScopeGateHarness();
    await h.open();
  });
  tearDown(() => h.close());

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 30));
      if (i > 6 && find.byType(LinearProgressIndicator).evaluate().isEmpty) {
        break;
      }
    }
    await tester.pump(const Duration(milliseconds: 300));
  }

  for (final sample in [('json', 2, 411.0, 1.0), ('png', 3, 320.0, 1.5)]) {
    testWidgets(
        'real private import ${sample.$1} V${sample.$2} shows typed refusal and recovers',
        (tester) async {
      tester.view.physicalSize = Size(sample.$3, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final bytes =
          scopeCardBytes(scopeCardJson(version: sample.$2), sample.$1);
      final file = (await tester
          .runAsync(() => h.input(bytes, 'selected.${sample.$1}')))!;
      var picks = 0;
      await tester.pumpWidget(MaterialApp(
          theme: museTheme(),
          builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(sample.$4)),
              child: child!),
          home: CharacterImportPage(
              api: h.api,
              novelId: h.novelId,
              pickFile: () async {
                picks++;
                return picks == 1
                    ? (
                        bytes: await file.readAsBytes(),
                        name: 'selected.${sample.$1}'
                      )
                    : (
                        bytes: utf8.encode(scopeCardJson(includeBook: false)),
                        name: 'allowed.json'
                      );
              })));
      final before = await tester.runAsync(h.snapshot);
      h.audit.events.clear();
      h.store.events.clear();
      await tester.tap(find.byKey(const Key('pick-character-file')));
      await settle(tester);
      expect(find.text(privateBookMessage), findsOneWidget);
      expect(find.byKey(const Key('confirm-character-import')), findsNothing);
      expect(find.text('角色卡与管理书已保存'), findsNothing);
      expect(find.textContaining('文件损坏'), findsNothing);
      expect(find.text('selected.${sample.$1}'), findsOneWidget);
      expect(await tester.runAsync(h.snapshot), before);
      expect(h.audit.events, isEmpty);
      expect(h.store.events, isEmpty);
      expect(await tester.runAsync(file.readAsBytes), bytes);
      await tester.ensureVisible(find.byKey(const Key('dismiss-import-error')));
      await tester.tap(find.byKey(const Key('dismiss-import-error')));
      await tester.pumpAndSettle();
      expect(find.text(privateBookMessage), findsNothing);
      expect(find.text('selected.${sample.$1}'), findsOneWidget);
      expect(await tester.runAsync(h.snapshot), before);
      // The same mounted page can accept another legitimate selection.
      await tester.ensureVisible(find.byKey(const Key('pick-character-file')));
      await tester.tap(find.byKey(const Key('pick-character-file')));
      await settle(tester);
      expect(find.text('导入预览'), findsOneWidget);
      final confirm = find.byKey(const Key('confirm-character-import'));
      if (confirm.evaluate().isEmpty) {
        await tester.scrollUntilVisible(confirm, 300,
            scrollable: find.byType(Scrollable).first);
      }
      await tester.ensureVisible(confirm);
      expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);
      expect(await tester.runAsync(h.snapshot), before);
      expect(await tester.runAsync(file.readAsBytes), bytes);
      expect(tester.takeException(), isNull);
    });
  }
}
