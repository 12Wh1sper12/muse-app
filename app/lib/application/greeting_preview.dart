import '../api.dart';
import '../core/macro.dart';
import '../core/prompt.dart' show macroCharName;
import '../core/regex.dart';
import '../core/state/story_variables.dart';
import '../core/util.dart' show newId;

/// Ephemeral preview. No database/model writes occur until the first send.
/// Expanded random/time macros are cached so the saved greeting is exactly
/// the text the reader saw. Unknown macros remain intact.
class GreetingPreview {
  final String cardId;
  final String name;
  final String? avatarPath;
  final String operationId;
  final List<GameChatOpening> openings;

  /// Variables each opening's `{{setvar}}` macros set, by opening text.
  final Map<String, Map<String, Object?>> _openingVariables;
  int index = 0;
  bool frozen = false;
  String? firstReply;
  GameChatOpening? _override;

  /// 界面上显示的开场：按卡里只改显示的正则脚本处理，存进对话的仍是
  /// [selected] 的原文。
  final String Function(String text) displayText;

  GreetingPreview({
    required this.cardId,
    required this.name,
    this.avatarPath,
    String? operationId,
    required List<GameChatOpening> openings,
    Map<String, Map<String, Object?>> openingVariables = const {},
    this.displayText = _same,
  })  : operationId = operationId ?? newId(),
        openings = List.unmodifiable(openings),
        _openingVariables = openingVariables;

  static String _same(String text) => text;

  /// [group]: the opening starts a group story line, so the card's
  /// group-only greetings (`group_only_greetings`) are offered too, after
  /// the others, as custom openings.
  static Future<GreetingPreview> load(ApiClient api, String cardId,
      {String? operationId, bool group = false}) async {
    final card = await api.getCard(cardId);
    if (card.isEmpty) throw StateError('角色卡已不存在');
    final name = card['name']?.toString() ?? '未命名角色';
    // 开场直接对玩家说话：玩家没起名时 {{user}} 读作"你"。
    final player = await api.playerPersona();
    final macros = MacroContext(
      char: macroCharName(card),
      user: player.openingName,
      persona: player.description.trim(),
      description: card['description']?.toString() ?? '',
      personality: card['personality']?.toString() ?? '',
      scenario: card['scenario']?.toString() ?? '',
      mesExamples: card['mes_example']?.toString() ?? '',
    );
    // 开场按 AI 输出处理：改写层的脚本改要保存的原文，显示层只改显示。
    final scripts = cardRegexScripts(card);
    // 开场里的 {{setvar}} 等写宏：每个开场各记一份，建故事线时写进变量。
    final variables = <String, Map<String, Object?>>{};
    String render(String text) {
      final vars = StoryVariables();
      final out = applyRegexScripts(
          expandMacros(text, context: macros.withVariables(vars)), scripts,
          placement: 'ai_output',
          layers: const {RegexLayer.saved},
          macros: macros);
      if (vars.ops.isNotEmpty) variables[out.trim()] = vars.values;
      return out;
    }

    String display(String text) => applyRegexScripts(text, scripts,
        placement: 'ai_output',
        layers: const {RegexLayer.display},
        depth: 0,
        macros: macros);
    final first = card['first_mes']?.toString() ?? '';
    final alternates = card['alternate_greetings'];
    final options = <GameChatOpening>[
      if (first.trim().isNotEmpty) GameChatOpening.firstMes(render(first)),
      if (alternates is List)
        for (var i = 0; i < alternates.length; i++)
          if (alternates[i] is String &&
              (alternates[i] as String).trim().isNotEmpty)
            GameChatOpening.alternate(i, render(alternates[i] as String)),
      if (card['group_only_greetings'] case final List groupOnly when group)
        for (final greeting in groupOnly)
          if (greeting is String && greeting.trim().isNotEmpty)
            GameChatOpening.custom(render(greeting)),
    ];
    final file = await api.cardAvatarFile(card['avatar']?.toString());
    return GreetingPreview(
        cardId: cardId,
        name: name,
        avatarPath: file?.path,
        operationId: operationId,
        openings: options,
        openingVariables: variables,
        displayText: scripts.isEmpty ? _same : display);
  }

  GameChatOpening get selected =>
      _override ?? (openings.isEmpty ? GameChatOpening.none : openings[index]);
  /// The story variables the selected opening sets, to save with the new
  /// story line; empty for a custom opening.
  Map<String, Object?> get selectedVariables => _override == null
      ? _openingVariables[selected.text.trim()] ?? const {}
      : const {};

  /// The openings saved as versions of the first message, so the chat can
  /// still swipe between them; none when a custom opening replaced them.
  List<GameChatOpening> get savedVersions =>
      _override == null && openings.length > 1 ? openings : const [];
  bool get canSwitch => !frozen && _override == null && openings.length > 1;
  bool get showSwitcher => _override == null && openings.length > 1;
  void switchBy(int delta) {
    if (canSwitch) index = (index + delta) % openings.length;
  }

  void useOpening(GameChatOpening? opening) {
    if (!frozen) _override = opening;
  }

  void freeze(String reply) {
    if (frozen) return;
    firstReply = reply.trim();
    frozen = true;
  }

  Map<String, dynamic> recoverySnapshot() => {
        'operationId': operationId,
        'index': index,
        'frozen': frozen,
        'firstReply': firstReply,
        'openings': [for (final o in openings) _openingJson(o)],
        if (_override != null) 'override': _openingJson(_override!),
      };

  Map<String, dynamic> get creationRequest => {
        'card': cardId,
        'name': '',
        'opening_kind': selected.kind.name,
        'opening_text': selected.text.trim(),
        'opening_alternate': selected.alternateIndex,
        'initial_user_message': firstReply,
      };

  static Map<String, dynamic> _openingJson(GameChatOpening o) => {
        'kind': o.kind.name,
        'text': o.text,
        'alternate': o.alternateIndex,
      };

  /// Restore expanded macros verbatim, never reroll random/time macros.
  static GreetingPreview restore(
      GreetingPreview current, Map<String, dynamic> record) {
    GameChatOpening opening(dynamic value) {
      if (value is! Map || value['text'] is! String) {
        throw const FormatException('Invalid saved opening');
      }
      final text = value['text'] as String;
      return switch (value['kind']) {
        'none' when text.isEmpty => GameChatOpening.none,
        'firstMes' => GameChatOpening.firstMes(text),
        'custom' => GameChatOpening.custom(text),
        'alternate' when value['alternate'] is int && value['alternate'] >= 0 =>
          GameChatOpening.alternate(value['alternate'] as int, text),
        _ => throw const FormatException('Invalid saved opening kind'),
      };
    }

    final id = record['operationId'], index = record['index'];
    final options = record['openings'], frozen = record['frozen'];
    final reply = record['firstReply'];
    if (id is! String ||
        !RegExp(r'^[a-zA-Z0-9_-]{1,128}$').hasMatch(id) ||
        options is! List ||
        index is! int ||
        index < 0 ||
        index >= (options.isEmpty ? 1 : options.length) ||
        frozen is! bool ||
        (frozen && (reply is! String || reply.trim().isEmpty))) {
      throw const FormatException('Invalid saved preview');
    }
    final result = GreetingPreview(
        cardId: current.cardId,
        name: current.name,
        avatarPath: current.avatarPath,
        operationId: id,
        openings: options.map(opening).toList(),
        openingVariables: current._openingVariables,
        displayText: current.displayText)
      ..index = index;
    if (record['override'] != null) {
      result.useOpening(opening(record['override']));
    }
    if (frozen) result.freeze(reply as String);
    return result;
  }
}
