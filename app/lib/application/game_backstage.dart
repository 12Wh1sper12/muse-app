import '../api.dart';
import '../core/chat/suspicion.dart' show suspicionStageLabels;
import '../core/state/story_variables.dart'
    show formatVariable, storyVariablesIn;
import 'observable.dart';

/// One character as the backstage sees it: what the others must not know,
/// how far they are suspected and who learnt the truth.
class BackstageCharacter {
  final String id, name;

  /// The card's `private` text: the secret only this character knows.
  final String secret;

  /// The character's state fields (actor state), in the engine's order.
  final Map<String, Object?> state;

  /// 0–100, with its stage label; null when nobody suspects anything.
  final int? suspicion;
  final String? suspicionStage, suspicionReason;

  /// The revealed truth about this character, and who knows it.
  final String? truth;
  final List<String> knowers;

  const BackstageCharacter({
    required this.id,
    required this.name,
    this.secret = '',
    this.state = const {},
    this.suspicion,
    this.suspicionStage,
    this.suspicionReason,
    this.truth,
    this.knowers = const [],
  });

  bool get isEmpty =>
      secret.isEmpty && state.isEmpty && suspicion == null && truth == null;
}

/// 幕后（导演视角）：what the director plans and what the characters hide.
/// None of it reaches the characters' prompts except through the engine's
/// own rules (directives go to the director, truths only to those who know).
class GameBackstageSnapshot {
  final bool directorEnabled;

  /// 导演指令: what the player tells the director (runtime author notes).
  final String directives;
  final String plan, worldState, location, event;
  final List<BackstageCharacter> characters;

  /// 故事变量: the card's SillyTavern variables and MVU values that belong to
  /// no character, as text.
  final Map<String, String> variables;

  const GameBackstageSnapshot({
    required this.directorEnabled,
    required this.directives,
    required this.plan,
    required this.worldState,
    required this.location,
    required this.event,
    required this.characters,
    this.variables = const {},
  });

  bool get hasScene =>
      plan.isNotEmpty ||
      worldState.isNotEmpty ||
      location.isNotEmpty ||
      event.isNotEmpty;

  static GameBackstageSnapshot fromContext(
      Map<String, dynamic> desk, Map<String, dynamic> engine) {
    String text(Object? v) => v?.toString().trim() ?? '';
    final suspicion = <String, Map>{
      for (final row in switch (desk['suspicion']) {
        {'suspicion': final List rows} => rows,
        _ => const [],
      })
        if (row is Map && row['target_id'] != null)
          row['target_id'].toString(): row,
    };
    final truths = <String, Map>{
      for (final row in switch (desk['revealed_truths']) {
        final List rows => rows,
        _ => const [],
      })
        if (row is Map && row['charId'] != null) row['charId'].toString(): row,
    };
    final actors = switch (engine['actor_state']) {
      {'actors': final Map actors} => actors,
      _ => const {},
    };
    final characters = <BackstageCharacter>[
      for (final card in (desk['cards'] as List? ?? const []))
        if (card is Map)
          () {
            final id = card['id'].toString();
            final s = suspicion[id];
            final t = truths[id];
            final stateRaw = switch (actors[id]) {
              {'state': final Map state} => state,
              _ => const {},
            };
            final value = s?['value'];
            return BackstageCharacter(
              id: id,
              name: text(card['name']).isEmpty ? id : text(card['name']),
              secret: text(card['private']),
              state: {
                for (final entry in stateRaw.entries)
                  if (entry.value != null && text(entry.value).isNotEmpty)
                    entry.key.toString(): entry.value,
              },
              suspicion: value is num && value > 0 ? value.round() : null,
              suspicionStage: s == null
                  ? null
                  : suspicionStageLabels[s['stage']] ?? s['stage']?.toString(),
              suspicionReason:
                  text(s?['reason']).isEmpty ? null : text(s?['reason']),
              truth: text(t?['text']).isEmpty ? null : text(t?['text']),
              knowers: [
                for (final k in (t?['knowers'] as List? ?? const []))
                  k.toString(),
              ],
            );
          }(),
    ];
    return GameBackstageSnapshot(
      directorEnabled: desk['director_enabled'] == true,
      directives: text(desk['author_notes']),
      plan: text(desk['director_plan']),
      worldState: text(desk['world_state']),
      location: text(desk['current_location']),
      event: text(desk['current_event']),
      characters: characters,
      variables: {
        for (final e in storyVariablesIn(engine['actor_state']).entries)
          e.key: formatVariable(e.value),
      },
    );
  }
}

/// Reads and edits one story line's backstage.
class GameBackstageController extends ObservableState {
  final ApiClient api;
  final String sessionId;

  GameBackstageController({required this.api, required this.sessionId});

  GameBackstageSnapshot? snapshot;
  bool loading = false, busy = false;
  String? loadError;

  /// Secrets of the cast found in the last saved directives. The director
  /// sees everything, so this only warns.
  List<String> leaks = const [];
  int _epoch = 0;
  bool _disposed = false;

  Future<void> refresh() async {
    if (_disposed) return;
    final epoch = ++_epoch;
    loading = true;
    loadError = null;
    notifyListeners();
    try {
      final desk = await api.getAuthorDeskContext(sessionId);
      final engine = await api.getGameEngineConfig(sessionId);
      if (epoch != _epoch) return;
      snapshot = GameBackstageSnapshot.fromContext(desk, engine);
    } catch (error) {
      if (epoch == _epoch) loadError = error.toString();
    } finally {
      if (epoch == _epoch) {
        loading = false;
        notifyListeners();
      }
    }
  }

  /// Saves 导演指令. Empty clears them.
  Future<void> saveDirectives(String text) => _run(() async {
        leaks = await api.saveAuthorNotes(sessionId, text);
        await refresh();
      });

  /// Turns the director on or off for this story line.
  Future<void> setDirectorEnabled(bool enabled) => _run(() async {
        await api.updateDirector(sessionId, {'enabled': enabled});
        await refresh();
      });

  Future<void> _run(Future<void> Function() action) async {
    if (_disposed || busy) throw StateError('幕后正忙');
    busy = true;
    notifyListeners();
    try {
      await action();
    } finally {
      busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _epoch++;
    super.dispose();
  }
}
