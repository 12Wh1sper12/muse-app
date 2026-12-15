import 'dart:async';

import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/widgets.dart';

import '../theme/muse_shell_tokens.dart';
import 'muse_motion.dart';

/// Shared state between a [MuseSwipeSwitcher] and the controls around it
/// (arrow buttons, the `2 / 3` counter). Buttons call [previous] / [next] so
/// they animate exactly like a swipe; the counter reads [warning] to flash
/// when a swipe hits either end.
class MuseSwipeController extends ChangeNotifier {
  _MuseSwipeSwitcherState? _attached;
  bool _warning = false;
  bool _busy = false;
  int _rejections = 0;

  /// True for a moment after a swipe past the first or last version.
  bool get warning => _warning;

  /// True while a swipe is sliding or waiting for the switch to finish.
  bool get busy => _busy;

  /// Increases on every swipe past an end; use as a [MuseShake] trigger for
  /// anything outside the switcher that should shake too.
  int get rejections => _rejections;

  Future<void> previous() => _attached?._go(-1) ?? Future<void>.value();
  Future<void> next() => _attached?._go(1) ?? Future<void>.value();

  void _set({bool? warning, bool? busy, bool rejected = false}) {
    final changed = (warning != null && warning != _warning) ||
        (busy != null && busy != _busy) ||
        rejected;
    _warning = warning ?? _warning;
    _busy = busy ?? _busy;
    if (rejected) _rejections++;
    if (changed) notifyListeners();
  }
}

/// Horizontal swipe between versions of one message.
///
/// The child follows the finger. Released past [MuseShellMotion.swipeCommit]
/// it slides out, [onSwipe] runs, and the child (rebuilt by the parent with
/// the new version) slides in from the other side. Past the first or last
/// version it springs back, shakes and calls [onBoundary] instead. Swipes in
/// a quick streak get faster. Vertical drags stay with the enclosing list.
///
/// Direction is in version order: `+1` is the next version (finger moves
/// left), `-1` the previous one.
class MuseSwipeSwitcher extends StatefulWidget {
  final int index, count;

  /// False while the versions cannot change (a turn is running, or this
  /// message is history): drags and controller calls do nothing.
  final bool enabled;

  /// Switches to the version at `index + direction`. Completes with whether
  /// the switch happened; the parent rebuilds this widget with the new
  /// [index] and child.
  final Future<bool> Function(int direction) onSwipe;

  /// Called when a swipe goes past either end, after the shake starts.
  final void Function(int direction)? onBoundary;
  final MuseSwipeController? controller;
  final String? semanticPrevious, semanticNext;
  final Widget child;

  const MuseSwipeSwitcher({
    super.key,
    required this.index,
    required this.count,
    required this.onSwipe,
    required this.child,
    this.enabled = true,
    this.onBoundary,
    this.controller,
    this.semanticPrevious = '上一个版本',
    this.semanticNext = '下一个版本',
  });

  @override
  State<MuseSwipeSwitcher> createState() => _MuseSwipeSwitcherState();
}

class _MuseSwipeSwitcherState extends State<MuseSwipeSwitcher>
    with TickerProviderStateMixin {
  late final AnimationController _slide =
      AnimationController.unbounded(vsync: this);
  late final AnimationController _shake = AnimationController(vsync: this);
  static final _shakeOffset = TweenSequence<double>([
    TweenSequenceItem(tween: Tween(begin: 0, end: -6), weight: 20),
    TweenSequenceItem(tween: Tween(begin: -6, end: 5), weight: 30),
    TweenSequenceItem(tween: Tween(begin: 5, end: -3), weight: 30),
    TweenSequenceItem(tween: Tween(begin: -3, end: 0), weight: 20),
  ]).chain(CurveTween(curve: Curves.easeIn));

  double _drag = 0;
  bool _dragging = false;
  bool _inFlight = false;
  int _streak = 0, _streakDirection = 0;
  DateTime _lastSwipe = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _flash;

  MuseSwipeController? get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _controller?._attached = this;
  }

  @override
  void didUpdateWidget(covariant MuseSwipeSwitcher oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      if (identical(oldWidget.controller?._attached, this)) {
        oldWidget.controller?._attached = null;
      }
      widget.controller?._attached = this;
    }
    if (!widget.enabled && _dragging) _settle();
  }

  @override
  void dispose() {
    _flash?.cancel();
    if (identical(_controller?._attached, this)) _controller?._attached = null;
    _slide.dispose();
    _shake.dispose();
    super.dispose();
  }

  bool _canMove(int direction) {
    final next = widget.index + direction;
    return next >= 0 && next < widget.count;
  }

  double get _width {
    final size = context.size;
    return size == null || size.width <= 0 ? 400 : size.width;
  }

  Duration _resolve(Duration base) => MuseShellMotion.resolve(context, base);

  Future<void> _animateTo(double target, Duration duration) async {
    if (duration == Duration.zero) {
      _slide.value = target;
      return;
    }
    await _slide
        .animateTo(target, duration: duration, curve: MuseShellMotion.ease)
        .orCancel
        .catchError((Object _) {});
  }

  Duration _nextSwipeDuration(int direction) {
    final now = DateTime.now();
    if (now.difference(_lastSwipe) > MuseShellMotion.swipeStreakWindow ||
        direction != _streakDirection) {
      _streak = 0;
    }
    _streak++;
    _streakDirection = direction;
    _lastSwipe = now;
    return MuseShellMotion.swipe(_streak);
  }

  void _reject(int direction) {
    _controller?._set(warning: true, rejected: true);
    final duration = _resolve(MuseShellMotion.shake);
    if (duration != Duration.zero) {
      _shake.duration = duration;
      _shake.forward(from: 0);
    }
    _flash?.cancel();
    _flash = Timer(_resolve(MuseShellMotion.flash), () {
      if (mounted) _controller?._set(warning: false);
    });
    widget.onBoundary?.call(direction);
  }

  Future<void> _go(int direction) async {
    if (!mounted || _inFlight || !widget.enabled) return;
    if (!_canMove(direction)) {
      unawaited(_animateTo(0, _resolve(MuseShellMotion.quick)));
      _reject(direction);
      return;
    }
    _inFlight = true;
    _controller?._set(busy: true);
    final duration = _resolve(_nextSwipeDuration(direction));
    final width = _width;
    try {
      await _animateTo(-direction * width, duration);
      if (!mounted) return;
      var switched = false;
      try {
        switched = await widget.onSwipe(direction);
      } catch (_) {
        switched = false;
      }
      if (!mounted) return;
      // A refused switch slides the same content back from where it left.
      _slide.value = switched ? direction * width : -direction * width;
      await _animateTo(0, duration);
    } finally {
      if (mounted) {
        _inFlight = false;
        _controller?._set(busy: false);
      }
    }
  }

  void _settle() {
    _dragging = false;
    _drag = 0;
    unawaited(_animateTo(0, _resolve(MuseShellMotion.quick)));
  }

  void _onDragStart(DragStartDetails _) {
    if (_inFlight) return;
    _slide.stop();
    _drag = _slide.value;
    _dragging = true;
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (!_dragging) return;
    _drag += details.delta.dx;
    if (_drag.abs() < MuseShellMotion.swipeSlop) return;
    // Resist past either end so the boundary is felt before release.
    final direction = _drag < 0 ? 1 : -1;
    _slide.value = _canMove(direction) ? _drag : _drag * 0.35;
  }

  void _onDragEnd(DragEndDetails _) {
    if (!_dragging) return;
    final distance = _drag;
    _dragging = false;
    _drag = 0;
    if (distance <= -MuseShellMotion.swipeCommit) {
      unawaited(_go(1));
    } else if (distance >= MuseShellMotion.swipeCommit) {
      unawaited(_go(-1));
    } else {
      unawaited(_animateTo(0, _resolve(MuseShellMotion.quick)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.enabled;
    return Semantics(
      customSemanticsActions: enabled
          ? {
              if (widget.semanticPrevious != null)
                CustomSemanticsAction(label: widget.semanticPrevious!): () =>
                    unawaited(_go(-1)),
              if (widget.semanticNext != null)
                CustomSemanticsAction(label: widget.semanticNext!): () =>
                    unawaited(_go(1)),
            }
          : null,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragStart: enabled ? _onDragStart : null,
        onHorizontalDragUpdate: enabled ? _onDragUpdate : null,
        onHorizontalDragEnd: enabled ? _onDragEnd : null,
        onHorizontalDragCancel: enabled ? _settle : null,
        child: AnimatedBuilder(
          animation: Listenable.merge([_slide, _shake]),
          child: widget.child,
          builder: (context, child) => Transform.translate(
            offset: Offset(_slide.value + _shakeOffset.evaluate(_shake), 0),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// The `2 / 3` version counter. Turns [MuseShellPalette.danger] and shakes
/// while [controller] reports a swipe past either end.
class MuseVersionCounter extends StatelessWidget {
  final MuseSwipeController controller;
  final int index, count;
  final TextStyle? style;

  const MuseVersionCounter({
    super.key,
    required this.controller,
    required this.index,
    required this.count,
    this.style,
  });

  @override
  Widget build(BuildContext context) {
    final palette = MuseShellPalette.of(context);
    final base = (style ?? const TextStyle(fontSize: 13))
        .copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => Semantics(
        liveRegion: true,
        label: '版本 ${index + 1} / $count',
        excludeSemantics: true,
        child: MuseShake(
          trigger: controller.rejections,
          child: AnimatedDefaultTextStyle(
            duration: MuseShellMotion.resolve(context, MuseShellMotion.beat),
            curve: MuseShellMotion.ease,
            style: base.copyWith(
                color: controller.warning
                    ? palette.danger
                    : base.color ?? palette.ink2),
            child: Text('${index + 1} / $count'),
          ),
        ),
      ),
    );
  }
}
