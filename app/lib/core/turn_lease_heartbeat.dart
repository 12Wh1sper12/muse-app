/// Serial, disposable lease renewal outside provider/database transactions.
library;

import 'dart:async';

typedef TurnLeaseSchedule = void Function() Function(
  Duration delay,
  void Function() callback,
);

void Function() scheduleTurnLease(Duration delay, void Function() callback) =>
    Timer(delay, callback).cancel;

/// One renewal at a time. A stopped or failed heartbeat never reschedules.
class TurnLeaseHeartbeat {
  final Duration interval;
  final Future<void> Function() renew;
  final void Function(Object error) onLost;
  final TurnLeaseSchedule schedule;
  void Function()? _cancelScheduled;
  Future<void>? _inFlight;
  bool _stopped = false;
  Object? error;

  TurnLeaseHeartbeat({
    required this.interval,
    required this.renew,
    required this.onLost,
    this.schedule = scheduleTurnLease,
  });

  void start() {
    if (_stopped || _cancelScheduled != null || _inFlight != null) return;
    _cancelScheduled = schedule(interval, _tick);
  }

  void _tick() {
    _cancelScheduled = null;
    if (_stopped || _inFlight != null) return;
    _inFlight = _renew();
  }

  Future<void> _renew() async {
    try {
      await renew();
    } catch (failure) {
      error = failure;
      _stopped = true;
      onLost(failure);
    } finally {
      _inFlight = null;
      if (!_stopped) start();
    }
  }

  /// Also waits for a renewal that had already entered the repository.
  Future<void> stop() async {
    _stopped = true;
    _cancelScheduled?.call();
    _cancelScheduled = null;
    await _inFlight;
  }
}
