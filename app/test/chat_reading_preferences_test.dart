import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/application/chat_reading_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late Map<String, String> secure;
  late bool failBefore, failAfter;
  setUp(() {
    secure = {'pref_chat_style': 'C_THEME_UNTOUCHED'};
    failBefore = false;
    failAfter = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments as Map;
      final key = args['key'] as String;
      if (call.method == 'read') return secure[key];
      if (call.method == 'write') {
        if (failBefore) throw PlatformException(code: 'before write');
        secure[key] = args['value'] as String;
        if (failAfter) throw PlatformException(code: 'after write');
      }
      return null;
    });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });
  test('真实KeyStore字号及纯文本保存回读，新实例冷加载恢复且不碰chat_style', () async {
    final store = ChatReadingPreferences();
    await store.load();
    expect(store.value.factor, 1);
    expect(store.value.plain, isFalse);
    expect(
        (await store.save(const ChatReadingValue(factor: 1.25, plain: true)))
            .verified,
        isTrue);
    final cold = ChatReadingPreferences();
    await cold.load();
    expect(cold.value.factor, 1.25);
    expect(cold.value.plain, isTrue);
    expect(secure['pref_chat_style'], 'C_THEME_UNTOUCHED');
    expect(secure.keys.toSet(), {'pref_chat_style', 'pref_chat_reading'});
  });
  test('KeyStore吞写前错误不能误报保存，最后确认值保持', () async {
    final store = ChatReadingPreferences();
    await store.load();
    failBefore = true;
    final receipt =
        await store.save(const ChatReadingValue(factor: 1.5, plain: true));
    expect(receipt.verified, isFalse);
    expect(store.value.factor, 1);
    expect(store.value.plain, isFalse);
    expect(secure.containsKey('pref_chat_reading'), isFalse);
    failBefore = false;
    expect((await store.save(const ChatReadingValue(factor: 1.5))).verified,
        isTrue);
  });
  test('KeyStore写后抛错被吞但真实值已保存，应以回读确认成功', () async {
    final store = ChatReadingPreferences();
    failAfter = true;
    expect(
        (await store.save(const ChatReadingValue(factor: 1.25, plain: true)))
            .verified,
        isTrue);
    final cold = ChatReadingPreferences();
    await cold.load();
    expect(cold.value.factor, 1.25);
    expect(cold.value.plain, isTrue);
  });
  test('显式写后回执异常与回读失败分别核实，不伪称持久化', () async {
    var raw = '', failRead = false;
    final store = ChatReadingPreferences(
        key: 'reading_receipt',
        read: () async {
          if (failRead) throw const FormatException('read unavailable');
          return raw;
        },
        write: (v) async {
          raw = v;
          throw StateError('after write');
        });
    final saved = await store.save(const ChatReadingValue(factor: 1.25));
    expect(saved.verified, isTrue);
    expect(saved.message, contains('回执异常'));
    failRead = true;
    expect((await store.save(const ChatReadingValue(factor: 1.5))).verified,
        isFalse);
    expect(store.value.factor, 1.25);
    failRead = false;
    await store.load();
    expect(store.value.factor, 1.5);
  });
  test('快速连续修改及跨实例同键串行，延迟旧写不能覆盖最新确认值', () async {
    final gate = Completer<void>();
    var raw = '';
    var writes = 0;
    final order = <double>[];
    Future<void> write(String v) async {
      writes++;
      if (writes == 1) await gate.future;
      raw = v;
      order.add(ChatReadingValue.decode(v).factor);
    }

    final first = ChatReadingPreferences(
        key: 'reading_serial', read: () async => raw, write: write);
    final second = ChatReadingPreferences(
        key: 'reading_serial', read: () async => raw, write: write);
    final a = first.save(const ChatReadingValue(factor: 1.25));
    final b = second.save(const ChatReadingValue(factor: 1));
    final c = second.save(const ChatReadingValue(factor: 1.5, plain: true));
    await Future<void>.delayed(Duration.zero);
    expect(writes, 1);
    gate.complete();
    expect((await Future.wait([a, b, c])).every((r) => r.verified), isTrue);
    expect(order, [1.25, 1, 1.5]);
    expect(ChatReadingValue.decode(raw).factor, 1.5);
    expect(second.value.plain, isTrue);
  });
  test('迟到旧加载不能覆盖之后保存的偏好', () async {
    final old = Completer<String>();
    var reads = 0, raw = '';
    final store = ChatReadingPreferences(
        key: 'reading_late',
        read: () async => ++reads == 1 ? await old.future : raw,
        write: (v) async {
          raw = v;
        });
    final loading = store.load();
    await Future<void>.delayed(Duration.zero);
    await store.save(const ChatReadingValue(factor: 1.5, plain: true));
    old.complete(const ChatReadingValue().encode());
    await loading;
    expect(store.value.factor, 1.5);
    expect(store.value.plain, isTrue);
  });
  test('损坏JSON、未知版本、非法值安全默认；不自动覆盖原件', () async {
    for (final raw in [
      'broken',
      'null',
      '[]',
      '{"version":2,"factor":1.5,"plain":true}',
      '{"version":1,"factor":999,"plain":true}'
    ]) {
      var writes = 0;
      final store = ChatReadingPreferences(
          key: 'reading_corrupt',
          read: () async => raw,
          write: (_) async {
            writes++;
          });
      await store.load();
      expect(store.value.factor, 1);
      expect(store.value.plain, isFalse);
      expect(store.loadNotice, isNotNull);
      expect(writes, 0);
    }
  });
  test('非法字号拒绝且未写临时输入或IME状态', () async {
    var writes = 0;
    final store = ChatReadingPreferences(
        key: 'reading_invalid',
        read: () async => '',
        write: (_) async {
          writes++;
        });
    expect(
        (await store.save(const ChatReadingValue(factor: double.nan))).verified,
        isFalse);
    expect(writes, 0);
    expect(const ChatReadingValue(factor: 1.5, plain: true).encode(),
        '{"version":1,"factor":1.5,"plain":true}');
  });
}
