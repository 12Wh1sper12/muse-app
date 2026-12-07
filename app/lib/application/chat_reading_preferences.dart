import 'dart:convert';
import '../core/services/key_store.dart';
import 'observable.dart';

class ChatReadingValue {
  final double factor;
  final bool plain;
  const ChatReadingValue({this.factor = 1, this.plain = false});
  ChatReadingValue copyWith({double? factor, bool? plain}) => ChatReadingValue(
      factor: factor ?? this.factor, plain: plain ?? this.plain);
  String encode() =>
      jsonEncode({'version': 1, 'factor': factor, 'plain': plain});
  static ChatReadingValue decode(String raw) {
    final value = jsonDecode(raw);
    if (value is! Map ||
        value['version'] != 1 ||
        value['factor'] is! num ||
        value['plain'] is! bool ||
        !const [1.0, 1.25, 1.5].contains(value['factor'])) {
      throw const FormatException('Invalid chat reading preference');
    }
    return ChatReadingValue(
        factor: (value['factor'] as num).toDouble(),
        plain: value['plain'] as bool);
  }
}

class ReadingSaveReceipt {
  final bool verified;
  final String message;
  const ReadingSaveReceipt(this.verified, this.message);
}

/// Global reading preferences only. Queue writes by key across instances;
/// KeyStore swallowing an error never substitutes for actual readback proof.
class ChatReadingPreferences extends ObservableState {
  static final shared = ChatReadingPreferences();
  static final _tails = <String, Future<void>>{};
  final String key;
  final Future<String> Function() read;
  final Future<void> Function(String) write;
  ChatReadingValue value = const ChatReadingValue();
  bool loading = true;
  int pending = 0, _revision = 0, _loadEpoch = 0;
  String? loadNotice;
  ChatReadingPreferences(
      {this.key = 'chat_reading',
      Future<String> Function()? read,
      Future<void> Function(String)? write})
      : read = read ?? (() => KeyStore.readPref(key)),
        write = write ?? ((raw) => KeyStore.writePref(key, raw));
  Future<void> load() async {
    final revision = _revision;
    final epoch = ++_loadEpoch;
    loading = true;
    notifyListeners();
    var loaded = const ChatReadingValue();
    String? warning;
    try {
      await _tails[key];
      final raw = await read();
      if (raw.isNotEmpty) loaded = ChatReadingValue.decode(raw);
    } catch (_) {
      warning = '阅读偏好暂不可用或格式损坏，已使用安全默认值；原存储未改写。';
    }
    if (revision == _revision && epoch == _loadEpoch) {
      value = loaded;
      loadNotice = warning;
      loading = false;
      notifyListeners();
    }
  }

  Future<ReadingSaveReceipt> save(ChatReadingValue desired) {
    if (!const [1.0, 1.25, 1.5].contains(desired.factor)) {
      return Future.value(const ReadingSaveReceipt(false, '字号值无效，未保存。'));
    }
    ++_revision;
    pending++;
    loading = false;
    notifyListeners();
    Future<ReadingSaveReceipt> persist() async {
      var lost = false;
      try {
        await write(desired.encode());
      } catch (_) {
        lost = true;
      }
      try {
        if (await read() != desired.encode()) {
          throw StateError('unverified preference');
        }
        value = desired;
        loadNotice = null;
        notifyListeners();
        return ReadingSaveReceipt(
            true, lost ? '写入回执异常，已重新读取确认全局阅读偏好。' : '全局阅读偏好已保存并重新读取确认。');
      } catch (_) {
        return const ReadingSaveReceipt(false, '阅读偏好保存尚未核实；当前仍使用上次确认值，请明确重试。');
      }
    }

    final previous = _tails[key];
    final operation = previous == null
        ? persist()
        : previous.then((_) => persist(),
            onError: (Object _, StackTrace __) => persist());
    late Future<void> tail;
    tail = operation.then<void>((_) {}).whenComplete(() {
      if (identical(_tails[key], tail)) _tails.remove(key);
    });
    _tails[key] = tail;
    return operation.whenComplete(() {
      pending--;
      notifyListeners();
    });
  }
}
