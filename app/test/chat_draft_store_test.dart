import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/application/chat_draft_file_store.dart';
import 'package:muse_app/application/chat_draft_store.dart';

/// M2-2 草稿存储契约：同一组用例同时约束内存实现与文件适配器，
/// 保证“迟到旧写不复活 / 作用域隔离 / 损坏留证 / 路径安全”语义一致。
void main() {
  group('ChatDraftStore contract (memory)', () => contractSuite(
        storeFactory: () => _MemoryHandle(),
      ));

  group('ChatDraftStore contract (file)', () => contractSuite(
        storeFactory: () => _FileHandle(),
      ));

  group('ChatDraftFileStore file-specific', fileSuite);
}

abstract class DraftStoreHandle {
  ChatDraftStore get store;
  Future<void> writeRaw(ChatDraftScope scope, String contents);
  List<FileSystemEntity> listFiles();
  Future<void> dispose();
}

class _MemoryHandle extends DraftStoreHandle {
  final MemoryChatDraftStore impl = MemoryChatDraftStore();
  @override
  ChatDraftStore get store => impl;
  @override
  Future<void> writeRaw(ChatDraftScope scope, String contents) =>
      Future.error(UnsupportedError('memory store has no files'));
  @override
  List<FileSystemEntity> listFiles() => const [];
  @override
  Future<void> dispose() async {}
}

class _FileHandle extends DraftStoreHandle {
  late Directory dir;
  late ChatDraftFileStore impl;
  @override
  ChatDraftStore get store => impl;
  Future<void> ready() async {
    dir = await Directory.systemTemp.createTemp('chat_drafts_test');
    impl = ChatDraftFileStore('${dir.path}/chat_drafts');
  }

  @override
  Future<void> writeRaw(ChatDraftScope scope, String contents) async {
    final file = File(
        '${dir.path}/chat_drafts/${_fileName(scope)}');
    await file.parent.create(recursive: true);
    await file.writeAsString(contents, flush: true);
  }

  @override
  List<FileSystemEntity> listFiles() =>
      Directory('${dir.path}/chat_drafts').listSync();

  String _fileName(ChatDraftScope scope) => switch (scope) {
        FormalDraftScope(:final sessionId, :final storyLineId) =>
          'formal-${ChatDraftFileStore.safeSegment(sessionId)}-'
              '${ChatDraftFileStore.safeSegment(storyLineId)}.json',
        PreviewDraftScope(:final cardId) =>
          'preview-${ChatDraftFileStore.safeSegment(cardId)}.json',
      };

  @override
  Future<void> dispose() async {
    await impl.flush();
    try {
      await dir.delete(recursive: true);
    } on FileSystemException {
      // Windows 上偶发句柄延迟；不遮蔽测试结果。
      rethrow;
    }
  }
}

void contractSuite({required DraftStoreHandle Function() storeFactory}) {
  late DraftStoreHandle handle;
  late ChatDraftStore store;

  setUp(() async {
    handle = storeFactory();
    if (handle is _FileHandle) await (handle as _FileHandle).ready();
    store = handle.store;
  });

  tearDown(() => handle.dispose());

  ChatDraftRecord record(
    ChatDraftScope scope, {
    String text = '草稿内容',
    int? base,
    int? extent,
    int serial = 1,
  }) =>
      ChatDraftRecord(
        scope: scope,
        text: text,
        selectionBase: base,
        selectionExtent: extent,
        editSerial: serial,
        updatedAt: DateTime.fromMillisecondsSinceEpoch(1700000000000),
      );

  test('save/load round trip preserves text, selection and serial', () async {
    const scope = FormalDraftScope(sessionId: 's1', storyLineId: 'main');
    expect(await store.save(record(scope, base: 2, extent: 5, serial: 7)),
        ChatDraftSaveOutcome.committed);
    final load = await store.load(scope);
    expect(load.corrupted, isFalse);
    expect(load.record!.text, '草稿内容');
    expect(load.record!.selectionBase, 2);
    expect(load.record!.selectionExtent, 5);
    expect(load.record!.editSerial, 7);
  });

  test('load of an untouched scope is empty, not corrupted', () async {
    const scope = FormalDraftScope(sessionId: 'none', storyLineId: 'main');
    final load = await store.load(scope);
    expect(load.record, isNull);
    expect(load.corrupted, isFalse);
  });

  test('formal scopes are isolated by session and storyline', () async {
    const a1 = FormalDraftScope(sessionId: 'a', storyLineId: 'line1');
    const a2 = FormalDraftScope(sessionId: 'a', storyLineId: 'line2');
    const b1 = FormalDraftScope(sessionId: 'b', storyLineId: 'line1');
    await store.save(record(a1, text: 'A线1'));
    await store.save(record(a2, text: 'A线2'));
    await store.save(record(b1, text: 'B线1'));
    expect((await store.load(a1)).record!.text, 'A线1');
    expect((await store.load(a2)).record!.text, 'A线2');
    expect((await store.load(b1)).record!.text, 'B线1');
    await store.clear(a1, serial: 99);
    expect((await store.load(a1)).record, isNull);
    expect((await store.load(a2)).record!.text, 'A线2');
    expect((await store.load(b1)).record!.text, 'B线1');
  });

  test('preview scope never crosses formal scopes', () async {
    const formal = FormalDraftScope(sessionId: 's', storyLineId: 'main');
    const preview = PreviewDraftScope(cardId: 'c1');
    await store.save(record(formal, text: '正式'));
    await store.save(record(preview, text: '预览'));
    expect((await store.load(formal)).record!.text, '正式');
    expect((await store.load(preview)).record!.text, '预览');
  });

  test('late older save cannot overwrite a newer record', () async {
    const scope = FormalDraftScope(sessionId: 's', storyLineId: 'main');
    expect(await store.save(record(scope, text: '新', serial: 5)),
        ChatDraftSaveOutcome.committed);
    expect(await store.save(record(scope, text: '旧', serial: 3)),
        ChatDraftSaveOutcome.superseded,
        reason: '被闸门作废的写必须可区分于 committed');
    expect((await store.load(scope)).record!.text, '新');
  });

  test('cleared draft is not resurrected by a late older save', () async {
    const scope = FormalDraftScope(sessionId: 's', storyLineId: 'main');
    await store.save(record(scope, text: '将被发送', serial: 5));
    await store.clear(scope, serial: 6);
    expect((await store.load(scope)).record, isNull);
    expect(await store.save(record(scope, text: '迟到旧写', serial: 5)),
        ChatDraftSaveOutcome.superseded);
    expect((await store.load(scope)).record, isNull);
    expect(await store.save(record(scope, text: '发送后的新输入', serial: 7)),
        ChatDraftSaveOutcome.committed);
    expect((await store.load(scope)).record!.text, '发送后的新输入');
  });

  test('clearSession gates every storyline of that session', () async {
    const a1 = FormalDraftScope(sessionId: 'a', storyLineId: 'line1');
    const a2 = FormalDraftScope(sessionId: 'a', storyLineId: 'line2');
    const b1 = FormalDraftScope(sessionId: 'b', storyLineId: 'line1');
    await store.save(record(a1, text: 'A1', serial: 4));
    await store.save(record(a2, text: 'A2', serial: 4));
    await store.save(record(b1, text: 'B1', serial: 4));
    await store.clearSession('a', serial: 9);
    await store.save(record(a1, text: '迟到A1', serial: 5));
    await store.save(record(a2, text: '迟到A2', serial: 8));
    await store.save(record(b1, text: 'B1不受影响', serial: 5));
    expect((await store.load(a1)).record, isNull);
    expect((await store.load(a2)).record, isNull);
    expect((await store.load(b1)).record!.text, 'B1不受影响');
  });

  test('clearCard only affects that card preview', () async {
    const c1 = PreviewDraftScope(cardId: 'c1');
    const c2 = PreviewDraftScope(cardId: 'c2');
    await store.save(record(c1, text: '卡1', serial: 3));
    await store.save(record(c2, text: '卡2', serial: 3));
    await store.clearCard('c1', serial: 8);
    await store.save(record(c1, text: '迟到卡1', serial: 5));
    expect((await store.load(c1)).record, isNull);
    expect((await store.load(c2)).record!.text, '卡2');
  });

  test('clearAll invalidates writes enqueued before the wipe', () async {
    const formal = FormalDraftScope(sessionId: 's', storyLineId: 'main');
    const preview = PreviewDraftScope(cardId: 'c');
    await store.save(record(formal, text: '正式', serial: 10));
    final stale = store.save(record(formal, text: '清除前入队', serial: 11));
    await store.clearAll();
    expect(await stale, ChatDraftSaveOutcome.superseded,
        reason: '整体清除后在途旧写必须以 superseded 收场');
    expect((await store.load(formal)).record, isNull);
    expect((await store.load(preview)).record, isNull);
    // 整体清除后，新工作区从低序号开始也必须能落盘（无残留水位）。
    await store.save(record(formal, text: '清除后的新输入', serial: 1));
    expect((await store.load(formal)).record!.text, '清除后的新输入');
  });

  test('concurrent saves serialize; last write wins by queue order',
      () async {
    const scope = FormalDraftScope(sessionId: 's', storyLineId: 'main');
    await Future.wait([
      for (var i = 1; i <= 10; i++)
        store.save(record(scope, text: '内容$i', serial: i)),
    ]);
    expect((await store.load(scope)).record!.text, '内容10');
  });

  test('flush drains pending writes before completion', () async {
    const scope = FormalDraftScope(sessionId: 's', storyLineId: 'main');
    store.save(record(scope, text: '待落盘', serial: 1));
    await store.flush();
    expect((await store.load(scope)).record!.text, '待落盘');
  });

  test('null selection round trips as absent', () async {
    const scope = PreviewDraftScope(cardId: 'c');
    await store.save(record(scope, text: '无光标'));
    final load = await store.load(scope);
    expect(load.record!.selectionBase, isNull);
    expect(load.record!.selectionExtent, isNull);
  });
}

void fileSuite() {
  late _FileHandle handle;
  late ChatDraftFileStore store;

  setUp(() async {
    handle = _FileHandle();
    await handle.ready();
    store = handle.impl;
  });

  tearDown(() => handle.dispose());

  ChatDraftRecord record(ChatDraftScope scope,
          {String text = '内容', int serial = 1}) =>
      ChatDraftRecord(
          scope: scope,
          text: text,
          editSerial: serial,
          updatedAt: DateTime.fromMillisecondsSinceEpoch(1700000000000));

  test('unsupported schemaVersion is quarantined and reported', () async {
    const scope = FormalDraftScope(sessionId: 's', storyLineId: 'main');
    await handle.writeRaw(scope,
        '{"schemaVersion":99,"kind":"formal","sessionId":"s",'
        '"storyLineId":"main","text":"未来版本","editSerial":1,'
        '"updatedAt":1700000000000}');
    final load = await store.load(scope);
    expect(load.corrupted, isTrue);
    expect(load.record, isNull);
    expect(
        handle.listFiles().any((e) => e.path.contains('.json.corrupt-')),
        isTrue);
    // 后续保存照常创建新文件。
    await store.save(record(scope, text: '新输入', serial: 2));
    expect((await store.load(scope)).record!.text, '新输入');
  });

  test('garbage bytes are quarantined, not deleted silently', () async {
    const scope = PreviewDraftScope(cardId: 'c');
    await handle.writeRaw(scope, '{not json at all');
    final load = await store.load(scope);
    expect(load.corrupted, isTrue);
    expect(handle.listFiles().any((e) => e.path.contains('.json.corrupt-')),
        isTrue);
  });

  test('scope field mismatch is treated as corruption', () async {
    const scope =
        FormalDraftScope(sessionId: 's', storyLineId: 'line-requested');
    await handle.writeRaw(scope,
        '{"schemaVersion":1,"kind":"formal","sessionId":"s",'
        '"storyLineId":"line-other","text":"串稿内容","editSerial":1,'
        '"updatedAt":1700000000000}');
    final load = await store.load(scope);
    expect(load.corrupted, isTrue);
    expect(load.record, isNull);
  });

  test('leftover tmp files are pruned and never read as drafts', () async {
    const scope = FormalDraftScope(sessionId: 's', storyLineId: 'main');
    final tmp = File(
        '${handle.dir.path}/chat_drafts/formal-${ChatDraftFileStore.safeSegment('s')}-'
                '${ChatDraftFileStore.safeSegment('main')}.json.tmp');
    await tmp.parent.create(recursive: true);
    await tmp.writeAsString('{"schemaVersion":1,"text":"残片"}');
    await store.pruneTempFiles();
    expect(tmp.existsSync(), isFalse);
    expect((await store.load(scope)).record, isNull);
  });

  test('unsafe ids never escape the store root', () async {
    const hostile = FormalDraftScope(
        sessionId: r'..\..\escape with 空格:冒号',
        storyLineId: 'line/../../..');
    await store.save(record(hostile, text: '安全', serial: 1));
    final load = await store.load(hostile);
    expect(load.record!.text, '安全');
    for (final entity in handle.listFiles()) {
      final relative = entity.path
          .substring('${handle.dir.path}/chat_drafts'.length + 1);
      // 非法码元一律按固定 4 位十六进制转义；不得出现未转义的路径字符。
      expect(relative.startsWith(r'formal-%002E%002E%005C'), isTrue,
          reason: '文件名必须从转义段开始: $relative');
      expect(relative.contains(RegExp(r'[\\/:*?"<>| ]')), isFalse,
          reason: '文件名不得包含未转义的文件系统特殊字符: $relative');
    }
  });

  test('clearSession removes every storyline file of the session', () async {
    const a1 = FormalDraftScope(sessionId: 'sess', storyLineId: 'l1');
    const a2 = FormalDraftScope(sessionId: 'sess', storyLineId: 'l2');
    await store.save(record(a1));
    await store.save(record(a2));
    await store.clearSession('sess', serial: 99);
    await store.flush();
    expect(
        handle.listFiles().where((e) => e.path.endsWith('.json')), isEmpty);
  });

  test('clearAll removes json, tmp and corrupt leftovers', () async {
    const scope = FormalDraftScope(sessionId: 's', storyLineId: 'main');
    await store.save(record(scope));
    await handle.writeRaw(scope, 'garbage');
    final tmp = File(
        '${handle.dir.path}/chat_drafts/formal-x.json.tmp');
    await tmp.writeAsString('残片');
    await store.clearAll();
    await store.flush();
    expect(handle.listFiles(), isEmpty);
  });

  test('save failure surfaces as a Future error and store stays usable',
      () async {
    const scope = FormalDraftScope(sessionId: 's', storyLineId: 'main');
    // 把目标路径替换成目录，使 rename 失败。
    final target = File(
        '${handle.dir.path}/chat_drafts/formal-${ChatDraftFileStore.safeSegment('s')}-'
                '${ChatDraftFileStore.safeSegment('main')}.json');
    await target.parent
        .create(recursive: true)
        .then((_) => Directory(target.path).create());
    await expectLater(
        store.save(record(scope, text: '将失败', serial: 2)), throwsA(anything));
    // 失败不得留下 .tmp 残片；移除障碍后重试即恢复。
    expect(
        handle.listFiles().where((e) => e.path.endsWith('.tmp')), isEmpty);
    await Directory(target.path).delete();
    await store.save(record(scope, text: '重试成功', serial: 3));
    expect((await store.load(scope)).record!.text, '重试成功');
  });
}
