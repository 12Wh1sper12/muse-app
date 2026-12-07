import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/ui/chat/chat_tail_follow.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ChatTailFollow c;
  late List<void Function()> queue;
  late ChatTailGeometry geometry;
  double? end;
  int jumps = 0;
  bool settling = false;
  void frame() {
    final work = List.of(queue);
    queue.clear();
    for (final f in work) {
      f();
    }
  }

  setUp(() {
    queue = [];
    jumps = 0;
    end = 100;
    settling = false;
    geometry = (visible: false, aligned: false, distance: null, viewport: 400);
    c = ChatTailFollow(
        schedule: queue.add,
        read: () => geometry,
        jumpEstimated: () => jumps++,
        alignMeasured: (_) {},
        estimatedEnd: () => end,
        settlingBounds: () => settling);
  });
  test(
      'temporary missing EOF gets one layout observation then real verification',
      () {
    c.request(explicit: true);
    frame();
    expect(c.failed, isFalse);
    expect(c.pending, isTrue);
    geometry = (visible: true, aligned: true, distance: 0, viewport: 400);
    frame();
    expect(c.aligned, isTrue);
    expect(c.intent, isTrue);
    expect(jumps, 1);
    expect(queue, isEmpty);
  });
  test('unreachable marker without estimate progress terminates with fallback',
      () {
    c.request(explicit: true);
    frame();
    frame();
    expect(c.failed, isTrue);
    expect(c.aligned, isFalse);
    expect(c.intent, isFalse);
    expect(jumps, 1);
    expect(c.pending, isFalse);
    expect(queue, isEmpty);
  });
  test('layout progress allows bounded recovery but is not EOF proof', () {
    c.request(explicit: true);
    end = 180;
    frame();
    expect(jumps, 2);
    expect(c.aligned, isFalse);
    geometry = (visible: true, aligned: true, distance: 0, viewport: 400);
    frame();
    expect(c.aligned, isTrue);
    expect(c.estimatedCorrections, 1);
    expect(c.intent, isTrue);
  });
  test('shrinking layout estimate waits for real bounds without another jump',
      () {
    c.request(explicit: true);
    end = 180;
    frame();
    end = 140;
    settling = true;
    geometry = (visible: false, aligned: false, distance: -800, viewport: 400);
    frame();
    expect(c.failed, isFalse);
    expect(jumps, 2);
    settling = false;
    geometry = (visible: true, aligned: true, distance: 0, viewport: 400);
    c.observe();
    frame();
    expect(c.intent, isTrue);
  });
  test('continuous estimate progress cannot exceed four recovery jumps', () {
    c.request(explicit: true);
    for (var i = 0; i < 12; i++) {
      end = end! + 80;
      frame();
    }
    expect(c.failed, isTrue);
    expect(c.aligned, isFalse);
    expect(c.intent, isFalse);
    expect(jumps, 5);
    expect(c.estimatedCorrections, 4);
    expect(c.pending, isFalse);
    expect(queue, isEmpty);
  });
  test('old queued verification cannot move after a new user interruption', () {
    c.request(explicit: true);
    c.cancel('pointer');
    end = 180;
    frame();
    c.observe();
    frame();
    expect(jumps, 1);
    expect(c.intent, isFalse);
    expect(c.pending, isFalse);
  });
  test('a stuck bounds activity has a finite observation budget', () {
    c.request(explicit: true);
    settling = true;
    for (var i = 0; i < 28; i++) {
      c.observe();
      frame();
    }
    expect(c.failed, isTrue);
    expect(c.intent, isFalse);
    expect(jumps, 1);
    expect(c.pending, isFalse);
    expect(queue, isEmpty);
  });
  test('multiple requests invalidate old tickets and reset a finite budget',
      () {
    c.request(explicit: true);
    end = 180;
    c.request(explicit: true);
    end = 220;
    frame();
    expect(jumps, 3);
    expect(c.estimatedCorrections, 1);
    geometry = (visible: true, aligned: true, distance: 0, viewport: 400);
    frame();
    expect(c.aligned, isTrue);
  });
  test(
      'scope or reading layout invalidation removes estimated recovery permission',
      () {
    c.request(explicit: true);
    c.relayout();
    end = 220;
    frame();
    expect(jumps, 1);
    expect(c.failed, isTrue);
    c.dispose();
    frame();
    expect(c.pending, isFalse);
  });
}
