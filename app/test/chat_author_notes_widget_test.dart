import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_author_notes.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/ui/chat/chat_author_notes_sheet.dart';
import 'package:muse_app/ui/chat/chat_page.dart';
import 'support/session_isolation_fixture.dart';

class _Access extends ChatAuthorNotesAccess {
  bool fail = false;
  _Access(super.api);
  @override
  Future<List<String>> write(String sid, String text) async {
    if (fail) throw const FileSystemException('widget write');
    return super.write(sid, text);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late ApiClient api;
  late ChatWorkspace w;
  late _Access access;
  late String card;
  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('m26c-notes-widget-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => null);
    await Engine.initForTesting(filePath: '${dir.path}/widget.db');
    api = legacyChatApi(Engine.instance.db);
    card = (await api.createCard(
            {'name': '笔记角色', 'private': 'M26C_SYNTHETIC_SECRET_幕后秘密'}))['id']
        as String;
    final sid = (await api.createSession(mode: 'group', memberIds: [card])).id;
    w = await ChatWorkspace.open(api, sid, [card],
        versionHistory: MessageVersionHistory(Engine.instance.db));
    access = _Access(api);
  });
  tearDown(() async {
    w.dispose();
    await Engine.instance.db.close();
    Engine.reset();
    await dir.delete(recursive: true);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });
  Future<void> mount(WidgetTester t, {ChatWorkspace? current}) async {
    t.view.physicalSize = const Size(320, 640);
    t.view.devicePixelRatio = 1;
    await t.pumpWidget(MaterialApp(
        theme: ThemeData.dark(),
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.5)),
            child: child!),
        home: ChatPage(workspace: current ?? w, authorNotesAccess: access)));
    await t.pumpAndSettle();
  }

  Future<void> done(WidgetTester t, bool Function() predicate) async {
    for (var i = 0; i < 250 && !predicate(); i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 8)));
      await t.pump();
    }
    expect(predicate(), isTrue);
    await t.pumpAndSettle();
  }

  Future<ChatAuthorNotes> open(WidgetTester t) async {
    await t.tap(find.byTooltip('对话工具'));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.byKey(const Key('chat-author-notes')), 180,
        scrollable: find.byType(Scrollable).last);
    await t.tap(find.byKey(const Key('chat-author-notes')));
    await t.pump(const Duration(milliseconds: 350));
    final e = t
        .widget<ChatAuthorNotesSheet>(find.byType(ChatAuthorNotesSheet))
        .editor;
    await done(t, () => !e.loading);
    return e;
  }

  Future<void> reveal(WidgetTester t, String key) async {
    final target = find.byKey(Key(key));
    if (target.evaluate().isEmpty) {
      await t.scrollUntilVisible(target, 180,
          scrollable: find.byType(Scrollable).last);
    }
    await t.ensureVisible(target);
    await t.pumpAndSettle();
  }

  testWidgets('320dp150%多行中文composing/光标选区不被重建清空；取消零写入', (t) async {
    await mount(t);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final e = await open(t);
    await t.tap(find.byKey(const Key('author-notes-input')));
    const composing = TextEditingValue(
        text: '中文\nnihao',
        selection: TextSelection.collapsed(offset: 8),
        composing: TextRange(start: 3, end: 8));
    t.testTextInput.updateEditingValue(composing);
    await t.pump();
    await reveal(t, 'author-notes-save');
    expect(
        t
            .widget<FilledButton>(find.byKey(const Key('author-notes-save')))
            .onPressed,
        isNull);
    final field =
        t.widget<TextField>(find.byKey(const Key('author-notes-input')));
    expect(field.controller!.value, composing);
    const committed = TextEditingValue(
        text: '中文\n你好',
        selection: TextSelection(baseOffset: 0, extentOffset: 2));
    t.testTextInput.updateEditingValue(committed);
    await t.pump();
    expect(field.controller!.selection, committed.selection);
    await reveal(t, 'author-notes-cancel');
    await t.tap(find.byKey(const Key('author-notes-cancel')));
    await t.pumpAndSettle();
    expect((await t.runAsync(() => access.read(w.chat!.sessionId)))!, '');
    expect(e.draft, '中文\n你好');
    expect(w.chat!.state.interaction, isFalse);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('失败缓冲与选区保留，显式重试回读成功且真实扫描警告可见', (t) async {
    await mount(t);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final e = await open(t);
    const text = 'M26C_SYNTHETIC_SECRET_幕后秘密\n第二行';
    await t.enterText(find.byKey(const Key('author-notes-input')), text);
    access.fail = true;
    await reveal(t, 'author-notes-save');
    await t.tap(find.byKey(const Key('author-notes-save')));
    await done(t, () => !e.saving);
    expect(e.result, AuthorNotesResult.failed);
    expect(e.draft, text);
    expect(t.testTextInput.isVisible, isFalse);
    access.fail = false;
    await reveal(t, 'author-notes-save');
    await t.tap(find.byKey(const Key('author-notes-save')));
    await done(t, () => !e.saving);
    expect(e.result, AuthorNotesResult.saved);
    expect(e.warnings, isNotEmpty);
    await reveal(t, 'author-notes-result');
    expect(find.textContaining('泄漏扫描警告'), findsWidgets);
    expect(
        (await t.runAsync(() =>
            Engine.instance.db.select(Engine.instance.db.messages).get()))!,
        isEmpty);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('弹层后替换Workspace不写新会话且不反馈旧保存成功', (t) async {
    await mount(t);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final e = await open(t);
    e.edit('迟到笔记');
    final old = w;
    final sid = (await t.runAsync(
            () => api.createSession(mode: 'group', memberIds: [card])))!
        .id;
    final fresh = (await t.runAsync(() => ChatWorkspace.open(api, sid, [card],
        versionHistory: MessageVersionHistory(Engine.instance.db))))!;
    await mount(t, current: fresh);
    await e.save();
    expect(e.canSave, isFalse);
    expect((await t.runAsync(() => access.read(sid)))!, '');
    expect((await t.runAsync(() => access.read(old.chat!.sessionId)))!, '');
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    old.dispose();
    w = fresh;
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
}
