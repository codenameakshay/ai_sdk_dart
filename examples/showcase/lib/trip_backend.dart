import 'dart:async';

import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';

/// [RemoteConversationBackend] with what this app needs and the SDK lacks.
///
/// Every workaround of the app for `ai_sdk_flutter_ui` is in this class. Once
/// the SDK closes these gaps, delete it and use the inner backend.
class TripBackend
    implements
        ConversationBackend,
        ConversationRetryBackend,
        ConversationMessageEditBackend {
  TripBackend(this._inner) {
    _subscription = _inner.changes.listen(_changes.add);
    // SDK gap: the inner backend ignores an approval that waits in the
    // conversation it starts with, and then Approve does nothing. It does
    // register one that it restores.
    _inOrder(() => _replaceMessages(conversation.messages));
  }

  final RemoteConversationBackend _inner;
  final _changes = StreamController<Conversation>.broadcast();
  late final StreamSubscription<Conversation> _subscription;
  Future<void> _last = Future.value();
  var _disposed = false;

  /// Runs [action] after the earlier ones. Replacing messages stops a running
  /// turn, and two replacements at once would lose one of them.
  Future<void> _inOrder(Future<void> Function() action) {
    final done = _last.then((_) async {
      if (!_disposed) await action();
    });
    _last = done.then((_) {}, onError: (_) {});
    return done;
  }

  @override
  Conversation get conversation => _inner.conversation;

  @override
  Stream<Conversation> get changes => _changes.stream;

  /// SDK gap: the inner backend does not publish the user's message. It would
  /// show up only with the first event of the answer, and never without one.
  @override
  Future<void> send(String text) => _inOrder(() => _ask(text));

  Future<void> _ask(String text) {
    final asking = _inner.send(text);
    // The message is in the conversation once pending microtasks have run.
    Timer.run(_publish);
    return asking;
  }

  /// SDK gap: the inner backend cannot retry. Asking again is safe here,
  /// because the only tool needs a new approval each time.
  @override
  Future<void> retryLastTurn() => _inOrder(() async {
    final messages = conversation.messages;
    final question = messages.lastIndexWhere(
      (message) => message.role == ConversationRole.user,
    );
    if (question < 0) throw ConversationRetryError('There is no question.');
    final text = messages[question].parts.whereType<TextPart>().first.text;
    await _replaceMessages(messages.sublist(0, question));
    await _ask(text);
  });

  @override
  ConversationRetryInfo get retryInfo {
    final last = conversation.messages.lastOrNull;
    final unanswered =
        last?.role == ConversationRole.user ||
        last?.status == ConversationMessageStatus.failed ||
        last?.status == ConversationMessageStatus.interrupted;
    return ConversationRetryInfo(
      unanswered
          ? ConversationRetryAvailability.available
          : ConversationRetryAvailability.noFailedTurn,
    );
  }

  /// SDK gap: the inner backend cannot save an edit, so a slider or checklist
  /// in an answer would forget its state. An edit waits for the running turn,
  /// because replacing messages stops it.
  @override
  Future<void> updateMessage(ConversationMessage message) => _inOrder(
    () => _replaceMessages([
      for (final old in conversation.messages)
        old.id == message.id ? message : old,
    ]),
  );

  @override
  Future<void> respondToApproval({
    required String approvalId,
    required bool approved,
    String? reason,
  }) => _inOrder(
    () => _inner.respondToApproval(
      approvalId: approvalId,
      approved: approved,
      reason: reason,
    ),
  );

  @override
  Future<void> interrupt() => _inner.interrupt();

  @override
  Future<void> restore(Map<String, dynamic> encoded) => _inner.restore(encoded);

  Future<void> _replaceMessages(List<ConversationMessage> messages) =>
      _inner.restore(
        ConversationCodec.encode(
          Conversation(
            id: conversation.id,
            messages: messages,
            metadata: conversation.metadata,
            extra: conversation.extra,
          ),
        ),
      );

  void _publish() {
    if (!_changes.isClosed) _changes.add(conversation);
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    await _subscription.cancel();
    await _inner.dispose();
    await _changes.close();
  }
}
