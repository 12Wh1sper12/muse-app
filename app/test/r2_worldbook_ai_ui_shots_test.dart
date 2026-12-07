import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/worldbook_generation_session.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/worldbook_generation_protocol.dart';
import 'package:muse_app/ui/worldbooks/worldbook_generate_page.dart';

const _logicalSize = Size(390, 844);
const _pixelRatio = 3.0;
const _captureKey = Key('r2-ui-capture');

final _candidates = [
  const WorldbookGenerationCandidate(
      title: '城邦夜禁',
      mode: 'constant',
      keywords: [],
      content: '日落后城门关闭，只有持有灰印的人可以进入内城。'),
  const WorldbookGenerationCandidate(
      title: '灰印制度',
      mode: 'keyword',
      keywords: ['灰印', '通行证'],
      content: '灰印代表一次性的城邦许可，使用后会在月光下褪色。'),
  const WorldbookGenerationCandidate(
      title: '雾港议会',
      mode: 'constant',
      keywords: [],
      content: '雾港议会由七个商会组成，每个席位都保留一枚旧铜铃。'),
  const WorldbookGenerationCandidate(
      title: '禁忌钟声',
      mode: 'keyword',
      keywords: ['钟声', '午夜'],
      content: '午夜钟声响起三次时，所有正在说谎的人都会听见自己的名字。'),
  const WorldbookGenerationCandidate(
      title: '北塔守望',
      mode: 'constant',
      keywords: [],
      content: '北塔守望者只记录事实，不替任何一方解释事实。'),
  const WorldbookGenerationCandidate(
      title: '雨中的渡船',
      mode: 'keyword',
      keywords: ['雨夜', '渡船'],
      content: '雨夜渡船只收旧硬币，船夫从不回答乘客来自哪里。'),
  const WorldbookGenerationCandidate(
      title: '旧王的遗嘱',
      mode: 'constant',
      keywords: [],
      content: '旧王的遗嘱被拆成七页，分别藏在七个商会的账簿中。'),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late ApiClient api;
  late String novelId;
  final output =
      Directory(Platform.environment['R2_UI_OUT'] ?? 'build/r2_ui_shots');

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
    novelId = 'mock-novel';
  });

  tearDown(() async {
    await db.close();
  });

  Widget page({required double textScale}) => MaterialApp(
        theme: ThemeData(
          useMaterial3: true,
          brightness: Brightness.dark,
          fontFamily: 'NotoSansSC',
          scaffoldBackgroundColor: const Color(0xff17191b),
          colorScheme: const ColorScheme.dark(
            surface: Color(0xff222528),
            primary: Color(0xffd9b97f),
            secondary: Color(0xff8fa39b),
            onSurface: Color(0xffeae6de),
            onPrimary: Color(0xff17191b),
          ),
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            size: _logicalSize,
            textScaler: TextScaler.linear(textScale),
          ),
          child: child!,
        ),
        home: RepaintBoundary(
          key: _captureKey,
          child: WorldbookGeneratePage(
            key: ValueKey(textScale),
            api: api,
            novelId: novelId,
            novelName: '雾港长夜',
          ),
        ),
      );

  Future<dynamic> controller(WidgetTester tester) async {
    final state = tester.state(find.byType(WorldbookGeneratePage)) as dynamic;
    return state.controller;
  }

  Future<void> capture(WidgetTester tester, String name) async {
    await tester.runAsync(() async {
      final boundary =
          tester.renderObject<RenderRepaintBoundary>(find.byKey(_captureKey));
      final image = await boundary.toImage(pixelRatio: _pixelRatio);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw StateError('PNG encoding returned null');
      await File('${output.path}/$name.png')
          .writeAsBytes(data.buffer.asUint8List(), flush: true);
      image.dispose();
    });
  }

  Future<dynamic> pumpPage(WidgetTester tester, double scale) async {
    await tester.binding.setSurfaceSize(_logicalSize);
    await tester.pumpWidget(page(textScale: scale));
    await tester.pumpAndSettle();
    return controller(tester);
  }

  testWidgets('R2 AI worldbook states render at normal and 150 percent',
      (tester) async {
    for (final scale in [1.0, 1.5]) {
      final suffix = scale == 1.0 ? 'normal' : '150';
      final c = await pumpPage(tester, scale);
      await capture(tester, '01-settings-default-$suffix');
      await tester.tap(find.byType(Checkbox).at(0));
      await tester.tap(find.byType(Checkbox).at(1));
      await tester.tap(find.byType(Checkbox).at(2));
      await tester.pumpAndSettle();
      await capture(tester, '02-settings-selected-$suffix');
      c.state = WorldbookGenerationState.requesting;
      c.notifyListeners();
      await tester.pump();
      await capture(tester, '03-generating-$suffix');
      c.candidates =
          List<WorldbookGenerationCandidate>.unmodifiable(_candidates);
      c.selected = {for (var i = 0; i < _candidates.length; i++) i};
      c.state = WorldbookGenerationState.preview;
      c.notifyListeners();
      await tester.pump();
      await tester.drag(find.byType(ListView).first, const Offset(0, -5000));
      await tester.pumpAndSettle();
      await capture(tester, '05-preview-bottom-$suffix');
    }
    await tester.binding.setSurfaceSize(null);
  });
}
