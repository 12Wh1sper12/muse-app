// 引擎单例：UI 层访问本地数据库的唯一入口。
//
// 离线架构：全部数据存 drift（本地 SQLite），无服务器。
// UI 通过 Engine.instance.db 访问数据库，聊天通过 GenerationEvents 订阅。
library;

import 'dart:async';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:drift/native.dart';

import 'db/app_database.dart';
import 'turn_repository.dart';

/// 全局引擎单例。
class Engine {
  static Engine? _instance;
  static Future<void> _closeQueue = Future<void>.value();

  /// 应用数据库（延迟初始化）。
  AppDatabase db;

  Engine._(this.db);

  /// 获取单例。
  static Engine get instance => _instance ??= Engine._(AppDatabase());

  /// 显式初始化（应用启动时调用）。
  static Future<Engine> init() async {
    await _waitForPreviousClose();
    final engine = Engine._(AppDatabase());
    // 触发数据库初始化（验证连接）
    await engine.db.customSelect('SELECT 1').get();
    await _recoverJournal(engine);
    _instance = engine;
    return engine;
  }

  /// 测试用：用内存库初始化，避免 path_provider 依赖。
  /// 传入 [filePath] 时改用独立文件库（M2-2 验收专用持久库），不触用户 muse.db。
  static Future<Engine> initForTesting({String? filePath}) async {
    await _waitForPreviousClose();
    final engine = Engine._(filePath == null
        ? AppDatabase.forTesting(NativeDatabase.memory())
        : AppDatabase.forTesting(
            NativeDatabase.createInBackground(File(filePath))));
    await engine.db.customSelect('SELECT 1').get();
    await _recoverJournal(engine);
    _instance = engine;
    return engine;
  }

  /// 测试用：重置单例。
  ///
  /// The close is queued and awaited by the next init. This keeps existing
  /// synchronous test tearDown calls safe without leaking a NativeDatabase
  /// handle or racing the next in-memory database.
  static void reset() {
    final previous = _instance;
    _instance = null;
    if (previous == null) return;
    _closeQueue = _closeQueue.then<void>((_) => previous.db.close()).catchError(
          (_) {},
        );
  }

  static Future<void> _waitForPreviousClose() async {
    final pending = _closeQueue;
    try {
      await pending;
    } finally {
      if (identical(_closeQueue, pending)) {
        _closeQueue = Future<void>.value();
      }
    }
  }

  static Future<void> _recoverJournal(Engine engine) async {
    try {
      final report = await TurnRepository(engine.db)
          .recoverOnStartup(abandonUnexpired: false);
      if (report.changed) {
        developer.log(
          'TurnRun startup recovery: $report',
          name: 'muse.turn_repository',
        );
      }
    } catch (error, stackTrace) {
      // Opening the database remains available even if a corrupt journal row
      // needs manual diagnosis. Recovery never guesses a commit on failure.
      developer.log(
        'TurnRun startup recovery failed closed: $error',
        name: 'muse.turn_repository',
        level: 1000,
        error: error,
        stackTrace: stackTrace,
      );
    }
  }
}
