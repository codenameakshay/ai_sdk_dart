import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:ai_sdk_conversation/ai_sdk_conversation.dart'
    show ConversationMessageStatus;
import 'package:ai_sdk_dart/ai_sdk_dart.dart';

import 'streaming_controller_base.dart';
import 'tool_denial.dart';
import 'tool_history.dart';

export 'package:ai_sdk_conversation/ai_sdk_conversation.dart'
    show ConversationMessageStatus;

/// Status of the chat controller.
enum ChatStatus {
  /// Idle; no generation in progress.
  ready,

  /// The request is being prepared. With a [ChatController] this is short: it
  /// ends before the model answers. After an approval, it lasts while the
  /// approved tools run.
  ///
  /// To show that the app waits for the first text, test
  /// [ChatController.isLoading] with an empty
  /// [ChatController.streamingContent].
  submitted,

  /// The run is under way. The first text can still be missing.
  streaming,

  /// The turn paused waiting on one or more tool-approval decisions. Supply
  /// them via [ChatController.addToolApprovalResponse]; once every pending
  /// request is answered the turn resumes automatically.
  awaitingApproval,

  /// The last turn failed. See [ChatController.error].
  error,
}

/// One entry of [ChatController.chatMessages]: a [ModelMessage] with a stable
/// [id] and the facts about the turn that produced it.
///
/// The [id] stays the same for as long as the message is in the transcript.
/// Removed messages do not reuse their ids. The exception is an initial
/// message restored by [ChatController.clear], which keeps its original id.
@immutable
class ChatMessage {
  /// Creates an entry. [ChatController] makes these; create one yourself only
  /// in a test.
  const ChatMessage({
    required this.id,
    required this.message,
    this.status = ConversationMessageStatus.complete,
    this.provider,
    this.modelId,
    this.finishReason,
    this.toolCalls = const [],
    this.toolResults = const [],
  });

  /// Stable identifier, unique within the controller.
  final String id;

  /// The message as sent to the model. Equal to the entry at the same index
  /// in [ChatController.messages].
  final ModelMessage message;

  /// [ConversationMessageStatus.interrupted] when [ChatController.stop] cut
  /// the turn short and kept its partial text, or when a new message came while
  /// the turn waited for an approval. Otherwise
  /// [ConversationMessageStatus.complete] for a [ChatController] transcript.
  final ConversationMessageStatus status;

  /// [LanguageModelV4.provider] of the agent model that generated this
  /// message. Null for messages the model did not generate.
  final String? provider;

  /// [LanguageModelV4.modelId] of the agent model that generated this
  /// message. Null for messages the model did not generate.
  final String? modelId;

  /// Why the model ended the turn. Null when the model did not generate this
  /// message, and when [status] is [ConversationMessageStatus.interrupted].
  final LanguageModelV4FinishReason? finishReason;

  /// The tool calls of the turn that this message answers.
  ///
  /// A user message has them when its turn ended without an answer, such as
  /// after a stop. Empty when [message] itself has the calls in its parts.
  ///
  /// They live in memory only and are not in [ChatController.messages]. An app
  /// that saves its chats uses a `ConversationBackend`, which keeps them.
  final List<LanguageModelV4ToolCallPart> toolCalls;

  /// The results of [toolCalls], also in memory only. A call that was cut off
  /// has none, or an error when a later call with the same id has a result. One
  /// that the user denied has a [ToolResultOutputExecutionDenied], whose reason
  /// is empty when nobody gave one.
  final List<LanguageModelV4ToolResultPart> toolResults;

  /// This message with the calls in [turn], which got no answer, and with their
  /// results as [shown] gives them.
  ChatMessage _withUnfinished(
    List<ModelMessage> turn,
    LanguageModelV4ToolResultPart Function(LanguageModelV4ToolResultPart) shown,
  ) {
    final parts = [for (final message in turn) ...?message.parts];
    final calls = [...parts.whereType<LanguageModelV4ToolCallPart>()];
    final results = resultsInCallOrder(calls, [
      ...parts.whereType<LanguageModelV4ToolResultPart>(),
    ]);
    // Then the result of the later call would look like the one of this call.
    bool isUsedAgain(LanguageModelV4ToolResultPart result, int index) => results
        .skip(index + 1)
        .any((r) => r.toolCallId == result.toolCallId && !isCutOff(r));
    return ChatMessage(
      id: id,
      message: message,
      status: status,
      provider: provider,
      modelId: modelId,
      finishReason: finishReason,
      toolCalls: [...toolCalls, ...calls],
      toolResults: [
        ...toolResults,
        for (final (i, result) in results.indexed)
          if (!isCutOff(result) || isUsedAgain(result, i)) shown(result),
      ],
    );
  }
}

/// Holds a chat for the UI: the messages, the answer that streams in, approvals
/// and errors.
///
/// ```dart
/// final chat = ChatController();
/// await chat.sendMessage(agent: agent, text: 'Hello!');
/// // Rebuild with a ListenableBuilder, or use AiChatScaffold.
/// // In State.dispose:
/// chat.dispose();
/// ```
///
/// - [sendMessage] adds a user message and streams the answer.
/// - [messages] are the finished messages, and [streamingContent] is the text
///   of the answer that is under way.
/// - [stop] ends the answer and keeps its text. [reload] asks for a new one.
/// - [pendingApprovalRequests] are the tool calls that wait for the user.
///   Answer them with [addToolApprovalResponse].
/// - [error] and [errorPartialContent] tell what went wrong.
///
/// You own the controller: call [dispose] when the screen goes away. That also
/// stops a running answer. After that, its methods do nothing.
///
/// It is what `useChat` is in the JavaScript AI SDK.
class ChatController extends StreamingControllerBase {
  /// Creates a controller that shows [initialMessages].
  ///
  /// [generateId] makes the ids of [chatMessages], and has to return a new
  /// value each time. The `notificationScheduler` is for tests: it decides when
  /// listeners hear about new text.
  ChatController({
    this.id,
    this.initialMessages = const [],
    this.onFinish,
    this.onError,
    String Function()? generateId,
    super.notificationScheduler,
  }) : _generateId = generateId ?? createIdGenerator(size: 16) {
    _initialEntries = [
      for (final message in initialMessages)
        ChatMessage(id: _generateId(), message: message),
    ];
    _entries.addAll(_initialEntries);
  }

  /// Optional identifier for this chat session.
  final String? id;

  /// The messages at the start, for example from storage. [clear] goes back to
  /// them.
  final List<ModelMessage> initialMessages;

  /// Called when a generation completes successfully.
  /// Errors from the callback are ignored after state is updated.
  final FutureOr<void> Function(ModelMessage message)? onFinish;

  /// Called when a generation errors.
  /// Errors from the callback are ignored after state is updated.
  final FutureOr<void> Function(Object error)? onError;

  /// Notifies when generation/composer-facing state changes.
  ///
  /// This covers [status], [isLoading], [error], and
  /// [pendingApprovalRequests].
  @override
  Listenable get statusListenable => super.statusListenable;

  /// Notifies when transcript/content state changes.
  ///
  /// This covers [messages], [streamingContent], [errorPartialContent],
  /// [streamingReasoning], [reasoningText], [lastUsage], [lastSources], [lastToolCalls], and
  /// [lastToolResults].
  @override
  Listenable get contentListenable => super.contentListenable;

  final String Function() _generateId;
  late final List<ChatMessage> _initialEntries;
  final List<ChatMessage> _entries = [];

  /// The messages of the chat, oldest first. The answer that is under way is
  /// not in it: see [streamingContent].
  ///
  /// An answer is one message with its text. Its tool calls are in
  /// [ChatMessage.toolCalls] of [chatMessages]. Text that the model wrote before
  /// it asked for an approval is part of the message, which comes when the turn
  /// ends.
  List<ModelMessage> get messages =>
      List.unmodifiable(_entries.map((entry) => entry.message));

  /// [messages] with a stable [ChatMessage.id] per message, plus the model and
  /// finish reason of each generated turn. Key per-message UI state by
  /// [ChatMessage.id] instead of by list index.
  ///
  /// Ids come from the `generateId` constructor argument, which must return a
  /// new value on each call, or a random 16-character generator by default.
  /// [clear] restores the current contents of [initialMessages]. Each message
  /// object keeps its original id across clears, including when reordered;
  /// repeated occurrences of the same object have separate ids.
  List<ChatMessage> get chatMessages => List.unmodifiable([
    for (final entry in _entries)
      switch (_unfinishedTurns[entry]) {
        final turn? => _shownEntries[turn] ??= entry._withUnfinished(
          turn,
          _shownResult,
        ),
        null => entry,
      },
  ]);

  ChatStatus _status = ChatStatus.ready;

  /// What the chat is doing now.
  ChatStatus get status => _status;

  /// True from the request until the answer is complete, is stopped, fails or
  /// waits for an approval.
  bool get isLoading =>
      _status == ChatStatus.submitted || _status == ChatStatus.streaming;

  /// True while the assistant response is actively streaming.
  ///
  /// Provided for consistency with [CompletionController] and
  /// [ObjectStreamController], which both expose an `isStreaming` flag.
  /// Equivalent to `status == ChatStatus.streaming`.
  bool get isStreaming => _status == ChatStatus.streaming;

  Object? _error;

  /// What made the last turn fail, or null. The next request, [clearError] and
  /// [clear] remove it, and [stop] does not.
  Object? get error => _error;

  /// Live content of the currently-streaming assistant message.
  /// Empty string when not streaming.
  String get streamingContent => _streamBuffer.toString();

  /// The [ChatMessage.id] the in-flight assistant message gets when it is
  /// added to [chatMessages], by a finished turn or by [stop]. Null when no
  /// request is in flight. Key per-message UI state for the streaming row by
  /// this id so the state carries over to the committed message.
  ///
  /// The id is drawn from `generateId` on the first read, or when the message
  /// is committed, so a run that is never read and never commits uses none.
  String? get streamingMessageId =>
      activeRequestId == null ? null : _streamingMessageId ??= _generateId();
  String? _streamingMessageId;

  /// Text that streamed before the current error, so the UI can show or copy
  /// it. Empty unless [status] is [ChatStatus.error].
  ///
  /// The partial text is not added to [messages], so [reload] retries the same
  /// user turn. The next request, [clearError], [stop], and [clear] discard it.
  String get errorPartialContent => _errorPartialContent;
  String _errorPartialContent = '';

  /// Live reasoning ("thinking") text for the in-flight turn, accumulated from
  /// the model's reasoning deltas. Empty when there is none. Pair it with
  /// `ReasoningView`.
  String get streamingReasoning => _streamingReasoning;
  String _streamingReasoning = '';

  /// Final reasoning text of the most recent completed turn.
  String get reasoningText => _reasoningText;
  String _reasoningText = '';

  /// Token usage reported by the most recent completed turn, if any.
  LanguageModelV4Usage? get lastUsage => _lastUsage;
  LanguageModelV4Usage? _lastUsage;

  /// Source citations gathered from the most recent completed turn.
  List<LanguageModelV4SourcePart> get lastSources =>
      List.unmodifiable(_lastSources);
  List<LanguageModelV4SourcePart> _lastSources = const [];

  /// Tool calls made during the most recent completed turn.
  List<LanguageModelV4ToolCallPart> get lastToolCalls =>
      List.unmodifiable(_lastToolCalls);
  List<LanguageModelV4ToolCallPart> _lastToolCalls = const [];

  /// Tool results produced during the most recent completed turn.
  List<LanguageModelV4ToolResultPart> get lastToolResults =>
      List.unmodifiable(_lastToolResults);
  List<LanguageModelV4ToolResultPart> _lastToolResults = const [];

  /// Tool-approval requests awaiting a decision. Non-empty only while
  /// [status] is [ChatStatus.awaitingApproval]. Render each with
  /// `ToolApprovalCard` and answer via [addToolApprovalResponse].
  List<LanguageModelV4ToolApprovalRequestPart> get pendingApprovalRequests =>
      List.unmodifiable(_pendingApprovalRequests);
  List<LanguageModelV4ToolApprovalRequestPart> _pendingApprovalRequests =
      const [];

  final StringBuffer _streamBuffer = StringBuffer();
  StreamSubscription<String>? _activeSubscription;
  StreamSubscription<StreamTextEvent>? _errorSubscription;
  CancellationToken? _activeAbortSignal;
  LanguageModelV4? _activeModel;
  ToolLoopAgent? _lastAgent;

  // Pending tool-approval responses indexed by approvalId.
  final Map<String, LanguageModelV4ToolApprovalResponse> _pendingApprovals = {};
  ToolApprovalReplay? _pendingApprovalReplay;
  ToolLoopAgent? _approvalAgent;

  // What the running turn has added, and the entry that it answers. The latest
  // step is in it once one of its tools starts, or when it waits for approval.
  List<ModelMessage> _turnMessages = const [];
  ChatMessage? _turnEntry;

  // What is known about the calls of the latest step in [_turnMessages], by
  // call id. A running call counts as interrupted until its result arrives.
  final _callOutcomes = <String, LanguageModelV4ToolResultPart>{};

  // The tool messages of turns that did not finish, by [_turnEntry]. They go
  // to the model but not into [messages]. Without them, the model would not
  // know that a tool has run, and could ask for it again.
  final _unfinishedTurns = Map<ChatMessage, List<ModelMessage>>.identity();

  // The entries in [chatMessages] with such a turn, so that an entry stays the
  // same object until it changes.
  final _shownEntries = Expando<ChatMessage>();

  // The reasons of the calls that the user denied, by call id and the text that
  // the model reads as the result: the core's own, or [deniedCallText].
  final _denials = <(String, String), String?>{};

  /// [result] for [ChatMessage.toolResults], where a denial is no error text.
  LanguageModelV4ToolResultPart _shownResult(
    LanguageModelV4ToolResultPart result,
  ) {
    final key = switch (result.output) {
      ToolResultOutputText(:final text) when result.isError => (
        result.toolCallId,
        text,
      ),
      _ => null,
    };
    return _denials.containsKey(key)
        ? asDenied(result, reason: _denials[key])
        : result;
  }

  // The text that an interrupted entry adds to the text in [_unfinishedTurns].
  final _newText = Map<ChatMessage, String>.identity();

  // The text of the running turn from before its last approval. It is part of
  // the message of the turn, but not of [streamingContent].
  var _textBeforeApproval = '';

  // The text of the steps of the running turn that were kept.
  var _keptText = '';

  /// The messages of the running turn, with a result for each call. Leaves out
  /// a last step in which no tool started and the user refused nothing.
  List<ModelMessage> _settleTurn() {
    var turn = _turnMessages;
    final step = turn.lastIndexWhere((m) => localCalls(m).isNotEmpty);
    if (step >= 0 &&
        turn.skip(step + 1).every((m) => m.role != ModelMessageRole.tool) &&
        !localCalls(
          turn[step],
        ).any((call) => _callOutcomes.containsKey(call.toolCallId))) {
      turn = turn.sublist(0, step);
    }
    final waiting = {
      for (final request in _pendingApprovalRequests)
        request.toolCall.toolCallId,
    };
    final settled = answerOpenCalls(
      turn,
      (call) =>
          _callOutcomes[call.toolCallId] ??
          failedCallResult(
            call,
            waiting.contains(call.toolCallId)
                ? unansweredCallText
                : interruptedCallText,
          ),
    );
    _turnMessages = const [];
    _callOutcomes.clear();
    return settled;
  }

  void _keepToolMessages() {
    final turn = _settleTurn();
    final entry = _turnEntry;
    _keptText = '';
    if (entry == null) return;
    if (turn.any((m) => m.role == ModelMessageRole.tool)) {
      _unfinishedTurns[entry] = [...?_unfinishedTurns[entry], ...turn];
      _keptText = turn
          .where((m) => m.role == ModelMessageRole.assistant)
          .map((m) => m.text)
          .join();
    }
    final kept = _unfinishedTurns[entry];
    if (kept == null) return;
    final parts = kept.expand((m) => m.parts!);
    _lastToolCalls = [...parts.whereType<LanguageModelV4ToolCallPart>()];
    _lastToolResults = resultsInCallOrder(_lastToolCalls, [
      ...parts.whereType<LanguageModelV4ToolResultPart>(),
    ]);
  }

  void _cancelActiveRequestSync() {
    activeRequestId = null;
    final abortSignal = _activeAbortSignal;
    final subscription = _activeSubscription;
    final errorSubscription = _errorSubscription;
    _activeAbortSignal = null;
    _activeModel = null;
    _activeSubscription = null;
    _errorSubscription = null;
    _streamingMessageId = null;
    _streamBuffer.clear();
    _streamingReasoning = '';
    abortSignal?.cancel();
    unawaited(subscription?.cancel());
    unawaited(errorSubscription?.cancel());
  }

  Future<void> _cancelActiveRequest({bool commitPartial = false}) async {
    activeRequestId = null;
    final abortSignal = _activeAbortSignal;
    _activeAbortSignal = null;
    final subscription = _activeSubscription;
    final errorSubscription = _errorSubscription;
    _activeSubscription = null;
    _errorSubscription = null;
    final model = _activeModel ?? _approvalAgent?.model;
    _activeModel = null;
    final streamingId = _streamingMessageId;
    _streamingMessageId = null;
    if (commitPartial) _putBackTextBeforeApproval();
    if (commitPartial && _streamBuffer.isNotEmpty) {
      final text = _streamBuffer.toString();
      final partial = ChatMessage(
        id: streamingId ?? _generateId(),
        message: ModelMessage(role: ModelMessageRole.assistant, content: text),
        status: ConversationMessageStatus.interrupted,
        provider: model?.provider,
        modelId: model?.modelId,
      );
      _entries.add(partial);
      if (_keptText.isNotEmpty) _newText[partial] = _rest(text, _keptText);
    }
    _streamBuffer.clear();
    _streamingReasoning = '';
    abortSignal?.cancel();
    await subscription?.cancel();
    await errorSubscription?.cancel();
  }

  /// Puts [_textBeforeApproval] back at the start of [_streamBuffer] and
  /// returns it. The caller clears the buffer before a listener runs.
  String _putBackTextBeforeApproval() {
    final before = _textBeforeApproval;
    final text = '$before$_streamBuffer';
    _textBeforeApproval = '';
    _streamBuffer
      ..clear()
      ..write(text);
    return before;
  }

  /// The part of [text] after [said], the text of the kept steps that [text]
  /// starts with.
  static String _rest(String text, String said) =>
      text.startsWith(said) ? text.substring(said.length) : text;

  void _discardApprovalState() {
    _pendingApprovalRequests = const [];
    _pendingApprovals.clear();
    _pendingApprovalReplay = null;
    _approvalAgent = null;
  }

  /// Adds [text] as a user message and starts the answer.
  ///
  /// The future completes when the answer has started, not when it is complete.
  /// Listen to the controller, or use [onFinish]. It never throws: a failure
  /// shows in [error].
  ///
  /// A request that is still running is cancelled, and its text is dropped.
  /// Call [stop] first to keep it.
  Future<void> sendMessage({
    required ToolLoopAgent agent,
    required String text,
  }) async {
    if (isDisposed) return;
    final requestId = ++nextRequestId;
    _lastAgent = agent;
    _keepToolMessages();
    // The model had finished this text. Only its question goes away.
    if (_status == ChatStatus.awaitingApproval) {
      unawaited(_cancelActiveRequest(commitPartial: true));
    }
    _discardApprovalState();
    append(ModelMessage(role: ModelMessageRole.user, content: text));
    await _runGeneration(agent, reservedRequestId: requestId);
  }

  /// Adds [message] without asking the model. The model reads it with the next
  /// request.
  void append(ModelMessage message) {
    if (isDisposed) return;
    _entries.add(ChatMessage(id: _generateId(), message: message));
    notifyListenersSafely(immediate: true, content: true);
  }

  /// Replaces the message with [id] by [message], keeping the id and the
  /// facts about its turn. Returns false, and changes nothing, when no message
  /// has [id]. Use it to store per-message data in the transcript, such as UI
  /// state that the model should see on the next turn.
  bool updateMessage(String id, ModelMessage message) {
    if (isDisposed) return false;
    final index = _entries.indexWhere((entry) => entry.id == id);
    if (index == -1) return false;
    final entry = _entries[index];
    final updated = ChatMessage(
      id: id,
      message: message,
      status: entry.status,
      provider: entry.provider,
      modelId: entry.modelId,
      finishReason: entry.finishReason,
      toolCalls: entry.toolCalls,
      toolResults: entry.toolResults,
    );
    _entries[index] = updated;
    if (_unfinishedTurns.remove(entry) case final kept?) {
      _unfinishedTurns[updated] = [...kept];
    }
    if (identical(_turnEntry, entry)) _turnEntry = updated;
    // The kept steps still say the start of the old text. Leave it out of the
    // new text too, when that still starts with it.
    if (_newText.remove(entry) case final rest?) {
      final old = entry.message.text;
      final said = old.substring(0, old.length - rest.length);
      if (message.text.startsWith(said)) {
        _newText[updated] = message.text.substring(said.length);
      }
    }
    notifyListenersSafely(immediate: true, content: true);
    return true;
  }

  /// Re-run generation using the current message list.
  ///
  /// Removes the last assistant message (if any) so the model produces a
  /// fresh response. The new response gets a new [ChatMessage.id]. Requires a
  /// prior call to [sendMessage].
  ///
  /// After a stop or an error, tools that already ran are not repeated: the
  /// model gets their results. After a finished turn, the whole turn runs again.
  /// Alias: [regenerate].
  Future<void> reload({ToolLoopAgent? agent}) async {
    if (isDisposed) return;
    final effectiveAgent = agent ?? _lastAgent;
    if (effectiveAgent == null) return;
    final requestId = ++nextRequestId;
    _keepToolMessages();
    _discardApprovalState();

    // Remove trailing assistant message to allow regeneration.
    if (_entries.isNotEmpty &&
        _entries.last.message.role == ModelMessageRole.assistant) {
      final removed = _entries.removeLast();
      final kept = _unfinishedTurns.remove(removed);
      if (kept != null && _entries.isNotEmpty) {
        final target = _entries.last;
        _unfinishedTurns[target] = [...?_unfinishedTurns[target], ...kept];
      }
      notifyListenersSafely(immediate: true, content: true);
    }

    await _runGeneration(effectiveAgent, reservedRequestId: requestId);
  }

  /// Alias for [reload] — mirrors the JS `useChat` `regenerate()` method.
  Future<void> regenerate({ToolLoopAgent? agent}) => reload(agent: agent);

  /// Removes the [error], also one that [stop] left. A [status] of
  /// [ChatStatus.error] becomes [ChatStatus.ready].
  void clearError() {
    if (isDisposed) return;
    if (_status == ChatStatus.error || _error != null) {
      _error = null;
      _errorPartialContent = '';
      if (_status == ChatStatus.error) _status = ChatStatus.ready;
      notifyListenersSafely(immediate: true, status: true, content: true);
    }
  }

  /// Answers one of the [pendingApprovalRequests].
  ///
  /// [approvalId] is the `approvalId` of the request. With [approved] false,
  /// the tool does not run, and the model reads [reason]. When the last open
  /// request has its answer, the turn goes on by itself.
  void addToolApprovalResponse({
    required String approvalId,
    required bool approved,
    String? reason,
  }) {
    if (isDisposed || _pendingApprovals.containsKey(approvalId)) return;
    final requestId = nextRequestId;
    final request = _pendingApprovalRequests
        .cast<LanguageModelV4ToolApprovalRequestPart?>()
        .firstWhere(
          (value) => value?.approvalId == approvalId,
          orElse: () => null,
        );
    _pendingApprovals[approvalId] = LanguageModelV4ToolApprovalResponse(
      approvalId: approvalId,
      approved: approved,
      reason: reason,
      toolCallId: request?.toolCall.toolCallId,
      toolName: request?.toolCall.toolName,
      argumentsFingerprint: request?.argumentsFingerprint,
      policyRevision: request?.policyRevision,
    );
    if (request != null && !approved) {
      final callId = request.toolCall.toolCallId;
      _denials[(callId, reason ?? 'Tool execution denied.')] = reason;
      _denials[(callId, deniedCallText(reason))] = reason;
      _callOutcomes[request.toolCall.toolCallId] = failedCallResult(
        request.toolCall,
        deniedCallText(reason),
      );
    }
    _pendingApprovalRequests = _pendingApprovalRequests
        .where((request) => request.approvalId != approvalId)
        .toList();
    notifyListenersSafely(immediate: true, status: true);
    if (isDisposed || requestId != nextRequestId) return;

    // Once every paused request has a decision, replay the turn with the
    // collected responses so the agent can execute (or skip) the tools.
    if (_status == ChatStatus.awaitingApproval &&
        _pendingApprovalRequests.isEmpty &&
        _approvalAgent != null) {
      unawaited(_runGeneration(_approvalAgent!, consumeApprovals: true));
    }
  }

  /// Returns any pending tool-approval responses and clears the buffer.
  List<LanguageModelV4ToolApprovalResponse> _consumeApprovals() {
    if (_pendingApprovals.isEmpty) return const [];
    final result = _pendingApprovals.values.toList();
    _pendingApprovals.clear();
    return result;
  }

  Future<void> _runGeneration(
    ToolLoopAgent agent, {
    bool consumeApprovals = false,
    int? reservedRequestId,
  }) async {
    if (isDisposed ||
        (reservedRequestId != null && reservedRequestId != nextRequestId)) {
      return;
    }
    final approvalReplay = consumeApprovals ? _pendingApprovalReplay : null;
    final requestId = reservedRequestId ?? ++nextRequestId;
    _cancelActiveRequestSync();
    if (isDisposed || requestId != nextRequestId) return;
    final abortSignal = CancellationToken();
    activeRequestId = requestId;
    _activeAbortSignal = abortSignal;
    _activeModel = agent.model;
    _streamBuffer.clear();
    _streamingReasoning = '';
    _errorPartialContent = '';
    _pendingApprovalRequests = const [];
    if (consumeApprovals) {
      _pendingApprovalReplay = null;
      _approvalAgent = null;
    }
    if (!consumeApprovals) {
      _reasoningText = '';
      _lastUsage = null;
      _lastSources = const [];
      _lastToolCalls = const [];
      _lastToolResults = const [];
      _turnMessages = const [];
      _textBeforeApproval = '';
      _callOutcomes.clear();
      _turnEntry = _entries.lastOrNull;
    }
    _status = ChatStatus.submitted;
    _error = null;
    final history = answerOpenCalls([
      for (final e in _entries) ...[
        if (_newText[e] case final text?) ...[
          if (text.isNotEmpty)
            ModelMessage(role: ModelMessageRole.assistant, content: text),
        ] else
          e.message,
        ...?_unfinishedTurns[e],
      ],
    ], (call) => failedCallResult(call, interruptedCallText));
    void keepTurn(List<LanguageModelV4Message> messages) {
      final added = messages.skip(history.length);
      _turnMessages = [...added.map(ModelMessage.fromProvider)];
    }

    void onStepStart(GenerateTextExperimentalStepStartEvent event) {
      if (!isCurrentRequest(requestId)) return;
      keepTurn(event.messages);
      _callOutcomes.clear();
    }

    void onToolStart(GenerateTextExperimentalToolCallStartEvent event) {
      if (!isCurrentRequest(requestId)) return;
      keepTurn(event.messages);
      _callOutcomes[event.toolCall.toolCallId] = failedCallResult(
        event.toolCall,
        interruptedCallText,
      );
    }

    void onToolEnd(GenerateTextExperimentalToolCallFinishEvent event) {
      if (!isCurrentRequest(requestId)) return;
      if (event.toolResult case final result?) {
        _callOutcomes[result.toolCallId] = result;
      }
    }

    notifyListenersSafely(immediate: true, status: true, content: true);
    if (!isCurrentRequest(requestId)) return;

    try {
      final List<LanguageModelV4ToolApprovalResponse> approvals =
          consumeApprovals ? _consumeApprovals() : const [];
      final streamResult = approvalReplay == null
          ? await agent.stream(
              messages: history,
              toolApprovalResponses: approvals,
              abortSignal: abortSignal,
              onStepStart: onStepStart,
              onToolExecutionStart: onToolStart,
              onToolExecutionEnd: onToolEnd,
            )
          : await agent.resume(
              replay: approvalReplay,
              messages: history,
              toolApprovalResponses: approvals,
              abortSignal: abortSignal,
              onStepStart: onStepStart,
              onToolExecutionStart: onToolStart,
              onToolExecutionEnd: onToolEnd,
            );
      if (!isCurrentRequest(requestId)) return;
      _status = ChatStatus.streaming;

      // The result's `text`/`output` futures reject on a streaming error; we
      // surface errors via [stream] instead, so swallow those completions
      // to keep them from becoming unhandled async errors.
      streamResult.text.then((_) {}, onError: (_) {});
      streamResult.output.then((_) {}, onError: (_) {});

      // Streaming errors surface on the full event stream (not the text
      // stream), so watch both: text for content, stream for errors and
      // live reasoning deltas.
      _errorSubscription = streamResult.stream.listen((event) {
        if (!isCurrentRequest(requestId)) return;
        if (event is StreamTextErrorEvent) {
          _handleError(event.error, requestId);
        } else if (event is StreamTextToolResultEvent && !event.preliminary) {
          // Also reports calls that never start, such as one with bad input.
          _callOutcomes[event.toolResult.toolCallId] = event.toolResult;
        } else if (event is StreamTextReasoningDeltaEvent) {
          _streamingReasoning += event.delta;
          notifyListenersSafely(immediate: false, content: true);
        }
      }, onError: (Object err) => _handleError(err, requestId));

      _activeSubscription = streamResult.textStream.listen(
        (delta) {
          if (!isCurrentRequest(requestId)) return;
          _streamBuffer.write(delta);
          notifyListenersSafely(immediate: false, content: true);
        },
        onDone: () => unawaited(
          _finalizeTurn(
            streamResult,
            requestId,
            agent: agent,
            mergeMetadata: consumeApprovals,
            approvalReplay: approvalReplay,
          ),
        ),
        onError: (Object err) => _handleError(err, requestId),
        cancelOnError: true,
      );
      notifyListenersSafely(immediate: true, status: true);
    } catch (err) {
      if (!isCurrentRequest(requestId) || abortSignal.isCancelled) return;
      _handleError(err, requestId);
    }
  }

  /// Finalize a completed (or approval-paused) turn: capture the turn's
  /// metadata, then either surface pending approval requests or commit the
  /// assistant message.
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
    final assistantParts = step.content
        .where(
          (part) =>
              part is! LanguageModelV4ToolApprovalRequestPart &&
              (part is! LanguageModelV4ToolResultPart ||
                  !locallyExecutedResultIds.contains(part.toolCallId)),
        )
        .toList(growable: false);
    if (assistantParts.isNotEmpty) {
      yield ModelMessage.parts(
        role: ModelMessageRole.assistant,
        parts: assistantParts,
      );
    }
    if (step.toolResults.isNotEmpty) {
      yield ModelMessage.parts(
        role: ModelMessageRole.tool,
        parts: step.toolResults,
      );
    }
  }

  Future<void> _finalizeTurn(
    StreamTextResult streamResult,
    int requestId, {
    required ToolLoopAgent agent,
    required bool mergeMetadata,
    ToolApprovalReplay? approvalReplay,
  }) async {
    if (!isCurrentRequest(requestId) || _status != ChatStatus.streaming) {
      return;
    }
    _activeSubscription = null;
    final errorSubscription = _errorSubscription;
    _errorSubscription = null;
    unawaited(errorSubscription?.cancel());

    // An error event may already have moved us out of streaming.
    if (!isCurrentRequest(requestId) || _status != ChatStatus.streaming) {
      return;
    }

    var approvals = const <LanguageModelV4ToolApprovalRequestPart>[];
    var steps = const <GenerateTextStep>[];
    LanguageModelV4Usage? usage;
    List<LanguageModelV4SourcePart> sources = const [];
    List<LanguageModelV4ToolCallPart> toolCalls = const [];
    List<LanguageModelV4ToolResultPart> toolResults = const [];
    List<LanguageModelV4Message> responseMessages = const [];
    String reasoningText = '';
    LanguageModelV4FinishReason? finishReason;
    try {
      steps = await streamResult.steps;
      approvals = [for (final step in steps) ...step.toolApprovalRequests];
      usage = await streamResult.totalUsage ?? await streamResult.usage;
      sources = await streamResult.sources;
      toolCalls = await streamResult.toolCalls;
      toolResults = await streamResult.toolResults;
      if (mergeMetadata) {
        // `toolResults` covers only the new steps. The results of the calls
        // that the user approved or denied are only in the messages, which
        // hold what this run added and never the history.
        responseMessages = (await streamResult.response).messages;
        toolResults = [
          for (final message in responseMessages.takeWhile(
            (message) => message.role == LanguageModelV4Role.tool,
          ))
            ...message.content.whereType<LanguageModelV4ToolResultPart>(),
          ...toolResults,
        ];
      }
      reasoningText = await streamResult.reasoningText;
    } catch (_) {
      // Metadata is best-effort; a late stream error must not break finalize.
    }
    try {
      finishReason = await streamResult.finishReason;
    } catch (_) {}

    // A late error may have arrived while awaiting the result futures.
    if (!isCurrentRequest(requestId) || _status != ChatStatus.streaming) {
      return;
    }

    activeRequestId = null;
    _activeAbortSignal = null;
    final model = _activeModel;
    _activeModel = null;
    final streamingId = _streamingMessageId;
    _streamingMessageId = null;
    _lastUsage = usage ?? _lastUsage;
    _lastSources = mergeMetadata
        ? _mergeById(_lastSources, sources, (s) => '${s.id}|${s.url}')
        : sources;
    _lastToolCalls = mergeMetadata
        ? [..._lastToolCalls, ...toolCalls]
        : toolCalls;
    _lastToolResults = mergeMetadata
        ? resultsInCallOrder(_lastToolCalls, [
            ..._lastToolResults,
            ...toolResults,
          ])
        : toolResults;
    if (reasoningText.isNotEmpty || !mergeMetadata) {
      _reasoningText = reasoningText;
    }

    List<ModelMessage> turnMessages() => [
      ...?approvalReplay?.messages,
      for (final message in responseMessages.takeWhile(
        (message) => message.role == LanguageModelV4Role.tool,
      ))
        ModelMessage.fromProvider(message),
      for (final step in steps) ..._replayMessagesForStep(step),
    ];

    if (approvals.isNotEmpty) {
      _approvalAgent = agent;
      _turnMessages = turnMessages();
      _callOutcomes.clear();
      final replay = ToolApprovalReplay(
        messages: _turnMessages,
        requests: approvals,
      );
      _pendingApprovalReplay = ToolApprovalReplay(
        messages: settledReplayMessages(replay),
        requests: approvals,
      );
      _pendingApprovalRequests = approvals;
      _textBeforeApproval += _streamBuffer.toString();
      _streamBuffer.clear();
      _streamingReasoning = '';
      _status = ChatStatus.awaitingApproval;
      notifyListenersSafely(immediate: true, status: true, content: true);
      return;
    }

    final before = _putBackTextBeforeApproval();
    final assistantMessage = ModelMessage(
      role: ModelMessageRole.assistant,
      content: _streamBuffer.toString(),
    );
    final openEntry = _hasOpenCall(steps) ? _turnEntry : null;
    final committed = ChatMessage(
      id: streamingId ?? _generateId(),
      message: assistantMessage,
      provider: model?.provider,
      modelId: model?.modelId,
      finishReason: finishReason,
      // [openEntry] has them already. These getters return copies.
      toolCalls: openEntry == null ? lastToolCalls : const [],
      toolResults: openEntry == null
          ? List.unmodifiable(_lastToolResults.map(_shownResult))
          : const [],
    );
    _entries.add(committed);
    // The run stopped at a tool without `execute`. The next request needs the
    // call, because the app can append its result.
    if (openEntry case final entry?) {
      _unfinishedTurns[entry] = [
        ...?_unfinishedTurns[entry],
        ...turnMessages(),
      ];
      _newText[committed] = _rest(
        assistantMessage.text,
        before + steps.map((step) => step.text).join(),
      );
    }
    _turnMessages = const [];
    _callOutcomes.clear();
    _turnEntry = null;
    _streamBuffer.clear();
    _streamingReasoning = '';
    _status = ChatStatus.ready;
    notifyListenersSafely(immediate: true, status: true, content: true);
    try {
      final result = onFinish?.call(assistantMessage);
      if (result is Future<void>) unawaited(result.catchError((_) {}));
    } catch (_) {}
  }

  static bool _hasOpenCall(List<GenerateTextStep> steps) {
    if (steps.isEmpty) return false;
    final results = {
      for (final result in steps.last.toolResults) result.toolCallId,
    };
    return steps.last.toolCalls.any(
      (call) => !call.providerExecuted && !results.contains(call.toolCallId),
    );
  }

  /// Merges [previous] and [current] by the key returned from [keyOf],
  /// preferring the [current] entry for any id present in both.
  List<T> _mergeById<T>(
    List<T> previous,
    List<T> current,
    Object Function(T) keyOf,
  ) {
    if (previous.isEmpty) return current;
    if (current.isEmpty) return previous;

    final merged = <Object, T>{};
    for (final item in previous) {
      merged[keyOf(item)] = item;
    }
    for (final item in current) {
      merged[keyOf(item)] = item;
    }
    return merged.values.toList(growable: false);
  }

  void _handleError(Object err, int requestId) {
    if (!isCurrentRequest(requestId) || _status == ChatStatus.error) return;
    _keepToolMessages();
    activeRequestId = null;
    _activeAbortSignal = null;
    _activeModel = null;
    unawaited(_activeSubscription?.cancel());
    _activeSubscription = null;
    unawaited(_errorSubscription?.cancel());
    _errorSubscription = null;
    _streamingMessageId = null;
    _error = err;
    _errorPartialContent = _streamBuffer.toString();
    _textBeforeApproval = '';
    _streamBuffer.clear();
    _streamingReasoning = '';
    _status = ChatStatus.error;
    notifyListenersSafely(immediate: true, status: true, content: true);
    try {
      final result = onError?.call(err);
      if (result is Future<void>) unawaited(result.catchError((_) {}));
    } catch (_) {}
  }

  /// Ends the running answer. Its text stays in [messages], with the status
  /// [ConversationMessageStatus.interrupted] in [chatMessages]. When no text has
  /// arrived, no message is added.
  ///
  /// It also drops open approvals and [errorPartialContent]. An [error] stays.
  Future<void> stop() async {
    if (isDisposed) return;
    final generation = ++nextRequestId;
    _keepToolMessages();
    await _cancelActiveRequest(commitPartial: true);
    if (isDisposed || generation != nextRequestId) return;
    _discardApprovalState();
    _errorPartialContent = '';
    _status = ChatStatus.ready;
    notifyListenersSafely(immediate: true, status: true, content: true);
  }

  /// Goes back to [initialMessages], and forgets the rest of the chat. A
  /// running answer is cancelled.
  void clear() {
    if (isDisposed) return;
    final requestId = ++nextRequestId;
    _cancelActiveRequestSync();
    if (isDisposed || requestId != nextRequestId) return;
    final restored = <ChatMessage>[];
    final used = <ChatMessage>{};
    for (final message in initialMessages) {
      ChatMessage? entry;
      for (final candidate in _initialEntries) {
        if (!used.contains(candidate) &&
            identical(candidate.message, message)) {
          entry = candidate;
          break;
        }
      }
      if (entry == null) {
        entry = ChatMessage(id: _generateId(), message: message);
        _initialEntries.add(entry);
      }
      used.add(entry);
      restored.add(ChatMessage(id: entry.id, message: message));
    }
    _textBeforeApproval = '';
    _entries
      ..clear()
      ..addAll(restored);
    _turnMessages = const [];
    _callOutcomes.clear();
    _turnEntry = null;
    _unfinishedTurns.clear();
    _newText.clear();
    _denials.clear();
    _reasoningText = '';
    _lastUsage = null;
    _lastSources = const [];
    _lastToolCalls = const [];
    _lastToolResults = const [];
    _discardApprovalState();
    _errorPartialContent = '';
    _status = ChatStatus.ready;
    _error = null;
    notifyListenersSafely(immediate: true, status: true, content: true);
  }

  @override
  void dispose() {
    nextRequestId++;
    isDisposed = true;
    _turnMessages = const [];
    _callOutcomes.clear();
    _turnEntry = null;
    _unfinishedTurns.clear();
    _newText.clear();
    _cancelActiveRequestSync();
    super.dispose();
  }
}
