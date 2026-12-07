import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/core/llm/chat_params.dart';
import 'package:muse_app/core/presets.dart';

void main() {
  test('无效已知类型沿用空已知参数回落，未知JSON仍不丢失', () {
    final p =
        ChatParams.fromJson('{"temperature":"bad","future":{"v":[null,1]}}');
    expect(p.temperature, isNull);
    expect(p.reasoning, isNull);
    expect(jsonDecode(p.copyWith(topP: 0.8).toJson()), {
      'top_p': 0.8,
      'future': {
        'v': [null, 1]
      }
    });
  });
  test('const、旧空JSON及缺省/无效已知枚举语义兼容', () {
    const p = ChatParams();
    expect(identical(p, const ChatParams()), isTrue);
    expect(p.toJson(), '{}');
    for (final s in [null, '', '{}', 'invalid']) {
      expect(ChatParams.fromJson(s).isEmpty, isTrue);
    }
    final legacy = ChatParams.fromJson('{"temperature":0.7}');
    expect(legacy.reasoning, ReasoningLevel.off);
    expect(legacy.storyScale, StoryScale.off);
    expect(jsonDecode(legacy.toJson()),
        {'temperature': 0.7, 'reasoning': 'off', 'story_scale': 'off'});
  });
  test('未知字符串、数值、布尔、null、嵌套列表对象保持JSON值', () {
    final input = {
      'temperature': 0.4,
      'future': '保留',
      'number': 2.25,
      'flag': true,
      'null': null,
      'nested': {
        'a': [
          1,
          null,
          {'b': false, '中文': '原值'}
        ]
      }
    };
    final p = ChatParams.fromJson(jsonEncode(input));
    final out = jsonDecode(p.toJson()) as Map;
    for (final e in input.entries) {
      expect(out[e.key], e.value);
    }
    expect(jsonDecode(ChatParams.fromJson(p.toJson()).toJson()), out);
  });
  test('copyWith仅改明确字段，显式null清除，所有未知字段保持且无共享可变引用', () {
    final raw = {
      'temperature': 0.4,
      'top_p': 0.8,
      'max_tokens': 1024,
      'reasoning': 'high',
      'story_scale': 'standard',
      'context_window': 8192,
      'nested': {
        'items': [
          1,
          null,
          {'x': '初值'}
        ]
      }
    };
    final p = ChatParams.fromJson(jsonEncode(raw));
    ((raw['nested'] as Map)['items'] as List).clear();
    final copy = p.copyWith(temperature: 0.6);
    final copyJson = jsonDecode(copy.toJson()) as Map;
    expect(copyJson['nested'], {
      'items': [
        1,
        null,
        {'x': '初值'}
      ]
    });
    for (final key in [
      'top_p',
      'max_tokens',
      'reasoning',
      'story_scale',
      'context_window'
    ]) {
      expect(copyJson[key], raw[key]);
    }
    ((copyJson['nested'] as Map)['items'] as List).clear();
    expect((jsonDecode(p.toJson()) as Map)['nested'], {
      'items': [
        1,
        null,
        {'x': '初值'}
      ]
    });
    expect(
        (jsonDecode(copy.copyWith(temperature: null).toJson()) as Map)
            .containsKey('temperature'),
        isFalse);
    expect(copy.temperature, 0.6);
  });
  test('未知字段不能覆盖已知字段，applyTo只使用原已知参数', () {
    final p = ChatParams.fromJson(
        '{"temperature":0.4,"top_p":0.8,"max_tokens":333,"future":{"temperature":99}}');
    final preset = p
        .copyWith(temperature: 0.6)
        .applyTo(const Preset(temperature: 0.2, topP: 0.1, maxTokens: 100));
    expect(preset.temperature, 0.6);
    expect(preset.topP, 0.8);
    expect(preset.maxTokens, 333);
    expect((jsonDecode(p.toJson()) as Map)['future'], {'temperature': 99});
  });
  TestWidgetsFlutterBinding.ensureInitialized();
  test('真实文件SQLite保存、关闭重开、旧记录及备份导入往返保留extras', () async {
    const channel =
        MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => null);
    final dir = await Directory.systemTemp.createTemp('m26b-params-');
    try {
      await Engine.initForTesting(filePath: '${dir.path}/params.db');
      var api = ApiClient.forDatabase(Engine.instance.db);
      final card = (await api.createCard({'name': 'B1'}))['id'] as String;
      final sid =
          (await api.createSession(mode: 'single', memberIds: [card])).id;
      final p = ChatParams.fromJson(
          '{"temperature":0.3,"vendor":{"array":[null,true,3,"值"]}}');
      await api.updateChatParams(sid, p.copyWith(maxTokens: 777));
      final expected = jsonDecode((await api.getChatParams(sid)).toJson());
      final backup = await api.exportAll();
      await Engine.instance.db.close();
      Engine.reset();
      await Engine.initForTesting(filePath: '${dir.path}/params.db');
      api = ApiClient.forDatabase(Engine.instance.db);
      expect(jsonDecode((await api.getChatParams(sid)).toJson()), expected);
      await api.importAll(backup);
      expect(jsonDecode((await api.getChatParams(sid)).toJson()), expected);
      final old =
          (await api.createSession(mode: 'single', memberIds: [card])).id;
      expect((await api.getChatParams(old)).isEmpty, isTrue);
      await api.updateChatParams(old, const ChatParams(topP: 0.9));
      expect((await api.getChatParams(old)).topP, 0.9);
    } finally {
      await Engine.instance.db.close();
      Engine.reset();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      await dir.delete(recursive: true);
    }
  });
}
