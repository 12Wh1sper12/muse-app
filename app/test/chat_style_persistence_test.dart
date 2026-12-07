import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/application/reading_preferences.dart';

const _channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final values = <String, String>{};
  var failWrites = false;
  var failReads = false;
  Completer<void>? holdWrite;
  Completer<void>? writeEntered;
  const changed = ChatStyle(
    fontSize: 17,
    lineHeight: 2,
    bubbleRadius: 20,
    maxWidthRatio: 0.9,
  );

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
      final args = (call.arguments as Map).cast<String, dynamic>();
      final key = args['key'] as String;
      if (call.method == 'read') {
        if (failReads) throw PlatformException(code: 'read-failed');
        return values[key];
      }
      if (call.method == 'write') {
        if (failWrites) throw PlatformException(code: 'write-failed');
        final barrier = holdWrite;
        holdWrite = null;
        if (barrier != null) {
          writeEntered?.complete();
          await barrier.future;
        }
        values[key] = args['value'] as String;
      }
      return null;
    });
  });

  tearDown(() {
    values.clear();
    failWrites = false;
    failReads = false;
    holdWrite = null;
    writeEntered = null;
    saveChatStyle(const ChatStyle());
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  test('preview alone does not write; saved style survives notifier reset',
      () async {
    saveChatStyle(changed);
    expect(values, isEmpty);
    await ChatStyleStore.save(changed);
    saveChatStyle(const ChatStyle());
    await ChatStyleStore.load();
    expect(chatStyleNotifier.value.fontSize, 17);
    expect(chatStyleNotifier.value.lineHeight, 2);
    expect(chatStyleNotifier.value.bubbleRadius, 20);
    expect(chatStyleNotifier.value.maxWidthRatio, 0.9);
  });

  test('write failure preserves preview and allows the same style to retry',
      () async {
    await ChatStyleStore.save(const ChatStyle());
    final before = values['pref_chat_style'];
    saveChatStyle(changed);
    failWrites = true;
    await expectLater(ChatStyleStore.save(changed), throwsStateError);
    expect(values['pref_chat_style'], before);
    expect(chatStyleNotifier.value, same(changed));
    failWrites = false;
    await ChatStyleStore.save(changed);
    saveChatStyle(const ChatStyle());
    await ChatStyleStore.load();
    expect(chatStyleNotifier.value.lineHeight, 2);
  });

  test('read verification failure is reported and subsequent retry succeeds',
      () async {
    failReads = true;
    await expectLater(ChatStyleStore.save(changed), throwsStateError);
    failReads = false;
    await ChatStyleStore.save(changed);
    await ChatStyleStore.load();
    expect(chatStyleNotifier.value.bubbleRadius, 20);
  });

  test('overlapping saves persist the final complete style', () async {
    final barrier = Completer<void>();
    holdWrite = barrier;
    writeEntered = Completer<void>();
    final first = ChatStyleStore.save(changed);
    final last = ChatStyleStore.save(changed.copyWith(maxWidthRatio: 0.5));
    await writeEntered!.future;
    expect(values, isEmpty);
    barrier.complete();
    await Future.wait([first, last]);
    await ChatStyleStore.load();
    expect(chatStyleNotifier.value.lineHeight, 2);
    expect(chatStyleNotifier.value.bubbleRadius, 20);
    expect(chatStyleNotifier.value.maxWidthRatio, 0.5);
  });

  test('missing, malformed or unknown-version preferences safely use defaults',
      () async {
    for (final encoded in [
      '',
      'broken',
      '[]',
      '{"version":99,"lineHeight":2}'
    ]) {
      values['pref_chat_style'] = encoded;
      saveChatStyle(changed);
      await ChatStyleStore.load();
      expect(chatStyleNotifier.value.lineHeight, 1.6);
      expect(chatStyleNotifier.value.maxWidthRatio, 0.78);
      expect(values['pref_chat_style'], encoded);
    }
  });

  test('out-of-range values cannot break slider constraints on startup',
      () async {
    values['pref_chat_style'] = jsonEncode({
      'version': 1,
      'fontSize': 'bad',
      'lineHeight': 99,
      'bubbleRadius': -3,
      'maxWidthRatio': 0.1,
    });
    await ChatStyleStore.load();
    expect(chatStyleNotifier.value.fontSize, 16);
    expect(chatStyleNotifier.value.lineHeight, 2.5);
    expect(chatStyleNotifier.value.bubbleRadius, 0);
    expect(chatStyleNotifier.value.maxWidthRatio, 0.5);
  });
}
