import 'package:flutter/widgets.dart';

import '../theme/muse_shell_tokens.dart';

/// Fades its child in while it rises by [MuseShellMotion.riseOffset], once,
/// when first built. Use for new messages, toasts and panel contents.
class MuseRise extends StatefulWidget {
  final Widget child;
  final Duration delay;

  const MuseRise({super.key, required this.child, this.delay = Duration.zero});

  @override
  State<MuseRise> createState() => _MuseRiseState();
}

class _MuseRiseState extends State<MuseRise>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller =
      AnimationController(vsync: this);
  late final Animation<double> _progress =
      CurvedAnimation(parent: _controller, curve: MuseShellMotion.ease);
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final duration = MuseShellMotion.resolve(context, MuseShellMotion.rise);
    if (duration == Duration.zero) {
      _controller.value = 1;
      return;
    }
    _controller.duration = duration;
    if (widget.delay == Duration.zero) {
      _controller.forward();
    } else {
      Future<void>.delayed(widget.delay, () {
        if (mounted) _controller.forward();
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _progress,
        child: widget.child,
        builder: (context, child) => Opacity(
          opacity: _progress.value,
          child: Transform.translate(
            offset: Offset(
                0, (1 - _progress.value) * MuseShellMotion.riseOffset),
            child: child,
          ),
        ),
      );
}

/// Expands and collapses its child vertically with a fade. While fully
/// closed the child is not built, so it takes no focus, taps or semantics.
class MuseCollapse extends StatefulWidget {
  final bool open;
  final Widget child;

  const MuseCollapse({super.key, required this.open, required this.child});

  @override
  State<MuseCollapse> createState() => _MuseCollapseState();
}

class _MuseCollapseState extends State<MuseCollapse>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller =
      AnimationController(vsync: this, value: widget.open ? 1 : 0)
        ..addStatusListener((_) => setState(() {}));
  late final Animation<double> _progress = CurvedAnimation(
      parent: _controller,
      curve: MuseShellMotion.ease,
      reverseCurve: MuseShellMotion.ease.flipped);

  @override
  void didUpdateWidget(covariant MuseCollapse oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.open == widget.open) return;
    final duration = MuseShellMotion.resolve(context, MuseShellMotion.state);
    _controller.duration = duration;
    if (duration == Duration.zero) {
      _controller.value = widget.open ? 1 : 0;
    } else if (widget.open) {
      _controller.forward();
    } else {
      _controller.reverse();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_controller.isDismissed) return const SizedBox.shrink();
    return ClipRect(
      child: SizeTransition(
        sizeFactor: _progress,
        alignment: Alignment.topCenter,
        child: FadeTransition(
          opacity: _progress,
          child: IgnorePointer(ignoring: !widget.open, child: widget.child),
        ),
      ),
    );
  }
}

/// Shakes its child sideways each time [trigger] changes to a new value
/// (for example a counter bumped on every rejected swipe).
class MuseShake extends StatefulWidget {
  final Object? trigger;
  final Widget child;

  const MuseShake({super.key, required this.trigger, required this.child});

  @override
  State<MuseShake> createState() => _MuseShakeState();
}

class _MuseShakeState extends State<MuseShake>
    with SingleTickerProviderStateMixin {
  static final _offset = TweenSequence<double>([
    TweenSequenceItem(tween: Tween(begin: 0, end: -6), weight: 20),
    TweenSequenceItem(tween: Tween(begin: -6, end: 5), weight: 30),
    TweenSequenceItem(tween: Tween(begin: 5, end: -3), weight: 30),
    TweenSequenceItem(tween: Tween(begin: -3, end: 0), weight: 20),
  ]).chain(CurveTween(curve: Curves.easeIn));
  late final AnimationController _controller =
      AnimationController(vsync: this);

  @override
  void didUpdateWidget(covariant MuseShake oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.trigger == widget.trigger) return;
    final duration = MuseShellMotion.resolve(context, MuseShellMotion.shake);
    if (duration == Duration.zero) return;
    _controller.duration = duration;
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _controller,
        child: widget.child,
        builder: (context, child) => Transform.translate(
          offset: Offset(_offset.evaluate(_controller), 0),
          child: child,
        ),
      );
}

/// Cross-fades between children with different keys, e.g. tab contents.
class MuseFadeSwitch extends StatelessWidget {
  final Widget child;

  const MuseFadeSwitch({super.key, required this.child});

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
        duration: MuseShellMotion.resolve(context, MuseShellMotion.state),
        switchInCurve: MuseShellMotion.ease,
        switchOutCurve: MuseShellMotion.ease.flipped,
        layoutBuilder: (current, previous) => Stack(
          alignment: Alignment.topCenter,
          children: [...previous, if (current != null) current],
        ),
        child: child,
      );
}
