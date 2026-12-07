import 'dart:convert';

import '../api/worldbook_entry_json.dart';
import 'util.dart';

const worldbookGenerationTargetEntries = 6;
const worldbookGenerationMaxEntries = 10;
const worldbookGenerationMaxConstantEntries = 2;
const worldbookGenerationInputBudgetTokens = 2800;
const worldbookGenerationMaxResponseBytes = 32 * 1024;
const worldbookGenerationMaxTitleRunes = 40;
const worldbookGenerationMaxContentRunes = 350;
const worldbookGenerationMaxKeywords = 6;
const worldbookGenerationMaxKeywordRunes = 32;

enum WorldbookGenerationProblem {
  malformed,
  responseTooLarge,
  rootNotArray,
  tooManyEntries,
  tooManyConstantEntries,
  invalidEntry,
  unexpectedField,
  duplicateEntry,
  invalidMode,
  invalidKeywords,
  invalidText,
  missingDescription,
  inputTooLarge,
}

class WorldbookGenerationException implements Exception {
  final WorldbookGenerationProblem problem;
  final String? location;
  const WorldbookGenerationException(this.problem, {this.location});
  @override
  String toString() => 'worldbook_generation_${problem.name}'
      '${location == null ? '' : ' @ $location'}';
}

class WorldbookGenerationCandidate {
  final String title;
  final String mode;
  final List<String> keywords;
  final String content;
  final bool enabled;

  const WorldbookGenerationCandidate({
    required this.title,
    required this.mode,
    required this.keywords,
    required this.content,
    this.enabled = true,
  });

  bool get constant => mode == 'constant';

  /// Writes only the fields the generator owns. Every advanced field
  /// (order, position, probability, sticky/cooldown/delay, group,
  /// ignoreBudget, regex mode) stays absent so the existing engine defaults
  /// apply unchanged.
  Map<String, dynamic> toEntry({String? uid}) => {
        'uid': uid ?? newId(),
        'name': title.trim(),
        'content': content.trim(),
        'constant': constant,
        'enabled': enabled,
        if (!constant) ...{
          'keys': [for (final keyword in keywords) keyword.trim()],
          'scan_depth': 10,
        },
      };

  WorldbookGenerationCandidate copyWith({
    String? title,
    String? mode,
    List<String>? keywords,
    String? content,
    bool? enabled,
  }) =>
      WorldbookGenerationCandidate(
        title: title ?? this.title,
        mode: mode ?? this.mode,
        keywords: List.unmodifiable(keywords ?? this.keywords),
        content: content ?? this.content,
        enabled: enabled ?? this.enabled,
      );
}

String? _at(String? location, String key) =>
    location == null ? key : '$location.$key';

/// Deterministic per-candidate validation shared by model output parsing,
/// preview edits, and the final commit. Limits are the frozen R2 budget.
void validateWorldbookGenerationCandidate(
  WorldbookGenerationCandidate candidate, {
  String? location,
}) {
  final mode = candidate.mode;
  if (!const {'constant', 'keyword'}.contains(mode)) {
    throw WorldbookGenerationException(WorldbookGenerationProblem.invalidMode,
        location: _at(location, 'mode'));
  }
  final title = candidate.title.trim();
  if (title.isEmpty || title.runes.length > worldbookGenerationMaxTitleRunes) {
    throw WorldbookGenerationException(WorldbookGenerationProblem.invalidText,
        location: _at(location, 'title'));
  }
  final content = candidate.content.trim();
  if (content.isEmpty ||
      content.runes.length > worldbookGenerationMaxContentRunes) {
    throw WorldbookGenerationException(WorldbookGenerationProblem.invalidText,
        location: _at(location, 'content'));
  }
  final keywords = candidate.keywords;
  if (keywords.any((keyword) => keyword.trim().isEmpty)) {
    throw WorldbookGenerationException(WorldbookGenerationProblem.invalidKeywords,
        location: _at(location, 'keywords'));
  }
  if (mode == 'constant') {
    // A constant entry triggers unconditionally. Accepting keywords here only
    // to drop them later would silently discard model output.
    if (keywords.isNotEmpty) {
      throw WorldbookGenerationException(
          WorldbookGenerationProblem.invalidKeywords,
          location: _at(location, 'keywords'));
    }
    return;
  }
  if (keywords.isEmpty || keywords.length > worldbookGenerationMaxKeywords) {
    throw WorldbookGenerationException(WorldbookGenerationProblem.invalidKeywords,
        location: _at(location, 'keywords'));
  }
  for (final keyword in keywords) {
    if (keyword.trim().runes.length > worldbookGenerationMaxKeywordRunes) {
      throw WorldbookGenerationException(
          WorldbookGenerationProblem.invalidKeywords,
          location: _at(location, 'keywords'));
    }
  }
}

List<WorldbookGenerationCandidate> parseWorldbookGenerationOutput(String raw) {
  final bytes = utf8.encode(raw);
  if (bytes.length > worldbookGenerationMaxResponseBytes) {
    throw const WorldbookGenerationException(
        WorldbookGenerationProblem.responseTooLarge);
  }
  final Object? decoded;
  try {
    decoded = WorldbookEntryJson.decodeStrict(raw);
  } on Object {
    throw const WorldbookGenerationException(
        WorldbookGenerationProblem.malformed);
  }
  if (decoded is! List) {
    throw const WorldbookGenerationException(
        WorldbookGenerationProblem.rootNotArray);
  }
  if (decoded.length > worldbookGenerationMaxEntries) {
    throw const WorldbookGenerationException(
        WorldbookGenerationProblem.tooManyEntries);
  }
  final result = <WorldbookGenerationCandidate>[];
  final identities = <String>{};
  var constantCount = 0;
  for (var i = 0; i < decoded.length; i++) {
    final location = '[$i]';
    final item = decoded[i];
    if (item is! Map<String, dynamic>) {
      throw WorldbookGenerationException(
          WorldbookGenerationProblem.invalidEntry,
          location: location);
    }
    const allowed = {'title', 'mode', 'keywords', 'content'};
    if (item.keys.toSet().difference(allowed).isNotEmpty ||
        item.length != allowed.length) {
      throw WorldbookGenerationException(
          WorldbookGenerationProblem.unexpectedField,
          location: location);
    }
    final title = item['title'];
    final mode = item['mode'];
    final keywords = item['keywords'];
    final content = item['content'];
    if (title is! String || content is! String || keywords is! List) {
      throw WorldbookGenerationException(
          WorldbookGenerationProblem.invalidEntry,
          location: location);
    }
    if (mode is! String) {
      throw WorldbookGenerationException(WorldbookGenerationProblem.invalidMode,
          location: _at(location, 'mode'));
    }
    if (keywords.any((keyword) => keyword is! String)) {
      throw WorldbookGenerationException(
          WorldbookGenerationProblem.invalidKeywords,
          location: _at(location, 'keywords'));
    }
    final candidate = WorldbookGenerationCandidate(
      title: title.trim(),
      mode: mode,
      keywords: List.unmodifiable([
        for (final keyword in keywords) (keyword as String).trim(),
      ]),
      content: content.trim(),
    );
    validateWorldbookGenerationCandidate(candidate, location: location);
    if (candidate.constant) {
      constantCount++;
      if (constantCount > worldbookGenerationMaxConstantEntries) {
        throw WorldbookGenerationException(
            WorldbookGenerationProblem.tooManyConstantEntries,
            location: location);
      }
    }
    final identity = '${candidate.title}\u0000${candidate.mode}\u0000'
        '${jsonEncode(candidate.keywords)}';
    if (!identities.add(identity)) {
      throw WorldbookGenerationException(
          WorldbookGenerationProblem.duplicateEntry,
          location: location);
    }
    result.add(candidate);
  }
  if (result.isEmpty) {
    throw const WorldbookGenerationException(
        WorldbookGenerationProblem.invalidEntry);
  }
  return List.unmodifiable(result);
}

/// Conservative deterministic upper bound for the input budget.
///
/// Any byte-level tokenizer emits at least one UTF-8 byte per token, so the
/// UTF-8 byte count is an upper bound on the true token count. Rejecting above
/// [worldbookGenerationInputBudgetTokens] therefore guarantees the request
/// never exceeds the frozen 2800-token input budget, without claiming that the
/// byte/4 heuristic is a token count.
int worldbookGenerationInputUpperBound(String text) => utf8.encode(text).length;
