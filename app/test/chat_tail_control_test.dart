import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/ui/chat/chat_tail_follow.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ChatTailFollow control;
  late List<void Function()> frames;
  late ChatTailGeometry geometry;
  var moves = 0, far = 0;
  void frame() {
    final batch = List.of(frames);
    frames.clear();
    for (final run in batch) {
      run();
    }
  }

  setUp(() {
    moves = far = 0;
    frames = [];
    geometry = (visible: false, aligned: false, distance: null, viewport: 400);
    control = ChatTailFollow(
        schedule: frames.add,
        read: () => geometry,
        jumpEstimated: () => far++,
        alignMeasured: (_) => moves++);
  });
  test(
      'unknown EOF never reports success or automatically chases estimated max',
      () {
    control.request(explicit: true);
    frame();
    expect(far, 1);
    expect(moves, 0);
    expect(control.aligned, false);
    expect(control.intent, false);
    expect(control.failed, true);
    expect(control.reason, 'eof-unmounted');
    control.observe();
    frame();
    expect(far, 1);
    expect(moves, 0);
  });
  test('an initially measured EOF arms normal following without a jump', () {
    geometry = (visible: true, aligned: true, distance: 0, viewport: 400);
    control.observe();
    frame();
    expect(control.intent, true);
    expect(control.aligned, true);
    expect(far, 0);
  });
  test('late geometry after a user cancellation cannot prime intent again', () {
    control.observe();
    control.cancel('pointer');
    geometry = (visible: true, aligned: true, distance: 0, viewport: 400);
    frame();
    control.observe();
    frame();
    expect(control.aligned, true);
    expect(control.intent, false);
  });
  test(
      'viewport-only maintenance preserves a verified end without reviving user intent',
      () {
    geometry = (visible: true, aligned: true, distance: 0, viewport: 400);
    control.observe();
    frame();
    control.cancel('pointer');
    control.observe();
    frame();
    control.relayout(preserveConfirmedEnd: true);
    geometry = (visible: false, aligned: false, distance: 260, viewport: 140);
    frame();
    expect(moves, 1);
    geometry = (visible: true, aligned: true, distance: 0, viewport: 140);
    frame();
    expect(control.intent, false);
    geometry = (visible: false, aligned: false, distance: 30, viewport: 140);
    control.observe();
    frame();
    expect(moves, 1);
  });
  test('a newer user interruption defeats queued viewport maintenance', () {
    geometry = (visible: true, aligned: true, distance: 0, viewport: 400);
    control.observe();
    frame();
    control.relayout(preserveConfirmedEnd: true);
    control.cancel('pointer');
    geometry = (visible: false, aligned: false, distance: 260, viewport: 140);
    frame();
    expect(moves, 0);
    expect(control.intent, false);
  });
  test('measured close layout correction verifies a real EOF', () {
    geometry = (visible: true, aligned: false, distance: 32, viewport: 400);
    control.request();
    frame();
    expect(moves, 1);
    geometry = (visible: true, aligned: true, distance: 0, viewport: 400);
    frame();
    expect(control.aligned, true);
    expect(control.operation, 'aligned');
    expect(control.intent, true);
  });
  test(
      'visible flag alone is not alignment, and unknown marker cannot pass at extent zero',
      () {
    geometry = (visible: true, aligned: false, distance: 0, viewport: 400);
    control.request();
    frame();
    expect(control.aligned, false);
    expect(control.failed, true);
  });
  test('far range change fails without a second expensive jump', () {
    geometry =
        (visible: false, aligned: false, distance: 6307.2, viewport: 400);
    control.request(explicit: true);
    frame();
    expect(far, 1);
    expect(moves, 0);
    expect(control.reason, 'far-layout-change');
  });
  test('stable geometry after tokens does not add scrolling operations', () {
    geometry = (visible: true, aligned: true, distance: 0, viewport: 400);
    control.request(explicit: true);
    frame();
    for (var i = 0; i < 100; i++) {
      control.observe();
      frame();
    }
    expect(far, 0);
    expect(moves, 0);
    expect(control.aligned, true);
  });
  test(
      'one pending task per epoch and continuous growth exhausts a finite budget',
      () {
    geometry = (visible: false, aligned: false, distance: 25, viewport: 400);
    control.request();
    for (var i = 0; i < 100; i++) {
      control.observe();
    }
    expect(frames.length, 1);
    for (var i = 0; i < 40; i++) {
      frame();
    }
    expect(moves, 16);
    expect(control.failed, true);
    expect(control.pending, false);
    expect(frames, isEmpty);
  });
  for (final reason in [
    'pointer',
    'pointer-cancel',
    'pointer-signal',
    'user-scroll',
    'workspace',
    'line-or-version',
    'lifecycle',
    'back'
  ]) {
    test('$reason defeats a late post-frame callback and never restores intent',
        () {
      geometry = (visible: true, aligned: false, distance: 32, viewport: 400);
      control.request();
      control.cancel(reason);
      frame();
      control.observe();
      frame();
      expect(control.intent, false);
      expect(moves, 0);
      expect(control.operation, 'cancelled');
    });
  }
  test('new request wins, old task cannot clear the new pending ticket', () {
    control.request();
    control.request();
    geometry = (visible: true, aligned: true, distance: 0, viewport: 400);
    frame();
    expect(control.aligned, true);
    expect(control.pending, false);
    expect(control.intent, true);
  });
  test('render epoch invalidates old work without reissuing a far jump', () {
    control.request(explicit: true);
    control.relayout();
    geometry = (visible: true, aligned: true, distance: 0, viewport: 400);
    frame();
    expect(control.aligned, true);
    expect(far, 1);
  });
  test('dispose leaves no scrolling callback or retained pending work', () {
    control.request();
    control.dispose();
    frame();
    expect(moves, 0);
    expect(control.pending, false);
  });
}
