import '../core/services/key_store.dart';

enum ThemeModePreference { system, light, dark }

// Stored IDs are compatibility data, not a palette implementation.
enum ThemeColorPreset { theatre, indigo, blue, green, pink, orange }

class KeyStoreTheme {
  static final Map<String, Future<void>> _choicePending = {};

  // Each preference keeps write + readback in order, including across routes.
  static Future<void> _writeChoice(String key, String value) {
    Future<void> persist() async {
      await KeyStore.writePref(key, value);
      if (await KeyStore.readPref(key) != value) {
        throw StateError('$key was not persisted');
      }
    }

    final previous = _choicePending[key];
    final operation = previous == null
        ? persist()
        : previous.then((_) => persist(),
            onError: (Object _, StackTrace __) => persist());
    late final Future<void> queued;
    queued = operation.whenComplete(() {
      if (identical(_choicePending[key], queued)) _choicePending.remove(key);
    });
    _choicePending[key] = queued;
    return queued;
  }

  // 字号属于全局偏好。返回后重进页面也必须与旧页面的写入按序执行。
  static Future<void>? _textScalePending;

  static Future<ThemeModePreference> readMode() async {
    final v = await KeyStore.readPref('theme_mode');
    return switch (v) {
      'light' => ThemeModePreference.light,
      'dark' => ThemeModePreference.dark,
      // M1 P0-1：未设置过（空串）默认深色。'system' 必须显式存储（见
      // writeMode），否则用户显式选的「跟随系统」会被默认值吞掉。
      '' => ThemeModePreference.dark,
      _ => ThemeModePreference.system,
    };
  }

  static Future<void> writeMode(ThemeModePreference m) => _writeChoice(
      'theme_mode',
      switch (m) {
        ThemeModePreference.light => 'light',
        ThemeModePreference.dark => 'dark',
        // 原为 ''（删除键），与「未设置」无法区分；改存字面量 'system'。
        ThemeModePreference.system => 'system',
      });

  static Future<ThemeColorPreset> readPreset() async {
    final v = await KeyStore.readPref('theme_color');
    return ThemeColorPreset.values.firstWhere(
      (p) => p.name == v,
      // Legacy identifier only; the replacement UI defines its own palette.
      orElse: () => ThemeColorPreset.theatre,
    );
  }

  static Future<void> writePreset(ThemeColorPreset p) =>
      _writeChoice('theme_color', p.name);

  static Future<double> readTextScale() async {
    final v = await KeyStore.readPref('theme_text_scale');
    final d = double.tryParse(v);
    return (d == null || d <= 0) ? 1.0 : d;
  }

  static Future<void> writeTextScale(double s) {
    final encoded = s.toString();
    Future<void> persist() async {
      await KeyStore.writePref('theme_text_scale', encoded);
      if (await KeyStore.readPref('theme_text_scale') != encoded) {
        throw StateError('text scale was not persisted');
      }
    }

    final previous = _textScalePending;
    final operation = previous == null
        ? persist()
        : previous.then((_) => persist(),
            onError: (Object _, StackTrace __) => persist());
    late final Future<void> queued;
    queued = operation.whenComplete(() {
      if (identical(_textScalePending, queued)) _textScalePending = null;
    });
    _textScalePending = queued;
    return queued;
  }
}
