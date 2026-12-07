import '../api.dart';
import 'greeting_preview.dart';

typedef GreetingStartReceipt = ({
  String sessionId,
  List<String> memberIds,
  bool reused
});

typedef GreetingStartCommand = Future<GreetingStartReceipt> Function({
  required String operationId,
  required String cardId,
  required GameChatOpening opening,
  required String initialUserMessage,
});

/// Owns the first-send intent, independently of route/widget transitions.
/// Failed/uncertain receipts retry the same frozen text and operation identity.
class GreetingStartOperation {
  GreetingStartOperation(this.api, this.preview,
      {GreetingStartCommand? startCommand})
      : _start = startCommand ?? api.startGameChat;
  final ApiClient api;
  final GreetingPreview preview;
  final GreetingStartCommand _start;
  Future<GreetingStartReceipt>? _pending;
  GreetingStartReceipt? receipt;

  Future<GreetingStartReceipt> commit(String firstReply) {
    if (receipt case final saved?) return Future.value(saved);
    if (_pending case final pending?) return pending;
    if (!preview.frozen && firstReply.trim().isEmpty) {
      throw const FormatException('首条回复不能为空');
    }
    preview.freeze(firstReply);
    late final Future<GreetingStartReceipt> operation;
    operation = _start(
            operationId: preview.operationId,
            cardId: preview.cardId,
            opening: preview.selected,
            initialUserMessage: preview.firstReply!)
        .then((saved) {
      receipt = saved;
      return saved;
    }).whenComplete(() {
      if (identical(_pending, operation)) _pending = null;
    });
    return _pending = operation;
  }
}
