import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/worldbook_generation_session.dart';
import 'package:muse_app/application/worldbook_management.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/worldbook_generation_protocol.dart';
import 'package:muse_app/ui/muse_theme.dart';
import 'package:muse_app/ui/worldbooks/worldbook_copy_page.dart';
import 'package:muse_app/ui/worldbooks/worldbook_detail_page.dart';
import 'package:muse_app/ui/worldbooks/worldbook_generate_page.dart';
import 'package:muse_app/ui/worldbooks/worldbook_management_page.dart';

const _logicalSize = Size(390, 844);
const _pixelRatio = 3.0;

const _candidates = [
  WorldbookGenerationCandidate(
      title: '城邦夜禁',
      mode: 'constant',
      keywords: [],
      content: '日落后城门关闭，只有持有灰印的人可以进入内城。'),
  WorldbookGenerationCandidate(
      title: '灰印制度',
      mode: 'keyword',
      keywords: ['灰印', '通行证'],
      content: '灰印代表一次性的城邦许可，使用后会在月光下褪色。'),
  WorldbookGenerationCandidate(
      title: '雾港议会',
      mode: 'constant',
      keywords: [],
      content: '雾港议会由七个商会组成，每个席位都保留一枚旧铜铃。'),
  WorldbookGenerationCandidate(
      title: '禁忌钟声',
      mode: 'keyword',
      keywords: ['钟声', '午夜'],
      content: '午夜钟声响起三次时，所有正在说谎的人都会听见自己的名字。'),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late ApiClient api;
  final output =
      Directory(Platform.environment['UI_FIX_OUT'] ?? 'build/ui_fix_batch_20261110');

  setUpAll(() async {
    final text = FontLoader('NotoSansSC')
      ..addFont(rootBundle.load('assets/fonts/NotoSansSC-Regular.otf'))
      ..addFont(rootBundle.load('assets/fonts/NotoSansSC-Bold.otf'));
    await text.load();
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
  });

  setUp(() async {
    await output.create(recursive: true);
    db = AppDatabase.forTesting(NativeDatabase.memory());
    api = ApiClient.forDatabase(db);
  });

  tearDown(() async {
    await db.close();
  });

  void revealMixed(WidgetTester tester) {
    const expected = <int, bool>{0: true, 1: false, 2: true, 3: false};
    for (final index in expected.keys) {
      final checkbox = find.descendant(
        of: find.byKey(ValueKey('candidate-$index')),
        matching: find.byType(Checkbox),
      );
      expect(checkbox, findsOneWidget,
          reason: 'candidate-$index descendant Checkbox in this frame');
      expect(tester.widget<Checkbox>(checkbox).value, expected[index],
          reason: 'candidate-$index');
    }
    final selectAll = find.byKey(const Key('worldbook-ai-select-all-checkbox'));
    expect(selectAll, findsOneWidget);
    final selectAllBox = tester.widget<Checkbox>(selectAll);
    expect(selectAllBox.tristate, isTrue);
    expect(selectAllBox.value, isNull,
        reason: 'worldbook-ai-select-all-checkbox tristate null in this frame');
  }

  Future<void> settle(WidgetTester tester) async {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 90)));
    await tester.pumpAndSettle();
  }

  Future<void> capture(WidgetTester tester, String name) async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const Key('ui-fix-capture')).first);
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: _pixelRatio);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw StateError('PNG encoding returned null');
      await File('${output.path}/$name.png')
          .writeAsBytes(data.buffer.asUint8List(), flush: true);
      image.dispose();
    });
  }

  Widget framed({required Widget child, required double textScale}) {
    return MaterialApp(
      theme: museTheme(),
      builder: (context, contents) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          size: _logicalSize,
          textScaler: TextScaler.linear(textScale),
        ),
        child: contents!,
      ),
      home: RepaintBoundary(key: const Key('ui-fix-capture'), child: child),
    );
  }

  List<String> linesOf(RenderParagraph paragraph) {
    final painter = TextPainter(
      text: paragraph.text,
      textDirection: TextDirection.ltr,
      textScaler: paragraph.textScaler,
    )..layout(maxWidth: paragraph.size.width);
    final text = painter.text!.toPlainText();
    final lines = <String>[];
    var cursor = 0;
    while (cursor < text.length) {
      final range = painter.getLineBoundary(TextPosition(offset: cursor));
      if (range.end <= cursor) break;
      lines.add(text.substring(range.start, range.end).replaceAll('\u2060', ''));
      cursor = range.end;
    }
    painter.dispose();
    return lines;
  }

  RenderParagraph paragraphContaining(WidgetTester tester, String snippet) {
    final matches = tester
        .renderObjectList<RenderParagraph>(find.byType(Text))
        .where((paragraph) => paragraph.text
            .toPlainText()
            .replaceAll('\u2060', '')
            .contains(snippet));
    expect(matches, isNotEmpty, reason: 'missing text $snippet');
    return matches.first;
  }

  void expectNoOrphan(List<String> lines, String label) {
    for (var i = 0; i < lines.length; i++) {
      final visible =
          lines[i].replaceAll(RegExp(r'[\s。，、·]'), '');
      if (visible.isEmpty) continue;
      expect(visible.length, greaterThan(1),
          reason: '$label line ${i + 1} is a single character: ${lines[i]}');
      if (i + 1 < lines.length) {
        expect(lines[i].endsWith('一') && lines[i + 1].startsWith('次'), isFalse,
            reason: '$label splits 一次: ${lines[i]} / ${lines[i + 1]}');
        expect(
            (lines[i].endsWith('通行') || lines[i].endsWith('通')) &&
                (lines[i + 1].startsWith('证') || lines[i + 1].startsWith('行')),
            isFalse,
            reason: '$label splits 通行证: ${lines[i]} / ${lines[i + 1]}');
      }
    }
  }

  void expectTightSemantics(WidgetTester tester, Key key) {
    final visual = tester.getRect(find.byKey(key));
    final root = tester.getSemantics(find.byKey(key));
    final nodes = <SemanticsNode>[];
    void visit(SemanticsNode node) {
      nodes.add(node);
      node.visitChildren((child) {
        visit(child);
        return true;
      });
    }

    visit(root);
    final fields =
        nodes.where((node) => node.flagsCollection.isTextField).toList();
    expect(fields, isNotEmpty,
        reason: '$key has no text field semantics: '
            '${nodes.map((node) => '${node.rect.size} label=${node.label}').join(' | ')}');
    final textScale =
        MediaQuery.textScalerOf(tester.element(find.byKey(key))).scale(1);
    for (final node in fields) {
      // Measurement only. The three expects below are the existing WT-1 bounds.
      stderr.writeln('D1-E5 key=$key textScale=${textScale.toStringAsFixed(2)} '
          'visual=${visual.width.toStringAsFixed(2)}x${visual.height.toStringAsFixed(2)} '
          'semantic=${node.rect.width.toStringAsFixed(2)}x${node.rect.height.toStringAsFixed(2)} '
          'visualRect=L${visual.left.toStringAsFixed(2)},T${visual.top.toStringAsFixed(2)},R${visual.right.toStringAsFixed(2)},B${visual.bottom.toStringAsFixed(2)} '
          'semanticRect=L${node.rect.left.toStringAsFixed(2)},T${node.rect.top.toStringAsFixed(2)},R${node.rect.right.toStringAsFixed(2)},B${node.rect.bottom.toStringAsFixed(2)}');
      expect(node.rect.height, lessThan(visual.height + 24),
          reason:
              '$key semantics height ${node.rect.height} vs visual ${visual.height}');
      expect(node.rect.height, lessThan(160),
          reason: '$key semantics height ${node.rect.height} is still inflated');
      expect(node.rect.width, lessThan(visual.width + 48),
          reason:
              '$key semantics width ${node.rect.width} vs visual ${visual.width}');
    }
  }

  testWidgets('F1 F2 F3 F4 F5 generate page at normal and 150 percent',
      (tester) async {
    final handle = tester.ensureSemantics();
    await tester.binding.setSurfaceSize(_logicalSize);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    try {
    for (final scale in [1.0, 1.5]) {
      final suffix = scale == 1.0 ? 'normal' : '150';
      await tester.pumpWidget(framed(
        textScale: scale,
        child: WorldbookGeneratePage(
          key: ValueKey('generate-$scale'),
          api: api,
          novelId: 'mock-novel',
          novelName: '雾港长夜',
        ),
      ));
      await settle(tester);
      expectNoOrphan(
          linesOf(paragraphContaining(tester, '一次保存')), 'F1 $suffix');
      await capture(tester, 'f1-intro-$suffix');

      final dynamic state =
          tester.state(find.byType(WorldbookGeneratePage));
      final dynamic controller = state.controller;
      controller.partial = '';
      controller.state = WorldbookGenerationState.requesting;
      controller.notifyListeners();
      await tester.pump();
      expect('${controller.state}', 'WorldbookGenerationState.requesting');
      final progress = find.byKey(const Key('worldbook-ai-generation-progress'));
      for (var i = 0;
          i < 8 && progress.hitTestable().evaluate().isEmpty;
          i++) {
        await tester.drag(find.byType(ListView).first, const Offset(0, -250));
        await tester.pump();
      }
      expect(progress.hitTestable(), findsWidgets);
      expect(tester.widget<Text>(progress.hitTestable().first).data,
          '正在等待模型返回');
      expect(find.text('正在生成候选世界书…'), findsWidgets);
      const received = '城邦夜禁日落后城门关闭';
      controller.partial = received;
      controller.notifyListeners();
      await tester.pump();
      expect(tester.widget<Text>(progress.hitTestable().first).data,
          '已收到 ${received.runes.length} 字');
      await capture(tester, 'f3-generating-$suffix');

      controller.candidates =
          List<WorldbookGenerationCandidate>.unmodifiable(_candidates);
      controller.selected = {0, 2};
      controller.state = WorldbookGenerationState.preview;
      controller.notifyListeners();
      await tester.pump();
      revealMixed(tester);
      await capture(tester, 'f4-preview-mixed-$suffix');
      final listScrollable = find.descendant(
          of: find.byType(ListView), matching: find.byType(Scrollable));
      await tester.scrollUntilVisible(find.text('灰印制度'), 200,
          scrollable: listScrollable.first);
      expectNoOrphan(
          linesOf(paragraphContaining(tester, '通行证')), 'F2 $suffix');
      final arrow = tester.getSize(find.byIcon(Icons.expand_more).first);
      expect(arrow.width, greaterThanOrEqualTo(28));
      expect(arrow.height, greaterThanOrEqualTo(28));
      await capture(tester, 'f2-f5-preview-$suffix');
    }
    } finally {
      handle.dispose();
    }
  });

  testWidgets('D1 E3 generate entry scrolls into the test viewport',
      (tester) async {
    await tester.binding.setSurfaceSize(_logicalSize);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final scale in [1.0, 1.5]) {
      await tester.pumpWidget(framed(
        textScale: scale,
        child: WorldbookGeneratePage(
          key: ValueKey('e3-$scale'),
          api: api,
          novelId: 'mock-novel',
          novelName: '雾港长夜',
        ),
      ));
      await settle(tester);
      final button = find.byKey(const Key('worldbook-ai-generate'));
      final initialBuilt = button.evaluate().length;
      final initialHit = button.hitTestable().evaluate().length;
      await tester.enterText(
          find.byKey(const Key('worldbook-ai-description')), '补充城邦禁忌');
      await tester.pump();
      expect(
          tester
              .widget<TextField>(find.byKey(const Key('worldbook-ai-description')))
              .controller
              ?.text
              .trim(),
          isNotEmpty,
          reason: 'E3 scale $scale description is filled before the button check');
      final scrollable = find.descendant(
          of: find.byType(ListView), matching: find.byType(Scrollable));
      await tester.scrollUntilVisible(button, 200,
          scrollable: scrollable.first);
      expect(button.hitTestable(), findsOneWidget,
          reason:
              'E3 scale $scale test surface can hit worldbook-ai-generate after scroll');
      expect(tester.widget<FilledButton>(button).onPressed, isNotNull,
          reason: 'E3 scale $scale filled description keeps onPressed set');
      final rect = tester.getRect(button);
      final pixels = tester
          .state<ScrollableState>(scrollable.first)
          .position
          .pixels;
      stderr.writeln('D1-E3 textScale=${scale.toStringAsFixed(2)} '
          'initialBuilt=$initialBuilt initialHit=$initialHit '
          'scrollPixels=${pixels.toStringAsFixed(2)} '
          'rect=L${rect.left.toStringAsFixed(2)},T${rect.top.toStringAsFixed(2)},R${rect.right.toStringAsFixed(2)},B${rect.bottom.toStringAsFixed(2)} '
          'size=${rect.width.toStringAsFixed(2)}x${rect.height.toStringAsFixed(2)}');
    }
  });

  testWidgets('WT-1 search semantics match the visible field', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.binding.setSurfaceSize(_logicalSize);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final novel = await api.createNovel(name: '雾港长夜', data: const {});
    final bookId = await api.createManagedWorldbook(
        scope: const WorldbookManagementScope.global(), name: '城邦夜禁');
    final controller = WorldbookManagementController(
      scope: const WorldbookManagementScope.global(),
      access: WorldbookManagementAccess(api),
    );
    addTearDown(controller.dispose);
    try {
    for (final scale in [1.0, 1.5]) {
      final suffix = scale == 1.0 ? 'normal' : '150';
      await tester.pumpWidget(framed(
        textScale: scale,
        child: WorldbookManagementPage(
          key: ValueKey('manage-$scale'),
          api: api,
          scope: WorldbookManagementScope.novel(novel),
          novelName: '雾港长夜',
        ),
      ));
      await settle(tester);
      expectTightSemantics(tester, const Key('worldbooks-search'));
      await capture(tester, 'wt1-novel-worldbooks-$suffix');

      await tester.pumpWidget(framed(
        textScale: scale,
        child: WorldbookDetailPage(
          key: ValueKey('detail-$scale'),
          controller: controller,
          bookId: bookId,
        ),
      ));
      await settle(tester);
      expect(find.byKey(const Key('entries-search')), findsOneWidget);
      expectTightSemantics(tester, const Key('entries-search'));
      await capture(tester, 'wt1-detail-search-$suffix');
    }
    } finally {
      handle.dispose();
    }
  });

  testWidgets('WT-2 copy action stays fully on screen after a source is chosen',
      (tester) async {
    await tester.binding.setSurfaceSize(_logicalSize);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final novel = await api.createNovel(name: '雾港长夜', data: const {});
    final ids = <String>[];
    for (var i = 0; i < 6; i++) {
      ids.add(await api.createManagedWorldbook(
          scope: const WorldbookManagementScope.global(), name: '原件$i'));
    }
    final controller = WorldbookManagementController(
      scope: WorldbookManagementScope.novel(novel),
      access: WorldbookManagementAccess(api),
      novelName: '雾港长夜',
    );
    addTearDown(controller.dispose);
    for (final scale in [1.0, 1.5]) {
      final suffix = scale == 1.0 ? 'normal' : '150';
      await tester.pumpWidget(framed(
        textScale: scale,
        child: WorldbookCopyPage(
          key: ValueKey('copy-$scale'),
          controller: controller,
        ),
      ));
      await settle(tester);
      await tester.tap(find.byKey(Key('copy-source-${ids.first}')));
      await tester.pumpAndSettle();
      final button = tester.getRect(find.byKey(const Key('worldbook-copy-submit')));
      expect(button.top, greaterThanOrEqualTo(0));
      expect(button.bottom, lessThanOrEqualTo(_logicalSize.height));
      expect(button.height, greaterThan(36));
      expect(find.text('下一步：确认复制'), findsOneWidget);
      await capture(tester, 'wt2-copy-selected-$suffix');
    }
  });
}
