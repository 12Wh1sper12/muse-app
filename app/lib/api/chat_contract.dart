import '../core/chat/story_line.dart';
import '../core/chat/isolation.dart';
import '../core/prompt.dart';
import '../core/persona.dart';
import '../models.dart';

export '../core/chat/story_line.dart'
    show StoryLine, StoryLineState, defaultStoryLineId;
export '../core/prompt.dart' show PromptProjectionMode;
export '../core/chat/isolation.dart' show OutputPublicationPolicy;

enum ChatTurnOutcome { committed, cancelled, failed, unknown }

/// Cancellation is an intent. Only [ChatTurnResult.outcome] confirms rollback.
class ChatCancellation {
  bool _cancelled = false;
  final _listeners = <void Function()>[];
  bool get isCancelled => _cancelled;
  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final listener in List.of(_listeners)) {
      listener();
    }
  }

  void addListener(void Function() listener) {
    _listeners.add(listener);
    if (_cancelled) listener();
  }

  void removeListener(void Function() listener) => _listeners.remove(listener);
}

class ChatMetadata {
  final Map<String, String> memberRevisions;
  final String name;

  /// Current session membership, separate from historical display identities.
  final List<String> memberIds;
  final Map<String, String> names;
  final Map<String, String> avatars;
  final Map<String, Map<String, dynamic>> cards;

  /// 玩家设定；显示层正则展开 {{user}} 时用它的名字。
  final PlayerPersona player;
  const ChatMetadata({
    this.memberRevisions = const {},
    required this.name,
    required this.memberIds,
    required this.names,
    required this.avatars,
    required this.cards,
    this.player = const PlayerPersona(),
  });
}

class ChatHistory {
  final List<ChatMessage> messages;
  final Map<String, ({int count, int index})> groups;
  const ChatHistory(this.messages, this.groups);
}

class ChatTurnRequest {
  final Map<String, String> memberRevisions;
  final String sessionId;
  final String storyLineId;
  final String content;
  final Map<String, Map<String, dynamic>> cards;

  /// Public display names, including historical identities when available.
  final Map<String, String> characterNames;
  final bool coordinator;
  final bool requireStrict;
  final OutputPublicationPolicy? outputPublicationPolicy;

  /// Explicit Phase 1 prompt comparison mode; legacy is the safe default.
  final PromptProjectionMode promptProjection;
  final bool skipUserSave;

  /// Greeting creation committed this user row; retain normal player semantics.
  final bool userAlreadySaved;
  final String? savedUserMessageId;
  final String? speakerOverride;
  final bool directorRetry;
  final String? replyToMessageId;
  final String? directorOperationId;
  final String? modelOperationId;
  final String? modelRetryRunId;
  final bool resumePartial;

  /// 继续写：接着 [replyToMessageId] 这条 AI 消息往下写，结果存成它的新版本
  /// （原文 + 续写）。和 [resumePartial] 不同，不要求原消息是被截断或停止的。
  final bool extendMessage;
  const ChatTurnRequest({
    this.memberRevisions = const {},
    required this.sessionId,
    required this.storyLineId,
    required this.content,
    required this.cards,
    this.characterNames = const {},
    required this.coordinator,
    this.requireStrict = false,
    this.outputPublicationPolicy,
    this.promptProjection = PromptProjectionMode.legacy,
    this.skipUserSave = false,
    this.userAlreadySaved = false,
    this.savedUserMessageId,
    this.speakerOverride,
    this.directorRetry = false,
    this.replyToMessageId,
    this.directorOperationId,
    this.modelOperationId,
    this.modelRetryRunId,
    this.resumePartial = false,
    this.extendMessage = false,
  });
}

class ChatTurnResult {
  final ChatTurnOutcome outcome;
  final String? runId;
  final String? directorOperationId;
  final String? modelOperationId;
  final String? error;
  final String? errorCode;
  final bool emptyReply;
  final bool userSaved;
  final bool strict;

  /// Legacy retry must target the failed speaker, never the last successful one.
  final String? failedSpeakerId;
  final String? partialMessageId;
  final bool retrySafe;
  final bool directorStoppedBeforeSpeakers;
  const ChatTurnResult({
    required this.outcome,
    this.runId,
    this.directorOperationId,
    this.modelOperationId,
    this.error,
    this.errorCode,
    this.emptyReply = false,
    this.userSaved = false,
    this.strict = false,
    this.failedSpeakerId,
    this.partialMessageId,
    this.retrySafe = true,
    this.directorStoppedBeforeSpeakers = false,
  });
}

/// UI port. Production implementation is confined to api/chat.dart.
abstract class ChatGateway {
  Future<ChatTurnResult> reconcile(
          ChatTurnRequest request, ChatTurnResult prior) async =>
      prior;
  Future<ChatMetadata> loadMetadata(String sessionId, List<String> memberIds);
  Future<StoryLineState> loadStoryLines(String sessionId);
  Future<ChatHistory> loadHistory(String sessionId, String storyLineId);
  Future<ChatTurnResult> generate(
    ChatTurnRequest request,
    ChatCancellation cancellation,
    void Function(ChatEvent) onEvent,
  );
  Future<void> edit(
      String sessionId, String storyLineId, String messageId, String content);
  Future<void> delete(String sessionId, String storyLineId, String messageId);
  Future<void> publishQuarantinedMessage(String sid, String mid,
          {String storyLineId = defaultStoryLineId}) async =>
      throw UnsupportedError('此对话不支持隔离消息处置');
  Future<void> editAndPublishQuarantinedMessage(
          String sid, String mid, String content,
          {String storyLineId = defaultStoryLineId}) async =>
      throw UnsupportedError('此对话不支持隔离消息处置');
  Future<void> discardQuarantinedMessage(String sid, String mid,
          {String storyLineId = defaultStoryLineId}) async =>
      throw UnsupportedError('此对话不支持隔离消息处置');
  Future<void> switchVersion(
      String sessionId, String storyLineId, String groupId, int index);
  Future<Trace?> trace(String sessionId, String storyLineId, String messageId);
}
