import 'package:flutter_test/flutter_test.dart';
import 'anchor_identity.dart';
import 'tail_follow.dart';

void main() {
  late List<void Function()> frames;
  late TailFollower f;
  var visible = false, moves = 0;
  void frame() {
    final next = List.of(frames);
    frames.clear();
    for (final run in next) {
      run();
    }
  }

  setUp(() {
    frames = [];
    visible = false;
    moves = 0;
    f = TailFollower(
        schedule: frames.add, aligned: () => visible, correct: () => moves++);
  });
  test('false follow and missing EOF cannot report success; bounded failure',
      () async {
    final receipt = f.request();
    for (var i = 0; i < 20; i++) {
      frame();
    }
    expect((await receipt)['operation'], 'failed');
    expect(f.intent, false);
    expect(moves, 8);
    expect(frames, isEmpty);
  });
  test(
      'only laid out EOF verifies, layout changes restart checks without a timer',
      () async {
    final receipt = f.request();
    frame();
    visible = true;
    frame();
    expect((await receipt)['operation'], 'aligned');
    visible = false;
    f.notice('actions');
    frame();
    visible = true;
    frame();
    expect(f.operation, TailOperation.aligned);
    expect(moves, 2);
  });
  for (final source in [
    'pointer',
    'pointer-cancel',
    'back',
    'lifecycle',
    'workspace',
    'version'
  ]) {
    test('$source defeats queued layout and token notifications', () async {
      final receipt = f.request();
      f.cancel(source);
      frame();
      f.notice('token');
      frame();
      expect(moves, 0);
      expect(f.intent, false);
      expect((await receipt)['reason'], source);
    });
  }
  test('new click wins over late callback and old receipt', () async {
    final old = f.request();
    final newer = f.request();
    visible = true;
    frame();
    expect((await old)['operation'], 'cancelled');
    expect((await newer)['operation'], 'aligned');
    expect(f.intent, true);
    expect(moves, 0);
  });
  test('render change invalidates old callback, retains explicit intent only',
      () async {
    final old = f.request();
    f.renderChanged('keyboard');
    visible = true;
    frame();
    expect((await old)['operation'], 'cancelled');
    expect(f.operation, TailOperation.aligned);
    final e = f.epoch;
    f.renderChanged('version', preserveIntent: false);
    frame();
    expect(f.epoch, greaterThan(e));
    expect(f.intent, false);
  });
  test('continuous layout growth has a total correction budget and bounded log',
      () async {
    f.request();
    for (var i = 0; i < 200; i++) {
      f.notice('growth');
      frame();
    }
    expect(moves, 96);
    expect(f.operation, TailOperation.failed);
    expect(f.events.length, lessThanOrEqualTo(128));
  });
  test('dispose detaches pending work and leaves no late motion', () async {
    final receipt = f.request();
    f.dispose();
    frame();
    f.notice('late');
    frame();
    expect((await receipt)['reason'], 'dispose');
    expect(moves, 0);
    expect(frames, isEmpty);
  });
  const a = (workspace: 1, sessionId: 's', storyLineId: 'A');
  test(
      'temporary, persisted, selected version and scoped identities never alias',
      () {
    final r = AnchorRegistry();
    final temp = r.temporary(streaming: true);
    final old =
        r.anchor(a, AnchorKind.temporary, temp, temp, AnchorRow.body, 2);
    r.rows[old] = 23;
    expect(r.resolve(old), 23);
    r.endStream();
    r.invalidate();
    final saved =
        r.anchor(a, AnchorKind.saved, 'group', 'id1', AnchorRow.body, 2);
    r.rows[saved] = 23;
    expect(r.resolve(old), isNull);
    expect(
        r.resolve(
            r.anchor(a, AnchorKind.saved, 'group', 'id2', AnchorRow.body, 2)),
        isNull);
    expect(
        r.resolve(r.anchor((workspace: 1, sessionId: 's', storyLineId: 'B'),
            AnchorKind.saved, 'group', 'id1', AnchorRow.body, 2)),
        isNull);
    expect(
        r.resolve(r.anchor((workspace: 2, sessionId: 's', storyLineId: 'A'),
            AnchorKind.saved, 'group', 'id1', AnchorRow.body, 2)),
        isNull);
    r.invalidate();
    expect(r.resolve(saved), isNull);
    expect(() => r.temporary(streaming: false), throwsStateError);
    expect(
        r.resolve(r.anchor(
            a, AnchorKind.saved, 'missing', 'missing', AnchorRow.body, 23)),
        isNull);
  });
}
