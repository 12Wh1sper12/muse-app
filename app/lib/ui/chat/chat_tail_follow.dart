import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

typedef ChatTailGeometry = ({
  bool visible,
  bool aligned,
  double? distance,
  double viewport
});

/// Page-local, bounded following of a measured EOF in the existing scroll view.
class ChatTailFollow extends ChangeNotifier {
  final void Function(void Function()) schedule;
  final ChatTailGeometry Function() read;
  final VoidCallback jumpEstimated;
  final ValueChanged<double> alignMeasured;
  final double? Function()? estimatedEnd;
  final bool Function()? settlingBounds;
  ChatTailFollow(
      {required this.schedule,
      required this.read,
      required this.jumpEstimated,
      required this.alignMeasured,
      this.estimatedEnd,
      this.settlingBounds});

  bool intent = false, visible = false, aligned = false;
  bool _disposed = false;
  bool _pristine = true;
  bool _notificationPending = false;
  bool _maintainEnd = false;
  double _lastViewport = 0, _layoutAllowance = 0;
  int epoch = 0, corrections = 0, explicitJumps = 0, checks = 0;
  int? _pending;
  double? _lastEstimatedEnd;
  int estimatedCorrections = 0, _unmountedWaits = 0, _settlingWaits = 0;
  String operation = 'idle';
  String? reason;
  final _events = <Map<String, Object?>>[];
  bool get pending => _pending != null;
  bool get failed => operation == 'failed';
  Map<String, dynamic> get snapshot => {
        'intent': intent,
        'visible': visible,
        'aligned': aligned,
        'operation': operation,
        'reason': reason,
        'epoch': epoch,
        'corrections': corrections,
        'explicit_jumps': explicitJumps,
        'checks': checks,
        'estimated_corrections': estimatedCorrections,
        'pending': pending,
        'notification_pending': _notificationPending,
        'viewport_maintenance': _maintainEnd,
        'events': List.of(_events)
      };
  Object get _view => (visible, aligned, operation, reason);
  void _publish(Object before) {
    if (_disposed || before == _view) return;
    if (SchedulerBinding.instance.schedulerPhase !=
        SchedulerPhase.persistentCallbacks) {
      notifyListeners();
    } else if (!_notificationPending) {
      // Scroll notifications can arrive during viewport layout. Cancel the
      // operation immediately, but publish visual state after that frame.
      _notificationPending = true;
      schedule(() {
        _notificationPending = false;
        if (!_disposed) notifyListeners();
      });
    }
  }

  void _record(String event) {
    if (_events.length == 32) _events.removeAt(0);
    _events.add({'event': event, 'epoch': epoch, 'corrections': corrections});
  }

  void request({bool explicit = false}) {
    if (_disposed) return;
    final before = _view;
    _pristine = false;
    epoch++;
    _pending = null;
    corrections = 0;
    estimatedCorrections = 0;
    _unmountedWaits = 0;
    _settlingWaits = 0;
    _lastEstimatedEnd = explicit ? estimatedEnd?.call() : null;
    intent = true;
    operation = 'verifying';
    reason = null;
    _record('request');
    if (explicit && !read().aligned) {
      // Preserve at most one existing user-requested far jump. Automatic work
      // below never chases an unmounted tail through an estimated extent.
      explicitJumps++;
      jumpEstimated();
    }
    _publish(before);
    observe();
  }

  void observe() {
    if (_disposed || _pending != null) return;
    final ticket = epoch;
    _pending = ticket;
    schedule(() {
      if (_disposed || ticket != epoch) return;
      _pending = null;
      final before = _view, geometry = read();
      checks++;
      _lastViewport = geometry.viewport;
      visible = geometry.visible;
      aligned = geometry.aligned;
      if (aligned) {
        if (_pristine) {
          _pristine = false;
          intent = true;
        }
        if (intent) operation = 'aligned';
        if (_maintainEnd && !intent) operation = 'idle';
        _maintainEnd = false;
        _layoutAllowance = 0;
        reason = null;
        if (_lastEstimatedEnd != null) _lastEstimatedEnd = estimatedEnd?.call();
        _record('verified');
      } else if (intent || _maintainEnd) {
        final distance = geometry.distance;
        final nextEnd = _lastEstimatedEnd == null ? null : estimatedEnd?.call();
        if (nextEnd != null &&
            settlingBounds?.call() == true &&
            distance != null &&
            distance < 0 &&
            corrections < 16) {
          // The actual footer is laid out behind an overshooting estimate.
          // Clamp by its measured geometry instead of waiting for a long
          // bounds animation. This cannot opt in a full-history projection.
          corrections++;
          _record('measured-bounds-correction');
          alignMeasured(distance);
          observe();
          _publish(before);
          return;
        }
        if (nextEnd != null &&
            settlingBounds?.call() == true &&
            _settlingWaits++ < 24) {
          // Existing Flutter bounds activity supplies the next notification.
          // Do not force frames, jump again, or fail before it settles.
          operation = 'verifying';
          _record('await-bounds-layout');
          _publish(before);
          return;
        }
        if (distance == null && nextEnd != null && corrections < 16) {
          // Only the bounded production window opts in. A later layout must
          // have advanced its estimate; tokens alone never issue a new jump.
          if (nextEnd > _lastEstimatedEnd! + 1 && estimatedCorrections < 4) {
            _lastEstimatedEnd = nextEnd;
            estimatedCorrections++;
            corrections++;
            operation = 'verifying';
            _record('layout-progress');
            jumpEstimated();
            observe();
            _publish(before);
            return;
          }
          if (_unmountedWaits++ == 0) {
            _record('await-layout');
            observe();
            _publish(before);
            return;
          }
        }
        if (distance == null ||
            distance.abs() >
                (geometry.viewport > _layoutAllowance
                    ? geometry.viewport
                    : _layoutAllowance) ||
            corrections >= 16) {
          intent = false;
          _maintainEnd = false;
          operation = 'failed';
          reason = distance == null
              ? 'eof-unmounted'
              : corrections >= 16
                  ? 'correction-budget'
                  : 'far-layout-change';
          _record(reason!);
        } else if (distance.abs() > .5) {
          corrections++;
          operation = 'verifying';
          _record('measured-correction');
          alignMeasured(distance);
          observe();
        } else {
          intent = false;
          _maintainEnd = false;
          operation = 'failed';
          reason = 'eof-unconfirmed';
          _record(reason!);
        }
      }
      _publish(before);
    });
  }

  void cancel(String why) {
    if (_disposed) return;
    final before = _view;
    _pristine = false;
    _maintainEnd = false;
    _layoutAllowance = 0;
    _lastEstimatedEnd = null;
    epoch++;
    _pending = null;
    intent = false;
    operation = 'cancelled';
    reason = why;
    _record(why);
    _publish(before);
  }

  void relayout({bool preserveConfirmedEnd = false}) {
    if (_disposed) return;
    final keep = intent;
    final pristine = _pristine;
    final maintain = preserveConfirmedEnd && aligned;
    final allowance = _lastViewport;
    cancel('relayout');
    _pristine = pristine;
    _maintainEnd = maintain;
    _layoutAllowance = maintain ? allowance : 0;
    if (keep) {
      intent = true;
      operation = 'verifying';
      reason = null;
    }
    observe();
  }

  /// A turn ended and its saved history replaced the streaming rows. When the
  /// reader was measured at the confirmed end before that replacement, keep
  /// the end reachable with the same bounded maintenance the viewport rule
  /// uses: at most the last viewport distance, no far jump, and no revival of
  /// a user-cancelled following intent.
  void maintainAfterTurn() {
    if (_disposed) return;
    final allowance = _lastViewport;
    final before = _view;
    cancel('turn-complete');
    _maintainEnd = true;
    _layoutAllowance = allowance;
    _publish(before);
    observe();
  }

  @override
  void dispose() {
    epoch++;
    _pending = null;
    intent = false;
    _disposed = true;
    _notificationPending = false;
    super.dispose();
  }
}
