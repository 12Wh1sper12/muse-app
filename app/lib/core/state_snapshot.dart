/// 状态随楼层走：每条消息的每个版本在 provenance 里存一份提交后的
/// `actor_state`（MVU 的做法，不做操作重放）。某一层的状态就是这条消息的
/// 快照，没有就往前找最近一条。
library;

import 'dart:convert';

import 'db/app_database.dart';
import 'util.dart';

/// Provenance key that holds the raw `actor_state` column after the message.
const stateSnapshotKey = 'state_snapshot';

/// The snapshot this message version carries, if any. A snapshot of an empty
/// column is a found `null` state.
({String? state})? stateSnapshotOf(Message message) {
  final provenance = decodeDict(message.provenance);
  if (!provenance.containsKey(stateSnapshotKey)) return null;
  final state = provenance[stateSnapshotKey];
  return (state: state is String ? state : null);
}

/// The state at [index] of [history]: the nearest snapshot at or before it.
({String? state})? stateSnapshotAt(List<Message> history, int index) {
  for (var i = index; i >= 0; i--) {
    final snapshot = stateSnapshotOf(history[i]);
    if (snapshot != null) return snapshot;
  }
  return null;
}

/// The provenance with [state] as its snapshot; unchanged text when equal.
String withStateSnapshot(String? provenance, String? state) {
  final data = decodeDict(provenance);
  if (data.containsKey(stateSnapshotKey) && data[stateSnapshotKey] == state) {
    return provenance!;
  }
  return jsonEncode({...data, stateSnapshotKey: state});
}

/// The provenance a reader sees, without the state snapshot. `null` when the
/// snapshot was all it held.
Map<String, dynamic>? provenanceWithoutSnapshot(String provenance) {
  final data = jsonDecode(provenance) as Map<String, dynamic>;
  if (!data.containsKey(stateSnapshotKey)) return data;
  data.remove(stateSnapshotKey);
  return data.isEmpty ? null : data;
}
