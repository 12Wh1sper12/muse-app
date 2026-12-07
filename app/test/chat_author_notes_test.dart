import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_author_notes.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/engine.dart';
import 'support/session_isolation_fixture.dart';

class NotesFaultAccess extends ChatAuthorNotesAccess {
  bool failWrite = false, loseReceipt = false;
  int failures = 0, writes = 0, receiptReadFailures = 0;
  Completer<void>? entered, hold;
  NotesFaultAccess(super.api);
  @override
  Future<String> read(String sid) async {
    if (failures-- > 0) throw const FileSystemException('read');
    return super.read(sid);
  }

  @override
  Future<List<String>> write(String sid, String text) async {
    writes++;
    if (failWrite) throw const FileSystemException('write');
    if (hold != null) {
      entered!.complete();
      await hold!.future;
    }
    return super.write(sid, text);
  }

  @override
  Future<void> committed() async {
    if (loseReceipt) {
      loseReceipt = false;
      failures = receiptReadFailures;
      throw const FileSystemException('committed receipt');
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late Directory dir;
  late ApiClient api;
  late String sid, card;
  late ChatWorkspace w;
  final editors = <ChatAuthorNotes>[];
  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => null);
    dir = await Directory.systemTemp.createTemp('m26c-notes-');
    await Engine.initForTesting(filePath: '${dir.path}/notes.db');
    api = legacyChatApi(Engine.instance.db);
    card = (await api.createCard({
      'name': '笔记角色',
      'private': 'M26C_SYNTHETIC_SECRET_幕后秘密不可公开'
    }))['id'] as String;
    sid = (await api.createSession(
            mode: 'group', memberIds: [card], name: 'M26C'))
        .id;
    await (Engine.instance.db.update(Engine.instance.db.conversations)
          ..where((t) => t.id.equals(sid)))
        .write(ConversationsCompanion(
            gameEngineConfig: Value(jsonEncode({
      'config_overrides': {
        'choices_enabled': true,
        'director': {'enabled': false}
      },
      'runtime': {
        'director': {
          'author_notes': '原始笔记',
          'world_state': '保留世界状态',
          'director_memory': '旧史',
          'event_status': {'e': 'done'},
          'suspicion': [],
          'future_director': {
            'nested': [null, true, 3]
          }
        },
        'future_sibling': {'preserve': true}
      }
    }))));
    w = await ChatWorkspace.open(api, sid, [card],
        versionHistory: MessageVersionHistory(Engine.instance.db));
  });
  tearDown(() async {
    for (final e in editors) {
      await e.close();
    }
    editors.clear();
    w.dispose();
    await Engine.instance.db.close();
    Engine.reset();
    await dir.delete(recursive: true);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });
  Future<ChatAuthorNotes> edit(
      {NotesFaultAccess? access, bool Function()? owns}) async {
    final e = (await w.openAuthorNotes(access: access, ownsWorkspace: owns))!;
    editors.add(e);
    await e.load();
    return e;
  }

  Future<Map> blob() async => jsonDecode(
      (await (Engine.instance.db.select(Engine.instance.db.conversations)
                ..where((t) => t.id.equals(sid)))
              .getSingle())
          .gameEngineConfig!);
  Future<int> count() async =>
      (await Engine.instance.db.select(Engine.instance.db.messages).get())
          .length;
  test('真实读写回读，只补丁作者笔记，已知/未知Director及同级字段原样保留且零消息', () async {
    final before = await blob();
    final e = await edit();
    expect(e.base, '原始笔记');
    e.edit(' 新笔记\n中文多行 ');
    await e.save();
    expect(e.result, AuthorNotesResult.saved);
    expect(await ChatAuthorNotesAccess(api).read(sid), '新笔记\n中文多行');
    final after = await blob();
    (before['runtime']['director'] as Map).remove('author_notes');
    (after['runtime']['director'] as Map).remove('author_notes');
    expect(after, before);
    expect(await count(), 0);
  });
  test('取消编辑没有调用保存且数据库逐字节不变', () async {
    final access = NotesFaultAccess(api);
    final before = await blob();
    final e = await edit(access: access);
    e.edit('取消的缓冲');
    await e.close();
    expect(access.writes, 0);
    expect(await blob(), before);
    expect(await count(), 0);
  });
  test('写前失败保留缓冲，显式重试一次后核实', () async {
    final access = NotesFaultAccess(api)..failWrite = true;
    final e = await edit(access: access);
    e.edit('失败缓冲');
    await e.save();
    expect(e.result, AuthorNotesResult.failed);
    expect(e.draft, '失败缓冲');
    expect(e.base, '原始笔记');
    access.failWrite = false;
    await e.save();
    expect(e.result, AuthorNotesResult.saved);
    expect(access.writes, 2);
  });
  test('提交回执抛错后只读核对真实结果，不误报回滚或重复写', () async {
    final access = NotesFaultAccess(api)..loseReceipt = true;
    final e = await edit(access: access);
    e.edit('已提交');
    await e.save();
    expect(e.result, AuthorNotesResult.saved);
    expect(e.notice, contains('回执异常'));
    expect(access.writes, 1);
  });
  test('提交后暂不能回读：未知态保留笔记与扫描警告，仅重读成功不重写', () async {
    final access = NotesFaultAccess(api)
      ..loseReceipt = true
      ..receiptReadFailures = 1;
    final e = await edit(access: access);
    e.edit('M26C_SYNTHETIC_SECRET_幕后秘密不可公开');
    await e.save();
    expect(e.result, AuthorNotesResult.uncertain);
    expect(e.warnings, isNotEmpty);
    expect(e.canSave, isFalse);
    await e.save();
    expect(access.writes, 1);
    await e.recheck();
    expect(e.result, AuthorNotesResult.saved);
    expect(e.warnings, isNotEmpty);
    expect(e.warningsKnown, isTrue);
    expect(access.writes, 1);
  });
  test('Workspace撤销与故事线变化拒绝旧保存，缓冲和原笔记不变', () async {
    var owns = true;
    final e = await edit(owns: () => owns);
    e.edit('旧workspace');
    owns = false;
    await e.save();
    expect(await ChatAuthorNotesAccess(api).read(sid), '原始笔记');
    expect(e.draft, '旧workspace');
    await e.close();
    final e2 = await edit();
    e2.edit('旧线');
    final line = await api.createStoryLineInSession(sid, '另一线');
    await api.switchStoryLineInSession(sid, line);
    final targetNotes=await ChatAuthorNotesAccess(api).read(sid);
    await e2.save();
    expect(e2.canSave, isFalse);
    expect(await ChatAuthorNotesAccess(api).read(sid), targetNotes,
        reason:'切线本身恢复目标线运行时；旧编辑器不得再改其笔记');
    expect(await count(), 0);
  });
  test('保存await中关闭或Workspace撤销：事务回滚后才释放原锁', () async {
    final access = NotesFaultAccess(api)
      ..entered = Completer<void>()
      ..hold = Completer<void>();
    final e = await edit(access: access);
    e.edit('迟到写');
    final saving = e.save();
    await access.entered!.future;
    final closing = e.close();
    expect(w.chat!.state.interaction, isTrue);
    access.hold!.complete();
    await saving;
    await closing;
    expect(await ChatAuthorNotesAccess(api).read(sid), '原始笔记');
    expect(w.chat!.state.interaction, isFalse);
  });
  test('外部笔记改变拒绝覆盖，其余runtime最新值不被旧快照覆盖', () async {
    final e = await edit();
    e.edit('我的旧编辑');
    await api.saveAuthorNotes(sid, '外部新笔记');
    await e.save();
    expect(e.result, AuthorNotesResult.stale);
    expect(e.draft, '我的旧编辑');
    expect(await ChatAuthorNotesAccess(api).read(sid), '外部新笔记');
  });
  test('真实泄漏扫描warn返回保留；自动等待不进入且不暂停；持锁不发送', () async {
    w.chat!.toggleAutoMode();
    expect(await w.openAuthorNotes(), isNull);
    expect(w.chat!.state.autoMode, isTrue);
    w.chat!.stop();
    final e = await edit();
    w.updateDraft('草稿不动');
    await w.send();
    expect(await count(), 0);
    e.edit('M26C_SYNTHETIC_SECRET_幕后秘密不可公开');
    await e.save();
    expect(e.warnings, isNotEmpty);
    expect(w.draft, '草稿不动');
    expect(await count(), 0);
  });
  test('关闭文件库并冷重开后笔记保留且未恢复生成', () async {
    final e = await edit();
    e.edit('冷启动中文\n第二行');
    await e.save();
    await e.close();
    w.dispose();
    await Engine.instance.db.close();
    Engine.reset();
    await Engine.initForTesting(filePath: '${dir.path}/notes.db');
    api = legacyChatApi(Engine.instance.db);
    expect(await ChatAuthorNotesAccess(api).read(sid), '冷启动中文\n第二行');
    expect(await count(), 0);
  });
}
