// 测试用唯一 ID：时间戳 + 进程内自增计数。
// 纯时间戳在同一微秒内创建两个实体会撞 UNIQUE 约束
// （generation_handler_test 的跨会话记忆用例曾因此间歇失败）。
int _seq = 0;
String testId(String prefix) =>
    '${prefix}_${DateTime.now().microsecondsSinceEpoch}_${_seq++}';
