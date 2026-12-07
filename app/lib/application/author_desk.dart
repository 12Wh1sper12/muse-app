import '../api.dart';
import '../core/chat/author_desk.dart';
import '../core/llm/llm.dart';
import '../core/llm/resolve.dart';

/// Extracted from the old author desk page. Notes/edits remain proposals;
/// callers explicitly apply them through ApiClient after user review.
class AuthorDeskService {
  AuthorDeskService(this.api, this.sessionId,
      {Future<LLMModel> Function(String)? resolver})
      : resolve = resolver ?? resolveLlm;
  final ApiClient api;
  final String sessionId;
  final Future<LLMModel> Function(String) resolve;
  bool _busy = false;
  final _worldbookBases = Expando<AuthorWorldbookEditBase>();

  Future<Map<String, dynamic>> apply(AuthorEdit edit) =>
      api.applyAuthorEdit(sessionId, edit,
          expectedWorldbookBase: _worldbookBases[edit]);

  Future<AuthorDeskReply> send(String input, {String? model}) async {
    final text = input.trim();
    if (text.isEmpty) throw ArgumentError.value(input, 'input');
    if (_busy) throw StateError('An author desk request is already running');
    _busy = true;
    try {
      final modelName = model ?? await defaultModelName();
      final editingContext = await api.getAuthorDeskEditingContext(sessionId);
      final context = editingContext.context;
      final history = await api.getAuthorChat(sessionId);
      final messages = buildAuthorMessages(
        context: buildAuthorDeskContext(
          novelName: context['novel_name']?.toString() ?? '',
          novelDescription: context['novel_description']?.toString() ?? '',
          cards: (context['cards'] as List)
              .whereType<Map<String, dynamic>>()
              .toList(),
          worldbookEntries: (context['worldbook_entries'] as List)
              .whereType<Map<String, dynamic>>()
              .toList(),
          recentMessages: (context['recent_messages'] as List)
              .whereType<Map<String, dynamic>>()
              .toList(),
          directorPlan: context['director_plan']?.toString() ?? '',
          worldState: context['world_state']?.toString() ?? '',
          currentEvent: context['current_event']?.toString() ?? '',
          currentLocation: context['current_location']?.toString() ?? '',
          currentNotes: context['author_notes']?.toString() ?? '',
        ),
        history: history,
        userMessage: text,
      );
      final raw = modelName == 'mock' || modelName.isEmpty
          ? '{"reply":"（mock 助手）管道正常。配置真实模型后即可讨论剧情、提案改书与更新舞台指令。"}'
          : await (await resolve(modelName)).complete(messages,
              params: const LLMParams(maxTokens: 1500, temperature: 0.7));
      final parsed = parseAuthorReply(raw);
      for (final edit in parsed.edits) {
        if (edit.kind == 'worldbook') {
          _worldbookBases[edit] = editingContext.worldbookBase;
        }
      }
      await api.appendAuthorChat(sessionId, [
        {'role': 'user', 'content': text},
        {'role': 'assistant', 'content': parsed.reply},
      ]);
      return parsed;
    } finally {
      _busy = false;
    }
  }
}
