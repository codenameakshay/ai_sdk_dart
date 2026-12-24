import 'dart:async';
import 'dart:math' as math;

import 'package:ai_sdk_conversation/ai_sdk_conversation.dart'
    show ApprovalPart, ConversationPart;
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:material_ui/material_ui.dart';

import '../chat_controller.dart';
import '../conversation_controller.dart' show ConversationChatController;
import '../theme/ai_motion.dart';
import '../tool_denial.dart';
import 'assistant_message_view.dart';
import 'chat_message_bubble.dart';
import 'material_host.dart';
import 'scaffold_transcript.dart';
import 'scroll_bottom_policy.dart';
import 'streaming_text_view.dart';
import 'typing_indicator.dart';
import 'ui_strings.dart';

/// Builder signature for customizing how a single message row is rendered.
///
/// [isStreaming] is true only for the optimistic in-flight assistant row (the
/// one backed by [ChatController.streamingContent]).
typedef ChatMessageBuilder =
    Widget Function(
      BuildContext context,
      ModelMessage message,
      bool isStreaming,
    );

/// Builds one transcript row from its [ChatMessage], so the row can key state
/// by [ChatMessage.id].
///
/// The in-flight assistant row has the id the message gets when it is
/// committed ([ChatController.streamingMessageId]), and [isStreaming] true.
/// A committed row has [isStreaming] true while its status is
/// [ConversationMessageStatus.streaming].
typedef ChatMessageEntryBuilder =
    Widget Function(
      BuildContext context,
      ChatMessage message,
      bool isStreaming,
    );

/// Builds the card of one tool call in the transcript.
///
/// [result] is null while the tool runs, and when a stop or an error cut it
/// off. One with [LanguageModelV4ToolResultPart.preliminary] can still change,
/// and one with [LanguageModelV4ToolResultPart.isError] is an error, or a denial
/// when its output is a [ToolResultOutputExecutionDenied]. The reason of a denial
/// is empty when nobody gave one. Return null for the default [ToolCallCard].
typedef ChatToolCallBuilder =
    Widget? Function(
      BuildContext context,
      LanguageModelV4ToolCallPart call,
      LanguageModelV4ToolResultPart? result,
    );

/// Renders a [ChatController]'s message history as a natural transcript.
///
/// The default composition is Claude-style: **user** messages are soft,
/// end-aligned bubbles ([ChatMessageBubble]); **assistant** turns render
/// flush (no bubble) via [AssistantMessageView] with a small leading marker, so
/// long answers and rich parts read as prose rather than chat chrome. Before
/// the first token a [TypingIndicator] shows, then cross-fades into the
/// streaming text.
///
/// - Listens to the controller and rebuilds as tokens arrive.
/// - Opens at the newest message.
/// - Follows new content at the end. It stops when the user scrolls back, however
///   little, and goes on when the user comes back to the end. A message that the
///   user sends always comes into view.
/// - Never moves while a finger is on it.
/// - Newly-arrived messages ease in once; scrolling never replays the entrance.
/// - Accepts an optional [messageBuilder] to fully customize each row, which
///   restores the simpler "one row per message" behavior.
///
/// This widget contains no business logic — it only reads the controller's
/// public state.
class ChatMessageList extends StatefulWidget {
  /// Creates a list for a [controller]. The controller and a [scrollController]
  /// that you pass stay yours: dispose them yourself.
  const ChatMessageList({
    super.key,
    required this.controller,
    this.messageBuilder,
    this.chatMessageBuilder,
    this.toolCallBuilder,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    this.scrollController,
    this.emptyState,
  });

  /// The chat controller whose [ChatController.messages] and
  /// [ChatController.streamingContent] are rendered.
  final ChatController controller;

  /// Optional custom row builder. When null, the default transcript
  /// composition is used.
  final ChatMessageBuilder? messageBuilder;

  /// Optional custom row builder that receives each row's [ChatMessage].
  /// Takes precedence over [messageBuilder].
  final ChatMessageEntryBuilder? chatMessageBuilder;

  /// Optional builder for the cards of tool calls. The rest of the transcript
  /// keeps its default look.
  ///
  /// With it, the list also shows the calls that a plain [ChatController] keeps
  /// in [ChatMessage.toolCalls]. It is not called when [messageBuilder] or
  /// [chatMessageBuilder] is set, because those draw whole rows. A question for
  /// an approval is not a card of the transcript.
  final ChatToolCallBuilder? toolCallBuilder;

  /// Padding around the list.
  final EdgeInsetsGeometry padding;

  /// Optional external scroll controller. When null, an internal one is created
  /// and used for auto-scrolling.
  ///
  /// A list that starts with messages opens at the newest one. A controller with
  /// an `initialScrollOffset`, or an offset that a [PageStorage] kept, opens
  /// where that says.
  final ScrollController? scrollController;

  /// Widget shown when there are no messages and nothing is pending.
  final Widget? emptyState;

  @override
  State<ChatMessageList> createState() => _ChatMessageListState();
}

class _ChatMessageListState extends State<ChatMessageList> {
  late ScrollController _scrollController;
  late bool _ownsScrollController;
  bool _pinnedToBottom = true;
  bool _scrollScheduled = false;

  /// The height of the list, once it is known.
  double? _viewport;

  /// While the list is on its way to the end, where it does not count as
  /// scrolled up.
  bool _goesToEnd = false;

  /// Whether the list had to stay where it is because a finger was on it.
  bool _waits = false;

  /// The pointers that are down on the list.
  final Set<int> _pointers = {};

  /// Where the user's drag, fling or wheel moves the list.
  ScrollDirection _userDirection = ScrollDirection.idle;

  /// The animations of this list that still run. One that replaces another
  /// starts before that ends.
  int _animations = 0;

  /// How many messages, and how many of the user, the last build had. No
  /// messages for another controller, whose chat then arrives in the next build.
  int? _messageCount;
  int _sentCount = 0;

  /// Message instances already shown, tracked by identity so a row eases in
  /// exactly once (on arrival) and never again when scrolled back into view.
  final Set<ModelMessage> _seen = Set<ModelMessage>.identity();

  @override
  void initState() {
    super.initState();
    _attachScrollController(widget.scrollController, opens: true);
    widget.controller.addListener(_onChange);
  }

  @override
  void didUpdateWidget(covariant ChatMessageList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onChange);
      widget.controller.addListener(_onChange);
      _seen.clear();
      _messageCount = 0;
      _sentCount = 0;
      _pinnedToBottom = true;
      _goesToEnd = false;
    }
    if (oldWidget.scrollController != widget.scrollController) {
      _replaceScrollController(widget.scrollController);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChange);
    if (_ownsScrollController) _scrollController.dispose();
    super.dispose();
  }

  void _attachScrollController(
    ScrollController? externalController, {
    bool opens = false,
  }) {
    _ownsScrollController = externalController == null;
    _scrollController = externalController ?? ScrollController();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // Another offset is one that the app chose, or that a PageStorage kept.
      if (opens &&
          (_messageCount ?? 0) > 0 &&
          _scrollController.initialScrollOffset == 0 &&
          _scrollController.hasClients &&
          _scrollController.position.pixels == 0) {
        _pinnedToBottom = true;
        _goesToEnd = true;
        unawaited(_approachEnd(animated: false));
        return;
      }
      _syncPinnedToBottomFromController();
    });
  }

  void _replaceScrollController(ScrollController? externalController) {
    final previousController = _scrollController;
    final previouslyOwned = _ownsScrollController;
    _attachScrollController(externalController);
    if (previouslyOwned) previousController.dispose();
  }

  void _onChange() {
    if (_pinnedToBottom) _scheduleScrollToBottom();
  }

  void _syncPinnedToBottomFromController() {
    _pinnedToBottom = ScrollBottomPolicy.isNearBottomController(
      _scrollController,
    );
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    if (notification is UserScrollNotification) {
      _userDirection = notification.direction;
      if (_userDirection != ScrollDirection.idle) _goesToEnd = false;
    }
    if (_goesToEnd) return false;
    final metrics = notification.metrics;
    final distance = ScrollBottomPolicy.distanceFromBottom(metrics);
    final delta = notification is ScrollUpdateNotification
        ? notification.scrollDelta ?? 0
        : 0;
    if (distance <= 1) {
      _pinnedToBottom = true;
    } else if (delta < 0) {
      _pinnedToBottom = false;
    } else if (delta > 0 &&
        _userDirection != ScrollDirection.reverse &&
        metrics.pixels > metrics.minScrollExtent) {
      // The keyboard, a button or the app, whose target can be a little behind
      // an end that moves. A hand has to reach the end: a small slip of the
      // finger is not a wish to go there. Nor is a bounce at the start.
      _pinnedToBottom |= ScrollBottomPolicy.isNearBottom(metrics);
    }
    if (notification is ScrollEndNotification) _resume();
    return false;
  }

  /// Keeps the end in view when a keyboard, a panel or a rotation changes the
  /// height of the list. Not when a card at the end grows: the user, who opened
  /// it, reads on from there.
  bool _handleScrollMetricsNotification(
    ScrollMetricsNotification notification,
  ) {
    if (notification.depth != 0) return false;
    final before = _viewport;
    final now = _viewport = notification.metrics.viewportDimension;
    if (before != null && now != before) _resume();
    return false;
  }

  void _pointerDown(PointerEvent event) {
    _pointers.add(event.pointer);
    _userMoves(event);
  }

  /// Before the user moves the list. When a card that they opened has moved the
  /// end far away, they want to read it, and not to go to that end.
  void _userMoves(PointerEvent _) {
    if (_goesToEnd || _scrollScheduled || _animations > 0) return;
    _pinnedToBottom &= ScrollBottomPolicy.isNearBottomController(
      _scrollController,
    );
  }

  void _pointerUp(PointerEvent event) {
    _pointers.remove(event.pointer);
    // Not after each tap: one on a card can open it, and nothing has arrived.
    if (!_waits || _pointers.isNotEmpty) return;
    _waits = false;
    _resume();
  }

  /// Whether the user, or the app with its own controller, moves the list now.
  bool get _isTaken =>
      _pointers.isNotEmpty ||
      _animations == 0 && _scrollController.position.isScrollingNotifier.value;

  /// Catches up with what arrived while the list was not free to move.
  void _resume() {
    if (!_pinnedToBottom) return;
    if (_pointers.isNotEmpty) {
      _waits = true;
      return;
    }
    _scheduleScrollToBottom();
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _animateTo(double target) {
    _animations++;
    return _scrollController
        .animateTo(target, duration: AiMotion.scroll, curve: AiMotion.standard)
        .whenComplete(() => _animations--);
  }

  /// Goes to the end after this frame, from wherever the reader is.
  void _goToEnd({required bool animated}) {
    _pinnedToBottom = true;
    if (_goesToEnd) return;
    _goesToEnd = true;
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => unawaited(_approachEnd(animated: animated)),
    );
  }

  /// The list estimates its length until it has built its last rows, so one step
  /// can end too early or too late.
  Future<void> _approachEnd({required bool animated}) async {
    double? reached;
    for (var step = 0; step < 10; step++) {
      if (!mounted || !_goesToEnd || !_scrollController.hasClients) break;
      if (_pointers.isNotEmpty) {
        // Goes on when the finger leaves, if it has not moved the list.
        _goesToEnd = false;
        _waits = true;
        return;
      }
      final position = _scrollController.position;
      if (!position.hasContentDimensions) break;
      final target = position.maxScrollExtent;
      if ((target - position.pixels).abs() <= 0.5) break;
      // The app has gone somewhere else with its own controller.
      if (reached != null && position.pixels < math.min(reached, target) - 1) {
        break;
      }
      reached = target;
      if (step == 0 && animated && !AiMotion.reduced(context)) {
        await _animateTo(target);
      } else {
        _scrollController.jumpTo(target);
        await WidgetsBinding.instance.endOfFrame;
      }
    }
    if (!_goesToEnd) return;
    _goesToEnd = false;
    if (!mounted) return;
    _syncPinnedToBottomFromController();
    // What has arrived on the way.
    _onChange();
  }

  /// Follows the user to a message that they have just sent, and opens a chat
  /// that arrives in an empty list at its end.
  void _followNewMessages(List<ModelMessage> messages) {
    final sent = messages
        .where((message) => message.role == ModelMessageRole.user)
        .length;
    if (_messageCount case final before?) {
      if (before == 0 && messages.isNotEmpty) {
        _goToEnd(animated: false);
      } else if (sent > _sentCount && !_pinnedToBottom) {
        _goToEnd(animated: true);
      }
    }
    _messageCount = messages.length;
    _sentCount = sent;
  }

  void _scheduleScrollToBottom() {
    if (_scrollScheduled || _goesToEnd) return;
    _scrollScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollScheduled = false;
      if (!mounted ||
          !_pinnedToBottom ||
          _goesToEnd ||
          !_scrollController.hasClients) {
        return;
      }
      if (_isTaken) {
        _waits = _pointers.isNotEmpty;
        return;
      }
      if (!_scrollController.position.hasContentDimensions) return;
      final target = _scrollController.position.maxScrollExtent;
      if ((target - _scrollController.position.pixels).abs() <= 0.5) return;
      if (AiMotion.reduced(context)) {
        _scrollController.jumpTo(target);
      } else {
        unawaited(_animateTo(target));
      }
    });
  }

  @override
  Widget build(BuildContext context) => MaterialHost(builder: _build);

  Widget _build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final entries = widget.chatMessageBuilder == null
            ? null
            : widget.controller.chatMessages;
        final messages = entries == null
            ? widget.controller.messages
            : [for (final entry in entries) entry.message];
        _followNewMessages(messages);
        final streaming = widget.controller.streamingContent;
        final status = widget.controller.status;
        final hasCustomBuilder =
            widget.messageBuilder != null || entries != null;
        final inScaffold = ScaffoldTranscript.isAround(
          context,
          widget.controller,
        );
        final shown = hasCustomBuilder
            ? null
            : _Transcript(
                messages,
                entries: inScaffold || widget.toolCallBuilder != null
                    ? widget.controller.chatMessages
                    : const [],
                waitingCalls: {
                  if (inScaffold)
                    for (final request in openQuestions(widget.controller))
                      request.toolCall.toolCallId,
                },
                approvals: _approvalsAt,
              );
        final hasRenderedAssistant =
            messages.lastOrNull?.role == ModelMessageRole.assistant &&
            (shown?.hasContent(messages.length - 1) ?? true);

        // A custom builder keeps the simple contract (a pending row only when
        // there is streaming text). The default composition also surfaces a
        // typing indicator before the first token.
        final pendingActive = hasCustomBuilder
            ? streaming.isNotEmpty
            : streaming.isNotEmpty ||
                  status == ChatStatus.submitted ||
                  (status == ChatStatus.streaming && !hasRenderedAssistant);

        final itemCount = messages.length + (pendingActive ? 1 : 0);

        if (itemCount == 0 && widget.emptyState != null) {
          return widget.emptyState!;
        }

        // Mark everything seen after this frame, so the rows that are new
        // *this* build animate, and subsequent rebuilds/scrolls don't.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _seen
            ..clear()
            ..addAll(messages);
        });

        return Listener(
          onPointerDown: _pointerDown,
          onPointerUp: _pointerUp,
          onPointerCancel: _pointerUp,
          onPointerSignal: _userMoves,
          onPointerPanZoomStart: _userMoves,
          child: NotificationListener<ScrollMetricsNotification>(
            onNotification: _handleScrollMetricsNotification,
            child: NotificationListener<ScrollNotification>(
              onNotification: _handleScrollNotification,
              child: ListView.builder(
                controller: _scrollController,
                padding: widget.padding,
                itemCount: itemCount,
                itemBuilder: (context, index) {
                  if (pendingActive && index == messages.length) {
                    return _buildPendingRow(context, streaming);
                  }
                  final message = messages[index];
                  final isNew = !_seen.contains(message);
                  final row = entries == null
                      ? _buildRow(context, messages, index, shown)
                      : widget.chatMessageBuilder!(
                          context,
                          entries[index],
                          entries[index].status ==
                              ConversationMessageStatus.streaming,
                        );
                  if (entries != null) {
                    return KeyedSubtree(
                      key: ValueKey(entries[index].id),
                      child: AiEntrance(
                        duration: isNew ? AiMotion.entrance : Duration.zero,
                        child: row,
                      ),
                    );
                  }
                  // Always in the same widget, or a card would lose its state.
                  return AiEntrance(
                    duration: isNew ? AiMotion.entrance : Duration.zero,
                    child: row,
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }

  Map<String, ApprovalPart> _approvalsAt(int index) {
    final controller = widget.controller;
    if (controller is! ConversationChatController) return const {};
    final messages = controller.conversationController.conversation.messages;
    return {
      for (final part
          in messages.elementAtOrNull(index)?.parts ??
              const <ConversationPart>[])
        if (part is ApprovalPart) part.callId: part,
    };
  }

  Widget _buildPendingRow(BuildContext context, String streaming) {
    final entryBuilder = widget.chatMessageBuilder;
    if (entryBuilder != null) {
      final entry = ChatMessage(
        id: widget.controller.streamingMessageId ?? '',
        message: ModelMessage(
          role: ModelMessageRole.assistant,
          content: streaming,
        ),
        status: ConversationMessageStatus.streaming,
      );
      return KeyedSubtree(
        key: ValueKey(entry.id),
        child: AiEntrance(child: entryBuilder(context, entry, true)),
      );
    }
    final builder = widget.messageBuilder;
    if (builder != null) {
      final streamingMessage = ModelMessage(
        role: ModelMessageRole.assistant,
        content: streaming,
      );
      return builder(context, streamingMessage, true);
    }

    final style = Theme.of(context).textTheme.bodyMedium?.copyWith(height: 1.5);
    final Widget content = streaming.isEmpty
        ? const TypingIndicator(key: ValueKey('pending-typing'))
        : StreamingTextView(
            key: const ValueKey('pending-text'),
            text: streaming,
            isStreaming: true,
            style: style,
          );

    return AiEntrance(
      key: const ValueKey('pending-row'),
      child: _assistantTurn(
        context,
        AnimatedSwitcher(
          duration: AiMotion.duration(context, AiMotion.quick),
          child: content,
        ),
      ),
    );
  }

  Widget _buildRow(
    BuildContext context,
    List<ModelMessage> messages,
    int index,
    _Transcript? shown,
  ) {
    final builder = widget.messageBuilder;
    if (builder != null || shown == null) {
      return builder!(context, messages[index], false);
    }
    return ToolCallBuilderScope(
      builder: widget.toolCallBuilder,
      child: _buildDefaultRow(context, shown, index),
    );
  }

  Widget _buildDefaultRow(BuildContext context, _Transcript shown, int index) {
    final row = _buildMessage(context, shown, index);
    final calls = shown.unfinishedCalls(index);
    if (calls.isEmpty) return row;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        row,
        _assistantTurn(
          context,
          AssistantMessageView(
            message: ModelMessage.parts(
              role: ModelMessageRole.assistant,
              parts: calls,
            ),
            toolResults: shown.results(index),
          ),
        ),
      ],
    );
  }

  Widget _buildMessage(BuildContext context, _Transcript shown, int index) {
    final strings = AiSdkUiStringsScope.of(context);
    final message = shown.message(index);
    if (message.role == ModelMessageRole.user) {
      return ChatMessageBubble(message: message);
    }
    // Such as an answer that failed before its first word.
    if (!shown.hasContent(index)) return const SizedBox.shrink();
    final plainText = message.parts == null ? message.content?.trim() : null;
    final assistantTurn = _assistantTurn(
      context,
      AssistantMessageView(message: message, toolResults: shown.results(index)),
    );
    if (plainText != null && plainText.isNotEmpty) {
      return Semantics(
        key: const ValueKey('assistant-message-semantics'),
        container: true,
        label: strings.assistantMessage,
        value: plainText,
        readOnly: true,
        child: ExcludeSemantics(child: assistantTurn),
      );
    }
    return assistantTurn;
  }

  /// Flush assistant layout: a small leading marker + the content column.
  Widget _assistantTurn(BuildContext context, Widget child) {
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: AiSdkUiStringsScope.of(context).assistantMessage,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _AssistantMarker(),
            const SizedBox(width: 10),
            Expanded(child: child),
          ],
        ),
      ),
    );
  }
}

/// What the default composition shows of [messages].
class _Transcript {
  _Transcript(
    this.messages, {
    required this.entries,
    required this.waitingCalls,
    required this.approvals,
  });

  final List<ModelMessage> messages;

  /// [ChatController.chatMessages], when the list shows the calls that are only
  /// in there.
  final List<ChatMessage> entries;

  /// The ids of the calls that a question below the list shows.
  final Set<String> waitingCalls;

  /// The approvals in the message at an index, by call id.
  final Map<String, ApprovalPart> Function(int index) approvals;

  ChatMessage? _entry(int index) =>
      index < entries.length &&
          identical(entries[index].message, messages[index])
      ? entries[index]
      : null;

  /// `messages[index]` with the tool calls of its turn, but without those that
  /// wait for an answer.
  ModelMessage message(int index) {
    final message = messages[index];
    if (message.role != ModelMessageRole.assistant) return message;
    final parts = message.parts;
    final hasCalls =
        parts?.any((part) => part is LanguageModelV4ToolCallPart) ?? false;
    if (!hasCalls) {
      final calls = _entry(index)?.toolCalls ?? const [];
      if (calls.isEmpty) return message;
      return ModelMessage.parts(
        role: message.role,
        parts: [
          ...calls,
          ...?parts,
          if (parts == null) LanguageModelV4TextPart(text: message.text),
        ],
      );
    }
    // A provider can use a call's id again, so only the last message is meant.
    if (index != messages.length - 1 || waitingCalls.isEmpty) return message;
    return ModelMessage.parts(
      role: message.role,
      parts: [
        for (final part in parts!)
          if (part is! LanguageModelV4ToolCallPart ||
              !waitingCalls.contains(part.toolCallId))
            part,
      ],
    );
  }

  /// The calls of a turn without an answer after the message at [index]: one of
  /// the user, or a tool message with a result from the app.
  List<LanguageModelV4ToolCallPart> unfinishedCalls(int index) =>
      messages[index].role == ModelMessageRole.assistant
      ? const []
      : _entry(index)?.toolCalls ?? const [];

  /// Whether [AssistantMessageView] draws anything for the message at [index].
  bool hasContent(int index) {
    final shown = message(index);
    return shown.parts?.any(
          (part) => switch (part) {
            LanguageModelV4TextPart(:final text) => text.isNotEmpty,
            LanguageModelV4RedactedReasoningPart() ||
            LanguageModelV4ToolResultPart() ||
            LanguageModelV4ToolApprovalResponse() ||
            LanguageModelV4OpaquePart() => false,
            _ => true,
          },
        ) ??
        (shown.content ?? '').isNotEmpty;
  }

  /// The results for the calls of the message at [index]: its own, those in the
  /// tool messages right after it, and for a call that the app runs itself those
  /// in any tool message before the next user message.
  List<LanguageModelV4ToolResultPart> results(int index) {
    final isAnswer = messages[index].role == ModelMessageRole.assistant;
    final calls = isAnswer
        ? (message(index).parts ?? const <LanguageModelV4ContentPart>[])
              .whereType<LanguageModelV4ToolCallPart>()
        : unfinishedCalls(index);
    // Some providers use a call's id again, in one turn too.
    final open = <String, int>{};
    for (final call in calls) {
      open.update(call.toolCallId, (count) => count + 1, ifAbsent: () => 1);
    }
    final byId = <String, List<LanguageModelV4ToolResultPart>>{};
    void add(LanguageModelV4ToolResultPart result) {
      final count = open[result.toolCallId];
      if (count == null) return;
      final known = byId[result.toolCallId] ??= [];
      if (known.length == count || (known.lastOrNull?.preliminary ?? false)) {
        known.removeLast();
      }
      known.add(result);
    }

    _entry(index)?.toolResults.forEach(add);
    for (var i = isAnswer ? index : index + 1; i < messages.length; i++) {
      final role = messages[i].role;
      final isTool = role == ModelMessageRole.tool;
      if (i != index && !isTool && isAnswer || role == ModelMessageRole.user) {
        break;
      }
      final parts = messages[i].parts ?? const <LanguageModelV4ContentPart>[];
      if (isTool || isAnswer) {
        parts.whereType<LanguageModelV4ToolResultPart>().forEach(add);
      }
      if (i == index) continue;
      // The results after a later call with the same id are for that one.
      for (final call in [
        ...parts.whereType<LanguageModelV4ToolCallPart>(),
        ...?_entry(i)?.toolCalls,
      ]) {
        open.remove(call.toolCallId);
      }
    }
    final approvals = this.approvals(index);
    return [
      for (final results in byId.values)
        for (final result in results)
          withDenial(result, approvals[result.toolCallId]),
    ];
  }
}

/// A minimal, deferential marker that anchors a bubbleless assistant turn.
class _AssistantMarker extends StatelessWidget {
  const _AssistantMarker();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: 26,
      height: 26,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: Icon(Icons.auto_awesome, size: 15, color: scheme.primary),
    );
  }
}
