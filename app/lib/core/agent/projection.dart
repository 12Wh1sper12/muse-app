/// Capability-scoped data projection for an agent run.
///
/// This file is deliberately pure Dart.  It describes the immutable boundary
/// an agent is allowed to read; it does not know how a database or provider is
/// implemented.  A caller that has no projection is using the legacy path and
/// remains responsible for its own compatibility behaviour.
library agent_projection;

import '../turn_run_protocol.dart';

/// Logical principal represented by a projection.
///
/// `writer` is the body/character agent in the current implementation.  The
/// separate name keeps the contract independent from the legacy `AgentRole`
/// enum, whose `body` value is retained for compatibility.
enum AgentProjectionRole { director, writer, reviewer }

/// Visibility mode frozen when a run is created.
enum AgentVisibility {
  /// Public history, cards and lore only.
  publicOnly,

  /// Explicitly scoped private material, such as a character's own card.
  privateScoped,

  /// Director-only full knowledge for the explicitly allowed resources.
  omniscient,
}

/// Raised when a caller tries to use a projection outside its boundary.
class CapabilityScopeViolation implements Exception {
  final String message;

  const CapabilityScopeViolation(this.message);

  @override
  String toString() => 'CapabilityScopeViolation: $message';
}

/// Immutable capabilities and resource projection for one agent attempt.
///
/// Empty resource sets deny access. An explicitly empty history snapshot
/// permits an empty tool response within the frozen scope.
class AgentProjection {
  final String sessionId;
  final String storyLineId;
  final AgentProjectionRole role;
  final AgentVisibility visibility;
  final String? ownerCharacterId;
  final Set<String> allowedCardIds;
  final Set<String> allowedWorldbookIds;
  final Set<String> allowedHistoryIds;
  final bool historySnapshotIsEmpty;
  final bool includePrivate;
  final TurnRevision baseRevision;

  AgentProjection({
    required this.sessionId,
    required this.storyLineId,
    required this.role,
    required this.visibility,
    this.ownerCharacterId,
    Iterable<String> allowedCardIds = const <String>[],
    Iterable<String> allowedWorldbookIds = const <String>[],
    Iterable<String> allowedHistoryIds = const <String>[],
    this.historySnapshotIsEmpty = false,
    this.includePrivate = false,
    required this.baseRevision,
  })  : allowedCardIds = Set.unmodifiable(
          allowedCardIds.where((id) => id.trim().isNotEmpty),
        ),
        allowedWorldbookIds = Set.unmodifiable(
          allowedWorldbookIds.where((id) => id.trim().isNotEmpty),
        ),
        allowedHistoryIds = Set.unmodifiable(
          allowedHistoryIds.where((id) => id.trim().isNotEmpty),
        );

  /// The contract itself must be complete before it is handed to a tool or
  /// provider adapter.
  bool get isWellFormed =>
      sessionId.trim().isNotEmpty &&
      storyLineId.trim().isNotEmpty &&
      baseRevision.session >= 0 &&
      baseRevision.storyLine >= 0 &&
      (!historySnapshotIsEmpty || allowedHistoryIds.isEmpty) &&
      _hasValidRoleVisibility &&
      (role != AgentProjectionRole.writer ||
          visibility != AgentVisibility.privateScoped ||
          (ownerCharacterId != null &&
              ownerCharacterId!.trim().isNotEmpty &&
              allowedCardIds.length == 1 &&
              allowedCardIds.contains(ownerCharacterId)));

  /// Keep role/visibility combinations explicit.  A caller must not
  /// manufacture an omniscient writer/reviewer projection and then rely on a
  /// separate boolean to widen a tool's capability.
  bool get _hasValidRoleVisibility {
    // Only a director can request the omniscient mode.  `includePrivate`
    // remains a separate capability bit: an omniscient projection with no
    // private resource IDs is valid but still reads no private text.
    if (visibility == AgentVisibility.omniscient &&
        role != AgentProjectionRole.director) {
      return false;
    }
    // Public projections and reviewers can never carry private material.
    if (includePrivate && visibility == AgentVisibility.publicOnly) {
      return false;
    }
    if (includePrivate && role == AgentProjectionRole.reviewer) {
      return false;
    }
    return true;
  }

  /// Throws instead of returning an empty result so an out-of-scope read is
  /// observable and cannot be mistaken for a valid no-op.
  void requireWellFormed() {
    if (!isWellFormed) {
      throw const CapabilityScopeViolation(
          'projection is incomplete or invalid');
    }
  }

  void requireSession(String requestedSessionId) {
    requireWellFormed();
    if (requestedSessionId != sessionId) {
      throw CapabilityScopeViolation(
          'session $requestedSessionId is outside projection session $sessionId');
    }
  }

  void requireStoryLine(String requestedStoryLineId) {
    requireWellFormed();
    if (requestedStoryLineId != storyLineId) {
      throw CapabilityScopeViolation(
          'story line $requestedStoryLineId is outside projection story line $storyLineId');
    }
  }

  void requireCard(String cardId) {
    requireWellFormed();
    if (!allowedCardIds.contains(cardId)) {
      throw CapabilityScopeViolation('card $cardId is outside projection');
    }
  }

  void requireWorldbook(String worldbookId) {
    requireWellFormed();
    if (!allowedWorldbookIds.contains(worldbookId)) {
      throw CapabilityScopeViolation(
          'worldbook $worldbookId is outside projection');
    }
  }

  void requireHistory(String historyId) {
    requireWellFormed();
    if (!allowedHistoryIds.contains(historyId)) {
      throw CapabilityScopeViolation(
          'history $historyId is outside projection');
    }
  }

  bool permitsCard(String cardId) => allowedCardIds.contains(cardId);
  bool permitsWorldbook(String worldbookId) =>
      allowedWorldbookIds.contains(worldbookId);
  bool permitsHistory(String historyId) =>
      allowedHistoryIds.contains(historyId);

  /// Check the legacy role name without importing the gateway layer.
  bool permitsLegacyRole(String roleName) => switch (roleName) {
        'director' => role == AgentProjectionRole.director,
        'reviewer' => role == AgentProjectionRole.reviewer,
        'body' => role == AgentProjectionRole.writer,
        _ => false,
      };

  Map<String, dynamic> toJson() => {
        'session_id': sessionId,
        'story_line_id': storyLineId,
        'role': role.name,
        'visibility': visibility.name,
        if (ownerCharacterId != null) 'owner_character_id': ownerCharacterId,
        'allowed_card_ids': allowedCardIds.toList(growable: false),
        'allowed_worldbook_ids': allowedWorldbookIds.toList(growable: false),
        'allowed_history_ids': allowedHistoryIds.toList(growable: false),
        if (historySnapshotIsEmpty) 'history_snapshot_is_empty': true,
        'include_private': includePrivate,
        'base_revision': {
          'session': baseRevision.session,
          'story_line': baseRevision.storyLine,
        },
      };
}
