import '../api.dart';
import '../core/llm/llm.dart';
import '../core/llm/resolve.dart';
import '../core/manuscript.dart';

class ChapterRevisionProposal {
  const ChapterRevisionProposal(this.chapterId, this.baseRevision, this.reply);
  final String chapterId;
  final int baseRevision;
  final ReviseReply reply;
}

/// Legacy revision capability retained without its screen or local UI turns.
class ChapterRevisionService {
  ChapterRevisionService(this.api,
      {Future<LLMModel> Function(String)? resolver})
      : resolve = resolver ?? resolveLlm;
  final ApiClient api;
  final Future<LLMModel> Function(String) resolve;

  Future<ChapterRevisionProposal> request(String chapterId, String input,
      {List<Map<String, dynamic>> history = const [], String? model}) async {
    if (input.trim().isEmpty) throw ArgumentError.value(input, 'input');
    final ch = await api.getChapter(chapterId);
    if (ch == null) throw StateError('Chapter no longer exists');
    final novelId = ch['novel_id'] as String;
    final brief = await api.getCreatorBrief(novelId);
    final others = (await api.listChapters(novelId))
        .where((c) => c['id'] != chapterId)
        .map((c) => {'title': c['title'], 'summary': c['summary']})
        .toList();
    final novel = await api.getNovel(novelId);
    final revisionAtSend = ch['revision'] as int;
    final messages = buildReviseMessages(
      context: buildReviseContext(
        novelName: novel?['name']?.toString() ?? '',
        chapterTitle: ch['title'] as String,
        chapterContent: ch['content'] as String,
        creatorBrief: brief,
        otherChapters: others,
      ),
      history: history,
      userMessage: input.trim(),
    );
    final modelName = model ?? await defaultModelName();
    final raw = modelName == 'mock' || modelName.isEmpty
        ? '{"reply":"（mock 改稿助手）管道正常。配置真实模型后，我会基于创作宪法与本章正文给出完整改稿提案。"}'
        : await (await resolve(modelName)).complete(messages,
            params: const LLMParams(maxTokens: 6000, temperature: 0.7));
    return ChapterRevisionProposal(
        chapterId, revisionAtSend, parseReviseReply(raw));
  }

  Future<void> apply(ChapterRevisionProposal proposal) async {
    final text = proposal.reply.revision;
    if (text == null) throw StateError('No proposed revision');
    await api.saveChapter(
        id: proposal.chapterId,
        expectedRevision: proposal.baseRevision,
        content: text);
  }
}
