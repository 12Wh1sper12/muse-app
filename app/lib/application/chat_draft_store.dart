/// Chat 草稿持久化契约（M2-2）。
///
/// 纯 Dart：无 Flutter SDK、无 dart:io。文件 IO 只在
/// `chat_draft_file_store.dart` 适配器；本文件定义作用域身份、记录结构、
/// 存储契约与受控内存实现（Fake / 测试 / 无持久化环境降级）。
///
/// 语义要点（与已批准设计一致）：
/// - 正式会话草稿按 `sessionId＋storyLineId` 隔离，开场预览按 `cardId` 隔离。
/// - 记录带单调 `editSerial`；迟到的旧序号写不得覆盖新内容，
///   更不得在 clear 之后按旧序号重建文件（删除不被迟到保存复活）。
/// - 组合区（composing）是 IME 活动状态，永不落盘；只存已确认文本与光标。
/// - 存储失败不清除调用方内存草稿：save 的 Future 以错误结束，由调用方处置。
/// - 任何日志路径都不得输出草稿正文。
library;

/// 草稿作用域身份。`key` 是进程内的稳定逻辑键；文件名编码由适配器负责。
sealed class ChatDraftScope {
  const ChatDraftScope();

  String get kind;

  /// 逻辑键：`formal:<sessionId>:<storyLineId>` / `preview:<cardId>`。
  String get key;
}

/// 正式会话草稿：会话内每条故事线独立。
final class FormalDraftScope extends ChatDraftScope {
  final String sessionId;
  final String storyLineId;
  const FormalDraftScope({required this.sessionId, required this.storyLineId});

  @override
  String get kind => 'formal';

  @override
  String get key => 'formal:$sessionId:$storyLineId';

  @override
  bool operator ==(Object other) =>
      other is FormalDraftScope &&
      other.sessionId == sessionId &&
      other.storyLineId == storyLineId;

  @override
  int get hashCode => Object.hash('formal', sessionId, storyLineId);
}

/// 开场预览草稿：同一角色卡的多开场切换共享同一份预览草稿。
final class PreviewDraftScope extends ChatDraftScope {
  final String cardId;
  const PreviewDraftScope({required this.cardId});

  @override
  String get kind => 'preview';

  @override
  String get key => 'preview:$cardId';

  @override
  bool operator ==(Object other) =>
      other is PreviewDraftScope && other.cardId == cardId;

  @override
  int get hashCode => Object.hash('preview', cardId);
}

/// 一份已确认的草稿记录。selection 允许为 null（未记录）；恢复方负责
/// 夹取到文本范围内。composing 永不出现在记录里。
final class ChatDraftRecord {
  static const int schemaVersion = 1;
  final ChatDraftScope scope;
  final String text;
  final int? selectionBase;
  final int? selectionExtent;
  final int editSerial;
  final DateTime updatedAt;

  const ChatDraftRecord({
    required this.scope,
    required this.text,
    this.selectionBase,
    this.selectionExtent,
    required this.editSerial,
    required this.updatedAt,
  });
}

/// 一次 save 的结果。failed 以 Future 错误表达，不进入本枚举。
enum ChatDraftSaveOutcome {
  /// 记录已确认落盘（tmp+rename 完成）。
  committed,

  /// 该写被序号/代际闸门作废（更新的版本已存在或已清除）；
  /// 调用方不得据此认定“当前版本已保存”。
  superseded,
}

/// load 结果：`record == null && corrupted == false` 表示该作用域没有草稿；
/// `corrupted == true` 表示原文件无法解析或版本不识别，已按约定保留原文件
/// （改名留证），本次按无草稿进入。
final class ChatDraftLoad {
  final ChatDraftRecord? record;
  final bool corrupted;

  /// Process-local lower bound, including clears whose file no longer exists.
  /// Never serialized into the v1 draft JSON.
  final int serialFloor;
  const ChatDraftLoad(
      {this.record, this.corrupted = false, this.serialFloor = 0});
}

/// Chat 草稿存储契约。实现必须：
/// - 同一作用域串行执行 save/clear（FIFO），保证后发生的编辑后落盘；
/// - 丢弃 `editSerial <= 该作用域清除水位` 的 save（删除不被迟到旧写复活）；
/// - 不在日志或错误信息中包含草稿正文。
abstract interface class ChatDraftStore {
  Future<ChatDraftLoad> load(ChatDraftScope scope);

  /// 入队一次保存；Future 在该次写入确认落盘（committed）或被闸门
  /// 作废（superseded）后完成，IO 失败以错误结束。
  Future<ChatDraftSaveOutcome> save(ChatDraftRecord record);

  /// 清除一个作用域；[serial] 是触发清除的编辑序号水位。
  Future<void> clear(ChatDraftScope scope, {required int serial});

  /// 删除会话时清除其全部故事线草稿。
  Future<void> clearSession(String sessionId, {required int serial});

  /// 删除角色资料时清除其预览草稿。
  Future<void> clearCard(String cardId, {required int serial});

  /// 用户清理 / 备份整体恢复后的全量清除。
  /// 整体清除以“代际”作废所有先前入队的写；清除后的新编辑照常落盘。
  Future<void> clearAll();

  /// 等待全部在途写完成（测试、退出与验收用）。
  Future<void> flush();
}

/// 序号闸门：清除水位、已写入序号与作用域串行队列的共享实现。
/// 内存实现与文件适配器都必须经过它，保证“迟到旧写不复活”语义一致。
class DraftSerialGate {
  final _scopeWatermark = <String, int>{};
  final _sessionWatermark = <String, int>{};
  final _cardWatermark = <String, int>{};
  final _lastWritten = <String, int>{};

  /// 整体清除代际：clearAll 使所有先前入队的写在执行时作废，
  /// 而清除之后的新编辑（新代际）照常落盘。与序号水位互不干扰。
  int _generation = 0;
  final _queues = <String, Future<void>>{};

  int get generation => _generation;

  int serialFloor(ChatDraftScope scope, {int recordSerial = 0}) {
    var floor = recordSerial;
    for (final value in [
      _scopeWatermark[scope.key] ?? 0,
      _lastWritten[scope.key] ?? 0,
      if (scope is FormalDraftScope) _sessionWatermark[scope.sessionId] ?? 0,
      if (scope is PreviewDraftScope) _cardWatermark[scope.cardId] ?? 0,
    ]) {
      if (value > floor) floor = value;
    }
    return floor;
  }

  bool newerWritten(ChatDraftScope scope, int serial) =>
      (_lastWritten[scope.key] ?? 0) > serial;

  /// 该序号的写是否被清除水位或更早的已落盘序号拦截。
  bool gated(ChatDraftScope scope, int serial) {
    final exact = _scopeWatermark[scope.key] ?? 0;
    final bySession = scope is FormalDraftScope
        ? (_sessionWatermark[scope.sessionId] ?? 0)
        : 0;
    final byCard =
        scope is PreviewDraftScope ? (_cardWatermark[scope.cardId] ?? 0) : 0;
    return serial <= exact ||
        serial <= bySession ||
        serial <= byCard ||
        serial < (_lastWritten[scope.key] ?? 0);
  }

  /// 一次写确认落盘后登记；被闸门拦截的写不得登记。
  void markWritten(ChatDraftScope scope, int serial) =>
      _raise(_lastWritten, scope.key, serial);

  void markScopeCleared(ChatDraftScope scope, int serial) =>
      _raise(_scopeWatermark, scope.key, serial);

  void markSessionCleared(String sessionId, int serial) =>
      _raise(_sessionWatermark, sessionId, serial);

  void markCardCleared(String cardId, int serial) =>
      _raise(_cardWatermark, cardId, serial);

  void advanceGeneration() => _generation++;

  /// 整体清除：代际前移并重置全部作用域历史（水位/已写序号），
  /// 使清除后的新工作区可以从任意低序号重新开始落盘。
  void resetForWipe() {
    _scopeWatermark.clear();
    _sessionWatermark.clear();
    _cardWatermark.clear();
    _lastWritten.clear();
    _generation++;
  }

  void _raise(Map<String, int> map, String key, int serial) {
    if (serial > (map[key] ?? 0)) map[key] = serial;
  }

  /// 同一作用域 FIFO 执行；异常沿队列传播给对应调用方，不阻塞后续操作。
  Future<T> enqueue<T>(String key, Future<T> Function() operation) {
    final previous = _queues[key] ?? Future<void>.value();
    final result = previous.then((_) => operation());
    _queues[key] =
        result.then<void>((_) {}, onError: (Object error, StackTrace trace) {});
    final tail = _queues[key]!;
    // 队列空转后回收，避免长期运行的进程积累键。
    // ignore: unawaited_futures
    tail.whenComplete(() {
      if (identical(_queues[key], tail)) _queues.remove(key);
    });
    return result;
  }

  /// 等待全部在途操作完成。
  Future<void> drain() async {
    while (_queues.isNotEmpty) {
      final pending = List<Future<void>>.of(_queues.values);
      await Future.wait(pending);
    }
  }
}

/// 受控内存实现：Fake / 测试 / 沙箱环境使用。语义与文件适配器一致。
class MemoryChatDraftStore implements ChatDraftStore {
  final DraftSerialGate _gate = DraftSerialGate();
  final _records = <String, ChatDraftRecord>{};
  final _corruptKeys = <String>{};
  int _corruptEvents = 0;

  /// 测试观测：累计收到的损坏读取次数。
  int get corruptEvents => _corruptEvents;

  /// 测试注入：把某作用域标记为损坏（模拟磁盘上的坏文件）。
  /// 该作用域的下次 load 返回 corrupted；再次保存后恢复正常。
  void injectCorruption(ChatDraftScope scope) {
    _records.remove(scope.key);
    _corruptKeys.add(scope.key);
  }

  @override
  Future<ChatDraftLoad> load(ChatDraftScope scope) =>
      _gate.enqueue(scope.key, () async {
        if (_corruptKeys.contains(scope.key)) {
          _corruptEvents++;
          return ChatDraftLoad(
              corrupted: true, serialFloor: _gate.serialFloor(scope));
        }
        final record = _records[scope.key];
        return ChatDraftLoad(
            record: record,
            serialFloor: _gate.serialFloor(scope,
                recordSerial: record?.editSerial ?? 0));
      });

  @override
  Future<ChatDraftSaveOutcome> save(ChatDraftRecord record) {
    final generation = _gate.generation;
    return _gate.enqueue(record.scope.key, () async {
      if (generation != _gate.generation) {
        return ChatDraftSaveOutcome.superseded;
      }
      if (_gate.gated(record.scope, record.editSerial)) {
        return ChatDraftSaveOutcome.superseded;
      }
      _corruptKeys.remove(record.scope.key);
      _records[record.scope.key] = record;
      _gate.markWritten(record.scope, record.editSerial);
      return ChatDraftSaveOutcome.committed;
    });
  }

  @override
  Future<void> clear(ChatDraftScope scope, {required int serial}) {
    final generation = _gate.generation;
    return _gate.enqueue(scope.key, () async {
      if (generation != _gate.generation ||
          _gate.newerWritten(scope, serial) ||
          (_records[scope.key]?.editSerial ?? 0) > serial) {
        return;
      }
      _gate.markScopeCleared(scope, serial);
      _records.remove(scope.key);
    });
  }

  @override
  Future<void> clearSession(String sessionId, {required int serial}) {
    return _gate.enqueue('formal:$sessionId', () async {
      _gate.markSessionCleared(sessionId, serial);
      _records.removeWhere((key, record) =>
          record.scope is FormalDraftScope &&
          (record.scope as FormalDraftScope).sessionId == sessionId);
    });
  }

  @override
  Future<void> clearCard(String cardId, {required int serial}) {
    return _gate.enqueue('preview:$cardId', () async {
      _gate.markCardCleared(cardId, serial);
      _records.removeWhere((key, record) =>
          record.scope is PreviewDraftScope &&
          (record.scope as PreviewDraftScope).cardId == cardId);
    });
  }

  @override
  Future<void> clearAll() async {
    _gate.resetForWipe();
    _records.clear();
    await _gate.drain();
  }

  @override
  Future<void> flush() => _gate.drain();
}
