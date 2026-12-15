import '../api.dart';
import '../core/macro.dart';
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
  int index = 0;
  bool frozen = false;
  String? firstReply;
  GameChatOpening? _override;

  GreetingPreview({
    required this.cardId,
    required this.name,
    this.avatarPath,
    String? operationId,
    required List<GameChatOpening> openings,
  })  : operationId = operationId ?? newId(),
        openings = List.unmodifiable(openings);

  static Future<GreetingPreview> load(ApiClient api, String cardId,
      {String? operationId}) async {
    final card = await api.getCard(cardId);
    if (card.isEmpty) throw StateError('角色卡已不存在');
    final name = card['name']?.toString() ?? '未命名角色';
    // 开场直接对玩家说话：玩家没起名时 {{user}} 读作"你"。
    final player = await api.playerPersona();
    final macros = MacroContext(
      char: name,
      user: player.openingName,
      persona: player.description.trim(),
      description: card['description']?.toString() ?? '',
      personality: card['personality']?.toString() ?? '',
      scenario: card['scenario']?.toString() ?? '',
      mesExamples: card['mes_example']?.toString() ?? '',
    );
    String render(String text) => expandMacros(text, context: macros);
    final first = card['first_mes']?.toString() ?? '';
    final alternates = card['alternate_greetings'];
    final options = <GameChatOpening>[
      if (first.trim().isNotEmpty) GameChatOpening.firstMes(render(first)),
      if (alternates is List)
        for (var i = 0; i < alternates.length; i++)
          if (alternates[i] is String &&
              (alternates[i] as String).trim().isNotEmpty)
            GameChatOpening.alternate(i, render(alternates[i] as String)),
    ];
    final file = await api.cardAvatarFile(card['avatar']?.toString());
    return GreetingPreview(
        cardId: cardId,
        name: name,
        avatarPath: file?.path,
        operationId: operationId,
        openings: options);
  }

  GameChatOpening get selected =>
      _override ?? (openings.isEmpty ? GameChatOpening.none : openings[index]);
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
        openings: options.map(opening).toList())
      ..index = index;
    if (record['override'] != null) {
      result.useOpening(opening(record['override']));
    }
    if (frozen) result.freeze(reply as String);
    return result;
  }
}
