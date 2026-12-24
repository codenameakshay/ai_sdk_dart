import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_remote/ai_sdk_remote.dart';
import 'package:flutter/foundation.dart' show debugPrint;

import 'chat_controller.dart';
import 'error_text.dart' show shortErrorText;
import 'tool_history.dart';

/// Where a chat that you can store gets its answers.
///
/// Use [LocalConversationBackend] for an agent in the app, or
/// [RemoteConversationBackend] for a server. Implement it for a source of your
/// own. Restoring a snapshot must only decode data: it must not call a tool or
/// a model.
abstract interface class ConversationBackend {
  /// The conversation now, with the part of the answer that has arrived.
  Conversation get conversation;

  /// Gives the whole conversation after each change.
  Stream<Conversation> get changes;

  /// Adds [text] as a user message and gets the answer. A running answer is
  /// stopped first.
  ///
  /// The future completes when the answer is complete, was stopped, or waits
  /// for an approval. When the run fails, the answer gets the status
  /// [ConversationMessageStatus.failed]. [LocalConversationBackend] does not
  /// throw the error. [RemoteConversationBackend] does, and when nothing of the
  /// answer has arrived, it adds no failed message.
  Future<void> send(String text);

  /// Stops the running answer. What has arrived stays, with the status
  /// [ConversationMessageStatus.interrupted].
  ///
  /// A turn that waits for an approval has nothing to stop. With the backends of
  /// this package, it keeps the status
  /// [ConversationMessageStatus.pendingApproval], and its question can still be
  /// answered, also in the saved conversation.
  Future<void> interrupt();

  /// Replaces the conversation with a stored one, as `ConversationCodec.encode`
  /// wrote it. A running answer is stopped first.
  ///
  /// The backends of this package throw when the data is not valid, and then
  /// keep the conversation that they had.
  Future<void> restore(Map<String, dynamic> encoded);

  /// Answers the tool approval with [approvalId]. When no other approval waits,
  /// the turn goes on.
  ///
  /// [LocalConversationBackend] does not wait for the rest of the answer: follow
  /// [changes]. The future of [RemoteConversationBackend] completes when that
  /// answer is complete, and fails when the request fails.
  ///
  /// The backends of this package do nothing when that approval is already
  /// answered or no longer waits. For them, [ConversationChatController]
  /// reports the second case as its error.
  Future<void> respondToApproval({
    required String approvalId,
    required bool approved,
    String? reason,
  });

  /// Stops the running answer and closes [changes]. After it, the other methods
  /// of the backends in this package throw a [StateError], except [interrupt],
  /// which does nothing.
  Future<void> dispose();
}

/// Whether the last turn can be asked again, and why not.
enum ConversationRetryAvailability {
  /// It can be asked again.
  available,

  /// The last turn did not fail.
  noFailedTurn,

  /// A tool call waits for the user. Answer it instead.
  pendingApproval,

  /// A tool may have run in the last turn, and a retry could do its work twice.
  unsafe,

  /// The backend is not a [ConversationRetryBackend].
  unsupported,
}

/// Tells whether [ConversationRetryBackend.retryLastTurn] can be used now.
class ConversationRetryInfo {
  /// Creates the information, for a backend of your own.
  const ConversationRetryInfo(this.availability, {this.reason});

  /// Whether a retry is possible, and why not.
  final ConversationRetryAvailability availability;

  /// An English text that explains why a retry is not possible, or null.
  final String? reason;

  /// Whether a retry is possible.
  bool get isAvailable =>
      availability == ConversationRetryAvailability.available;
}

/// A [ConversationBackend] implements it too when it can ask the last question
/// again.
abstract interface class ConversationRetryBackend {
  /// Whether [retryLastTurn] can be used now.
  ConversationRetryInfo get retryInfo;

  /// Removes the failed answer and asks the last question again.
  ///
  /// Throws a [ConversationRetryError] when [retryInfo] does not allow it.
  Future<void> retryLastTurn();
}

/// Optional capability: a backend that can replace a stored message, so
/// [ConversationChatController.updateMessage] can save per-message data such as
/// UI state.
abstract interface class ConversationMessageEditBackend {
  /// Replaces the message with [message]'s id. Throws when no message has that
  /// id.
  ///
  /// A restore can start while this write is still running. The restored
  /// conversation must win: a write that finishes after
  /// [ConversationBackend.restore] was called must not change it.
  Future<void> updateMessage(ConversationMessage message);
}

/// The answer of a [ConversationChatController] failed.
///
/// It is the [ChatController.error] when the server ended the answer with an
/// error, or when a restored conversation ends with a failed answer.
class ConversationFailedError extends StateError {
  /// Creates an error with the text that the server sent, if any, or with the
  /// error that ended a local run.
  ConversationFailedError({this.serverText, this.cause})
    : super('Conversation request failed.');

  /// What the server wrote for the user, such as the message of a
  /// `ChatException`. Null when it wrote nothing.
  final String? serverText;

  /// The error that ended the run of a [LocalConversationBackend], such as the
  /// provider's refusal of a wrong key. Null for a remote or a restored answer.
  ///
  /// It is for the app and its log. It can hold private data, so it is not in
  /// [toString], and the conversation does not store it.
  final Object? cause;

  @override
  String toString() => serverText ?? super.toString();
}

/// A retry was refused. Nothing was sent.
class ConversationRetryError implements Exception {
  /// Creates an error with a [message].
  ConversationRetryError(this.message);

  /// An English text that explains why.
  final String message;
  @override
  String toString() => message;
}

/// There is no failed turn to ask again, or a retry could do a tool's work
/// twice.
class RetryUnsafeError extends ConversationRetryError {
  /// Creates an error with a message.
  RetryUnsafeError(super.message);
}

/// The backend cannot retry, because it is not a [ConversationRetryBackend].
class RetryUnsupportedError extends ConversationRetryError {
  /// Creates an error with a message.
  RetryUnsupportedError(super.message);
}

/// Holds a conversation that you can store, for a UI of your own.
///
/// With the widgets of this package, pass it to [AiChatScaffold.conversation].
/// For the API of a [ChatController], wrap it in a
/// [ConversationChatController].
///
/// After [dispose], its methods throw a [StateError].
class ConversationController {
  /// Creates a controller for [backend], and disposes it later unless
  /// [disposeBackend] is false.
  ConversationController(this.backend, {this.disposeBackend = true}) {
    _subscription = backend.changes.listen((value) {
      _conversation = value;
      _listeners.add(null);
    });
  }

  /// Where the answers come from.
  final ConversationBackend backend;

  /// Whether this controller owns and disposes [backend]. Set false when a
  /// provider or another lifecycle scope owns the backend.
  final bool disposeBackend;
  late Conversation _conversation = backend.conversation;
  final _listeners = StreamController<void>.broadcast();
  late final StreamSubscription<Conversation> _subscription;
  bool _disposed = false;
  int _restoreGeneration = 0;
  int _restoreOperations = 0;
  int _restoreCount = 0;

  /// How often [restore] has replaced the [conversation]. A widget that keeps
  /// something for a message id can forget it when this changes: a stored
  /// conversation can have the same ids.
  int get restoreCount => _restoreCount;

  /// The latest conversation. Store `ConversationCodec.encode` of it to
  /// [restore] it later.
  Conversation get conversation => _conversation;

  /// Gives an event after each change of [conversation]. You can listen more
  /// than once.
  Stream<void> get changes => _listeners.stream;

  void _checkNotDisposed() {
    if (_disposed) throw StateError('Conversation controller is disposed');
  }

  /// Adds [text] as a user message and gets the answer. See
  /// [ConversationBackend.send].
  Future<void> send(String text) {
    _checkNotDisposed();
    return backend.send(text);
  }

  /// Whether [retryLastTurn] can be used now.
  ConversationRetryInfo get retryInfo => backend is ConversationRetryBackend
      ? (backend as ConversationRetryBackend).retryInfo
      : const ConversationRetryInfo(
          ConversationRetryAvailability.unsupported,
          reason: 'This conversation backend does not support retry.',
        );

  /// Removes the failed answer and asks the last question again.
  ///
  /// Fails with a [ConversationRetryError] when [retryInfo] does not allow it.
  Future<void> retryLastTurn() {
    _checkNotDisposed();
    final retry = backend;
    if (retry is ConversationRetryBackend) {
      return (retry as ConversationRetryBackend).retryLastTurn();
    }
    return Future.error(
      RetryUnsupportedError(
        'This conversation backend does not support retry.',
      ),
    );
  }

  /// Stops the running answer and keeps what has arrived.
  Future<void> interrupt() {
    _checkNotDisposed();
    return backend.interrupt();
  }

  /// Replaces the conversation with a stored one. See
  /// [ConversationBackend.restore].
  Future<void> restore(Map<String, dynamic> encoded) async {
    _checkNotDisposed();
    _restoreGeneration++;
    _restoreOperations++;
    try {
      await backend.restore(encoded);
      _restoreCount++;
      if (!_disposed) _listeners.add(null);
    } finally {
      _restoreOperations--;
    }
  }

  /// Answers a tool call that waits. See
  /// [ConversationBackend.respondToApproval].
  Future<void> respondToApproval({
    required String approvalId,
    required bool approved,
    String? reason,
  }) {
    _checkNotDisposed();
    return backend.respondToApproval(
      approvalId: approvalId,
      approved: approved,
      reason: reason,
    );
  }

  /// Stops listening to the [backend], and disposes it when [disposeBackend] is
  /// true. A second call does nothing.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final cancelSubscription = _subscription.cancel();
    final disposeOwnedBackend = disposeBackend
        ? backend.dispose()
        : Future<void>.value();
    await Future.wait([cancelSubscription, disposeOwnedBackend]);
    unawaited(_listeners.close().catchError((Object _) {}));
  }
}

/// Shows a [ConversationController] as a [ChatController], so that the chat
/// widgets can show a conversation that you can store.
///
/// [sendMessage] and [reload] go to the backend, which has its own agent, so
/// the agent that you pass is ignored. [append] and [clear] do not change the
/// conversation: use [ConversationController.restore] to replace it.
/// [streamingContent] is always empty, because the answer that is under way is
/// the last of [messages].
class ConversationChatController extends ChatController {
  /// Shows [conversationController] as a [ChatController]. It disposes that
  /// controller later, unless [disposeConversationController] is false.
  ConversationChatController(
    this.conversationController, {
    this.disposeConversationController = true,
    super.notificationScheduler,
  }) : super() {
    _snapshotRestoreGeneration = conversationController._restoreGeneration;
    _conversationSubscription = conversationController.changes.listen((_) {
      if (_snapshotRestoreGeneration !=
          conversationController._restoreGeneration) {
        _resetForRestore();
      }
      _snapshot = _withPendingMessageEdits(conversationController.conversation);
      _awaitingBackendSnapshot = false;
      _failureDismissed = false;
      _refreshFromSnapshot();
    });
    _refreshFromSnapshot();
  }

  void _resetForRestore() {
    _snapshotRestoreGeneration = conversationController._restoreGeneration;
    ++_operationGeneration;
    _sending = false;
    _awaitingBackendSnapshot = false;
    _pendingMessageEdits.clear();
    _messageEditQueues.clear();
    // A restored conversation can hold that answer again.
    _replacedAnswerId = null;
    // The error was about the conversation before.
    _conversationError = null;
  }

  /// The conversation that this controller shows.
  final ConversationController conversationController;

  /// Whether [dispose] also disposes [conversationController]. True by default.
  final bool disposeConversationController;
  late Conversation _snapshot = conversationController.conversation;
  late final StreamSubscription<void> _conversationSubscription;
  late int _snapshotRestoreGeneration;
  bool _sending = false;
  int _operationGeneration = 0;
  bool _awaitingBackendSnapshot = false;

  /// The answer that the message being sent replaces, if there was one.
  String? _replacedAnswerId;
  bool _failureDismissed = false;
  final _messageEditQueues = <String, Future<void>>{};
  final _pendingMessageEdits = <String, _PendingMessageEdit>{};
  Object? _conversationError;

  /// The [_conversationError] that came from the failed answer in [_snapshot].
  ConversationFailedError? _answerError;
  ChatStatus _conversationStatus = ChatStatus.ready;

  @override
  List<ModelMessage> get messages => [
    for (final message in _snapshot.messages) _toModelMessage(message),
  ];

  /// Snapshot messages with their persisted [ConversationMessage.id] and
  /// [ConversationMessage.status]. Model and finish reason are not part of
  /// the snapshot, so those fields are null.
  @override
  List<ChatMessage> get chatMessages => [
    for (final message in _snapshot.messages)
      ChatMessage(
        id: message.id,
        message: _toModelMessage(message),
        status: message.status,
      ),
  ];

  @override
  ChatStatus get status => _conversationStatus;

  @override
  bool get isLoading =>
      _conversationStatus == ChatStatus.submitted ||
      _conversationStatus == ChatStatus.streaming;

  @override
  bool get isStreaming => _conversationStatus == ChatStatus.streaming;

  @override
  Object? get error => _conversationError;

  @override
  String get streamingContent => '';

  /// Replaces the text of the message with [id] by [message]'s text, keeping its
  /// id, role, status, metadata and other parts, as [ChatController.updateMessage]
  /// does. The snapshot updates at once and the backend saves it; a backend
  /// failure becomes [error]. Returns false when the message is missing or
  /// streaming, a restore is in progress, or the backend does not implement
  /// [ConversationMessageEditBackend].
  @override
  bool updateMessage(String id, ModelMessage message) {
    if (isDisposed) return false;
    if (conversationController._restoreOperations > 0) return false;
    if (_snapshotRestoreGeneration !=
        conversationController._restoreGeneration) {
      _resetForRestore();
      _snapshot = conversationController.backend.conversation;
    }
    final backend = conversationController.backend;
    if (backend is! ConversationMessageEditBackend) return false;
    final index = _snapshot.messages.indexWhere((m) => m.id == id);
    if (index == -1) return false;
    final current = conversationController.backend.conversation.messages
        .where((m) => m.id == id)
        .firstOrNull;
    if (current == null ||
        current.status == ConversationMessageStatus.streaming) {
      return false;
    }
    final updated = _withText(current, message.text);
    _snapshot = Conversation(
      id: _snapshot.id,
      messages: [..._snapshot.messages]..[index] = updated,
      metadata: _snapshot.metadata,
      schemaVersion: _snapshot.schemaVersion,
      extra: _snapshot.extra,
    );
    final generation = conversationController._restoreGeneration;
    final edit = _PendingMessageEdit(
      text: message.text,
      restoreGeneration: generation,
    );
    _pendingMessageEdits[id] = edit;
    _enqueueMessageEdit(
      backend as ConversationMessageEditBackend,
      id: id,
      edit: edit,
      restoreGeneration: generation,
    );
    notifyListenersSafely(immediate: true, content: true);
    return true;
  }

  void _enqueueMessageEdit(
    ConversationMessageEditBackend backend, {
    required String id,
    required _PendingMessageEdit edit,
    required int restoreGeneration,
  }) {
    final previous = _messageEditQueues[id];
    if (previous == null) {
      try {
        final current = _currentMessageForEdit(id);
        _observeMessageEdit(
          backend.updateMessage(_withText(current, edit.text)),
          id: id,
          edit: edit,
          restoreGeneration: restoreGeneration,
        );
      } catch (error) {
        _finishMessageEdit(id, edit, restoreGeneration, error: error);
      }
      return;
    }

    final write = previous.then<void>((_) async {
      if (isDisposed ||
          restoreGeneration != conversationController._restoreGeneration) {
        return;
      }
      try {
        final current = _currentMessageForEdit(id);
        await backend.updateMessage(_withText(current, edit.text));
        _finishMessageEdit(id, edit, restoreGeneration);
      } catch (error) {
        _finishMessageEdit(id, edit, restoreGeneration, error: error);
      }
    });
    _messageEditQueues[id] = write;
    unawaited(write.then((_) => _clearFinishedQueue(id, write)));
  }

  ConversationMessage _currentMessageForEdit(String id) {
    final current = conversationController.backend.conversation.messages
        .where((message) => message.id == id)
        .firstOrNull;
    if (current == null) {
      throw ArgumentError.value(id, 'id', 'No message has this id');
    }
    if (current.status == ConversationMessageStatus.streaming) {
      throw StateError('Cannot edit a streaming message');
    }
    return current;
  }

  void _observeMessageEdit(
    Future<void> write, {
    required String id,
    required _PendingMessageEdit edit,
    required int restoreGeneration,
  }) {
    late final Future<void> settled;
    settled = write.then<void>(
      (_) => _finishMessageEdit(id, edit, restoreGeneration),
      onError: (Object error, StackTrace _) =>
          _finishMessageEdit(id, edit, restoreGeneration, error: error),
    );
    _messageEditQueues[id] = settled;
    unawaited(settled.then((_) => _clearFinishedQueue(id, settled)));
  }

  void _clearFinishedQueue(String id, Future<void> write) {
    if (identical(_messageEditQueues[id], write)) {
      _messageEditQueues.remove(id);
    }
  }

  void _finishMessageEdit(
    String id,
    _PendingMessageEdit edit,
    int restoreGeneration, {
    Object? error,
  }) {
    if (identical(_pendingMessageEdits[id], edit)) {
      _pendingMessageEdits.remove(id);
    }
    if (error != null) {
      _recordEditFailure(error, restoreGeneration);
    }
  }

  Conversation _withPendingMessageEdits(Conversation value) {
    final messages = [...value.messages];
    var changed = false;
    for (final entry in _pendingMessageEdits.entries.toList()) {
      final id = entry.key;
      final edit = entry.value;
      if (edit.restoreGeneration != conversationController._restoreGeneration) {
        _pendingMessageEdits.remove(id);
        _messageEditQueues.clear();
        continue;
      }
      final index = messages.indexWhere((message) => message.id == id);
      if (index < 0) continue;
      messages[index] = _withText(messages[index], edit.text);
      changed = true;
    }
    if (!changed) return value;
    return Conversation(
      id: value.id,
      messages: messages,
      metadata: value.metadata,
      schemaVersion: value.schemaVersion,
      extra: value.extra,
    );
  }

  void _recordEditFailure(Object error, int generation) {
    if (generation != conversationController._restoreGeneration || isDisposed) {
      return;
    }
    _conversationError = error;
    _conversationStatus = ChatStatus.error;
    notifyListenersSafely(immediate: true, status: true);
  }

  @override
  List<LanguageModelV4ToolApprovalRequestPart> get pendingApprovalRequests =>
      _pendingApprovals();

  /// Whether [reload] can ask the last question again.
  ConversationRetryInfo get retryInfo => conversationController.retryInfo;

  /// Sends through the backend. [agent] is accepted for source compatibility
  /// with [ChatController] but is intentionally ignored by this adapter.
  @override
  Future<void> sendMessage({
    required ToolLoopAgent agent,
    required String text,
  }) => sendText(text);

  /// Sends text through the conversation backend without a model agent.
  Future<void> sendText(String text) async {
    if (isDisposed) return;
    final generation = ++_operationGeneration;
    _sending = true;
    _awaitingBackendSnapshot = true;
    _replacedAnswerId = _currentAssistant(_snapshot)?.id;
    _failureDismissed = false;
    _conversationError = null;
    _conversationStatus = ChatStatus.submitted;
    notifyListenersSafely(immediate: true, status: true, content: true);
    try {
      await conversationController.send(text);
    } catch (error) {
      if (generation != _operationGeneration || isDisposed) return;
      _fail(error);
    } finally {
      if (generation == _operationGeneration && !isDisposed) {
        _sending = false;
        _refreshFromSnapshot();
      }
    }
  }

  /// Stops the running answer and keeps what has arrived. An open approval stays
  /// in [pendingApprovalRequests] and can still be answered.
  @override
  Future<void> stop() async {
    if (isDisposed) return;
    ++_operationGeneration;
    _sending = false;
    _awaitingBackendSnapshot = false;
    await conversationController.interrupt();
    if (isDisposed) return;
    _snapshot = _withPendingMessageEdits(conversationController.conversation);
    _refreshFromSnapshot();
  }

  @override
  void addToolApprovalResponse({
    required String approvalId,
    required bool approved,
    String? reason,
  }) {
    if (isDisposed) return;
    final generation = _operationGeneration;
    final backend = conversationController.backend;
    // A custom backend can take an answer and publish its snapshot later.
    final answersAtOnce =
        backend is LocalConversationBackend ||
        backend is RemoteConversationBackend;
    final before = backend.conversation;
    final response = conversationController.respondToApproval(
      approvalId: approvalId,
      approved: approved,
      reason: reason,
    );
    // Like a new message, an accepted answer replaces an earlier error.
    final isAccepted =
        answersAtOnce && !identical(before, backend.conversation);
    if (isAccepted) _conversationError = null;
    unawaited(
      response
          .then((_) {
            if (generation != _operationGeneration || isDisposed) return;
            if (isAccepted && _conversationError != null) {
              _conversationError = null;
              _refreshFromSnapshot();
            }
            // A second tap on an answered question is harmless. Any other
            // answer that changed nothing has to show, or it would look given.
            if (answersAtOnce &&
                identical(before, backend.conversation) &&
                !_isOpenOrAnswered(before, approvalId)) {
              throw StateError(
                'No approval with the id "$approvalId" waits for an answer.',
              );
            }
          })
          .catchError((error) {
            if (generation != _operationGeneration || isDisposed) return;
            _fail(error);
          }),
    );
  }

  static bool _isOpenOrAnswered(Conversation conversation, String approvalId) {
    final current = _currentAssistant(conversation);
    return conversation.messages.any(
      (message) => message.parts.whereType<ApprovalPart>().any(
        (part) =>
            (part.approvalId ?? part.id) == approvalId &&
            (part.status != ApprovalStatus.pending ||
                identical(message, current)),
      ),
    );
  }

  @override
  void clearError() {
    if (isDisposed) return;
    if (_conversationError == null) return;
    _conversationError = null;
    _failureDismissed = true;
    _refreshFromSnapshot();
  }

  /// Removes the failed answer and asks the last question again. It does
  /// nothing while an answer is under way.
  ///
  /// When [retryInfo] does not allow it, nothing is sent and [error] says why.
  @override
  Future<void> reload({ToolLoopAgent? agent}) async {
    // A second tap on a retry button must not disturb the running request.
    if (isDisposed || isLoading) return;
    final generation = ++_operationGeneration;
    _sending = true;
    _awaitingBackendSnapshot = true;
    _replacedAnswerId = null;
    _failureDismissed = false;
    _conversationError = null;
    _conversationStatus = ChatStatus.submitted;
    notifyListenersSafely(immediate: true, status: true, content: true);
    try {
      await conversationController.retryLastTurn();
    } catch (error) {
      if (generation != _operationGeneration || isDisposed) return;
      _fail(error);
    } finally {
      if (generation == _operationGeneration && !isDisposed) {
        _sending = false;
        _refreshFromSnapshot();
      }
    }
  }

  void _fail(Object error) {
    _conversationError = error;
    _conversationStatus = ChatStatus.error;
    assert(() {
      // The screen has a sentence for users. A developer needs the error.
      debugPrint('ai_sdk_flutter_ui: the chat request failed: $error');
      return true;
    }());
    notifyListenersSafely(immediate: true, status: true, content: true);
  }

  void _refreshFromSnapshot() {
    if (isDisposed) return;
    final assistant = _shownAssistant();
    final failure = assistant?.status == ConversationMessageStatus.failed
        ? _errorOf(assistant!)
        : null;
    // The backend can also be asked without this controller. Then the answer
    // does not fail any more, or fails for another reason.
    if (_conversationError != null &&
        identical(_conversationError, _answerError) &&
        (failure == null ||
            failure.cause != _answerError!.cause ||
            failure.serverText != _answerError!.serverText)) {
      _conversationError = null;
    }
    if (_conversationError != null) {
      _conversationStatus = ChatStatus.error;
    } else if (_sending && (_awaitingBackendSnapshot || assistant == null)) {
      _conversationStatus = ChatStatus.submitted;
    } else {
      _conversationStatus = switch (assistant?.status) {
        ConversationMessageStatus.streaming => ChatStatus.streaming,
        ConversationMessageStatus.pendingApproval =>
          ChatStatus.awaitingApproval,
        ConversationMessageStatus.failed => () {
          if (!_failureDismissed) {
            _conversationError = _answerError = failure;
          }
          return ChatStatus.error;
        }(),
        _ => ChatStatus.ready,
      };
    }
    notifyListenersSafely(immediate: true, status: true, content: true);
  }

  ConversationFailedError _errorOf(ConversationMessage answer) =>
      ConversationFailedError(
        serverText: switch (answer.metadata['error']) {
          final String text when text.isNotEmpty => text,
          _ => null,
        },
        cause: switch (conversationController.backend) {
          LocalConversationBackend(:final _failure?)
              when _failure.messageId == answer.id =>
            _failure.error,
          _ => null,
        },
      );

  /// The answer of the current turn, or null while a message that is being
  /// sent replaces it. A local backend stops that answer first, and publishes
  /// it once more before the new message.
  ConversationMessage? _shownAssistant() {
    final assistant = _currentAssistant(_snapshot);
    return _sending && assistant?.id == _replacedAnswerId ? null : assistant;
  }

  List<LanguageModelV4ToolApprovalRequestPart> _pendingApprovals() {
    // The question that a new message replaces can no longer be answered.
    if (_sending && _awaitingBackendSnapshot) return const [];
    final assistant = _shownAssistant();
    if (assistant == null) return const [];
    final calls = {
      for (final part in assistant.parts.whereType<ToolCallPart>())
        part.callId: part,
    };
    final requests = <LanguageModelV4ToolApprovalRequestPart>[];
    for (final approval in assistant.parts.whereType<ApprovalPart>()) {
      final call = calls[approval.callId];
      if (approval.status != ApprovalStatus.pending || call == null) continue;
      requests.add(
        LanguageModelV4ToolApprovalRequestPart(
          approvalId: approval.approvalId ?? approval.id,
          toolCall: LanguageModelV4ToolCallPart(
            toolCallId: call.callId,
            toolName: call.name,
            input: call.arguments,
          ),
          argumentsFingerprint: approval.argumentsFingerprint,
          policyRevision: approval.policyVersion,
        ),
      );
    }
    return requests;
  }

  @override
  void dispose() {
    ++_operationGeneration;
    _messageEditQueues.clear();
    _pendingMessageEdits.clear();
    _sending = false;
    unawaited(_conversationSubscription.cancel());
    super.dispose();
    if (disposeConversationController) {
      unawaited(conversationController.dispose());
    }
  }
}

/// [saved] as a backend that starts with it has it: nothing streams.
///
/// An app can save a conversation in the middle of an answer. Without the run
/// that wrote it, that answer has ended, in the same state as after a stop.
Conversation _withoutStreams(Conversation saved) {
  bool streams(ConversationMessage message) =>
      message.status == ConversationMessageStatus.streaming;
  if (!saved.messages.any(streams)) return saved;
  return Conversation(
    id: saved.id,
    messages: [
      for (final message in saved.messages)
        if (!streams(message))
          message
        else
          ConversationMessage(
            id: message.id,
            role: message.role,
            status: ConversationMessageStatus.interrupted,
            parts: message.parts,
            metadata: message.metadata,
            extra: message.extra,
          ),
    ],
    metadata: saved.metadata,
    extra: saved.extra,
  );
}

/// The last assistant message after the last user message, if any.
ConversationMessage? _currentAssistant(Conversation conversation) {
  for (final message in conversation.messages.reversed) {
    if (message.role == ConversationRole.user) return null;
    if (message.role == ConversationRole.assistant) return message;
  }
  return null;
}

class _PendingMessageEdit {
  const _PendingMessageEdit({
    required this.text,
    required this.restoreGeneration,
  });

  final String text;
  final int restoreGeneration;
}

ConversationMessage _withText(ConversationMessage m, String text) {
  final first = m.parts.whereType<TextPart>().firstOrNull;
  return ConversationMessage(
    id: m.id,
    role: m.role,
    status: m.status,
    metadata: m.metadata,
    extra: m.extra,
    parts: [
      for (final p in m.parts)
        if (p is! TextPart)
          p
        else if (identical(p, first))
          TextPart(
            id: p.id,
            text: text,
            metadata: p.metadata,
            providerOptions: p.providerOptions,
            extra: p.extra,
          ),
      if (first == null) TextPart(id: '${m.id}-text', text: text),
    ],
  );
}

/// Runs a [ToolLoopAgent] in the app and keeps the conversation in a form that
/// you can store.
class LocalConversationBackend
    implements
        ConversationBackend,
        ConversationRetryBackend,
        ConversationMessageEditBackend {
  /// Creates a backend that goes on from `initial`. It sends nothing. A tool
  /// call in it that still waits for the user can be answered.
  ///
  /// The agent stays yours: [dispose] does not dispose its provider.
  LocalConversationBackend({
    required this._agent,
    required Conversation initial,
  }) : _conversation = _withoutStreams(initial) {
    // Runs and sends nothing: an open question only becomes answerable.
    _restorePendingApproval(_conversation);
  }

  final ToolLoopAgent _agent;
  Conversation _conversation;
  final _changes = StreamController<Conversation>.broadcast();
  CancellationToken? _cancellation;
  CancellationToken? _resumeCancellation;
  bool _disposed = false;
  int _epoch = 0;
  List<ConversationPart> _liveParts = [];
  String? _liveMessageId;

  /// Why the last run failed, and the answer that it wrote. In memory only.
  ({String messageId, Object error})? _failure;
  final _streamPartIds = <String, String>{};
  ToolApprovalReplay? _pendingReplay;
  bool _restoredBindingInvalid = false;
  final _pendingApprovalRequests =
      <String, LanguageModelV4ToolApprovalRequestPart>{};
  final _pendingApprovalResponses =
      <String, LanguageModelV4ToolApprovalResponse>{};
  Future<void>? _resumeInFlight;

  @override
  Conversation get conversation => _conversation;
  @override
  Stream<Conversation> get changes => _changes.stream;

  @override
  ConversationRetryInfo get retryInfo =>
      _retryInfoForConversation(_conversation);

  @override
  Future<void> retryLastTurn() async {
    if (_disposed) throw StateError('Conversation backend is disposed');
    final pair = _retryPair(_conversation);
    if (pair == null) {
      throw RetryUnsafeError(
        'Retry requires the latest turn to end with a failed assistant response.',
      );
    }
    final assistant = pair.$2;
    if (assistant.parts.any(_mayHaveActed)) {
      throw RetryUnsafeError(
        'This turn may have executed a tool or provider action and cannot be retried safely. Send a new request or recover the turn explicitly.',
      );
    }

    final interruption = interrupt();
    final epoch = _epoch;
    await interruption;
    if (_disposed || epoch != _epoch) return;
    final cancellation = CancellationToken();
    _cancellation = cancellation;
    _conversation = Conversation(
      id: _conversation.id,
      messages: [
        for (final message in _conversation.messages)
          if (message.id != assistant.id) message,
      ],
      metadata: _conversation.metadata,
      extra: _conversation.extra,
    );
    _liveMessageId = assistant.id;
    _liveParts = [];
    _streamPartIds.clear();
    _pendingReplay = null;
    _pendingApprovalRequests.clear();
    _pendingApprovalResponses.clear();
    _publishLive(ConversationMessageStatus.streaming);
    await _runTurn(epoch, cancellation);
  }

  void _publish(Conversation value) {
    if (_disposed) return;
    _conversation = value;
    _changes.add(value);
  }

  @override
  Future<void> send(String text) async {
    if (_disposed) throw StateError('Conversation backend is disposed');
    // The new message takes the place of an open question.
    if (_waitsForApproval) _endLiveTurn();
    final interruption = interrupt();
    final epoch = _epoch;
    await interruption;
    if (_disposed || epoch != _epoch) return;
    _pendingReplay = null;
    _restoredBindingInvalid = false;
    _pendingApprovalRequests.clear();
    _pendingApprovalResponses.clear();
    _resumeInFlight = null;
    final userId = _freshId(_conversation, 'message');
    final user = ConversationMessage(
      id: userId,
      role: ConversationRole.user,
      parts: [TextPart(id: _freshId(_conversation, 'part'), text: text)],
    );
    _publish(
      Conversation(
        id: _conversation.id,
        messages: [..._conversation.messages, user],
        metadata: _conversation.metadata,
        extra: _conversation.extra,
      ),
    );
    final cancellation = CancellationToken();
    _cancellation = cancellation;
    _liveParts = [];
    _streamPartIds.clear();
    _liveMessageId = _freshId(_conversation, 'message');
    await _runTurn(epoch, cancellation);
  }

  Future<void> _runTurn(int epoch, CancellationToken cancellation) async {
    _failure = null;
    try {
      final result = await _agent.stream(
        messages: _toModelMessages(_conversation),
        abortSignal: cancellation,
        onToolExecutionStart: (event) => _toolStarted(event, epoch),
        onToolExecutionEnd: (event) => _toolEnded(event, epoch),
      );
      await for (final event in result.stream) {
        if (_disposed || epoch != _epoch) return;
        _applyLocalEvent(event, epoch);
      }
      if (_disposed || epoch != _epoch) return;
      final steps = await result.steps;
      _mergeToolCalls(steps.expand((step) => step.toolCalls));
      final approvals = [
        for (final step in steps) ...step.toolApprovalRequests,
      ];
      if (approvals.isNotEmpty) {
        _checkShownCalls(approvals);
        _pendingReplay = ToolApprovalReplay(
          messages: [for (final step in steps) ..._replayMessagesForStep(step)],
          requests: approvals,
        );
        _pendingApprovalRequests
          ..clear()
          ..addEntries(approvals.map((r) => MapEntry(r.approvalId, r)));
        _liveParts.addAll([
          for (final request in approvals)
            ApprovalPart(
              id: 'approval-${request.approvalId}',
              approvalId: request.approvalId,
              callId: request.toolCall.toolCallId,
              toolName: request.toolCall.toolName,
              argumentsFingerprint: request.argumentsFingerprint,
              policyVersion: request.policyRevision,
              status: ApprovalStatus.pending,
            ),
        ]);
        _publishLive(ConversationMessageStatus.pendingApproval);
        return;
      }
      _publishLive(ConversationMessageStatus.complete);
      _liveMessageId = null;
    } catch (error) {
      if (!_disposed && epoch == _epoch) _failLive(cancellation, error);
    } finally {
      if (identical(_cancellation, cancellation)) _cancellation = null;
    }
  }

  /// Fails the turn when a call that waits for the user is not the call that
  /// the conversation shows for its id.
  ///
  /// A conversation holds one call for each id. When a provider gives two
  /// calls of a step the same id, the user would answer for the other call.
  void _checkShownCalls(
    Iterable<LanguageModelV4ToolApprovalRequestPart> requests,
  ) {
    for (final request in requests) {
      final call = request.toolCall;
      final shown = _liveParts
          .whereType<ToolCallPart>()
          .where((part) => part.callId == call.toolCallId)
          .firstOrNull;
      final input = call.input;
      if (shown == null ||
          shown.name != call.toolName ||
          (input is Map &&
              _argumentsFingerprint(shown.arguments) !=
                  _argumentsFingerprint(input))) {
        throw StateError(
          'The tool call "${call.toolCallId}" is not the one that waits for '
          'an approval.',
        );
      }
    }
  }

  /// The public stream event reports tool input separately from the provider
  /// tool-call content. Reconcile the calls so provider-only fields survive in
  /// the persisted conversation and can be replayed later.
  void _mergeToolCalls(Iterable<LanguageModelV4ToolCallPart> calls) {
    for (final call in calls) {
      final index = _liveParts.indexWhere(
        (part) => part is ToolCallPart && part.callId == call.toolCallId,
      );
      final id = index >= 0
          ? (_liveParts[index] as ToolCallPart).id
          : 'tool-${call.toolCallId}';
      final replacement = ToolCallPart(
        id: id,
        callId: call.toolCallId,
        name: call.toolName,
        arguments: call.input is Map
            ? (call.input as Map).cast<String, dynamic>()
            : const {},
        providerOptions: call.providerOptions ?? const {},
        providerExecuted: call.providerExecuted,
      );
      if (index >= 0) {
        _liveParts[index] = replacement;
      } else {
        _liveParts.add(replacement);
      }
    }
  }

  /// Completes the calls of the running step before any of them has a result.
  void _toolStarted(
    GenerateTextExperimentalToolCallStartEvent event,
    int epoch,
  ) {
    if (_disposed || epoch != _epoch) return;
    final step = event.messages.last;
    if (step.role != LanguageModelV4Role.assistant) return;
    _mergeToolCalls(step.content.whereType<LanguageModelV4ToolCallPart>());
  }

  /// Stores a result at once. The rest of the step may stop or fail.
  void _toolEnded(
    GenerateTextExperimentalToolCallFinishEvent event,
    int epoch,
  ) {
    if (_disposed || epoch != _epoch) return;
    if (event.toolResult case final result?) {
      _addToolResult(_toolResultPart(result, preliminary: false));
      _publishLive(ConversationMessageStatus.streaming);
    }
  }

  ToolResultPart _toolResultPart(
    LanguageModelV4ToolResultPart result, {
    required bool preliminary,
  }) {
    final output = result.output;
    final denied = output is ToolResultOutputExecutionDenied ? output : null;
    return ToolResultPart(
      id: 'result-${result.toolCallId}-${_liveParts.length}',
      callId: result.toolCallId,
      output: _toolOutput(output),
      isError: result.isError,
      toolName: result.toolName,
      outputKind: _toolOutputKind(output),
      preliminary: preliminary,
      isDynamic: result.isDynamic,
      providerOptions: result.providerOptions ?? const {},
      executionDeniedReason: denied?.reason,
      executionDeniedApprovalId: denied?.approvalId,
    );
  }

  /// Adds [result], or puts it in place of the call's preliminary one. A call
  /// keeps its first final result: that is the one that the model has read.
  void _addToolResult(ToolResultPart result) {
    final previous = _liveParts.lastIndexWhere(
      (part) =>
          part is ToolResultPart && part.callId == result.callId ||
          part is ToolCallPart && part.callId == result.callId,
    );
    if (previous < 0 || _liveParts[previous] is ToolCallPart) {
      _liveParts.add(result);
    } else if ((_liveParts[previous] as ToolResultPart).preliminary) {
      _liveParts[previous] = result;
    }
  }

  void _mergeResponseToolResults(
    Iterable<LanguageModelV4Message> messages,
    int insertionIndex,
  ) {
    final existingCallIds = _liveParts
        .whereType<ToolResultPart>()
        .map((part) => part.callId)
        .toSet();
    var nextInsertionIndex = insertionIndex;
    for (final message in messages) {
      if (message.role != LanguageModelV4Role.tool) continue;
      for (final result
          in message.content.whereType<LanguageModelV4ToolResultPart>()) {
        if (!existingCallIds.add(result.toolCallId)) {
          final index = _liveParts.lastIndexWhere(
            (part) =>
                part is ToolResultPart && part.callId == result.toolCallId,
          );
          if (index >= nextInsertionIndex) nextInsertionIndex = index + 1;
          continue;
        }
        final denied = result.output;
        final rejectedApproval = _liveParts
            .whereType<ApprovalPart>()
            .where(
              (part) =>
                  part.callId == result.toolCallId &&
                  part.status == ApprovalStatus.rejected,
            )
            .firstOrNull;
        final denialReason = switch (denied) {
          ToolResultOutputExecutionDenied(:final reason) => reason,
          ToolResultOutputErrorText(:final text)
              when rejectedApproval != null =>
            text,
          ToolResultOutputText(:final text) when rejectedApproval != null =>
            text,
          _ when rejectedApproval != null => 'Tool execution denied.',
          _ => null,
        };
        _liveParts.insert(
          nextInsertionIndex,
          ToolResultPart(
            id: _freshLivePartId('result'),
            callId: result.toolCallId,
            toolName: result.toolName,
            output: _toolOutput(result.output),
            isError: result.isError,
            outputKind: _toolOutputKind(result.output),
            preliminary: result.preliminary,
            isDynamic: result.isDynamic,
            providerOptions: result.providerOptions ?? const {},
            executionDeniedReason: denialReason,
            executionDeniedApprovalId:
                (denied is ToolResultOutputExecutionDenied
                    ? denied.approvalId
                    : null) ??
                rejectedApproval?.approvalId,
          ),
        );
        nextInsertionIndex++;
      }
    }
  }

  String _freshLivePartId(String prefix) {
    final used = <String>{
      for (final message in _conversation.messages) ...[
        message.id,
        ...message.parts.map((part) => part.id),
      ],
      ..._liveParts.map((part) => part.id),
    };
    for (var index = 0; ; index++) {
      final candidate = '$prefix-$index';
      if (used.add(candidate)) return candidate;
    }
  }

  @override
  Future<void> interrupt() async {
    _epoch++;
    _cancellation?.cancel();
    _cancellation = null;
    _resumeCancellation?.cancel();
    _resumeCancellation = null;
    // A tool of the stopped run can go on for long. The next answer must not
    // wait for it.
    _resumeInFlight = null;
    // A turn that waits for the user has nothing to stop. Its question stays
    // open, also in the chat that an app saves now.
    if (!_waitsForApproval) _endLiveTurn();
  }

  ConversationMessageStatus? get _liveStatus => _conversation.messages
      .where((message) => message.id == _liveMessageId)
      .firstOrNull
      ?.status;

  bool get _waitsForApproval =>
      _liveStatus == ConversationMessageStatus.pendingApproval;

  void _endLiveTurn() {
    if (_liveStatus == ConversationMessageStatus.interrupted) return;
    _publishLive(ConversationMessageStatus.interrupted);
  }

  /// Ends the live turn as failed and stops its run. When an event cannot be
  /// stored, such as a call with an id that an earlier turn has, the run would
  /// go on to its tools and nothing would show that they ran.
  void _failLive(CancellationToken cancellation, Object error) {
    cancellation.cancel();
    if (_liveMessageId case final id?) _failure = (messageId: id, error: error);
    assert(() {
      // The screen has a sentence for users. A developer needs the error.
      debugPrint('ai_sdk_flutter_ui: the chat run failed: $error');
      return true;
    }());
    try {
      _publishLive(ConversationMessageStatus.failed);
    } on ConversationValidationException {
      final stored = _conversation.messages.where(
        (message) => message.id == _liveMessageId,
      );
      _liveParts = [...?stored.firstOrNull?.parts];
      _publishLive(ConversationMessageStatus.failed);
    }
    _liveMessageId = null;
  }

  void _publishLive(ConversationMessageStatus status) {
    final id = _liveMessageId;
    if (id == null || _disposed) return;
    // An edit or a restore may have given the message data of its own.
    final previous = _conversation.messages
        .where((m) => m.id == id)
        .firstOrNull;
    _publish(
      Conversation(
        id: _conversation.id,
        messages: [
          ..._conversation.messages.where((m) => m.id != id),
          ConversationMessage(
            id: id,
            role: ConversationRole.assistant,
            status: status,
            parts: List.of(_liveParts),
            metadata: previous?.metadata ?? const {},
            extra: previous?.extra ?? const {},
          ),
        ],
        metadata: _conversation.metadata,
        extra: _conversation.extra,
      ),
    );
  }

  void _applyLocalEvent(StreamTextEvent event, int epoch) {
    if (event case StreamTextTextStartEvent(
      :final id,
      :final providerMetadata,
    )) {
      final stable = _streamPartIds[id] = _freshLivePartId('text');
      _liveParts.add(
        TextPart(
          id: stable,
          text: '',
          providerOptions: _mergeProviderMetadata(const {}, providerMetadata),
        ),
      );
    } else if (event case StreamTextTextDeltaEvent(
      :final id,
      :final delta,
      :final providerMetadata,
    )) {
      final i = _liveParts.indexWhere((p) => p.id == _streamPartIds[id]);
      if (i >= 0) {
        final part = _liveParts[i];
        if (part case final TextPart textPart) {
          _liveParts[i] = TextPart(
            id: textPart.id,
            text: textPart.text + delta,
            providerOptions: _mergeProviderMetadata(
              textPart.providerOptions,
              providerMetadata,
            ),
          );
        }
      }
    } else if (event case StreamTextTextEndEvent(
      :final id,
      :final providerMetadata,
    )) {
      final i = _liveParts.indexWhere((p) => p.id == _streamPartIds[id]);
      if (i >= 0) {
        final part = _liveParts[i];
        if (part case final TextPart textPart) {
          _liveParts[i] = TextPart(
            id: textPart.id,
            text: textPart.text,
            providerOptions: _mergeProviderMetadata(
              textPart.providerOptions,
              providerMetadata,
            ),
          );
        }
      }
    } else if (event case StreamTextReasoningStartEvent(
      :final id,
      :final providerMetadata,
    )) {
      final stable = _streamPartIds[id] = _freshLivePartId('reasoning');
      _liveParts.add(
        ReasoningPart(
          id: stable,
          text: '',
          metadata: _mergeProviderMetadata(const {}, providerMetadata),
          providerOptions: _mergeProviderMetadata(const {}, providerMetadata),
        ),
      );
    } else if (event case StreamTextReasoningDeltaEvent(
      :final id,
      :final delta,
      :final providerMetadata,
    )) {
      final i = _liveParts.indexWhere((p) => p.id == _streamPartIds[id]);
      if (i >= 0) {
        final part = _liveParts[i];
        if (part case final ReasoningPart reasoningPart) {
          _liveParts[i] = ReasoningPart(
            id: reasoningPart.id,
            text: reasoningPart.text + delta,
            metadata: _mergeProviderMetadata(
              reasoningPart.metadata,
              providerMetadata,
            ),
            providerOptions: _mergeProviderMetadata(
              reasoningPart.providerOptions,
              providerMetadata,
            ),
          );
        }
      }
    } else if (event case StreamTextReasoningEndEvent(
      :final id,
      :final providerMetadata,
      :final signature,
    )) {
      final i = _liveParts.indexWhere((p) => p.id == _streamPartIds[id]);
      if (i >= 0) {
        final part = _liveParts[i];
        if (part case final ReasoningPart reasoningPart) {
          _liveParts[i] = ReasoningPart(
            id: reasoningPart.id,
            text: reasoningPart.text,
            signature: signature,
            metadata: _mergeProviderMetadata(
              reasoningPart.metadata,
              providerMetadata,
            ),
            providerOptions: _mergeProviderMetadata(
              reasoningPart.providerOptions,
              providerMetadata,
            ),
          );
        }
      }
    } else if (event case StreamTextToolInputStartEvent(
      :final toolCallId,
      :final toolName,
    )) {
      final existing = _liveParts.indexWhere(
        (part) => part is ToolCallPart && part.callId == toolCallId,
      );
      if (existing < 0) {
        _liveParts.add(
          ToolCallPart(
            id: 'tool-$toolCallId',
            callId: toolCallId,
            name: toolName,
            arguments: const {},
          ),
        );
      }
    } else if (event case StreamTextToolInputEndEvent(
      :final toolCallId,
      :final toolName,
      :final input,
    )) {
      final i = _liveParts.indexWhere((p) => p.id == 'tool-$toolCallId');
      final args = input is Map
          ? input.cast<String, dynamic>()
          : const <String, dynamic>{};
      final part = ToolCallPart(
        id: 'tool-$toolCallId',
        callId: toolCallId,
        name: toolName,
        arguments: args,
      );
      if (i >= 0) {
        _liveParts[i] = part;
      } else {
        _liveParts.add(part);
      }
    } else if (event case StreamTextToolResultEvent(
      :final toolResult,
      :final preliminary,
    )) {
      _addToolResult(_toolResultPart(toolResult, preliminary: preliminary));
    } else if (event case StreamTextToolErrorEvent(
      :final toolCallId,
      :final toolName,
      :final error,
    )) {
      // The result that comes with the error has the text for the model.
      Object? output;
      try {
        output = _freezeJsonValue(error);
      } on UnsupportedError {
        output = shortErrorText(error);
      }
      _addToolResult(
        ToolResultPart(
          id: 'error-$toolCallId-${_liveParts.length}',
          callId: toolCallId,
          toolName: toolName,
          output: output,
          isError: true,
          outputKind: output is String ? 'error_text' : 'error_json',
        ),
      );
    } else if (event case StreamTextSourceEvent(:final source)) {
      final index = _liveParts.indexWhere(
        (part) => part is SourcePart && part.sourceId == source.id,
      );
      final previous = index < 0 ? null : _liveParts[index] as SourcePart;
      final part = SourcePart(
        id: previous?.id ?? _freshLivePartId('source'),
        sourceId: source.id,
        uri: source.url,
        title: source.title,
        providerMetadata: source.providerMetadata ?? const {},
      );
      if (index < 0) {
        _liveParts.add(part);
      } else {
        _liveParts[index] = part;
      }
    } else if (event case StreamTextDocumentSourceEvent(:final source)) {
      final index = _liveParts.indexWhere(
        (part) => part is DocumentSourcePart && part.sourceId == source.id,
      );
      final previous = index < 0
          ? null
          : _liveParts[index] as DocumentSourcePart;
      final part = DocumentSourcePart(
        id: previous?.id ?? _freshLivePartId('source'),
        sourceId: source.id,
        mediaType: source.mediaType,
        title: source.title,
        name: source.filename,
        providerMetadata: source.providerMetadata ?? const {},
      );
      if (index < 0) {
        _liveParts.add(part);
      } else {
        _liveParts[index] = part;
      }
    } else if (event case StreamTextFileEvent(:final file)) {
      final data = file.data;
      _liveParts.add(
        FilePart(
          id: _freshLivePartId('file'),
          uri: switch (data) {
            DataContentUrl(:final url) => url.toString(),
            _ => null,
          },
          data: switch (data) {
            DataContentBytes(:final bytes) => ConversationFileBytes(bytes),
            DataContentBase64(:final base64) => ConversationFileBytes(
              Uint8List.fromList(base64Decode(base64)),
            ),
            DataContentProviderReference(:final namespace, :final id) =>
              ConversationFileProviderReference(namespace: namespace, id: id),
            DataContentUrl() => null,
          },
          mimeType: file.mediaType,
          name: file.filename,
          providerOptions: file.providerOptions ?? const {},
        ),
      );
    } else if (event case StreamTextReasoningFileEvent(:final file)) {
      final data = file.data;
      _liveParts.add(
        ReasoningFilePart(
          id: _freshLivePartId('reasoning-file'),
          uri: switch (data) {
            DataContentUrl(:final url) => url.toString(),
            _ => null,
          },
          data: switch (data) {
            DataContentBytes(:final bytes) => ConversationFileBytes(bytes),
            DataContentBase64(:final base64) => ConversationFileBytes(
              Uint8List.fromList(base64Decode(base64)),
            ),
            DataContentProviderReference(:final namespace, :final id) =>
              ConversationFileProviderReference(namespace: namespace, id: id),
            DataContentUrl() => null,
          },
          mimeType: file.mediaType,
          name: file.filename,
          providerOptions: file.providerOptions ?? const {},
        ),
      );
    } else if (event case StreamTextOpaqueEvent(:final opaque)) {
      final id = _freshLivePartId('opaque');
      _liveParts.add(
        UnknownPart(
          id: id,
          type: 'opaque',
          raw: {
            'id': id,
            'type': 'opaque',
            'provider': opaque.provider,
            'raw': _freezeJsonValue(opaque.raw),
          },
        ),
      );
    }
    _publishLive(ConversationMessageStatus.streaming);
  }

  @override
  Future<void> updateMessage(ConversationMessage message) async {
    if (_disposed) throw StateError('Conversation backend is disposed');
    final index = _conversation.messages.indexWhere((m) => m.id == message.id);
    if (index == -1) {
      throw ArgumentError.value(
        message.id,
        'message.id',
        'No message has this id',
      );
    }
    _publish(
      Conversation(
        id: _conversation.id,
        messages: [..._conversation.messages]..[index] = message,
        metadata: _conversation.metadata,
        extra: _conversation.extra,
      ),
    );
    // The live parts are published again when the turn goes on or stops.
    if (message.id == _liveMessageId) _liveParts = List.of(message.parts);
  }

  @override
  Future<void> restore(Map<String, dynamic> encoded) async {
    if (_disposed) throw StateError('Conversation backend is disposed');
    final interruption = interrupt();
    final epoch = _epoch;
    await interruption;
    if (_disposed || epoch != _epoch) return;
    // ConversationCodec.decode is intentionally pure. No agent call occurs.
    final restored = _withoutStreams(ConversationCodec.decode(encoded));
    _restorePendingApproval(restored);
    _publish(restored);
  }

  void _restorePendingApproval(Conversation restored) {
    _failure = null;
    _liveMessageId = null;
    _liveParts = [];
    _pendingReplay = null;
    _restoredBindingInvalid = false;
    _pendingApprovalRequests.clear();
    _pendingApprovalResponses.clear();
    // Only the current turn can go on. An unanswered question of an older turn
    // stays in the history as it is.
    final message = _currentAssistant(restored);
    if (message?.status != ConversationMessageStatus.pendingApproval) return;
    final approvals = message!.parts.whereType<ApprovalPart>();
    final calls = {
      for (final part in message.parts.whereType<ToolCallPart>())
        part.callId: part,
    };
    final completedCallIds = {
      for (final result in message.parts.whereType<ToolResultPart>())
        if (!result.preliminary) result.callId,
    };
    final requests = <LanguageModelV4ToolApprovalRequestPart>[];
    for (final approval in approvals) {
      if (completedCallIds.contains(approval.callId)) continue;
      final call = calls[approval.callId];
      if (call == null) continue;
      final request = LanguageModelV4ToolApprovalRequestPart(
        approvalId: approval.approvalId ?? approval.id,
        toolCall: LanguageModelV4ToolCallPart(
          toolCallId: call.callId,
          toolName: call.name,
          input: call.arguments,
          providerOptions: call.providerOptions.isEmpty
              ? null
              : call.providerOptions,
          providerExecuted: call.providerExecuted,
        ),
        argumentsFingerprint: approval.argumentsFingerprint,
        policyRevision: approval.policyVersion,
      );
      requests.add(request);
      if ((approval.toolName != null && approval.toolName != call.name) ||
          (approval.argumentsFingerprint != null &&
              approval.argumentsFingerprint !=
                  _argumentsFingerprint(call.arguments))) {
        _restoredBindingInvalid = true;
      }
      _pendingApprovalRequests[request.approvalId] = request;
      if (approval.status != ApprovalStatus.pending) {
        _pendingApprovalResponses[request.approvalId] =
            LanguageModelV4ToolApprovalResponse(
              approvalId: request.approvalId,
              approved: approval.status == ApprovalStatus.approved,
              reason: switch (approval.extra['reason']) {
                final String reason => reason,
                _ => null,
              },
              toolCallId: request.toolCall.toolCallId,
              toolName: request.toolCall.toolName,
              argumentsFingerprint: request.argumentsFingerprint,
              policyRevision: request.policyRevision,
            );
      }
    }
    if (requests.isEmpty) return;
    _liveMessageId = message.id;
    _liveParts = List.of(message.parts);
    _pendingReplay = ToolApprovalReplay(
      messages: _modelMessagesForSnapshot(message),
      requests: requests,
    );
  }

  @override
  Future<void> respondToApproval({
    required String approvalId,
    required bool approved,
    String? reason,
  }) async {
    if (_disposed) throw StateError('Conversation backend is disposed');
    final request = _pendingApprovalRequests[approvalId];
    if (request == null || _pendingApprovalResponses.containsKey(approvalId)) {
      return;
    }
    final response = LanguageModelV4ToolApprovalResponse(
      approvalId: approvalId,
      approved: approved,
      reason: reason,
      toolCallId: request.toolCall.toolCallId,
      toolName: request.toolCall.toolName,
      argumentsFingerprint: request.argumentsFingerprint,
      policyRevision: request.policyRevision,
    );
    _pendingApprovalResponses[approvalId] = response;
    _setApproval(approvalId, approved, reason);
    if (_pendingApprovalResponses.length == _pendingApprovalRequests.length) {
      final replay = _pendingReplay;
      if (replay != null && _resumeInFlight == null) {
        final future = _resumeApproval(replay);
        _resumeInFlight = future;
        unawaited(
          future.whenComplete(() {
            if (identical(_resumeInFlight, future)) _resumeInFlight = null;
          }),
        );
      }
    }
  }

  Future<void> _resumeApproval(ToolApprovalReplay replay) async {
    final epoch = _epoch;
    final responseHistoryInsertionIndex = _liveParts.length;
    final cancellation = CancellationToken();
    _resumeCancellation = cancellation;
    _failure = null;
    try {
      if (_restoredBindingInvalid) {
        throw ToolApprovalRenewalRequiredError(requests: replay.requests);
      }
      // The pending assistant snapshot contains client-only ApprovalParts;
      // replay supplies the provider-facing assistant/tool messages.
      final history = _toModelMessages(
        Conversation(
          id: _conversation.id,
          messages: [
            for (final message in _conversation.messages)
              if (message.id != _liveMessageId) message,
          ],
          metadata: _conversation.metadata,
          extra: _conversation.extra,
        ),
      );
      final result = await _agent.resume(
        replay: ToolApprovalReplay(
          messages: settledReplayMessages(replay),
          requests: replay.requests,
        ),
        messages: history,
        toolApprovalResponses: _pendingApprovalResponses.values.toList(),
        abortSignal: cancellation,
        onToolExecutionStart: (event) => _toolStarted(event, epoch),
        onToolExecutionEnd: (event) => _toolEnded(event, epoch),
        onStepStart: (event) {
          // The approved tools have run. Keep their results now, because a
          // turn that stops or fails has no response to read them from.
          if (_disposed || epoch != _epoch || event.stepNumber != 0) return;
          _mergeResponseToolResults(
            event.messages.skip(history.length),
            responseHistoryInsertionIndex,
          );
          _publishLive(ConversationMessageStatus.streaming);
        },
      );
      await for (final event in result.stream) {
        if (_disposed || epoch != _epoch) return;
        _applyLocalEvent(event, epoch);
      }
      final resumedSteps = await result.steps;
      if (_disposed || epoch != _epoch) return;
      _mergeToolCalls(resumedSteps.expand((step) => step.toolCalls));
      final responseHistory = await result.response;
      if (_disposed || epoch != _epoch) return;
      _mergeResponseToolResults(
        responseHistory.messages,
        responseHistoryInsertionIndex,
      );
      final approvals = [
        for (final step in resumedSteps) ...step.toolApprovalRequests,
      ];
      if (approvals.isNotEmpty) {
        final answered = [
          for (final request in replay.requests) request.toolCall,
        ];
        for (final request in approvals) {
          final id = request.toolCall.toolCallId;
          if (answered.any((call) => call.toolCallId == id)) {
            // The answer and the result in the conversation are for this one.
            _mergeToolCalls(answered);
            throw StateError(
              'A new tool call that waits for an approval has the id "$id" of '
              'a call that the user has answered.',
            );
          }
        }
        _checkShownCalls(approvals);
        _pendingApprovalRequests
          ..clear()
          ..addEntries(
            approvals.map((request) => MapEntry(request.approvalId, request)),
          );
        _pendingApprovalResponses.clear();
        final approvalIds = approvals
            .map((request) => request.approvalId)
            .toSet();
        _liveParts.removeWhere(
          (part) =>
              part is ApprovalPart && approvalIds.contains(part.approvalId),
        );
        _liveParts.addAll([
          for (final request in approvals)
            ApprovalPart(
              id: 'approval-${request.approvalId}',
              approvalId: request.approvalId,
              callId: request.toolCall.toolCallId,
              toolName: request.toolCall.toolName,
              argumentsFingerprint: request.argumentsFingerprint,
              policyVersion: request.policyRevision,
              status: ApprovalStatus.pending,
            ),
        ]);
        _pendingReplay = ToolApprovalReplay(
          messages: _modelMessagesForSnapshot(
            ConversationMessage(
              id: _liveMessageId!,
              role: ConversationRole.assistant,
              status: ConversationMessageStatus.pendingApproval,
              parts: List.of(_liveParts),
            ),
          ),
          requests: approvals,
        );
        _publishLive(ConversationMessageStatus.pendingApproval);
        return;
      }
      if (!_disposed && epoch == _epoch) {
        _publishLive(ConversationMessageStatus.complete);
        _liveMessageId = null;
        _pendingReplay = null;
        _pendingApprovalRequests.clear();
        _pendingApprovalResponses.clear();
      }
    } on ToolApprovalRenewalRequiredError catch (error) {
      if (_disposed || epoch != _epoch) return;
      _restoredBindingInvalid = false;
      final renewedRequests = [
        for (final request in error.requests)
          LanguageModelV4ToolApprovalRequestPart(
            approvalId: request.approvalId,
            toolCall: request.toolCall,
            argumentsFingerprint: _argumentsFingerprint(request.toolCall.input),
            policyRevision: _agent.approvalPolicyRevision,
          ),
      ];
      _pendingReplay = ToolApprovalReplay(
        messages: replay.messages,
        requests: renewedRequests,
      );
      _pendingApprovalRequests
        ..clear()
        ..addEntries(
          renewedRequests.map(
            (request) => MapEntry(request.approvalId, request),
          ),
        );
      _pendingApprovalResponses.clear();
      _resetApprovalPartsToPending(renewedRequests);
      _publishLive(ConversationMessageStatus.pendingApproval);
    } catch (error) {
      if (!_disposed && epoch == _epoch) _failLive(cancellation, error);
    } finally {
      if (identical(_resumeCancellation, cancellation)) {
        _resumeCancellation = null;
      }
    }
  }

  void _resetApprovalPartsToPending(
    List<LanguageModelV4ToolApprovalRequestPart> requests,
  ) {
    final byId = {for (final request in requests) request.approvalId: request};
    _liveParts = [
      for (final part in _liveParts)
        if (part case final ApprovalPart approval)
          switch (byId[approval.approvalId ?? approval.id]) {
            final request? => ApprovalPart(
              id: approval.id,
              callId: request.toolCall.toolCallId,
              status: ApprovalStatus.pending,
              approvalId: approval.approvalId,
              toolName: request.toolCall.toolName,
              argumentsFingerprint: request.argumentsFingerprint,
              policyVersion: request.policyRevision,
              metadata: approval.metadata,
              extra: {...approval.extra}..remove('reason'),
            ),
            null => approval,
          }
        else
          part,
    ];
  }

  List<ModelMessage> _modelMessagesForSnapshot(ConversationMessage message) {
    return _modelMessagesForParts(message.parts, ConversationRole.assistant);
  }

  Iterable<ModelMessage> _replayMessagesForStep(GenerateTextStep step) sync* {
    if (step.responseMessages.isNotEmpty) {
      for (final responseMessage in step.responseMessages) {
        final content = responseMessage.content
            .where((part) => part is! LanguageModelV4ToolApprovalRequestPart)
            .toList(growable: false);
        if (content.isNotEmpty) {
          yield ModelMessage.fromProvider(
            LanguageModelV4Message(
              role: responseMessage.role,
              content: content,
            ),
          );
        }
      }
      return;
    }
    final locallyExecutedResultIds = {
      for (final result in step.toolResults) result.toolCallId,
    };
    final parts = step.content
        .where(
          (part) =>
              part is! LanguageModelV4ToolApprovalRequestPart &&
              (part is! LanguageModelV4ToolResultPart ||
                  !locallyExecutedResultIds.contains(part.toolCallId)),
        )
        .toList(growable: false);
    if (parts.isNotEmpty) {
      yield ModelMessage.parts(role: ModelMessageRole.assistant, parts: parts);
    }
    if (step.toolResults.isNotEmpty) {
      yield ModelMessage.parts(
        role: ModelMessageRole.tool,
        parts: step.toolResults,
      );
    }
  }

  void _setApproval(String approvalId, bool approved, String? reason) {
    final messages = [
      for (final message in _conversation.messages)
        (() {
          // An older turn keeps its status and its unanswered question.
          if (message.id != _liveMessageId) return message;
          final parts = [
            for (final part in message.parts)
              if (part case final ApprovalPart approval
                  when (approval.approvalId ?? approval.id) == approvalId)
                ApprovalPart(
                  id: approval.id,
                  callId: approval.callId,
                  status: approved
                      ? ApprovalStatus.approved
                      : ApprovalStatus.rejected,
                  approvalId: approval.approvalId,
                  toolName: approval.toolName,
                  argumentsFingerprint: approval.argumentsFingerprint,
                  policyVersion: approval.policyVersion,
                  metadata: approval.metadata,
                  extra: {...approval.extra, 'reason': ?reason},
                )
              else
                part,
          ];
          final hasPending = parts.any(
            (part) =>
                part is ApprovalPart && part.status == ApprovalStatus.pending,
          );
          return ConversationMessage(
            id: message.id,
            role: message.role,
            status: hasPending
                ? ConversationMessageStatus.pendingApproval
                : (message.status == ConversationMessageStatus.pendingApproval
                      ? ConversationMessageStatus.streaming
                      : message.status),
            metadata: message.metadata,
            extra: message.extra,
            parts: parts,
          );
        })(),
    ];
    final updated = Conversation(
      id: _conversation.id,
      messages: messages,
      metadata: _conversation.metadata,
      extra: _conversation.extra,
    );
    _publish(updated);
    final liveMessage = _liveMessageId == null
        ? null
        : updated.messages.where((message) => message.id == _liveMessageId);
    if (liveMessage != null && liveMessage.isNotEmpty) {
      _liveParts = List.of(liveMessage.first.parts);
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await interrupt();
    unawaited(_changes.close().catchError((Object _) {}));
  }
}

/// Gets the answers from your server, through a `RemoteConversationTransport`.
class RemoteConversationBackend
    implements
        ConversationBackend,
        ConversationRetryBackend,
        ConversationMessageEditBackend {
  /// Creates a backend that goes on from `initial`. It sends nothing.
  ///
  /// The backend owns its transport and disposes it in [dispose]. Make a new
  /// transport for each backend, such as one for each chat.
  RemoteConversationBackend({
    required this._transport,
    required Conversation initial,
  }) : _conversation = _withoutStreams(initial);

  final RemoteConversationTransport _transport;
  Conversation _conversation;
  final _changes = StreamController<Conversation>.broadcast();
  RemoteCancellationToken? _cancellation;

  /// Completes when the open request has ended, with or without an error.
  Future<void>? _openRequest;
  bool _disposed = false;
  int _epoch = 0;

  /// The user's answers, by approval id, that no request has carried yet. The
  /// open stream does not know them, so each of its snapshots gets them.
  final _answers = <String, ApprovalPart>{};

  /// The answers of a request that got no response. Their questions are open
  /// again, and [retryLastTurn] can send the same answers once more.
  var _unsentAnswers = const <String, ApprovalPart>{};

  /// Messages that were edited since the last request started, by id. Its stream
  /// does not know them either.
  final _edits = <String, ConversationMessage>{};

  @override
  Conversation get conversation => _conversation;
  @override
  Stream<Conversation> get changes => _changes.stream;

  /// Whether [retryLastTurn] can ask the last question again.
  ///
  /// It can when that question has no answer, or one that failed or was stopped
  /// and shows no tool call. The server may still have started a tool that this
  /// client never saw, when the connection broke just before the call arrived.
  /// So a tool that must not run twice needs an approval, or a check of its own.
  ///
  /// It can also send an answer to an approval again, when the request with it
  /// got no response. The question is open again until then. The server can have
  /// received the first answer, so it must accept each approval only once, as
  /// `ChatHandler` does.
  @override
  ConversationRetryInfo get retryInfo {
    if (_unsentAnswers.isNotEmpty) {
      return const ConversationRetryInfo(
        ConversationRetryAvailability.available,
      );
    }
    final question = _conversation.messages.lastIndexWhere(
      (message) => message.role == ConversationRole.user,
    );
    final answers = _conversation.messages.skip(question + 1);
    final answer = answers.lastOrNull;
    final hasEnded = switch (answer?.status) {
      ConversationMessageStatus.failed ||
      ConversationMessageStatus.interrupted => true,
      ConversationMessageStatus.streaming || null => _cancellation == null,
      _ => false,
    };
    if (question < 0 || !hasEnded) {
      return answer?.status == ConversationMessageStatus.pendingApproval
          ? _pendingApprovalRetryInfo
          : _noFailedTurnRetryInfo;
    }
    return answers.expand((message) => message.parts).any(_mayHaveActed)
        ? _unsafeRetryInfo
        : const ConversationRetryInfo(ConversationRetryAvailability.available);
  }

  /// Removes the partial answer and sends the last question again, or sends the
  /// answers to approvals that got no response.
  ///
  /// Throws a [RetryUnsafeError] when [retryInfo] does not allow it.
  @override
  Future<void> retryLastTurn() async {
    if (_disposed) throw StateError('Conversation backend is disposed');
    final info = retryInfo;
    if (!info.isAvailable) throw RetryUnsafeError(info.reason!);
    if (_unsentAnswers.isNotEmpty) {
      _answers.addAll(_unsentAnswers);
      _conversation = _withAnswers(_conversation);
      _changes.add(_conversation);
      return _request();
    }
    final interruption = interrupt();
    final epoch = _epoch;
    await interruption;
    if (_disposed || epoch != _epoch) return;
    final question = _conversation.messages.lastIndexWhere(
      (message) => message.role == ConversationRole.user,
    );
    _conversation = Conversation(
      id: _conversation.id,
      messages: _conversation.messages.sublist(0, question + 1),
      metadata: _conversation.metadata,
      extra: _conversation.extra,
    );
    _changes.add(_conversation);
    await _request();
  }

  /// Replaces a message in this copy of the conversation. The next request
  /// sends it.
  ///
  /// The server signs the parts of an answer. A text part whose text changes
  /// loses its provider data, because the server would refuse the old signature.
  ///
  /// Throws an [ArgumentError] when no message has the id, and a [StateError]
  /// while that message streams.
  @override
  Future<void> updateMessage(ConversationMessage message) async {
    if (_disposed) throw StateError('Conversation backend is disposed');
    final current = _conversation.messages
        .where((stored) => stored.id == message.id)
        .firstOrNull;
    if (current == null) {
      throw ArgumentError.value(
        message.id,
        'message.id',
        'No message has this id',
      );
    }
    if (_cancellation != null &&
        identical(current, _currentAssistant(_conversation))) {
      throw StateError('Cannot edit a message while it streams');
    }
    // Only this message changes. An older edit of another message can be
    // behind what the conversation holds now, such as an approval's answer.
    final edited = _edits[message.id] = _withoutOldSignatures(message, current);
    _conversation = Conversation(
      id: _conversation.id,
      messages: [
        for (final stored in _conversation.messages)
          identical(stored, current) ? edited : stored,
      ],
      metadata: _conversation.metadata,
      extra: _conversation.extra,
    );
    _changes.add(_conversation);
  }

  @override
  Future<void> send(String text) async {
    if (_disposed) throw StateError('Conversation backend is disposed');
    final interruption = interrupt();
    final epoch = _epoch;
    await interruption;
    if (_disposed || epoch != _epoch) return;
    final userId = _freshId(_conversation, 'message');
    final message = ConversationMessage(
      id: userId,
      role: ConversationRole.user,
      parts: [TextPart(id: _freshId(_conversation, 'part'), text: text)],
    );
    _conversation = Conversation(
      id: _conversation.id,
      messages: [..._conversation.messages, message],
      metadata: _conversation.metadata,
      extra: _conversation.extra,
    );
    _changes.add(_conversation);
    await _request();
  }

  /// Posts the conversation and takes in the answer.
  Future<void> _request() async {
    final epoch = _epoch;
    final cancellation = RemoteCancellationToken();
    _cancellation = cancellation;
    final answers = {..._answers};
    var hasResponse = false;
    _answers.clear();
    _unsentAnswers = const {};
    _edits.clear();
    final ended = Completer<void>();
    final request = _openRequest = ended.future;
    try {
      await for (final value in _transport.send(
        _conversation,
        cancellation: cancellation,
      )) {
        if (_disposed || epoch != _epoch) return;
        hasResponse = true;
        _accept(value);
      }
    } catch (error) {
      if (!_disposed && epoch == _epoch) {
        if (hasResponse || answers.isEmpty) {
          _setLastAssistantStatusForLatestTurn(
            ConversationMessageStatus.failed,
          );
        } else {
          _askAgain(answers);
        }
        rethrow;
      }
    } finally {
      if (identical(_cancellation, cancellation)) _cancellation = null;
      await cancellation.dispose();
      if (identical(_openRequest, request)) _openRequest = null;
      ended.complete();
    }
  }

  @override
  Future<void> interrupt() async {
    _epoch++;
    _cancellation?.cancel();
    _cancellation = null;
    // A stopped stream can ask for nothing more, and its connection can stay
    // open for long. An answer must not wait for it.
    _openRequest = null;
    if (_disposed) return;
    final lastUser = _conversation.messages.lastIndexWhere(
      (message) => message.role == ConversationRole.user,
    );
    final streaming = _conversation.messages
        .skip(lastUser + 1)
        .where(
          (message) =>
              message.role == ConversationRole.assistant &&
              message.status == ConversationMessageStatus.streaming,
        )
        .lastOrNull;
    if (streaming != null) {
      _setAssistantStatus(streaming.id, ConversationMessageStatus.interrupted);
    }
  }

  @override
  Future<void> restore(Map<String, dynamic> encoded) async {
    if (_disposed) throw StateError('Conversation backend is disposed');
    final interruption = interrupt();
    final epoch = _epoch;
    await interruption;
    if (_disposed || epoch != _epoch) return;
    _conversation = _withoutStreams(ConversationCodec.decode(encoded));
    _answers.clear();
    _unsentAnswers = const {};
    _edits.clear();
    _changes.add(_conversation);
  }

  @override
  Future<void> respondToApproval({
    required String approvalId,
    required bool approved,
    String? reason,
  }) async {
    if (_disposed) throw StateError('Conversation backend is disposed');
    final binding = _openApprovals(
      _conversation,
    ).where((part) => _approvalId(part) == approvalId).firstOrNull;
    if (binding == null) return;
    // The user decides anew.
    _unsentAnswers = const {};
    _answers[approvalId] = ApprovalPart(
      id: binding.id,
      callId: binding.callId,
      status: approved ? ApprovalStatus.approved : ApprovalStatus.rejected,
      approvalId: binding.approvalId,
      toolName: binding.toolName,
      argumentsFingerprint: binding.argumentsFingerprint,
      policyVersion: binding.policyVersion,
      metadata: binding.metadata,
      extra: {...binding.extra, 'reason': ?reason},
    );
    _conversation = _withAnswers(_conversation);
    _changes.add(_conversation);

    // The stream that asked can still be open, and can still ask for more.
    final epoch = _epoch;
    await _openRequest;
    if (_disposed || epoch != _epoch) return;
    if (_answers.isEmpty || _openApprovals(_conversation).isNotEmpty) return;
    await _request();
  }

  void _accept(Conversation value) {
    if (_disposed) return;
    final edited = _withEdits(value);
    // An answer is for one call. It ends when the server has settled or taken
    // back the approval, or has given its id to another call.
    final open = {
      for (final part in _openApprovals(edited)) _approvalId(part): part.callId,
    };
    _answers.removeWhere((id, answer) => open[id] != answer.callId);
    _conversation = _withAnswers(edited);
    _changes.add(_conversation);
  }

  /// The approvals that wait for the user. A new user message replaces an open
  /// question of an earlier turn.
  static Iterable<ApprovalPart> _openApprovals(Conversation conversation) =>
      (_currentAssistant(conversation)?.parts ?? const [])
          .whereType<ApprovalPart>()
          .where((part) => part.status == ApprovalStatus.pending);

  Conversation _withEdits(Conversation value) => _edits.isEmpty
      ? value
      : Conversation(
          id: value.id,
          messages: [
            for (final message in value.messages) _edits[message.id] ?? message,
          ],
          metadata: value.metadata,
          extra: value.extra,
        );

  static ConversationMessage _withoutOldSignatures(
    ConversationMessage edited,
    ConversationMessage stored,
  ) {
    final texts = {
      for (final part in stored.parts.whereType<TextPart>()) part.id: part.text,
    };
    return ConversationMessage(
      id: edited.id,
      role: edited.role,
      status: edited.status,
      metadata: edited.metadata,
      extra: edited.extra,
      parts: [
        for (final part in edited.parts)
          if (part is TextPart && part.text != texts[part.id])
            TextPart(
              id: part.id,
              text: part.text,
              metadata: part.metadata,
              extra: part.extra,
            )
          else
            part,
      ],
    );
  }

  /// Puts [_answers] into the approvals of [value] that still wait.
  Conversation _withAnswers(Conversation value) {
    final open = _openApprovals(value).map(_approvalId).toSet();
    if (!open.any(_answers.containsKey)) return value;
    final current = _currentAssistant(value)!;
    final stillOpen = !open.every(_answers.containsKey);
    return Conversation(
      id: value.id,
      messages: [
        for (final message in value.messages)
          if (!identical(message, current))
            message
          else
            ConversationMessage(
              id: message.id,
              role: message.role,
              // With its last answer, the turn goes on, also after a stop or an
              // error.
              status: stillOpen
                  ? message.status
                  : ConversationMessageStatus.streaming,
              metadata: message.metadata,
              extra: message.extra,
              parts: [
                for (final part in message.parts)
                  if (part is ApprovalPart &&
                      part.status == ApprovalStatus.pending)
                    _answers[_approvalId(part)] ?? part
                  else
                    part,
              ],
            ),
      ],
      metadata: value.metadata,
      extra: value.extra,
    );
  }

  void _setLastAssistantStatusForLatestTurn(ConversationMessageStatus status) {
    final lastUser = _conversation.messages.lastIndexWhere(
      (message) => message.role == ConversationRole.user,
    );
    if (lastUser < 0) return;
    final index = _conversation.messages.lastIndexWhere(
      (message) => message.role == ConversationRole.assistant,
    );
    if (index < lastUser) return;
    final current = _conversation.messages[index];
    _setAssistantStatus(current.id, status);
  }

  void _setAssistantStatus(String id, ConversationMessageStatus status) {
    final index = _conversation.messages.indexWhere(
      (message) =>
          message.id == id && message.role == ConversationRole.assistant,
    );
    if (index < 0) return;
    final messages = [..._conversation.messages];
    final current = messages[index];
    messages[index] = ConversationMessage(
      id: current.id,
      role: current.role,
      status: status,
      parts: current.parts,
      metadata: current.metadata,
      extra: current.extra,
    );
    _conversation = Conversation(
      id: _conversation.id,
      messages: messages,
      metadata: _conversation.metadata,
      extra: _conversation.extra,
    );
    _changes.add(_conversation);
  }

  /// Opens the questions of [answers] again, which reached nobody.
  void _askAgain(Map<String, ApprovalPart> answers) {
    final current = _currentAssistant(_conversation);
    if (current == null) return;
    _unsentAnswers = answers;
    _conversation = Conversation(
      id: _conversation.id,
      messages: [
        for (final message in _conversation.messages)
          if (!identical(message, current))
            message
          else
            ConversationMessage(
              id: message.id,
              role: message.role,
              status: ConversationMessageStatus.pendingApproval,
              metadata: message.metadata,
              extra: message.extra,
              parts: [
                for (final part in message.parts)
                  if (part is ApprovalPart &&
                      answers[_approvalId(part)]?.callId == part.callId)
                    ApprovalPart(
                      id: part.id,
                      callId: part.callId,
                      status: ApprovalStatus.pending,
                      approvalId: part.approvalId,
                      toolName: part.toolName,
                      argumentsFingerprint: part.argumentsFingerprint,
                      policyVersion: part.policyVersion,
                      metadata: part.metadata,
                      extra: {...part.extra}..remove('reason'),
                    )
                  else
                    part,
              ],
            ),
      ],
      metadata: _conversation.metadata,
      extra: _conversation.extra,
    );
    _changes.add(_conversation);
  }

  static String _approvalId(ApprovalPart approval) =>
      approval.approvalId ?? approval.id;

  /// Stops the open request and disposes the transport of this backend, which
  /// no other backend can use after that.
  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await interrupt();
    _transport.dispose();
    unawaited(_changes.close().catchError((Object _) {}));
  }
}

ModelMessage _toModelMessage(ConversationMessage value) {
  final role = switch (value.role) {
    ConversationRole.system => ModelMessageRole.system,
    ConversationRole.user => ModelMessageRole.user,
    ConversationRole.assistant => ModelMessageRole.assistant,
    ConversationRole.tool => ModelMessageRole.tool,
  };
  final parts = _conversationParts(value.parts).toList(growable: false);
  // The existing user bubble renders the plain-text message field. Preserve
  // text-only user turns in that form while keeping rich assistant/tool parts
  // available to their dedicated renderers.
  if (role == ModelMessageRole.user &&
      parts.every((part) => part is LanguageModelV4TextPart)) {
    return ModelMessage(
      role: role,
      content: parts
          .whereType<LanguageModelV4TextPart>()
          .map((part) => part.text)
          .join(),
    );
  }
  return ModelMessage.parts(role: role, parts: parts);
}

Iterable<LanguageModelV4ContentPart> _conversationParts(
  List<ConversationPart> parts,
) sync* {
  for (final part in parts) {
    final converted = _toProviderPart(part);
    if (converted != null) yield converted;
  }
}

LanguageModelV4ContentPart? _toProviderPart(ConversationPart part) =>
    switch (part) {
      TextPart(:final text, :final providerOptions) => LanguageModelV4TextPart(
        text: text,
        providerOptions: providerOptions.isEmpty ? null : providerOptions,
      ),
      ReasoningPart(:final text, :final signature, :final providerOptions) =>
        LanguageModelV4ReasoningPart(
          text: text,
          signature: signature,
          providerOptions: providerOptions.isEmpty ? null : providerOptions,
        ),
      ImagePart(
        :final uri,
        :final data,
        :final mimeType,
        :final providerOptions,
      ) =>
        LanguageModelV4ImagePart(
          image: _toProviderData(data, uri),
          mediaType: mimeType,
          providerOptions: providerOptions.isEmpty ? null : providerOptions,
        ),
      RedactedReasoningPart(:final data, :final providerOptions) =>
        LanguageModelV4RedactedReasoningPart(
          data: data,
          providerOptions: providerOptions.isEmpty ? null : providerOptions,
        ),
      ToolCallPart(
        :final callId,
        :final name,
        :final arguments,
        :final providerOptions,
        :final providerExecuted,
      ) =>
        LanguageModelV4ToolCallPart(
          toolCallId: callId,
          toolName: name,
          input: arguments,
          providerOptions: providerOptions.isEmpty ? null : providerOptions,
          providerExecuted: providerExecuted,
        ),
      ToolResultPart(
        :final callId,
        :final toolName,
        :final output,
        :final isError,
        :final outputKind,
        :final preliminary,
        :final isDynamic,
        :final providerOptions,
        :final executionDeniedReason,
        :final executionDeniedApprovalId,
      ) =>
        LanguageModelV4ToolResultPart(
          toolCallId: callId,
          toolName: toolName ?? 'unknown',
          output: _toProviderToolOutput(
            outputKind,
            output,
            isError,
            executionDeniedReason,
            executionDeniedApprovalId,
          ),
          isError: isError,
          preliminary: preliminary,
          isDynamic: isDynamic,
          providerOptions: providerOptions.isEmpty ? null : providerOptions,
        ),
      FilePart(
        :final uri,
        :final data,
        :final mimeType,
        :final name,
        :final providerOptions,
      ) =>
        LanguageModelV4FilePart(
          mediaType: mimeType,
          filename: name,
          data: _toProviderData(data, uri),
          providerOptions: providerOptions.isEmpty ? null : providerOptions,
        ),
      ReasoningFilePart(
        :final uri,
        :final data,
        :final mimeType,
        :final name,
        :final providerOptions,
      ) =>
        LanguageModelV4ReasoningFilePart(
          mediaType: mimeType,
          filename: name,
          data: _toProviderData(data, uri),
          providerOptions: providerOptions.isEmpty ? null : providerOptions,
        ),
      SourcePart(
        :final id,
        :final sourceId,
        :final uri,
        :final title,
        :final providerMetadata,
      ) =>
        LanguageModelV4SourcePart(
          id: sourceId ?? id,
          url: uri,
          title: title,
          providerMetadata: providerMetadata.isEmpty ? null : providerMetadata,
        ),
      DocumentSourcePart(
        :final id,
        :final sourceId,
        :final mediaType,
        :final title,
        :final name,
        :final providerMetadata,
      ) =>
        LanguageModelV4DocumentSourcePart(
          id: sourceId ?? id,
          mediaType: mediaType,
          title: title,
          filename: name,
          providerMetadata: providerMetadata.isEmpty ? null : providerMetadata,
        ),
      UnknownPart(:final raw) => LanguageModelV4OpaquePart(
        provider: raw['provider'] is String
            ? raw['provider'] as String
            : 'conversation',
        raw: raw['raw'] ?? raw,
      ),
      ApprovalPart() => null,
      ConversationPart() => throw UnsupportedError(
        'Cannot replay unsupported conversation part type ${part.type}',
      ),
    };

LanguageModelV4DataContent _toProviderData(
  ConversationFileData? data,
  String? uri,
) => switch (data) {
  ConversationFileBytes(:final bytes) => DataContentBytes(bytes),
  ConversationFileProviderReference(:final namespace, :final id) =>
    DataContentProviderReference(namespace: namespace, id: id),
  null => DataContentUrl(Uri.parse(uri!)),
};

LanguageModelV4ToolResultOutput _toProviderToolOutput(
  String? kind,
  Object? output,
  bool isError,
  String? deniedReason,
  String? deniedApprovalId,
) => switch (kind) {
  'text' => ToolResultOutputText(output as String? ?? ''),
  'content' => ToolResultOutputContent(
    (output is List)
        ? [
            for (final item in output)
              if (item is Map) _decodeProviderContentPart(item),
          ]
        : const [],
  ),
  'error_json' => ToolResultOutputErrorJson(output),
  'error_text' => ToolResultOutputErrorText(output as String? ?? ''),
  'execution_denied' => ToolResultOutputExecutionDenied(
    deniedReason ?? 'Tool call execution denied.',
    deniedApprovalId,
  ),
  _ =>
    isError ? ToolResultOutputErrorJson(output) : ToolResultOutputJson(output),
};

LanguageModelV4ContentPart _decodeProviderContentPart(Map item) {
  final type = item['type'];
  if (type == 'text') {
    return LanguageModelV4TextPart(
      text: item['text'] as String,
      providerOptions: _optionalProviderOptions(item['providerOptions']),
    );
  }
  if (type == 'reasoning') {
    return LanguageModelV4ReasoningPart(
      text: item['text'] as String,
      signature: item['signature'] as String?,
      providerOptions: _optionalProviderOptions(item['providerOptions']),
    );
  }
  if (type == 'redacted_reasoning') {
    return LanguageModelV4RedactedReasoningPart(
      data: _decodeBytesData(item['data']),
      providerOptions: _optionalProviderOptions(item['providerOptions']),
    );
  }
  if (type == 'image') {
    return LanguageModelV4ImagePart(
      image: _decodeDataContent(item['data']),
      mediaType: item['mediaType'] as String?,
      providerOptions: _optionalProviderOptions(item['providerOptions']),
    );
  }
  if (type == 'file') {
    return LanguageModelV4FilePart(
      data: _decodeDataContent(item['data']),
      mediaType: item['mediaType'] as String,
      filename: item['filename'] as String?,
      providerOptions: _optionalProviderOptions(item['providerOptions']),
    );
  }
  if (type == 'reasoning_file') {
    return LanguageModelV4ReasoningFilePart(
      data: _decodeDataContent(item['data']),
      mediaType: item['mediaType'] as String,
      filename: item['filename'] as String?,
      providerOptions: _optionalProviderOptions(item['providerOptions']),
    );
  }
  if (type == 'source') {
    return LanguageModelV4SourcePart(
      id: item['id'] as String,
      url: item['url'] as String,
      title: item['title'] as String?,
      providerMetadata: _optionalProviderOptions(item['providerMetadata']),
    );
  }
  if (type == 'source-document') {
    return LanguageModelV4DocumentSourcePart(
      id: item['id'] as String,
      mediaType: item['mediaType'] as String,
      title: item['title'] as String,
      filename: item['filename'] as String?,
      providerMetadata: _optionalProviderOptions(item['providerMetadata']),
    );
  }
  if (type == 'opaque') {
    return LanguageModelV4OpaquePart(
      provider: item['provider'] as String? ?? 'conversation',
      raw: item['raw'],
    );
  }
  throw UnsupportedError('Unknown persisted tool content type $type');
}

Map<String, dynamic>? _optionalProviderOptions(Object? value) {
  if (value == null) return null;
  if (value is! Map) {
    throw UnsupportedError('Provider metadata/options must be an object');
  }
  return value.cast<String, dynamic>();
}

Uint8List _decodeBytesData(Object? value) {
  if (value is! Map || value['kind'] != 'bytes' || value['base64'] is! String) {
    throw UnsupportedError('Persisted bytes are invalid');
  }
  return Uint8List.fromList(base64Decode(value['base64'] as String));
}

LanguageModelV4DataContent _decodeDataContent(Object? value) {
  if (value is! Map) {
    throw UnsupportedError('Persisted data content is invalid');
  }
  return switch (value['kind']) {
    'bytes' => DataContentBytes(
      Uint8List.fromList(base64Decode(value['base64'] as String)),
    ),
    'base64' => DataContentBase64(value['base64'] as String),
    'url' => DataContentUrl(Uri.parse(value['url'] as String)),
    'provider_reference' => DataContentProviderReference(
      namespace: value['namespace'] as String,
      id: value['id'] as String,
    ),
    _ => throw UnsupportedError('Unknown persisted data content kind'),
  };
}

/// The history for the model. A call without a result, such as one that was
/// running at a stop, gets one that says so.
List<ModelMessage> _toModelMessages(Conversation value) {
  final messages = <ModelMessage>[];
  final outcomes = Map<LanguageModelV4ToolCallPart, String>.identity();
  for (final message in value.messages) {
    final converted = _modelMessagesForParts(message.parts, message.role);
    messages.addAll(converted);
    final approvals = {
      for (final part in message.parts.whereType<ApprovalPart>())
        part.callId: part,
    };
    for (final call in converted.expand(localCalls)) {
      final approval = approvals[call.toolCallId];
      outcomes[call] = switch (approval?.status) {
        ApprovalStatus.pending => unansweredCallText,
        ApprovalStatus.rejected => deniedCallText(
          switch (approval!.extra['reason']) {
            final String reason => reason,
            _ => null,
          },
        ),
        ApprovalStatus.approved || null => interruptedCallText,
      };
    }
  }
  return answerOpenCalls(
    messages,
    (call) => failedCallResult(call, outcomes[call]!),
  );
}

List<ModelMessage> _modelMessagesForParts(
  Iterable<ConversationPart> parts,
  ConversationRole messageRole,
) {
  final partList = parts.toList(growable: false);
  final role = switch (messageRole) {
    ConversationRole.system => ModelMessageRole.system,
    ConversationRole.user => ModelMessageRole.user,
    ConversationRole.assistant => ModelMessageRole.assistant,
    ConversationRole.tool => ModelMessageRole.tool,
  };
  if (messageRole != ConversationRole.assistant) {
    final converted = <LanguageModelV4ContentPart>[
      for (final part in partList)
        if (part is! ApprovalPart) ?_toProviderPart(part),
    ];
    return converted.isEmpty
        ? const []
        : [ModelMessage.parts(role: role, parts: converted)];
  }

  final providerExecutedCalls = {
    for (final part in partList)
      if (part case ToolCallPart(:final callId, providerExecuted: true)) callId,
  };
  final result = <ModelMessage>[];
  var currentRole = ModelMessageRole.assistant;
  var currentParts = <LanguageModelV4ContentPart>[];
  void flush() {
    if (currentParts.isEmpty) return;
    result.add(
      ModelMessage.parts(role: currentRole, parts: List.of(currentParts)),
    );
    currentParts = [];
  }

  for (final part in partList) {
    if (part is ApprovalPart) continue;
    final converted = _toProviderPart(part);
    if (converted == null) continue;
    final partRole =
        part is ToolResultPart && !providerExecutedCalls.contains(part.callId)
        ? ModelMessageRole.tool
        : ModelMessageRole.assistant;
    if (currentParts.isNotEmpty && partRole != currentRole) flush();
    currentRole = partRole;
    currentParts.add(converted);
  }
  flush();
  return result;
}

Map<String, dynamic> _mergeProviderMetadata(
  Map<String, dynamic> current,
  Map<String, dynamic>? update,
) {
  if (update == null || update.isEmpty) return current;
  final merged = <String, dynamic>{...current};
  for (final entry in update.entries) {
    final existing = merged[entry.key];
    merged[entry.key] = existing is Map && entry.value is Map
        ? <String, dynamic>{
            ...existing.cast<String, dynamic>(),
            ...entry.value.cast<String, dynamic>(),
          }
        : entry.value;
  }
  return merged;
}

String _toolOutputKind(LanguageModelV4ToolResultOutput output) =>
    switch (output) {
      ToolResultOutputText() => 'text',
      ToolResultOutputContent() => 'content',
      ToolResultOutputJson() => 'json',
      ToolResultOutputErrorJson() => 'error_json',
      ToolResultOutputErrorText() => 'error_text',
      ToolResultOutputExecutionDenied() => 'execution_denied',
    };

Object? _toolOutput(LanguageModelV4ToolResultOutput output) => switch (output) {
  ToolResultOutputText(:final text) => text,
  ToolResultOutputContent(:final parts) => [
    for (var i = 0; i < parts.length; i++)
      _encodeProviderContentPart(parts[i], 'tool-output-$i'),
  ],
  ToolResultOutputJson(:final value) => value,
  ToolResultOutputErrorJson(:final value) => value,
  ToolResultOutputErrorText(:final text) => text,
  ToolResultOutputExecutionDenied() => null,
};

Map<String, dynamic> _encodeProviderContentPart(
  LanguageModelV4ContentPart part,
  String id,
) => switch (part) {
  LanguageModelV4TextPart(:final text, :final providerOptions) => {
    'id': id,
    'type': 'text',
    'text': text,
    ...?providerOptions == null ? null : {'providerOptions': providerOptions},
  },
  LanguageModelV4ReasoningPart(
    :final text,
    :final signature,
    :final providerOptions,
  ) =>
    {
      'id': id,
      'type': 'reasoning',
      'text': text,
      ...?signature == null ? null : {'signature': signature},
      ...?providerOptions == null ? null : {'providerOptions': providerOptions},
    },
  LanguageModelV4RedactedReasoningPart(:final data, :final providerOptions) => {
    'id': id,
    'type': 'redacted_reasoning',
    'data': _encodeDataContent(DataContentBytes(data)),
    ...?providerOptions == null ? null : {'providerOptions': providerOptions},
  },
  LanguageModelV4ImagePart(
    :final image,
    :final mediaType,
    :final providerOptions,
  ) =>
    {
      'id': id,
      'type': 'image',
      'data': _encodeDataContent(image),
      ...?mediaType == null ? null : {'mediaType': mediaType},
      ...?providerOptions == null ? null : {'providerOptions': providerOptions},
    },
  LanguageModelV4FilePart(
    :final data,
    :final mediaType,
    :final filename,
    :final providerOptions,
  ) =>
    {
      'id': id,
      'type': 'file',
      'data': _encodeDataContent(data),
      'mediaType': mediaType,
      ...?filename == null ? null : {'filename': filename},
      ...?providerOptions == null ? null : {'providerOptions': providerOptions},
    },
  LanguageModelV4ReasoningFilePart(
    :final data,
    :final mediaType,
    :final filename,
    :final providerOptions,
  ) =>
    {
      'id': id,
      'type': 'reasoning_file',
      'data': _encodeDataContent(data),
      'mediaType': mediaType,
      ...?filename == null ? null : {'filename': filename},
      ...?providerOptions == null ? null : {'providerOptions': providerOptions},
    },
  LanguageModelV4SourcePart(
    :final id,
    :final url,
    :final title,
    :final providerMetadata,
  ) =>
    {
      'id': id,
      'sourceId': id,
      'type': 'source',
      'url': url,
      ...?title == null ? null : {'title': title},
      ...?providerMetadata == null
          ? null
          : {'providerMetadata': providerMetadata},
    },
  LanguageModelV4DocumentSourcePart(
    :final id,
    :final mediaType,
    :final title,
    :final filename,
    :final providerMetadata,
  ) =>
    {
      'id': id,
      'sourceId': id,
      'type': 'source-document',
      'mediaType': mediaType,
      'title': title,
      ...?filename == null ? null : {'filename': filename},
      ...?providerMetadata == null
          ? null
          : {'providerMetadata': providerMetadata},
    },
  LanguageModelV4OpaquePart(:final provider, :final raw) => {
    'id': id,
    'type': 'opaque',
    'provider': provider,
    'raw': _freezeJsonValue(raw),
  },
  _ => throw UnsupportedError(
    'Cannot persist tool content part ${part.runtimeType} without a wire form',
  ),
};

Object _encodeDataContent(LanguageModelV4DataContent data) => switch (data) {
  DataContentBytes(:final bytes) => {
    'kind': 'bytes',
    'base64': base64Encode(bytes),
  },
  DataContentBase64(:final base64) => {'kind': 'base64', 'base64': base64},
  DataContentUrl(:final url) => {'kind': 'url', 'url': url.toString()},
  DataContentProviderReference(:final namespace, :final id) => {
    'kind': 'provider_reference',
    'namespace': namespace,
    'id': id,
  },
};

Object? _freezeJsonValue(Object? value) => switch (value) {
  null || String() || bool() || num() => value,
  Uint8List(:final length) => {
    'kind': 'bytes',
    'base64': base64Encode(value),
    'length': length,
  },
  List() => [for (final item in value) _freezeJsonValue(item)],
  Map() => {
    for (final entry in value.entries)
      entry.key.toString(): _freezeJsonValue(entry.value),
  },
  _ => throw UnsupportedError(
    'Cannot persist opaque provider value of type ${value.runtimeType}',
  ),
};

(ConversationMessage, ConversationMessage)? _retryPair(Conversation value) {
  final messages = value.messages;
  for (var i = messages.length - 1; i > 0; i--) {
    final assistant = messages[i];
    if (assistant.role != ConversationRole.assistant ||
        assistant.status != ConversationMessageStatus.failed) {
      continue;
    }
    if (i != messages.length - 1) return null;
    final user = messages[i - 1];
    if (user.role == ConversationRole.user) return (user, assistant);
    return null;
  }
  return null;
}

bool _mayHaveActed(ConversationPart part) =>
    part is ToolCallPart ||
    part is ToolResultPart ||
    part is ApprovalPart ||
    part is UnknownPart;

const _pendingApprovalRetryInfo = ConversationRetryInfo(
  ConversationRetryAvailability.pendingApproval,
  reason: 'Respond to the pending tool approval to continue.',
);
const _noFailedTurnRetryInfo = ConversationRetryInfo(
  ConversationRetryAvailability.noFailedTurn,
  reason: 'There is no failed assistant turn to retry.',
);
const _unsafeRetryInfo = ConversationRetryInfo(
  ConversationRetryAvailability.unsafe,
  reason:
      'This turn may have executed a tool or provider action and cannot be retried safely.',
);

ConversationRetryInfo _retryInfoForConversation(Conversation value) {
  final pair = _retryPair(value);
  if (pair == null) {
    final pending = value.messages.any(
      (message) => message.status == ConversationMessageStatus.pendingApproval,
    );
    return pending ? _pendingApprovalRetryInfo : _noFailedTurnRetryInfo;
  }
  if (pair.$2.parts.any(_mayHaveActed)) return _unsafeRetryInfo;
  return const ConversationRetryInfo(ConversationRetryAvailability.available);
}

String _argumentsFingerprint(Object input) => jsonEncode(_canonicalJson(input));

Object? _canonicalJson(Object? value) => switch (value) {
  Map map => {
    for (final key in map.keys.map((key) => key.toString()).toList()..sort())
      key: _canonicalJson(map[key]),
  },
  List() => [for (final item in value) _canonicalJson(item)],
  _ => value,
};

String _freshId(Conversation value, String prefix) {
  final used = <String>{};
  for (final message in value.messages) {
    used.add(message.id);
    used.addAll(message.parts.map((part) => part.id));
  }
  for (var i = 1; ; i++) {
    final id = '$prefix-$i';
    if (!used.contains(id)) return id;
  }
}
