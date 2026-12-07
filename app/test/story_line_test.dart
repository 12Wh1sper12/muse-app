import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/core/chat/story_line.dart';

void main() {
  group('StoryLine', () {
    test('toJson/fromJson round-trip', () {
      const line = StoryLine(
        id: 'main',
        name: '主线',
        createdAt: '2026-01-01T00:00:00',
        actorStateSnapshot: '{"actors":{}}',
        directorSnapshot: '{"enabled":false}',
      );
      final json = line.toJson();
      final restored = StoryLine.fromJson(json);
      expect(restored.id, 'main');
      expect(restored.name, '主线');
      expect(restored.actorStateSnapshot, '{"actors":{}}');
    });
  });

  group('defaultStoryLines', () {
    test('returns main line', () {
      final lines = defaultStoryLines();
      expect(lines.length, 1);
      expect(lines.first.id, 'main');
    });
  });

  group('createStoryLine', () {
    test('adds new line', () {
      final lines = defaultStoryLines();
      final updated = createStoryLine(lines, '分支A');
      expect(updated.length, 2);
      expect(updated.last.name, '分支A');
      expect(updated.last.id, startsWith('sl_'));
    });
  });

  group('deleteStoryLine', () {
    test('cannot delete main', () {
      final lines = defaultStoryLines();
      expect(deleteStoryLine(lines, 'main'), isNull);
    });

    test('cannot delete last line', () {
      final lines = defaultStoryLines();
      expect(deleteStoryLine(lines, 'nonexistent'), isNull);
    });

    test('deletes non-main line', () {
      var lines = createStoryLine(defaultStoryLines(), '分支A');
      lines = deleteStoryLine(lines, lines.last.id)!;
      expect(lines.length, 1);
      expect(lines.first.id, 'main');
    });
  });

  group('renameStoryLine', () {
    test('renames existing line', () {
      final lines = defaultStoryLines();
      final updated = renameStoryLine(lines, 'main', '新主线');
      expect(updated.first.name, '新主线');
    });
  });

  group('findStoryLine', () {
    test('finds by id', () {
      final lines = defaultStoryLines();
      expect(findStoryLine(lines, 'main')?.name, '主线');
      expect(findStoryLine(lines, 'nonexistent'), isNull);
    });
  });

  group('encode/decode', () {
    test('round-trip preserves lines', () {
      final lines = createStoryLine(defaultStoryLines(), '分支A');
      final encoded = encodeStoryLines(lines);
      final decoded = decodeStoryLines(encoded);
      expect(decoded.length, 2);
      expect(decoded[0].id, 'main');
      expect(decoded[1].name, '分支A');
    });

    test('decode returns default on null', () {
      final lines = decodeStoryLines(null);
      expect(lines.length, 1);
      expect(lines.first.id, 'main');
    });
  });

  group('StoryLineState', () {
    test('default state has main as current', () {
      final state = defaultStoryLineState();
      expect(state.currentId, 'main');
      expect(state.lines.length, 1);
      expect(state.current.id, 'main');
    });

    test('current falls back to main when currentId missing', () {
      final state = StoryLineState(
        currentId: 'nonexistent',
        lines: defaultStoryLines(),
      );
      expect(state.current.id, 'main');
    });

    test('toJson/fromJson round-trip', () {
      final state = addStoryLine(defaultStoryLineState(), '分支A');
      final json = state.toJson();
      final restored = StoryLineState.fromJson(json);
      expect(restored.currentId, 'main');
      expect(restored.lines.length, 2);
      expect(restored.lines[1].name, '分支A');
    });
  });

  group('switchStoryLine', () {
    test('switches to existing line', () {
      final state = addStoryLine(defaultStoryLineState(), '分支A');
      final newId = state.lines.last.id;
      final switched = switchStoryLine(state, newId);
      expect(switched.currentId, newId);
      expect(switched.lines.length, 2);
    });

    test('returns unchanged for nonexistent line', () {
      final state = defaultStoryLineState();
      final switched = switchStoryLine(state, 'nonexistent');
      expect(identical(switched, state), true);
    });

    test('no-op when switching to current', () {
      final state = addStoryLine(defaultStoryLineState(), '分支A');
      final switched = switchStoryLine(state, 'main');
      expect(switched.currentId, 'main');
    });
  });

  group('addStoryLine', () {
    test('adds without switching current', () {
      final state = defaultStoryLineState();
      final updated = addStoryLine(state, '分支A');
      expect(updated.currentId, 'main');
      expect(updated.lines.length, 2);
    });
  });

  group('removeStoryLine', () {
    test('deletes non-main line', () {
      final state = addStoryLine(defaultStoryLineState(), '分支A');
      final branchId = state.lines.last.id;
      final updated = removeStoryLine(state, branchId);
      expect(updated.lines.length, 1);
      expect(updated.currentId, 'main');
    });

    test('switches to main when deleting current', () {
      var state = addStoryLine(defaultStoryLineState(), '分支A');
      final branchId = state.lines.last.id;
      state = switchStoryLine(state, branchId);
      final updated = removeStoryLine(state, branchId);
      expect(updated.currentId, 'main');
      expect(updated.lines.length, 1);
    });

    test('no-op when deleting main', () {
      final state = defaultStoryLineState();
      final updated = removeStoryLine(state, 'main');
      expect(identical(updated, state), true);
    });
  });

  group('saveStoryLineSnapshot', () {
    test('saves actor state and director to line', () {
      var state = addStoryLine(defaultStoryLineState(), '分支A');
      final branchId = state.lines.last.id;
      state = saveStoryLineSnapshot(
        state,
        branchId,
        actorStateJson: '{"actors":{"hero":{"hp":80}}}',
        directorJson: '{"enabled":true}',
      );
      final line = findStoryLine(state.lines, branchId)!;
      expect(line.actorStateSnapshot, '{"actors":{"hero":{"hp":80}}}');
      expect(line.directorSnapshot, '{"enabled":true}');
    });

    test('preserves existing snapshot when null passed', () {
      var state = addStoryLine(defaultStoryLineState(), '分支A');
      final branchId = state.lines.last.id;
      state = saveStoryLineSnapshot(state, branchId,
          actorStateJson: '{"old":true}');
      state = saveStoryLineSnapshot(state, branchId,
          directorJson: '{"dir":true}');
      final line = findStoryLine(state.lines, branchId)!;
      expect(line.actorStateSnapshot, '{"old":true}'); // 保留旧值
      expect(line.directorSnapshot, '{"dir":true}');
    });
  });

  group('getStoryLineSnapshot', () {
    test('returns saved snapshot', () {
      var state = addStoryLine(defaultStoryLineState(), '分支A');
      final branchId = state.lines.last.id;
      state = saveStoryLineSnapshot(state, branchId,
          actorStateJson: '{"a":1}', directorJson: '{"b":2}');
      final snap = getStoryLineSnapshot(state, branchId);
      expect(snap.actorStateJson, '{"a":1}');
      expect(snap.directorJson, '{"b":2}');
    });

    test('returns nulls for line without snapshot', () {
      final state = addStoryLine(defaultStoryLineState(), '分支A');
      final snap = getStoryLineSnapshot(state, state.lines.last.id);
      expect(snap.actorStateJson, isNull);
      expect(snap.directorJson, isNull);
    });

    test('returns nulls for nonexistent line', () {
      final state = defaultStoryLineState();
      final snap = getStoryLineSnapshot(state, 'nonexistent');
      expect(snap.actorStateJson, isNull);
      expect(snap.directorJson, isNull);
    });
  });

  group('encode/decodeStoryLineState', () {
    test('round-trip preserves currentId and lines', () {
      var state = addStoryLine(defaultStoryLineState(), '分支A');
      final branchId = state.lines.last.id;
      state = switchStoryLine(state, branchId);
      final encoded = encodeStoryLineState(state);
      final decoded = decodeStoryLineState(encoded);
      expect(decoded.currentId, branchId);
      expect(decoded.lines.length, 2);
    });

    test('decode null returns default', () {
      final state = decodeStoryLineState(null);
      expect(state.currentId, 'main');
      expect(state.lines.length, 1);
    });

    test('decode empty string returns default', () {
      final state = decodeStoryLineState('');
      expect(state.currentId, 'main');
    });

    test('decode old format (pure array) migrates to current=main', () {
      // 旧格式：纯数组 [{id, name, ...}]
      const oldFormat = '[{"id":"main","name":"主线","created_at":"2026-01-01"},'
          '{"id":"sl_x","name":"分支X","created_at":"2026-01-02"}]';
      final state = decodeStoryLineState(oldFormat);
      expect(state.currentId, 'main');
      expect(state.lines.length, 2);
      expect(state.lines[1].name, '分支X');
    });

    test('decode invalid JSON returns default', () {
      final state = decodeStoryLineState('not json');
      expect(state.currentId, 'main');
      expect(state.lines.length, 1);
    });

    test('附录-3：空 lines 脏数据 current 不越界（合成 main 兜底）', () {
      // {"lines":[]} 是合法 JSON，会越过 fromJson 直达 current，
      // 修复前 lines.first 抛 StateError
      final state = StoryLineState.fromJson({'lines': [], 'current_id': 'x'});
      expect(state.lines, isEmpty);
      final current = state.current; // 不应抛
      expect(current.id, 'main');
      expect(current.name, '主线');
    });

    test('decodeStoryLines supports new object format too', () {
      final state = addStoryLine(defaultStoryLineState(), '分支A');
      final encoded = encodeStoryLineState(state);
      final lines = decodeStoryLines(encoded);
      expect(lines.length, 2);
      expect(lines[1].name, '分支A');
    });
  });
}