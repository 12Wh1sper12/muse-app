import '../api.dart';

/// Adapts the existing immutable-source/private-copy model for the library UI.
/// Concurrent repeated taps share one intent; re-entry checks the saved source.
class NovelCharacters {
  NovelCharacters(this.api);
  final ApiClient api;
  static final _pending = Expando<Map<String, Future<String>>>();

  Future<String> add(String novelId, String sourceCardId, String revisionId) {
    final operations = _pending[api] ??= {};
    final key = '$novelId:$sourceCardId';
    if (operations[key] case final active?) return active;
    late final Future<String> operation;
    operation = _add(novelId, sourceCardId, revisionId).whenComplete(() {
      if (identical(operations[key], operation)) operations.remove(key);
    });
    return operations[key] = operation;
  }

  Future<String> _add(
      String novelId, String sourceCardId, String revisionId) async {
    final existing = await api.writingCharacters(novelId);
    for (final card in existing) {
      if (card['source_card_id'] == sourceCardId) return card['id'] as String;
    }
    return api.referenceWritingCharacter(
        novelId: novelId,
        sourceCardId: sourceCardId,
        sourceRevisionId: revisionId);
  }
}
