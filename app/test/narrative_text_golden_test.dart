// Golden PNG baselines under test/goldens/narrative/ were rasterized on Windows.
// Cross-OS font hinting/antialiasing on Linux differs by ~4-5%, so restrict
// pixel-exact golden assertions to Windows where the baselines are maintained.
@TestOn('windows')
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/ui/narrative/narrative_samples.dart';
import 'package:muse_app/ui/narrative/narrative_style.dart';
import 'package:muse_app/ui/narrative/narrative_text.dart';

/// P0-b/P0-精修 Golden 基线：随包内置 NotoSansSC/NotoSansMono（OFL 1.1），跨机稳定。
///
/// 2026-10-24 视觉精修后基线：
/// - 对白金线**默认关闭**（沉浸模式策略）；`night_rich_bar_optin` 为手动开启的对照场景；
/// - 新增 B 炭黑 / C 克制夜页两套深色候选基线（与 A 夜页同内容同字号）。
void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final sc = FontLoader('NotoSansSC')
      ..addFont(rootBundle.load('assets/fonts/NotoSansSC-Regular.otf'))
      ..addFont(rootBundle.load('assets/fonts/NotoSansSC-Bold.otf'));
    await sc.load();
    final mono = FontLoader('NotoSansMono')
      ..addFont(rootBundle.load('assets/fonts/NotoSansMono-Regular.ttf'));
    await mono.load();
  });

  NarrativeStyle style(
    NarrativeStyle base, {
    bool dialogueBold = true,
    bool showBar = false,
    double fontSize = 16,
  }) =>
      base.copyWith(
        fontSize: fontSize,
        dialogueBold: dialogueBold,
        showDialogueBar: showBar,
      );

  Widget content(NarrativeStyle s, {bool streaming = false, bool plain = false, bool withPureDialogue = false}) {
    if (plain) {
      return Text(
        withPureDialogue ? '$pureDialogueText\n\n$sampleRpText' : themeCompareText,
        style: TextStyle(fontSize: s.fontSize, height: s.height, color: s.bodyColor, fontFamily: 'NotoSansSC'),
      );
    }
    if (streaming) {
      return NarrativeText(data: streamingPartialText, style: s, streaming: true);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (withPureDialogue) ...[
          NarrativeText(data: pureDialogueText, style: s),
          const SizedBox(height: 16),
        ],
        NarrativeText(data: themeCompareText, style: s),
      ],
    );
  }

  Future<void> pumpGolden(
    WidgetTester tester,
    NarrativeStyle s,
    Widget child, {
    required String name,
  }) async {
    await tester.binding.setSurfaceSize(const Size(412, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(scaffoldBackgroundColor: s.backgroundColor, useMaterial3: true),
        home: Scaffold(
          body: Padding(padding: const EdgeInsets.all(16), child: SingleChildScrollView(child: child)),
        ),
      ),
    );
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/narrative/$name.png'));
  }

  final a = NarrativeStyle.night();
  final b = NarrativeStyle.charcoal();
  final c = NarrativeStyle.restrainedNight();
  final d = NarrativeStyle.daylight();

  testWidgets('A 夜页（D2 基准）· 金线默认关', (tester) async {
    await pumpGolden(tester, style(a), content(style(a)), name: 'theme_a_night');
  });

  testWidgets('B 中性炭黑 · 同内容同字号', (tester) async {
    await pumpGolden(tester, style(b), content(style(b)), name: 'theme_b_charcoal');
  });

  testWidgets('C 克制夜页 · 同内容同字号', (tester) async {
    await pumpGolden(tester, style(c), content(style(c)), name: 'theme_c_restrained');
  });

  testWidgets('金线 opt-in（手动开启对照）', (tester) async {
    await pumpGolden(tester, style(a, showBar: true), content(style(a, showBar: true), withPureDialogue: true),
        name: 'night_rich_bar_optin');
  });

  testWidgets('日间主题回归', (tester) async {
    await pumpGolden(tester, style(d), content(style(d)), name: 'daylight_rich');
  });

  testWidgets('对白加粗关闭态（A 主题）', (tester) async {
    await pumpGolden(tester, style(a, dialogueBold: false), content(style(a, dialogueBold: false)),
        name: 'night_bold_off');
  });

  testWidgets('流式中间态（A 主题）', (tester) async {
    await pumpGolden(tester, style(a), content(style(a), streaming: true), name: 'night_streaming');
  });

  testWidgets('150% 字号（A 主题）', (tester) async {
    await pumpGolden(tester, style(a, fontSize: 24), content(style(a, fontSize: 24)), name: 'night_150');
  });

  testWidgets('纯文本对照（A 主题）', (tester) async {
    await pumpGolden(tester, style(a), content(style(a), plain: true), name: 'night_plain');
  });
}
