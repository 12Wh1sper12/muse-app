import 'dart:async';
import 'dart:convert';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/worldbook_entry_editor.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/util.dart' show fetchMountedEntries;
import 'worldbook_entry_editor_controller_test.dart' show EntryFaultAccess;

class R1Access extends EntryFaultAccess {
  R1Access(super.api);
  final attempts = <WorldbookEntryAttempt>[];
  final receipts = <WorldbookEntryReceipt>[];
  final gates = <Completer<void>>[];
  @override
  WorldbookEntryAttempt prepare(WorldbookEntryDocument base, String intent,
      WorldbookEntryMutation mutation) {
    final attempt = super.prepare(base, intent, mutation);
    attempts.add(attempt);
    return attempt;
  }

  @override
  Future<WorldbookEntryReceipt> commit(WorldbookEntryAttempt attempt) async {
    if (gates.isNotEmpty) await gates.removeAt(0).future;
    final result = await super.commit(attempt);
    receipts.add(result);
    return result;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late ApiClient api;
  late R1Access access;
  final books = <EntryBookController>[];
  final editors = <EntryEditorController>[];
  const scope = WorldbookManagementScope.global();
  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    api = ApiClient.forDatabase(db);
    access = R1Access(api);
  });
  tearDown(() async {
    for (final e in editors) {
      e.dispose();
    }
    for (final b in books) {
      b.dispose();
    }
    editors.clear();
    books.clear();
    await db.close();
  });
  Future<EntryEditorController> open(String raw,
      {int? index = 0, String loadMode = 'auto', Duration? debounce}) async {
    final id = await api.createManagedWorldbook(scope: scope, name: '合成R1');
    await (db.update(db.worldbooks)..where((t) => t.id.equals(id))).write(
        WorldbooksCompanion(entries: Value(raw), loadMode: Value(loadMode)));
    final b = EntryBookController(scope: scope, bookId: id, access: access);
    books.add(b);
    await b.load();
    final e = EntryEditorController(b,
        index: index, debounce: debounce ?? const Duration(days: 1));
    editors.add(e);
    return e;
  }

  Future<void> waitFor(bool Function() condition) async {
    for (var i = 0; i < 100 && !condition(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    expect(condition(), isTrue);
  }

  Future<void> saved(EntryEditorController e, String expected) async {
    await e.flush();
    expect(access.attempts.last.expectedRawEntries, expected,
        reason:
            'Actual B3-2 prepare projection must contain only intended patch');
    final receipt = access.receipts.last;
    expect(receipt.succeeded, true);
    expect(receipt.committed!.rawEntries, expected);
    expect(receipt.latest!.token, receipt.committed!.token);
    expect(e.base.token, receipt.committed!.token);
    final row = await (db.select(db.worldbooks)
          ..where((t) => t.id.equals(e.book.bookId)))
        .getSingle();
    expect(row.entries, expected);
  }

  test('B1-T1 first debounce save adopts committed scan10 in same controller',
      () async {
    final e = await open('[]',
        index: null, debounce: const Duration(milliseconds: 5));
    e.change('comment', 'new');
    e.change('constant', false);
    await waitFor(() => !e.isNew && !e.dirty);
    expect(e.value('scan_depth'), 10);
    expect(e.acknowledged['scan_depth'], 10);
    expect(e.base.value(0, 'scan_depth'), 10);
    expect(access.receipts.single.committed!.value(0, 'scan_depth'), 10);
    final doc = await api.inspectManagedWorldbookEntries(
        scope: scope, bookId: e.book.bookId);
    expect(doc.value(0, 'scan_depth'), 10);
    expect(access.attempts.length, 1);
  });
  for (final newer in [0, 5]) {
    test(
        'B1-T3 held create A scan10 preserves newer B scan$newer and new intent',
        () async {
      final e = await open('[]', index: null);
      final a = Completer<void>(), b = Completer<void>();
      access.gates.addAll([a, b]);
      e.change('comment', 'A');
      e.change('constant', false);
      final flight = e.flush();
      await waitFor(() => access.attempts.length == 1);
      e.change('scan_depth', newer);
      e.change('content', 'newer content');
      a.complete();
      await flight;
      expect(e.isNew, false);
      expect(e.acknowledged['scan_depth'], 10);
      expect(e.base.value(0, 'scan_depth'), 10);
      expect(e.value('scan_depth'), newer);
      expect(e.dirty, true);
      final next = e.flush();
      await waitFor(() => access.attempts.length == 2);
      expect(
          access.attempts[1].base.token, access.receipts[0].committed!.token);
      expect(access.attempts[1].intentId, isNot(access.attempts[0].intentId));
      b.complete();
      await next;
      expect(e.acknowledged['scan_depth'], newer);
      expect(e.dirty, false);
      expect(e.book.document!.value(0, 'scan_depth'), newer);
      expect(e.value('content'), 'newer content');
      expect(access.receipts.every((r) => r.succeeded), true);
    });
  }
  test('B1-T3 field revision detects A-B-A even if snapshot value equal again',
      () async {
    final e = await open('[]', index: null);
    final gate = Completer<void>();
    access.gates.add(gate);
    e.change('comment', 'A');
    e.change('constant', false);
    final flight = e.flush();
    await waitFor(() => access.attempts.isNotEmpty);
    e.change('scan_depth', 5);
    e.change('scan_depth', null);
    gate.complete();
    await flight;
    expect(e.value('scan_depth'), isNull);
    expect(e.acknowledged['scan_depth'], 10);
    expect(e.dirty, true);
    await e.flush();
    expect(e.dirty, false);
    expect(e.base.value(0, 'scan_depth'), isNull);
  });

  const badPrimary =
      r'[{"comment":"A","content":"body","constant":false,"match_mode":"regex","keys":["[","["],"extensions":{"big":900719925474099312345,"escaped":"\u4e00"}}]';
  for (final item in [
    ('B2-T1', badPrimary, 'comment', 'B'),
    ('B2-T2', badPrimary.replaceFirst('false', 'true'), 'content', 'new body'),
    (
      'B2-T4',
      r'[{"comment":"A","constant":false,"selective":false,"keys":["x"],"secondary_keys":["["],"match_mode":"regex"}]',
      'comment',
      'B'
    ),
  ]) {
    test(
        '${item.$1} unrelated edit preserves historical bad tokens and unknown bytes',
        () async {
      final e = await open(item.$2);
      e.change(item.$3, item.$4);
      final old = item.$3 == 'content' ? 'body' : 'A';
      await saved(
          e,
          item.$2.replaceFirst(
              '"${item.$3}":"$old"', '"${item.$3}":"${item.$4}"'));
      expect(e.errors, isEmpty);
      expect(e.rejectedChanges, isEmpty);
    });
  }
  for (final load in ['book', 'entry']) {
    test(
        'B2-T3 $load library_resident source bypasses historical regex activation',
        () async {
      final raw = load == 'entry'
          ? badPrimary.replaceFirst(
              '"constant":false', '"constant":true,"library_resident":true')
          : badPrimary.replaceFirst('false', 'true');
      final e = await open(raw, loadMode: load == 'book' ? 'resident' : 'auto');
      final mounted = await fetchMountedEntries(db, [e.book.bookId]);
      expect(mounted.single['library_resident'], true);
      expect(e.libraryResident, true);
      expect(e.keywordMatching, false);
      expect(e.change('constant', false), true);
      e.change('comment', 'B');
      await saved(
          e,
          raw
              .replaceFirst('"constant":true', '"constant":false')
              .replaceFirst('"comment":"A"', '"comment":"B"'));
      expect(e.keywordMatching, false);
    });
  }
  for (final item in [
    ('B2-T5', 'keys', false, true),
    ('B2-T5-inactive', 'keys', true, true),
    ('B2-T6', 'secondary_keys', false, false),
    ('B2-T6-resident', 'secondary_keys', true, false),
  ]) {
    test(
        '${item.$1} new invalid expression rejected even inactive; independent title saves',
        () async {
      final raw =
          '[{"comment":"A","constant":${item.$3},"selective":${item.$4},"match_mode":"regex","keys":["ok"],"secondary_keys":["old"]}]';
      final e = await open(raw);
      final old = e.tags(item.$2);
      expect(e.change(item.$2, [...old, '[']), false);
      expect(e.tags(item.$2), old);
      expect(e.rejectedChanges[item.$2], isNotNull);
      e.change('comment', 'B');
      await saved(e, raw.replaceFirst('"A"', '"B"'));
      expect(access.attempts.length, 1);
      expect(e.rejectedChanges[item.$2], isNotNull);
    });
  }
  test(
      'B2-T5 occurrence-aware retained bad duplicates allowed, extra duplicate rejected',
      () async {
    final e = await open(badPrimary);
    expect(e.change('keys', ['[', '[', 'valid']), true);
    final expected = badPrimary.replaceFirst('["[","["]', '["[","[","valid"]');
    await saved(e, expected);
    expect(e.change('keys', ['[', '[', 'valid', '[']), false);
    expect(e.tags('keys'), ['[', '[', 'valid']);
    await e.flush();
    expect(access.attempts.length, 1);
  });
  for (final mode in ['', 'regex']) {
    test('B2-T5 parser trims token in $mode and slash form only ordinary mode',
        () async {
      final raw = '[{"comment":"A","match_mode":"$mode","keys":[]}]';
      final e = await open(raw);
      expect(e.change('keys', ['  /[/  ']), false);
      if (mode == '') {
        expect(e.change('keys', ['[', 'prefix*']), true);
        await saved(e, raw.replaceFirst('[]', '["[","prefix*"]'));
      }
    });
  }
  for (final item in [
    ('B2-T7', 'constant', true, false, 'keys'),
    ('B2-T9', 'selective', false, true, 'secondary_keys'),
    ('B2-T11', 'match_mode', '', 'regex', 'keys'),
  ]) {
    test('${item.$1} rejects activation before draft or B3-2 patch changes',
        () async {
      final raw = jsonEncode([
        {
          'comment': 'A',
          'constant': false,
          'selective': false,
          'match_mode': 'regex',
          'keys': ['ok'],
          'secondary_keys': ['ok'],
          item.$2: item.$3,
          item.$5: ['[']
        }
      ]);
      final e = await open(raw);
      expect(e.change(item.$2, item.$4), false);
      expect(e.value(item.$2), item.$3);
      expect(e.draftRevision, 0);
      e.change('comment', 'B');
      await saved(e, raw.replaceFirst('"A"', '"B"'));
    });
  }
  for (final item in [
    ('B2-T8', 'constant', false, true, 'keys'),
    ('B2-T10', 'selective', true, false, 'secondary_keys'),
    ('B2-T11-deactivate', 'match_mode', 'regex', '', 'keys'),
  ]) {
    test('${item.$1} allows deactivation and preserves historical tokens',
        () async {
      final map = <String, Object?>{
        'comment': 'A',
        'constant': false,
        'selective': true,
        'match_mode': 'regex',
        'keys': ['ok'],
        'secondary_keys': ['ok'],
        item.$2: item.$3,
        item.$5: ['[']
      };
      final raw = jsonEncode([map]);
      final e = await open(raw);
      expect(e.change(item.$2, item.$4), true);
      await saved(
          e,
          jsonEncode([
            {...map, item.$2: item.$4}
          ]));
      if (item.$2 == 'constant') expect(e.keywordMatching, false);
    });
  }
  test('B2-T7 selective primary and secondary activation both checked',
      () async {
    const raw =
        '[{"comment":"A","constant":true,"selective":true,"match_mode":"regex","keys":["ok"],"secondary_keys":["["]}]';
    final e = await open(raw);
    expect(e.change('constant', false), false);
    expect(e.value('constant'), true);
    await e.flush();
    expect(access.attempts, isEmpty);
  });
  test(
      'B2-T9 constant may enable selective but later activation checks secondary',
      () async {
    const raw =
        '[{"comment":"A","constant":true,"selective":false,"match_mode":"regex","secondary_keys":["["]}]';
    final e = await open(raw);
    expect(e.change('selective', true), true);
    await saved(e, raw.replaceFirst('"selective":false', '"selective":true'));
    expect(e.change('constant', false), false);
    expect(e.value('constant'), true);
  });
  test(
      'B2-T11 mode switch ignores inactive secondary but later selective rejects it',
      () async {
    const raw =
        '[{"comment":"A","constant":false,"selective":false,"match_mode":"","keys":["ok"],"secondary_keys":["["]}]';
    final e = await open(raw);
    expect(e.change('match_mode', 'regex'), true);
    await saved(e, raw.replaceFirst('"match_mode":""', '"match_mode":"regex"'));
    expect(e.change('selective', true), false);
  });
  test(
      'B2-T11 ordinary mode still checks active slash regex, inactive mode accepts historical bad',
      () async {
    final e = await open(
        '[{"comment":"A","constant":false,"match_mode":"regex","keys":[" /[/ "]}]');
    expect(e.change('match_mode', ''), false);
    e.change('constant', true);
    await e.flush();
    expect(e.change('match_mode', ''), true);
    await e.flush();
    expect(e.change('constant', false), false);
  });
  for (final aliases in [true, false]) {
    test(
        'B2-T12 legacy String aliases=$aliases readonly exact raw preserved and activation rejected',
        () async {
      final primary = aliases ? 'key' : 'keys',
          secondary = aliases ? 'keysecondary' : 'secondary_keys';
      final raw =
          '[{"title":"A","constant":true,"selective":true,"match_mode":"regex","$primary":"ok, [","$secondary":"ok, [","opaque":-0.00e+12}]';
      final e = await open(raw);
      expect(e.change('keys', ['ok']), false);
      expect(e.change('secondary_keys', ['ok']), false);
      expect(e.change('constant', false), false);
      e.change('comment', 'B');
      await saved(e, raw.replaceFirst('"A"', '"B"'));
      expect(e.value('keys'), 'ok, [');
      expect(e.value('secondary_keys'), 'ok, [');
    });
  }
  test(
      'B2-T13 invalid numeric input outside draft does not block valid title patch',
      () async {
    final e = await open(badPrimary);
    e.invalid('order', 'invalid input');
    e.change('comment', 'B');
    await saved(e, badPrimary.replaceFirst('"A"', '"B"'));
    expect(e.errors['order'], 'invalid input');
    expect(e.dirty, false);
    expect(await e.leave(), false);
  });
  test('B2-T14 unrelated undo redo preserve bad historical bytes and receipts',
      () async {
    final e = await open(badPrimary);
    e.change('comment', 'B');
    await saved(e, badPrimary.replaceFirst('"A"', '"B"'));
    e.undo();
    await saved(e, badPrimary);
    e.redo();
    await saved(e, badPrimary.replaceFirst('"A"', '"B"'));
    expect(access.attempts.map((a) => a.intentId).toSet().length, 3);
  });
  test(
      'B2-T14 undo cannot reactivate bad regex; redo cannot restore rejected token',
      () async {
    final e = await open(badPrimary);
    e.change('constant', true);
    await e.flush();
    final revision = e.draftRevision;
    e.undo();
    expect(e.value('constant'), true);
    expect(e.draftRevision, revision);
    expect(e.rejectedChanges['history'], isNotNull);
    expect(e.change('keys', ['[', '[', '[']), false);
    e.redo();
    await e.flush();
    expect(access.attempts.length, 1);
    expect(e.base.value(0, 'keys'), ['[', '[']);
  });
  test(
      'B2-T14 redo restores valid new token with historical bad occurrences retained',
      () async {
    final e = await open(badPrimary);
    e.change('keys', ['[', '[', 'valid']);
    final expected = badPrimary.replaceFirst('["[","["]', '["[","[","valid"]');
    await saved(e, expected);
    e.undo();
    await saved(e, badPrimary);
    e.redo();
    await saved(e, expected);
    expect(e.change('keys', ['[', '[', 'valid', '[']), false);
    e.undo();
    await saved(e, badPrimary);
    e.redo();
    await saved(e, expected);
    expect(e.tags('keys'), ['[', '[', 'valid']);
  });
  test('B2-T14 undo cannot recreate deleted bad historical occurrence',
      () async {
    final e = await open(badPrimary);
    e.change('keys', ['[']);
    await e.flush();
    final revision = e.draftRevision;
    e.undo();
    expect(e.tags('keys'), ['[']);
    expect(e.draftRevision, revision);
    expect(e.rejectedChanges['history'], isNotNull);
    await e.flush();
    expect(access.attempts.length, 1);
  });
  test(
      'B3 controller freeze rejects every late mutation and cancel preserves state',
      () async {
    final e = await open('[{"comment":"A","constant":false,"keys":[]}]');
    e.change('comment', 'B');
    e.beginLeave();
    expect(await e.leave(), true);
    final revision = e.draftRevision, input = e.inputRevision;
    final draft = Map.of(e.draft);
    for (final key in entryFields) {
      expect(e.change(key, e.value(key)), false);
    }
    e.rememberTag('keys', 'late', true);
    e.setComposing('comment', true);
    e.invalid('order', 'late');
    e.undo();
    e.redo();
    expect(e.draft, draft);
    expect(e.draftRevision, revision);
    expect(e.inputRevision, input);
    expect(e.debouncePending, false);
    expect(e.pendingTags, isEmpty);
    expect(e.errors, isEmpty);
    expect(await e.beginDelete(), false);
    e.cancelLeave();
    expect(e.change('comment', 'C'), true);
    await e.flush();
    expect(e.base.value(0, 'comment'), 'C');
  });
}
