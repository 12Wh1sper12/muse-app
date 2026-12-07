// Compatibility for existing persisted reading preferences; no rendering.
import 'dart:convert';

import 'observable.dart';

import '../core/services/key_store.dart';

class ChatStyle {
  final double fontSize;
  final double lineHeight;
  final double bubbleRadius;
  final double maxWidthRatio;

  const ChatStyle({
    this.fontSize = 16.0,
    this.lineHeight = 1.6,
    this.bubbleRadius = 12.0,
    this.maxWidthRatio = 0.78,
  });

  ChatStyle copyWith(
          {double? fontSize,
          double? lineHeight,
          double? bubbleRadius,
          double? maxWidthRatio}) =>
      ChatStyle(
        fontSize: fontSize ?? this.fontSize,
        lineHeight: lineHeight ?? this.lineHeight,
        bubbleRadius: bubbleRadius ?? this.bubbleRadius,
        maxWidthRatio: maxWidthRatio ?? this.maxWidthRatio,
      );
}

final chatStyleNotifier = ObservableValue<ChatStyle>(const ChatStyle());

void saveChatStyle(ChatStyle style) {
  chatStyleNotifier.value = style;
}

/// 与主题偏好共用本地存储。一次保存完整样式，避免多字段部分更新。
class ChatStyleStore {
  static Future<void>? _pending;

  static Future<void> load() async {
    final encoded = await KeyStore.readPref('chat_style');
    const defaults = ChatStyle();
    var style = defaults;
    try {
      final value = jsonDecode(encoded);
      if (value is Map && value['version'] == 1) {
        double field(String key, double fallback, double min, double max) {
          final raw = value[key];
          if (raw is! num || !raw.isFinite) return fallback;
          return raw.toDouble().clamp(min, max).toDouble();
        }

        style = ChatStyle(
          fontSize: field('fontSize', defaults.fontSize, 1, 100),
          lineHeight: field('lineHeight', defaults.lineHeight, 1, 2.5),
          bubbleRadius: field('bubbleRadius', defaults.bubbleRadius, 0, 24),
          maxWidthRatio: field('maxWidthRatio', defaults.maxWidthRatio, 0.5, 1),
        );
      }
    } on FormatException {
      // 首次启动或损坏偏好不会阻止启动，也不会改写原存储。
    }
    saveChatStyle(style);
  }

  static Future<void> save(ChatStyle style) {
    final encoded = jsonEncode({
      'version': 1,
      'fontSize': style.fontSize,
      'lineHeight': style.lineHeight,
      'bubbleRadius': style.bubbleRadius,
      'maxWidthRatio': style.maxWidthRatio,
    });
    Future<void> persist() async {
      await KeyStore.writePref('chat_style', encoded);
      if (await KeyStore.readPref('chat_style') != encoded) {
        throw StateError('chat style was not persisted');
      }
    }

    final previous = _pending;
    final operation = previous == null
        ? persist()
        : previous.then((_) => persist(),
            onError: (Object _, StackTrace __) => persist());
    late final Future<void> queued;
    queued = operation.whenComplete(() {
      if (identical(_pending, queued)) _pending = null;
    });
    // 空闲时不持有已完成 Future 或其 Zone；失败不会阻塞后续重试。
    _pending = queued;
    return queued;
  }
}
