import 'dart:async';

/// Business state notifications. No Flutter lifecycle or widget dependency.
class ObservableState {
  final List<void Function()> _listeners = [];
  bool _closed = false;

  void addListener(void Function() listener) {
    if (_closed) throw StateError('State has been disposed');
    _listeners.add(listener);
  }

  void removeListener(void Function() listener) => _listeners.remove(listener);

  void notifyListeners() {
    if (_closed) return;
    for (final listener in List<void Function()>.of(_listeners)) {
      if (_closed) break;
      if (!_listeners.contains(listener)) continue;
      try {
        listener();
      } catch (error, stack) {
        Zone.current.handleUncaughtError(error, stack);
      }
    }
  }

  void dispose() {
    _closed = true;
    _listeners.clear();
  }
}

class ObservableValue<T> extends ObservableState {
  ObservableValue(this._value);
  T _value;
  T get value => _value;
  set value(T value) {
    if (_value == value) return;
    _value = value;
    notifyListeners();
  }
}

bool listEquals<T>(List<T>? a, List<T>? b) {
  if (identical(a, b)) return true;
  if (a == null || b == null || a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool mapEquals<K, V>(Map<K, V>? a, Map<K, V>? b) {
  if (identical(a, b)) return true;
  if (a == null || b == null || a.length != b.length) return false;
  return a.entries.every((e) => b.containsKey(e.key) && b[e.key] == e.value);
}
