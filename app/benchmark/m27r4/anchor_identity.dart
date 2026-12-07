// UI-only identities; temporary IDs can never compare equal to saved IDs.
enum AnchorKind { saved, temporary, terminal }

enum AnchorRow { byline, body, actions, gap, terminal }

typedef AnchorScope = ({int workspace, String sessionId, String storyLineId});
typedef LogicalAnchor = ({
  AnchorScope scope,
  AnchorKind kind,
  String logicalId,
  String selectedId,
  AnchorRow row,
  int paragraph,
  int renderEpoch
});

class AnchorRegistry {
  int streamLease = 0, renderEpoch = 0;
  String? _temporary;
  final rows = <LogicalAnchor, int>{};

  String temporary({required bool streaming}) {
    if (!streaming) throw StateError('A missing saved ID is not a stream');
    return _temporary ??= 'ui-stream:${++streamLease}';
  }

  void endStream() {
    _temporary = null;
  }

  void invalidate() {
    renderEpoch++;
    rows.clear();
    _temporary = null;
  }

  LogicalAnchor anchor(AnchorScope scope, AnchorKind kind, String logicalId,
          String selectedId, AnchorRow row,
          [int paragraph = -1]) =>
      (
        scope: scope,
        kind: kind,
        logicalId: logicalId,
        selectedId: selectedId,
        row: row,
        paragraph: paragraph,
        renderEpoch: renderEpoch
      );
  int? resolve(LogicalAnchor target) =>
      target.renderEpoch == renderEpoch ? rows[target] : null;
}
