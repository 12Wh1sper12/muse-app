// R4-only operation epoch; never part of production navigation.
enum R4Mode { original, baseline, anchor, staged, candidate }

class R4JumpControl {
  R4Mode mode = R4Mode.baseline;
  int epoch = 0;
  String? cancelReason;
  Map<String, dynamic> last = {};
  Future<Map<String, dynamic>> Function({bool animate})? latest;
  Map<String, dynamic> Function()? status;
  void Function(String)? onCancel;
  void cancel(String reason) {
    onCancel?.call(reason);
    epoch++;
    cancelReason = reason;
  }
}
