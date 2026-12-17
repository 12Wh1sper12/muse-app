import 'package:flutter/foundation.dart';

/// Which web blocks may hold a live web view right now.
///
/// Blocks in the latest two AI messages run on their own; older ones run
/// only when the player taps "展开". At most [maxLive] web views are alive at
/// once; asking for one more stops the one used longest ago.
class WebRuntime extends ChangeNotifier {
  WebRuntime({this.maxLive = 3});

  final int maxLive;
  final _live = <Object>[];
  final _folded = <Object>{};

  bool isLive(Object key) => _live.contains(key);

  /// Whether the player folded [key] away; it then waits for "展开" even
  /// where it would run on its own.
  bool isFolded(Object key) => _folded.contains(key);

  Iterable<Object> get live => List.unmodifiable(_live);

  /// Marks [key] live (and most recently used). Returns false when it was
  /// already live.
  bool acquire(Object key) {
    _folded.remove(key);
    final had = _live.remove(key);
    _live.add(key);
    var evicted = false;
    while (_live.length > maxLive) {
      _live.removeAt(0);
      evicted = true;
    }
    if (!had || evicted) notifyListeners();
    return !had;
  }

  /// Marks [key] used, without starting it.
  void touch(Object key) {
    if (_live.remove(key)) _live.add(key);
  }

  void release(Object key) {
    if (_live.remove(key)) notifyListeners();
  }

  /// Stops [key] at the player's request and keeps it folded.
  void fold(Object key) {
    _folded.add(key);
    _live.remove(key);
    notifyListeners();
  }
}
