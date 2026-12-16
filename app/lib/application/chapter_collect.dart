import '../api.dart';
import '../core/chat/narrative_parser.dart';
import '../core/manuscript.dart' show ChapterConflictException;
import '../models.dart';

/// 收进章节：把一段写作对话整理成章节正文。
///
/// 用保存的原文（改写层正则已作用过），不用只改显示的那层；HTML 面板、
/// 代码块和检定记录、被拦截的消息都不收，夹在句子里的 HTML 标签去掉、字留下。
/// Markdown 的强调符号去掉，对白的引号保留。玩家的话可以收也可以不收，
/// 收的时候原样成段。
String collectedChapterText(
  Iterable<ChatMessage> messages, {
  required bool includePlayer,
}) {
  final passages = <String>[];
  for (final message in messages) {
    if (message.variant != null || message.quarantined) continue;
    if (message.isUser && !includePlayer) continue;
    if (!message.isUser && !message.isAssistant) continue;
    final text = _prose(message.content);
    if (text.isNotEmpty) passages.add(text);
  }
  return passages.join('\n\n');
}

/// HTML tags left inside a line of prose (a panel that did not start its own
/// line). The words stay, the tags go.
final _leftoverTag = RegExp(r'</?[a-zA-Z][a-zA-Z0-9-]*(?:\s[^<>]*)?/?>');

String _prose(String content) {
  final document = narrativeParser.parse(content);
  final paragraphs = <String>[];
  for (final block in document.blocks) {
    switch (block.kind) {
      case BlockKind.paragraph:
      case BlockKind.blockquote:
        final text = block.segments
            .map((s) => s.text)
            .join()
            .replaceAll(_leftoverTag, '')
            .trim();
        if (text.isNotEmpty) paragraphs.add(text);
      case BlockKind.codeBlock:
      case BlockKind.panel:
      case BlockKind.web:
        break;
    }
  }
  return paragraphs.join('\n\n');
}

/// Where the collected text goes.
sealed class ChapterTarget {
  const ChapterTarget();
}

/// A new chapter at the end of the book.
class NewChapterTarget extends ChapterTarget {
  final String title;
  const NewChapterTarget(this.title);
}

/// The end of an existing chapter.
class AppendChapterTarget extends ChapterTarget {
  final String chapterId;
  const AppendChapterTarget(this.chapterId);
}

/// The chapter changed between reading and writing it (the writing desk
/// saved in between). Nothing was written; reading again and retrying is
/// safe.
class ChapterChangedWhileCollecting implements Exception {
  const ChapterChangedWhileCollecting();
  @override
  String toString() => '章节刚被改过，没有写入。请重试。';
}

/// Writes [text] into the book. Returns the chapter id.
Future<String> collectIntoChapter(
  ApiClient api, {
  required String bookId,
  required ChapterTarget target,
  required String text,
}) async {
  final body = text.trim();
  if (body.isEmpty) throw StateError('没有可以收进章节的内容');
  switch (target) {
    case NewChapterTarget(:final title):
      final name = title.trim().isEmpty ? '未命名章节' : title.trim();
      return api.createChapter(novelId: bookId, title: name, content: body);
    case AppendChapterTarget(:final chapterId):
      final chapter = await api.getChapter(chapterId);
      if (chapter == null || chapter['novel_id'] != bookId) {
        throw StateError('这一章已经不在了');
      }
      final existing = (chapter['content'] as String? ?? '').trimRight();
      try {
        await api.saveChapter(
          id: chapterId,
          expectedRevision: chapter['revision'] as int,
          content: existing.isEmpty ? body : '$existing\n\n$body',
        );
      } on ChapterConflictException {
        throw const ChapterChangedWhileCollecting();
      }
      return chapterId;
  }
}
