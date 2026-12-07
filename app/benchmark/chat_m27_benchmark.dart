// Environment-sensitive measurements, deliberately outside test/ CI assertions.
// flutter test --no-pub benchmark/chat_m27_benchmark.dart --reporter expanded
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_m27_fixture.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/ui/chat/chat_frame_probe.dart';
import 'package:muse_app/ui/chat/chat_reading_view.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('M27 reproducible history/paragraph/reading workload',
      (tester) async {
    final samples = <Map<String, dynamic>>[];
    final fixture = await tester.runAsync(() async {
      final engine = await Engine.initForTesting();
      final api = ApiClient.forDatabase(engine.db);
      return (api, await seedM27(api, engine.db));
    });
    final (api, scenarios) = fixture!;
    await tester.binding.setSurfaceSize(const Size(320, 640));
    for (final scenario in scenarios.keys) {
      for (var repeat = 0; repeat < 5; repeat++) {
        final w = (await tester.runAsync(() async => ChatWorkspace.open(
            api,
            scenarios[scenario]!,
            await api.getSessionMembers(scenarios[scenario]!),
            versionHistory: MessageVersionHistory(Engine.instance.db),
            gateway: M27HistoryGateway(api))))!;
        final scroll = ScrollController();
        Widget view(double scale, bool plain) => MaterialApp(
            home: Scaffold(
                body: ChatReadingView(
                    key: ObjectKey(w),
                    workspace: w,
                    scroll: scroll,
                    scale: scale,
                    plain: plain,
                    onMessageMenu: (_) {},
                    actions: (_) => const SizedBox.shrink())));
        ChatFrameProbe.counters.clear();
        ChatFrameProbe.active = true;
        final sw = Stopwatch()..start();
        await tester.pumpWidget(view(1, false));
        final first = sw.elapsedMicroseconds;
        final counts = Map.of(ChatFrameProbe.counters);
        sw.reset();
        await tester.pumpWidget(view(1.5, false));
        final scale = sw.elapsedMicroseconds;
        sw.reset();
        await tester.pumpWidget(view(1.5, true));
        final plain = sw.elapsedMicroseconds;
        expect(w.chat!.state.ready, isTrue);
        expect(tester.takeException(), isNull);
        samples.add({
          'scenario': scenario,
          'repeat': repeat,
          'first_us': first,
          'scale_us': scale,
          'plain_us': plain,
          'counts': counts,
          'messages': w.chat!.state.messages.length,
          'mode': 'flutter_test/debug'
        });
        await tester.pumpWidget(const SizedBox.shrink());
        ChatFrameProbe.active = false;
        w.suspend();
        w.dispose();
        scroll.dispose();
      }
    }
    await tester.binding.setSurfaceSize(null);
    // ignore: avoid_print
    print('M27_BENCHMARK ${jsonEncode(samples)}');
    Engine.reset();
  }, timeout: const Timeout(Duration(minutes: 5)));
}
