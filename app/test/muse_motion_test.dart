// 新聊天壳的动效件与滑动换版本组件：只断言行为（结束状态、回调、门槛），
// 不锁定时长和曲线。
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/ui/components/muse_components.dart';
import 'package:muse_app/ui/theme/muse_shell_tokens.dart';

Widget _app(Widget child, {bool reduceMotion = false}) => MediaQuery(
      data: MediaQueryData(
          size: const Size(400, 800), disableAnimations: reduceMotion),
      child: Directionality(
          textDirection: TextDirection.ltr, child: Center(child: child)),
    );

/// Parent that owns the versions, like a chat controller would.
class _Versions extends StatefulWidget {
  final int count;
  final int start;
  final MuseSwipeController? controller;
  final Future<bool> Function(int index, int direction)? decide;
  final List<int> boundaries;
  final List<int> requests;
  const _Versions({
    required this.count,
    required this.start,
    required this.boundaries,
    required this.requests,
    this.controller,
    this.decide,
  });
  @override
  State<_Versions> createState() => _VersionsState();
}

class _VersionsState extends State<_Versions> {
  late int index = widget.start;
  @override
  Widget build(BuildContext context) => SizedBox(
        width: 400,
        height: 200,
        child: MuseSwipeSwitcher(
          index: index,
          count: widget.count,
          controller: widget.controller,
          onBoundary: widget.boundaries.add,
          onSwipe: (direction) async {
            widget.requests.add(direction);
            final ok = await (widget.decide?.call(index, direction) ??
                Future.value(true));
            if (ok) setState(() => index += direction);
            return ok;
          },
          child: SizedBox.expand(child: Text('V$index')),
        ),
      );
}

double _dx(WidgetTester tester, String text) {
  final box = tester.renderObject<RenderBox>(find.text(text));
  return box.localToGlobal(Offset.zero).dx;
}

void main() {
  group('MuseShellMotion', () {
    test('a streak of swipes in one direction gets faster, never zero', () {
      final first = MuseShellMotion.swipe(1);
      final fast = MuseShellMotion.swipe(8);
      expect(fast, lessThan(first));
      expect(fast, greaterThan(Duration.zero));
      expect(MuseShellMotion.swipe(0), MuseShellMotion.swipe(1));
    });

    testWidgets('palette falls back to night and follows MuseShellTheme',
        (tester) async {
      late MuseShellPalette seen;
      Widget probe() => Builder(builder: (context) {
            seen = MuseShellPalette.of(context);
            return const SizedBox();
          });
      await tester.pumpWidget(probe());
      expect(seen, MuseShellPalette.night);
      await tester.pumpWidget(
          MuseShellTheme(palette: MuseShellPalette.harbor, child: probe()));
      expect(seen, MuseShellPalette.harbor);
      expect(MuseShellPalette.night.copyWith(), MuseShellPalette.night);
      expect(MuseShellPalette.night.copyWith(accent: const Color(0xFF000000)),
          isNot(MuseShellPalette.night));
    });
  });

  group('motion pieces', () {
    testWidgets('MuseRise ends fully visible in place', (tester) async {
      final start = Text('rise', key: UniqueKey());
      await tester.pumpWidget(_app(MuseRise(child: start)));
      Offset settledY() => tester
          .renderObject<RenderBox>(find.text('rise'))
          .localToGlobal(Offset.zero);
      await tester.pumpAndSettle();
      final end = settledY();
      expect(tester.widget<Opacity>(find.byType(Opacity)).opacity, 1);
      await tester.pumpWidget(_app(MuseRise(child: start), reduceMotion: true));
      expect(settledY(), end);
    });

    testWidgets('MuseCollapse builds nothing while closed and opens on demand',
        (tester) async {
      var taps = 0;
      Widget build(bool open) => _app(MuseCollapse(
          open: open,
          child: GestureDetector(
              onTap: () => taps++, child: const Text('panel'))));
      await tester.pumpWidget(build(false));
      expect(find.text('panel'), findsNothing);
      await tester.pumpWidget(build(true));
      await tester.pumpAndSettle();
      await tester.tap(find.text('panel'));
      expect(taps, 1);
      await tester.pumpWidget(build(false));
      await tester.pump(const Duration(milliseconds: 20));
      await tester.tap(find.text('panel'), warnIfMissed: false);
      expect(taps, 1, reason: 'a closing panel takes no taps');
      await tester.pumpAndSettle();
      expect(find.text('panel'), findsNothing);
      await tester.pumpWidget(build(true));
      await tester.pumpWidget(build(false));
      await tester.pumpAndSettle();
      expect(find.text('panel'), findsNothing);
    });

    testWidgets('MuseCollapse switches at once with reduced motion',
        (tester) async {
      Widget build(bool open) => _app(
          MuseCollapse(open: open, child: const Text('panel')),
          reduceMotion: true);
      await tester.pumpWidget(build(false));
      await tester.pumpWidget(build(true));
      expect(find.text('panel'), findsOneWidget);
      await tester.pumpWidget(build(false));
      await tester.pump();
      expect(find.text('panel'), findsNothing);
    });

    testWidgets('MuseShake moves on a new trigger and comes back',
        (tester) async {
      Widget build(int trigger) =>
          _app(MuseShake(trigger: trigger, child: const Text('shake')));
      await tester.pumpWidget(build(0));
      final rest = _dx(tester, 'shake');
      await tester.pumpWidget(build(1));
      await tester.pump(const Duration(milliseconds: 60));
      expect(_dx(tester, 'shake'), isNot(rest));
      await tester.pumpAndSettle();
      expect(_dx(tester, 'shake'), rest);
      await tester.pumpWidget(build(1));
      await tester.pump(const Duration(milliseconds: 60));
      expect(_dx(tester, 'shake'), rest, reason: 'same trigger, no shake');
    });

    testWidgets('MuseFadeSwitch ends on the new child only', (tester) async {
      await tester.pumpWidget(
          _app(const MuseFadeSwitch(child: Text('a', key: ValueKey('a')))));
      await tester.pumpWidget(
          _app(const MuseFadeSwitch(child: Text('b', key: ValueKey('b')))));
      await tester.pump(const Duration(milliseconds: 20));
      expect(find.text('a'), findsOneWidget);
      expect(find.text('b'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.text('a'), findsNothing);
      expect(find.text('b'), findsOneWidget);
    });
  });

  group('MuseSwipeSwitcher', () {
    testWidgets('a committed drag switches and the new version settles in place',
        (tester) async {
      final requests = <int>[], boundaries = <int>[];
      await tester.pumpWidget(_app(_Versions(
          count: 3, start: 1, requests: requests, boundaries: boundaries)));
      final rest = _dx(tester, 'V1');
      await tester.drag(find.text('V1'), const Offset(-120, 0));
      await tester.pumpAndSettle();
      expect(requests, [1]);
      expect(find.text('V2'), findsOneWidget);
      expect(_dx(tester, 'V2'), rest);
      await tester.drag(find.text('V2'), const Offset(120, 0));
      await tester.pumpAndSettle();
      expect(requests, [1, -1]);
      expect(find.text('V1'), findsOneWidget);
      expect(boundaries, isEmpty);
    });

    testWidgets('short or vertical drags spring back without switching',
        (tester) async {
      final requests = <int>[], boundaries = <int>[];
      await tester.pumpWidget(_app(_Versions(
          count: 3, start: 1, requests: requests, boundaries: boundaries)));
      final rest = _dx(tester, 'V1');
      await tester.drag(find.text('V1'), const Offset(-30, 0));
      await tester.pumpAndSettle();
      await tester.drag(find.text('V1'), const Offset(0, -150));
      await tester.pumpAndSettle();
      expect(requests, isEmpty);
      expect(_dx(tester, 'V1'), rest);
    });

    testWidgets('past either end: no switch, boundary callback and warning',
        (tester) async {
      final requests = <int>[], boundaries = <int>[];
      final controller = MuseSwipeController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(_app(_Versions(
          count: 2,
          start: 1,
          controller: controller,
          requests: requests,
          boundaries: boundaries)));
      final rest = _dx(tester, 'V1');
      await tester.drag(find.text('V1'), const Offset(-150, 0));
      await tester.pump();
      expect(controller.warning, isTrue);
      expect(controller.rejections, 1);
      await tester.pumpAndSettle();
      await tester.pump(MuseShellMotion.flash);
      expect(controller.warning, isFalse);
      expect(requests, isEmpty);
      expect(boundaries, [1]);
      expect(_dx(tester, 'V1'), rest);

      unawaited(controller.previous());
      await tester.pumpAndSettle();
      expect(find.text('V0'), findsOneWidget);
      unawaited(controller.previous());
      await tester.pumpAndSettle();
      expect(boundaries, [1, -1]);
      expect(requests, [-1]);
    });

    testWidgets('one swipe at a time; a refused switch keeps the content',
        (tester) async {
      final requests = <int>[], boundaries = <int>[];
      final gate = Completer<bool>();
      final controller = MuseSwipeController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(_app(_Versions(
          count: 3,
          start: 0,
          controller: controller,
          requests: requests,
          boundaries: boundaries,
          decide: (_, __) => gate.future)));
      final rest = _dx(tester, 'V0');
      unawaited(controller.next());
      await tester.pumpAndSettle();
      expect(controller.busy, isTrue);
      unawaited(controller.next());
      await tester.drag(
          find.byType(MuseSwipeSwitcher), const Offset(-150, 0));
      await tester.pump();
      expect(requests, [1]);
      gate.complete(false);
      await tester.pumpAndSettle();
      expect(controller.busy, isFalse);
      expect(find.text('V0'), findsOneWidget);
      expect(_dx(tester, 'V0'), rest);
    });

    testWidgets('disabled ignores drags and controller calls', (tester) async {
      var calls = 0;
      final controller = MuseSwipeController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(_app(SizedBox(
        width: 400,
        height: 200,
        child: MuseSwipeSwitcher(
          index: 0,
          count: 3,
          enabled: false,
          controller: controller,
          onSwipe: (_) async => ++calls > 0,
          child: const SizedBox.expand(child: Text('V0')),
        ),
      )));
      await tester.drag(find.text('V0'), const Offset(-150, 0));
      await controller.next();
      await tester.pumpAndSettle();
      expect(calls, 0);
      expect(controller.warning, isFalse);
    });

    testWidgets('reduced motion still switches, with no slide',
        (tester) async {
      final requests = <int>[], boundaries = <int>[];
      final controller = MuseSwipeController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(_app(
          _Versions(
              count: 2,
              start: 0,
              controller: controller,
              requests: requests,
              boundaries: boundaries),
          reduceMotion: true));
      final rest = _dx(tester, 'V0');
      await controller.next();
      await tester.pump();
      expect(find.text('V1'), findsOneWidget);
      expect(_dx(tester, 'V1'), rest);
    });

    testWidgets('screen readers get previous / next actions', (tester) async {
      final semantics = tester.ensureSemantics();
      final requests = <int>[], boundaries = <int>[];
      await tester.pumpWidget(_app(_Versions(
          count: 3, start: 1, requests: requests, boundaries: boundaries)));
      final node = tester.getSemantics(find.byType(MuseSwipeSwitcher));
      final labels = node.getSemanticsData().customSemanticsActionIds;
      expect(labels, hasLength(2));
      semantics.dispose();
    });
  });
}
