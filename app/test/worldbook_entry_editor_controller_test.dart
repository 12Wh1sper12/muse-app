import 'dart:async';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/worldbook_entry_editor.dart';
import 'package:muse_app/application/worldbook_entry_list.dart';
import 'package:muse_app/core/db/app_database.dart';

class EntryFaultAccess extends EntryEditingAccess {
  EntryFaultAccess(super.api);
  Completer<void>? hold;
  Future<WorldbookEntryDocument> Function()? nextRead;
  bool loseReply = false,
      refreshFailed = false,
      uncertainBeforeWrite = false,
      failRead = false,
      reject = false;
  int commits = 0, reconciles = 0, reads = 0;
  Future<void> Function()? afterCommit;
  @override
  Future<WorldbookEntryDocument> inspect(
      WorldbookManagementScope scope, String id) async {
    reads++;
    if (nextRead != null) {
      final action = nextRead!;
      nextRead = null;
      return action();
    }
    if (failRead) throw StateError('synthetic read failure');
    return super.inspect(scope, id);
  }

  @override
  Future<WorldbookEntryReceipt> commit(WorldbookEntryAttempt attempt) async {
    commits++;
    await hold?.future;
    if (uncertainBeforeWrite) {
      return const WorldbookEntryReceipt(WorldbookEntryStatus.uncertain);
    }
    if (reject) {
      return const WorldbookEntryReceipt(WorldbookEntryStatus.databaseFailure);
    }
    final result = await super.commit(attempt);
    if (afterCommit != null) {
      await afterCommit!();
      afterCommit = null;
      return WorldbookEntryReceipt(result.status,
          committed: result.committed,
          latest: await super.inspect(attempt.base.scope, attempt.base.bookId));
    }
    if (loseReply) {
      return const WorldbookEntryReceipt(WorldbookEntryStatus.uncertain);
    }
    if (refreshFailed) {
      return WorldbookEntryReceipt(result.status,
          committed: result.committed, refreshFailed: true);
    }
    return result;
  }

  @override
  Future<WorldbookEntryReconciliation> reconcile(
      WorldbookEntryAttempt attempt) {
    reconciles++;
    return super.reconcile(attempt);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late ApiClient api;
  late EntryFaultAccess access;
  final books = <EntryBookController>[], editors = <EntryEditorController>[];
  const global = WorldbookManagementScope.global();
  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    api = ApiClient.forDatabase(db);
    access = EntryFaultAccess(api);
  });
  tearDown(() async {
    for (final e in editors) {
      e.dispose();
    }
    editors.clear();
    for (final b in books) {
      b.dispose();
    }
    books.clear();
    await db.close();
  });
  Future<EntryBookController> open(String raw,
      {WorldbookManagementScope scope = global}) async {
    final id = await api.createManagedWorldbook(scope: scope, name: '合成世界书');
    await (db.update(db.worldbooks)..where((t) => t.id.equals(id)))
        .write(WorldbooksCompanion(entries: Value(raw)));
    final b = EntryBookController(scope: scope, bookId: id, access: access);
    books.add(b);
    await b.load();
    return b;
  }

  EntryEditorController edit(EntryBookController b, [int? index]) {
    final e = EntryEditorController(b,
        index: index, debounce: const Duration(days: 1));
    editors.add(e);
    return e;
  }

  Future<void> waitBusy(EntryBookController b) async {
    for (var i = 0; i < 30 && !b.busy; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(b.busy, isTrue);
  }

  test(
      'new draft requires nonempty title AND manually selected trigger; default enabled',
      () async {
    final b = await open('[]');
    final e = edit(b);
    expect(e.value('constant'), isNull);
    expect(e.enabled, isTrue);
    e.change('content', 'not enough');
    await e.flush();
    expect(access.commits, 0);
    e.change('constant', true);
    e.change('comment', '  ');
    await e.flush();
    expect(access.commits, 0);
    e.change('comment', '港口');
    await e.flush();
    expect(access.commits, 1);
    expect(b.document!.entryCount, 1);
    expect(b.document!.value(0, 'enabled'), true);
    expect(b.document!.value(0, 'constant'), true);
  });
  for (final mode in [true, false]) {
    test(
        'title only creates $mode; empty keywords accepted; depth10 only for new keyword',
        () async {
      final b = await open('[]');
      final e = edit(b);
      e.change('comment', '标题');
      e.change('constant', mode);
      await e.flush();
      expect(b.document!.entryCount, 1);
      expect(b.document!.value(0, 'scan_depth'), mode ? isNull : 10);
      expect(b.document!.value(0, 'enabled'), true);
      expect(b.document!.value(0, 'content'), isNull);
      e.change('content', '继续编辑');
      await e.flush();
      expect(b.document!.entryCount, 1);
      expect(access.commits, 2);
    });
  }
  test(
      'mode switching preserves keyword list including comma, regex, newline tokens',
      () async {
    final b = await open(
        '[{"comment":"标题","keys":["a,b","[一,二]","x\\ny"],"constant":false}]');
    final e = edit(b, 0);
    final before = e.tags('keys');
    e.change('constant', true);
    await e.flush();
    e.change('constant', false);
    await e.flush();
    expect(e.tags('keys'), before);
    expect(b.document!.value(0, 'keys'), before);
  });
  for (final title in ['comment', 'title', 'name']) {
    for (final enabled in ['0', 'null', 'missing']) {
      test(
          'only touched title patches original $title; enabled=$enabled and unknown bytes retained',
          () async {
        final raw =
            '[{"$title":"旧名",${enabled == 'missing' ? '' : '"enabled":$enabled,'}"content":null,"extensions":{"big":900719925474099312345,"escape":"\\u4e00"},"other":-0.00e+12}]';
        final b = await open(raw);
        final e = edit(b, 0);
        e.change('comment', '新名');
        await e.flush();
        expect(b.document!.rawEntries, raw.replaceFirst('旧名', '新名'));
        expect(e.fields['comment'], title);
        expect(e.enabled, enabled != '0');
      });
    }
  }
  for (final scan in ['', '"scan_depth":0,']) {
    test('old keyword scan depth retained: $scan', () async {
      final raw = '[{$scan"comment":"旧","constant":false}]';
      final b = await open(raw);
      final e = edit(b, 0);
      e.change('comment', '新');
      await e.flush();
      expect(b.document!.rawEntries, raw.replaceFirst('旧', '新'));
    });
  }
  test(
      'legacy String keys are opaque and field editing blocked; title patch retains bytes',
      () async {
    const raw = '[{"title":"旧","key":"a,b,[x,y]","keysecondary":"副,词"}]';
    final b = await open(raw);
    final e = edit(b, 0);
    expect(e.tagWritable('keys'), false);
    expect(e.tags('keys'), ['a,b,[x,y]']);
    e.change('comment', '新');
    await e.flush();
    expect(b.document!.rawEntries, raw.replaceFirst('旧', '新'));
  });
  for (final raw in [
    '[{"keys":[1]}]',
    '[{"enabled":1}]',
    '[{"content":{}}]',
    '[{"x":1,"x":2}]',
    '{bad',
    '[null]',
    '[{"probability":101}]'
  ]) {
    test('document read only: synthetic shape ${raw.hashCode}', () async {
      final b = await open(raw);
      expect(b.writable, false);
      final before = b.document!.rawEntries;
      if (b.document!.entryCount != null && b.document!.entryCount! > 0) {
        final e = edit(b, 0);
        e.change('comment', 'bad');
        await e.flush();
        expect(await e.beginDelete(), false);
      }
      await b.setEnabled(0, true);
      expect(access.commits, 0);
      expect(b.document!.rawEntries, before);
    });
  }
  test(
      'search title content keys; phonetic grouping, Latin, ties, punctuation and disabled stability',
      () async {
    final b = await open(
        '[{"comment":"中文","constant":false,"order":-30},{"comment":"张三","constant":true,"enabled":false,"order":99},{"comment":"阿坝","constant":true},{"title":"Alpha","constant":true},{"name":"张三","constant":true},{"comment":"#特殊","constant":false},{"content":"专用正文","keys":["关键词"]}]');
    final raw = b.document!.rawEntries;
    final rows = entryListRows(b.document!);
    expect(rows.map((r) => r.index), [2, 3, 1, 4, 6, 0, 5]);
    expect(entryListRows(b.document!, '专用正文').single.index, 6);
    expect(entryListRows(b.document!, '关键词').single.index, 6);
    expect(entryListRows(b.document!, 'Alpha').single.index, 3);
    expect(entryPinyin('张三'), 'zhangsan');
    expect(entryPinyin('重庆'), isNotEmpty);
    expect(entryPinyin(''), '~');
    await b.setEnabled(1, true);
    expect(entryListRows(b.document!).map((r) => r.index),
        rows.map((r) => r.index));
    expect(b.document!.rawEntries,
        raw.replaceFirst('false,"order":99', 'true,"order":99'));
  });
  test(
      'save A in flight then B: A readback cannot overwrite B; fresh intent, one appended entry',
      () async {
    final b = await open('[]');
    final e = edit(b);
    e.change('comment', 'A');
    e.change('constant', false);
    access.hold = Completer<void>();
    final saving = e.flush();
    await waitBusy(b);
    final first = b.attempt;
    e.change('comment', 'B');
    access.hold!.complete();
    await saving;
    expect(e.text('comment'), 'B');
    expect(e.dirty, true);
    expect(b.document!.value(0, 'name'), 'A');
    await e.flush();
    expect(access.commits, 2);
    expect(b.attempt!.intentId, isNot(first!.intentId));
    expect(b.document!.entryCount, 1);
    expect(b.document!.value(0, 'name'), 'B');
  });
  test(
      'IME intermediate text never submits; undo after commit restores pre-composition state',
      () async {
    final b = await open('[{"comment":"原","content":""}]');
    final e = edit(b, 0);
    e.change('comment', 'n', composing: true);
    await e.flush();
    e.change('comment', 'ni', composing: true);
    await e.flush();
    expect(access.commits, 0);
    e.change('comment', '你');
    await e.flush();
    expect(access.commits, 1);
    e.undo();
    expect(e.text('comment'), '原');
    await e.flush();
    e.redo();
    await e.flush();
    expect(b.document!.value(0, 'comment'), '你');
  });
  test('session undo redo after autosave are new CAS writes; no DB rollback',
      () async {
    final b = await open('[{"comment":"A"}]');
    final e = edit(b, 0);
    e.change('comment', 'B');
    e.change('comment', 'C');
    await e.flush();
    final intent = b.attempt!.intentId;
    e.undo();
    await e.flush();
    expect(b.document!.value(0, 'comment'), 'B');
    e.undo();
    await e.flush();
    expect(b.document!.value(0, 'comment'), 'A');
    e.redo();
    e.redo();
    await e.flush();
    expect(b.document!.value(0, 'comment'), 'C');
    expect(b.attempt!.intentId, isNot(intent));
  });
  test('same book list switch and stale editor cannot race or rebase a draft',
      () async {
    final b =
        await open('[{"comment":"A","enabled":true},{"comment":"other"}]');
    final e = edit(b, 0);
    e.change('comment', 'B');
    access.hold = Completer<void>();
    final switchWrite = b.setEnabled(1, false);
    await waitBusy(b);
    final save = e.flush();
    access.hold!.complete();
    await switchWrite;
    await save;
    expect(access.commits, 1);
    expect(b.state, EntryEditorState.conflict);
    expect(e.text('comment'), 'B');
    expect(e.base.value(0, 'comment'), 'A');
  });
  for (final change in ['metadata', 'other-entry']) {
    test(
        'external $change conflicts against full book CAS; retains old draft/base',
        () async {
      final b = await open('[{"comment":"A"},{"comment":"other"}]');
      final e = edit(b, 0);
      final token = e.base.token;
      e.change('comment', 'B');
      await (db.update(db.worldbooks)..where((t) => t.id.equals(b.bookId)))
          .write(change == 'metadata'
              ? const WorldbooksCompanion(description: Value('external'))
              : const WorldbooksCompanion(
                  entries: Value('[{"comment":"A"},{"comment":"external"}]')));
      await e.flush();
      expect(e.state, EntryEditorState.conflict);
      expect(e.base.token, token);
      expect(e.text('comment'), 'B');
      e.undo();
      await e.flush();
      expect(access.commits, 1);
      expect(await e.beginDelete(), false);
    });
  }
  test('saved refreshFailed is saved, read only refresh then B; no A replay',
      () async {
    final b = await open('[{"comment":"A"}]');
    final e = edit(b, 0);
    access.refreshFailed = true;
    e.change('comment', 'B');
    await e.flush();
    expect(e.dirty, false);
    expect(e.state, EntryEditorState.savedAndRefreshing);
    e.change('comment', 'C');
    await e.flush();
    expect(access.commits, 1);
    access.refreshFailed = false;
    await e.verify();
    e.change('comment', 'C');
    await e.flush();
    expect(access.commits, 2);
    expect(b.document!.value(0, 'comment'), 'C');
  });
  test('saved then changed again never adopts latest as draft base', () async {
    final b = await open('[{"comment":"A"}]');
    final e = edit(b, 0);
    access.afterCommit = () async {
      await (db.update(db.worldbooks)..where((t) => t.id.equals(b.bookId)))
          .write(const WorldbooksCompanion(description: Value('external')));
    };
    e.change('comment', 'B');
    await e.flush();
    expect(e.state, EntryEditorState.savedButChangedAgain);
    expect(e.base.description, '');
    expect(b.latestPreview!.description, 'external');
    e.change('comment', 'C');
    await e.flush();
    expect(access.commits, 1);
    expect(await e.beginDelete(), false);
  });
  test(
      'uncertain only reconcile expectedPresent; no automatic replay or delete',
      () async {
    final b = await open('[]');
    final e = edit(b);
    access.loseReply = true;
    e.change('comment', 'A');
    e.change('constant', true);
    await e.flush();
    expect(e.state, EntryEditorState.uncertain);
    await e.verify();
    expect(b.reconciliation, WorldbookEntryReconcileState.expectedPresent);
    await e.flush();
    await e.verify();
    expect(access.commits, 1);
    expect(access.reconciles, 2);
    expect(await e.beginDelete(), false);
    expect((await access.inspect(global, b.bookId)).entryCount, 1);
  });
  test(
      'uncertain originalPresent never authorizes replay; changed and missing remain read only',
      () async {
    final b = await open('[{"comment":"A"}]');
    final e = edit(b, 0);
    access.uncertainBeforeWrite = true;
    e.change('comment', 'B');
    await e.flush();
    await e.verify();
    expect(b.reconciliation, WorldbookEntryReconcileState.originalPresent);
    await e.flush();
    expect(access.commits, 1);
    await (db.update(db.worldbooks)..where((t) => t.id.equals(b.bookId)))
        .write(const WorldbooksCompanion(description: Value('changed')));
    await e.verify();
    expect(b.reconciliation, WorldbookEntryReconcileState.changed);
    await (db.delete(db.worldbooks)..where((t) => t.id.equals(b.bookId))).go();
    await e.verify();
    expect(b.reconciliation, WorldbookEntryReconcileState.missing);
    await e.flush();
    expect(access.commits, 1);
  });
  for (final old in ['0', 'null']) {
    test('undo touched enabled=$old writes absolute boolean effective state',
        () async {
      final b = await open('[{"comment":"A","enabled":$old}]');
      final e = edit(b, 0);
      e.change('enabled', old == '0');
      await e.flush();
      e.undo();
      await e.flush();
      expect(b.document!.value(0, 'enabled'), old == '0' ? false : true);
      expect(e.state, EntryEditorState.clean);
    });
  }
  test(
      'delete cancels pending draft; confirmation discards rather than saves it',
      () async {
    final b = await open('[{"comment":"A"},{"comment":"keep"}]');
    final e = edit(b, 0);
    e.change('comment', 'discard');
    expect(await e.beginDelete(), true);
    expect(access.commits, 0);
    expect(await e.deleteConfirmed(), true);
    expect(access.commits, 1);
    expect(b.document!.entryCount, 1);
    expect(b.document!.value(0, 'comment'), 'keep');
  });
  test('delete waits for A, cancels B and uses only A confirmed base',
      () async {
    final b = await open('[{"comment":"A"}]');
    final e = edit(b, 0);
    access.hold = Completer<void>();
    e.change('comment', 'B');
    final save = e.flush();
    await waitBusy(b);
    e.change('comment', 'C');
    final deleting = e.beginDelete();
    access.hold!.complete();
    await save;
    expect(await deleting, true);
    expect(await e.deleteConfirmed(), true);
    expect(access.commits, 2);
    expect(b.document!.entryCount, 0);
  });
  test('Back waits for all pending saves; failures preserve draft', () async {
    final b = await open('[{"comment":"A"}]');
    final e = edit(b, 0);
    e.change('comment', 'B');
    access.hold = Completer<void>();
    final leaving = e.leave();
    await waitBusy(b);
    e.change('comment', 'C');
    access.hold!.complete();
    expect(await leaving, true);
    expect(b.document!.value(0, 'comment'), 'C');
    access.reject = true;
    e.change('comment', 'D');
    expect(await e.leave(), false);
    expect(e.text('comment'), 'D');
    expect(e.dirty, true);
  });
  test(
      'regex validated locally, commas remain one List token and ordinary mode writes empty value',
      () async {
    final b = await open('[{"comment":"A","keys":["x"],"match_mode":"regex"}]');
    final e = edit(b, 0);
    e.change('keys', ['[']);
    await e.flush();
    expect(access.commits, 0);
    e.change('keys', ['[a,b]']);
    await e.flush();
    expect(b.document!.value(0, 'keys'), ['[a,b]']);
    e.change('match_mode', '');
    await e.flush();
    expect(b.document!.value(0, 'match_mode'), '');
  });
  test(
      'advanced only explicit fields, negative order accepted, aliases preserved',
      () async {
    const raw =
        '[{"title":"A","insertion_order":-10,"selective_logic":0,"secondary_keys":["x"],"scan_depth":0,"sticky":-1.2}]';
    final b = await open(raw);
    final e = edit(b, 0);
    e.change('order', -99);
    e.change('selectiveLogic', 3);
    await e.flush();
    expect(
        b.document!.rawEntries,
        raw
            .replaceFirst('-10', '-99')
            .replaceFirst('"selective_logic":0', '"selective_logic":3'));
    expect(e.fields['order'], 'insertion_order');
  });
  test(
      'global/novel isolation; stale owner version blocks, no other novel mutation',
      () async {
    final a = await api.createNovel(name: 'A', data: {}),
        bb = await api.createNovel(name: 'B', data: {});
    final b = await open('[{"comment":"private"}]',
        scope: WorldbookManagementScope.novel(a));
    final foreign = EntryBookController(
        scope: WorldbookManagementScope.novel(bb),
        bookId: b.bookId,
        access: access);
    books.add(foreign);
    await foreign.load();
    expect(foreign.state, EntryEditorState.scopeInvalid);
    expect(foreign.document, isNull);
    final e = edit(b, 0);
    await api.deleteNovel(a);
    e.change('comment', 'new');
    await e.flush();
    expect(e.state, EntryEditorState.scopeInvalid);
  });
  test(
      'late load and commit after disposal cannot notify old editor or new book',
      () async {
    final b = await open('[{"comment":"A"}]');
    final e = edit(b, 0);
    e.change('comment', 'B');
    access.hold = Completer<void>();
    final save = e.flush();
    await waitBusy(b);
    var updates = 0;
    e.addListener(() => updates++);
    e.dispose();
    b.dispose();
    final count = updates;
    final other = await open('[{"comment":"other"}]');
    access.hold!.complete();
    await save;
    expect(updates, count);
    expect(other.document!.value(0, 'comment'), 'other');
  });
  test('late saved-refresh read cannot replace explicitly reloaded metadata',
      () async {
    final b = await open('[{"comment":"A"}]');
    final e = edit(b, 0);
    access.refreshFailed = true;
    e.change('comment', 'B');
    await e.flush();
    final saved = e.base;
    final held = Completer<WorldbookEntryDocument>();
    access.nextRead = () => held.future;
    final verification = e.verify();
    await Future<void>.delayed(Duration.zero);
    await (db.update(db.worldbooks)..where((t) => t.id.equals(b.bookId)))
        .write(const WorldbooksCompanion(description: Value('latest')));
    await b.load();
    expect(b.document!.description, 'latest');
    held.complete(saved);
    await verification;
    expect(b.document!.description, 'latest');
    expect(e.base.description, '');
  });
  test(
      'uncertain whole-book delete clears previous entry reconciliation handle',
      () async {
    final b = await open('[{"comment":"A"}]');
    final e = edit(b, 0);
    e.change('comment', 'B');
    await e.flush();
    expect(b.attempt, isNotNull);
    await b.managementWrite(() async => null);
    expect(b.state, EntryEditorState.uncertain);
    expect(b.attempt, isNull);
    await b.verify();
    expect(access.reconciles, 0);
  });
  test('registry shares lock even when last route releases during commit',
      () async {
    final id = await api.createManagedWorldbook(scope: global, name: 'shared');
    final b = EntryBookController.acquire(api, global, id, access: access);
    await b.load();
    final e = edit(b);
    e.change('comment', 'A');
    e.change('constant', true);
    access.hold = Completer<void>();
    final save = e.flush();
    await waitBusy(b);
    b.release();
    final next = EntryBookController.acquire(api, global, id, access: access);
    expect(identical(next, b), true);
    expect(next.busy, true);
    access.hold!.complete();
    await save;
    next.release();
  });
}
