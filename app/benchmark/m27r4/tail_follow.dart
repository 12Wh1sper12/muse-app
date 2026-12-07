// R4-only, event driven and bounded. No timers, storage or business commands.
import 'dart:async';

enum TailOperation { idle, locating, aligned, cancelled, failed }

class TailFollower {
  final void Function(void Function()) schedule;
  final bool Function() aligned;
  final void Function() correct;
  TailFollower(
      {required this.schedule, required this.aligned, required this.correct});
  int epoch = 0, renderEpoch = 0, corrections = 0, checks = 0;
  int _burst = 0;
  int? _pending;
  bool intent = false, disposed = false;
  TailOperation operation = TailOperation.idle;
  String? reason;
  Completer<Map<String, dynamic>>? _completion;
  final events = <Map<String, dynamic>>[];

  Map<String, dynamic> get status => {
        'intent': intent,
        'operation': operation.name,
        'epoch': epoch,
        'render_epoch': renderEpoch,
        'corrections': corrections,
        'checks': checks,
        'pending': _pending != null,
        'reason': reason,
        'events': List.of(events)
      };

  void _log(String event) {
    if (events.length == 128) events.removeAt(0);
    events.add({
      'event': event,
      'epoch': epoch,
      'render_epoch': renderEpoch,
      'us': DateTime.now().microsecondsSinceEpoch,
      'corrections': corrections
    });
  }

  void _finish() {
    final c = _completion;
    _completion = null;
    if (c != null && !c.isCompleted) c.complete(status);
  }

  Future<Map<String, dynamic>> request() {
    cancel('superseded');
    if (disposed) return Future.value(status);
    intent = true;
    reason = null;
    corrections = checks = _burst = 0;
    operation = TailOperation.locating;
    _completion = Completer<Map<String, dynamic>>();
    final future = _completion!.future;
    _log('request');
    notice('request');
    return future;
  }

  void notice(String source) {
    if (!intent || disposed) return;
    _burst = 0;
    _queue();
  }

  void _queue() {
    if (!intent || disposed || _pending != null) return;
    final ticket = epoch;
    _pending = ticket;
    schedule(() {
      if (disposed || ticket != epoch || !intent) return;
      _pending = null;
      checks++;
      if (aligned()) {
        operation = TailOperation.aligned;
        _log('verified');
        _finish();
        return;
      }
      if (_burst >= 8 || corrections >= 96) {
        operation = TailOperation.failed;
        intent = false;
        reason = 'layout-budget-exhausted';
        _log('failed');
        _finish();
        return;
      }
      operation = TailOperation.locating;
      corrections++;
      _burst++;
      correct();
      _log('correct');
      _queue();
    });
  }

  void renderChanged(String source, {bool preserveIntent = true}) {
    final keep = intent && preserveIntent;
    cancel(source);
    renderEpoch++;
    if (keep && !disposed) {
      intent = true;
      operation = TailOperation.locating;
      _burst = 0;
      notice(source);
    }
  }

  void cancel(String source) {
    epoch++;
    _pending = null;
    intent = false;
    operation = TailOperation.cancelled;
    reason = source;
    _log('cancel:$source');
    _finish();
  }

  void dispose() {
    cancel('dispose');
    disposed = true;
  }
}
