// R3-only operation epoch; never part of production navigation.
enum R3Mode { original, baseline, anchor, staged }

class R3JumpControl {
  R3Mode mode = R3Mode.baseline;
  int epoch = 0;
  String? cancelReason;
  Map<String, dynamic> last = {};
  Future<Map<String, dynamic>> Function({bool animate})? latest;
  Map<String, dynamic> Function()? status;
  void cancel(String reason) {
    epoch++;
    cancelReason = reason;
  }
}
