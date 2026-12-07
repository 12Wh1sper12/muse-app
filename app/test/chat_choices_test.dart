import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/models.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/engine.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:muse_app/core/db/app_database.dart';
import 'support/chat_choice_harness.dart';
import 'support/session_isolation_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ChoiceHarness h;
  setUp(() async {
    h = ChoiceHarness();
    await h.init();
  });
  tearDown(() async => h.close());
  test('真实HTTP/SSE到ChoicesEvent，显式选择仅一条用户消息，保留原草稿且双击零重复', () async {
    expect(h.w.chat!.state.choices, isEmpty);
    await h.seedChoices();
    expect(h.w.chat!.state.choices.length, 2);
    final choice = h.w.chat!.state.choices.first;
    h.w.updateDraft('未发送的原草稿');
    await Future.wait([h.w.choose(choice), h.w.choose(choice)]);
    expect(h.bodies.length, 2);
    expect(await h.userMessages(), ['产生真实选项', '【选择：推开门】']);
    expect(h.w.draft, '未发送的原草稿');
    await h.w.chat!.choose(choice);
    expect(h.bodies.length, 2, reason: '新一轮即使文本相同，旧快照也失效');
    expect(h.w.chat!.state.feedback!.message, contains('失效'));
  });
  test('自造或复制Map不是当前真实choices，无请求或草稿修改', () async {
    await h.seedChoices();
    final actual = h.w.chat!.state.choices.first;
    h.w.updateDraft('保留');
    await h.w.chat!.choose(Map.of(actual));
    await h.w.chat!.choose({'text': '前端虚构'});
    expect(h.bodies.length, 1);
    expect(h.w.draft, '保留');
    expect((await h.userMessages()).length, 1);
    expect(h.w.chat!.state.choices, isNotEmpty);
  });
  test('真实生成中拒绝旧choice，停止及迟到ChoicesEvent不留下可发送选项', () async {
    await h.seedChoices();
    final old = h.w.chat!.state.choices.first;
    h.hold = Completer<void>();
    h.arrived = Completer<void>();
    h.w.updateDraft('第二轮');
    final send = h.w.send();
    await h.arrived!.future;
    await h.w.choose(old);
    expect(h.bodies.length, 2);
    expect(h.w.chat!.state.canChoose, isFalse);
    h.w.chat!.stop();
    h.gateway.callbacks.last(ChoicesEvent([
      {'text': '停止后的迟到事件'}
    ]));
    expect(h.w.chat!.state.choices, isEmpty);
    h.hold!.complete();
    await send;
    expect(h.w.chat!.state.choices, isEmpty);
    await h.w.choose(old);
    expect(h.bodies.length, 2);
  });
  test('自动等待拒绝并清除旧选项，不隐式暂停自动', () async {
    await h.seedChoices();
    final old = h.w.chat!.state.choices.first;
    h.w.chat!.toggleAutoMode();
    await h.w.chat!.choose(old);
    expect(h.w.chat!.state.autoMode, isTrue);
    expect(h.w.chat!.state.choices, isEmpty);
    expect(h.bodies.length, 1);
    h.w.chat!.stop();
  });
  test('当前真实故事线已切换，旧choice在业务层核实后拒绝', () async {
    await h.seedChoices();
    final old = h.w.chat!.state.choices.first;
    final before = await h.userMessages();
    final line = await h.api.createStoryLineInSession(h.sid, '另线');
    await h.api.switchStoryLineInSession(h.sid, line);
    await h.w.choose(old);
    expect(await h.userMessages(), before);
    expect(h.bodies.length, 1);
    expect(h.w.chat!.state.feedback!.error, isTrue);
  });
  test('重写产生新choices，Swipe历史版本后旧选项清除且不可复用', () async {
    await h.seedChoices();
    final old = h.w.chat!.state.choices.first;
    await h.w.chat!.regenerate(h.w.chat!.state.lastAiMessage!);
    expect(h.bodies.length, 2);
    expect(h.w.chat!.state.choices, isNotEmpty);
    final current = h.w.chat!.state.choices.first;
    await h.w.chat!.choose(old);
    expect(h.bodies.length, 2);
    await h.w.chat!.swipeLeft(h.w.chat!.state.lastAiMessage!);
    expect(h.w.chat!.state.choices, isEmpty);
    await h.w.choose(current);
    expect(h.bodies.length, 2);
    expect((await h.userMessages()).length, 1);
  });
  test('选择HTTP失败保留草稿并清除已消费选项，现有重试不重复保存用户', () async {
    await h.seedChoices();
    final old = h.w.chat!.state.choices.first;
    h.w.updateDraft('下一句草稿');
    h.failHttp = true;
    await h.w.choose(old);
    expect(h.w.chat!.state.feedback!.error, isTrue);
    expect(h.w.chat!.state.choices, isEmpty);
    expect(h.w.draft, '下一句草稿');
    final count = (await h.userMessages()).length;
    expect((await h.userMessages()).where((s) => s == '【选择：推开门】'), isEmpty);
    await h.w.choose(old);
    expect((await h.userMessages()).length, count);
    h.failHttp = false;
    await h.w.chat!.retry();
    expect((await h.userMessages()).length, count + 1);
    expect((await h.userMessages()).where((s) => s == '【选择：推开门】').length, 1);
  });
  test('已提交回执未知进入M2-3核实，不再点击或自动重放；真实SQLite仅一条选择', () async {
    await h.seedChoices();
    final choice = h.w.chat!.state.choices.first;
    h.gateway.unknownNext = true;
    await h.w.choose(choice);
    expect(h.w.chat!.state.awaitingConfirmation, isTrue);
    expect((await h.userMessages()).where((s) => s == '【选择：推开门】').length, 1);
    await h.w.chat!.choose(choice);
    expect(h.bodies.length, 2);
    h.gateway.resolve = true;
    await h.w.chat!.retry();
    expect(h.w.chat!.state.awaitingConfirmation, isFalse);
    expect(h.bodies.length, 2);
    expect(h.w.chat!.state.choices, isEmpty);
  });
  test('刷新同线及文件库重开都不恢复临时choices，旧Controller不能再发送', () async {
    await h.seedChoices();
    final old = h.w.chat!.state.choices.first;
    await h.w.chat!.refresh();
    expect(h.w.chat!.state.choices, isEmpty);
    await h.w.choose(old);
    expect(h.bodies.length, 1);
    final controller = h.w.chat!;
    h.w.dispose();
    await Engine.instance.db.close();
    Engine.reset();
    await Engine.initForTesting(filePath: '${h.dir.path}/choices.db');
    h.api = legacyChatApi(Engine.instance.db);
    await h.open();
    expect(h.w.chat!.state.choices, isEmpty);
    await controller.choose(old);
    await h.w.choose(old);
    expect(h.bodies.length, 1);
  });
  test('回复ID相同但正文被带外修改，旧选项仍须拒绝', () async {
    await h.seedChoices();
    final choice = h.w.chat!.state.choices.first;
    final reply = h.w.chat!.state.lastAiMessage!;
    await (Engine.instance.db.update(Engine.instance.db.messages)
          ..where((m) => m.id.equals(reply.messageId!)))
        .write(const MessagesCompanion(content: Value('M26C 带外改变的回复')));
    await h.w.choose(choice);
    expect(h.bodies.length, 1);
    expect((await h.userMessages()).length, 1);
    expect(h.w.chat!.state.feedback!.error, isTrue);
    expect(h.w.chat!.state.lastAiMessage!.content, 'M26C 带外改变的回复');
  });
}
