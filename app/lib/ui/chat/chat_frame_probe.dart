import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

/// Profile instrumentation via VM service; never adds controls to the Chat UI.
class ChatFrameProbe {
  static bool _installed = false;
  static bool active = false;
  static String label = '';
  static final frames = <FrameTiming>[];
  static final counters = <String, int>{};
  static final clock = Stopwatch();
  static const boundaries =
      bool.fromEnvironment('CHAT_BLOCK_BOUNDARIES', defaultValue: true);
  static void count(String key) {
    if (active) counters[key] = (counters[key] ?? 0) + 1;
  }

  static void install() {
    if (_installed || kReleaseMode) return;
    _installed = true;
    SchedulerBinding.instance.addTimingsCallback((batch) {
      if (active) frames.addAll(batch);
    });
    developer.registerExtension('ext.muse.chat.profileStart',
        (_, params) async {
      frames.clear();
      counters.clear();
      label = params['label'] ?? 'chat';
      active = true;
      clock
        ..reset()
        ..start();
      return developer.ServiceExtensionResponse.result(
          jsonEncode({'started': label}));
    });
    developer.registerExtension('ext.muse.chat.profileStop', (_, params) async {
      active = false;
      clock.stop();
      final hz = double.tryParse(params['hz'] ?? '') ?? 60;
      final budget = 1000000 / hz;
      final costs = frames
          .map((f) => math.max(
              f.buildDuration.inMicroseconds, f.rasterDuration.inMicroseconds))
          .toList()
        ..sort();
      double p(double q) =>
          costs.isEmpty ? 0 : costs[((costs.length - 1) * q).round()] / 1000;
      double maximum(int Function(FrameTiming) f) =>
          frames.isEmpty ? 0 : frames.map(f).reduce(math.max) / 1000;
      final result = {
        'label': label,
        'mode': kProfileMode ? 'profile' : 'debug',
        'boundaries': boundaries,
        'duration_ms': clock.elapsedMilliseconds,
        'frames': frames.length,
        'budget_ms': budget / 1000,
        'p50_ms': p(.5),
        'p95_ms': p(.95),
        'max_ms': p(1),
        'max_build_ms': maximum((f) => f.buildDuration.inMicroseconds),
        'max_raster_ms': maximum((f) => f.rasterDuration.inMicroseconds),
        'over_budget': costs.where((c) => c > budget).length,
        'missed_vsync_estimate': costs.fold<int>(
            0, (n, c) => n + math.max(0, (c / budget).ceil() - 1)),
        'build_counts': Map.of(counters),
      };
      // ignore: avoid_print
      print('CHAT_M1_PERF ${jsonEncode(result)}');
      return developer.ServiceExtensionResponse.result(jsonEncode(result));
    });
  }
}
