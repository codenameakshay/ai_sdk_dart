import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:material_ui/material_ui.dart';

import '../chat_controller.dart';
import '../theme/ai_motion.dart';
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

/// Renders a [ChatController]'s message history as a natural transcript.
///
/// The default composition is Claude-style: **user** messages are soft,
/// right-aligned bubbles ([ChatMessageBubble]); **assistant** turns render
/// flush (no bubble) via [AssistantMessageView] with a small leading marker, so
/// long answers and rich parts read as prose rather than chat chrome. Before
/// the first token a [TypingIndicator] shows, then cross-fades into the
/// streaming text.
///
/// - Listens to the controller and rebuilds as tokens arrive.
/// - Auto-scrolls to the bottom as new content appears (honors reduced motion).
/// - Newly-arrived messages ease in once; scrolling never replays the entrance.
/// - Accepts an optional [messageBuilder] to fully customize each row, which
///   restores the simpler "one row per message" behavior.
///
/// This widget contains no business logic — it only reads the controller's
/// public state.
class ChatMessageList extends StatefulWidget {
  const ChatMessageList({
    super.key,
    required this.controller,
    this.messageBuilder,
    this.chatMessageBuilder,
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

  /// Padding around the list.
  final EdgeInsetsGeometry padding;

  /// Optional external scroll controller. When null, an internal one is created
  /// and used for auto-scrolling.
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

  /// Message instances already shown, tracked by identity so a row eases in
  /// exactly once (on arrival) and never again when scrolled back into view.
  final Set<ModelMessage> _seen = Set<ModelMessage>.identity();

  @override
  void initState() {
    super.initState();
    _attachScrollController(widget.scrollController);
    widget.controller.addListener(_onChange);
  }

  @override
  void didUpdateWidget(covariant ChatMessageList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onChange);
      widget.controller.addListener(_onChange);
      _seen.clear();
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

  void _attachScrollController(ScrollController? externalController) {
    _ownsScrollController = externalController == null;
    _scrollController = externalController ?? ScrollController();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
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
    _pinnedToBottom = ScrollBottomPolicy.isNearBottom(notification.metrics);
    return false;
  }

  void _scheduleScrollToBottom() {
    if (_scrollScheduled) return;
    _scrollScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollScheduled = false;
      if (!mounted || !_pinnedToBottom || !_scrollController.hasClients) {
        return;
      }
      if (!_scrollController.position.hasContentDimensions) return;
      final target = _scrollController.position.maxScrollExtent;
      if ((target - _scrollController.position.pixels).abs() <= 0.5) return;
      if (AiMotion.reduced(context)) {
        _scrollController.jumpTo(target);
      } else {
        _scrollController.animateTo(
          target,
          duration: AiMotion.scroll,
          curve: AiMotion.standard,
        );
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
        final streaming = widget.controller.streamingContent;
        final status = widget.controller.status;
        final hasCustomBuilder =
            widget.messageBuilder != null || entries != null;
        final lastMessage = messages.isEmpty ? null : messages.last;
        final hasRenderedAssistant =
            lastMessage?.role == ModelMessageRole.assistant &&
            _hasContent(_shown(context, messages, messages.length - 1));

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

        return NotificationListener<ScrollNotification>(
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
                  ? _buildRow(context, messages, index)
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
              return isNew ? AiEntrance(child: row) : row;
            },
          ),
        );
      },
    );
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
  ) {
    final builder = widget.messageBuilder;
    final strings = AiSdkUiStringsScope.of(context);
    if (builder != null) return builder(context, messages[index], false);
    final message = _shown(context, messages, index);

    if (message.role == ModelMessageRole.user) {
      return ChatMessageBubble(message: message);
    }
    // Such as an answer that failed before its first word.
    if (!_hasContent(message)) return const SizedBox.shrink();
    final plainText = message.parts == null ? message.content?.trim() : null;
    final assistantTurn = _assistantTurn(
      context,
      AssistantMessageView(
        message: message,
        toolResults: _toolResultsFor(messages, index),
      ),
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

  /// `messages[index]` without what another part of the screen shows.
  ModelMessage _shown(
    BuildContext context,
    List<ModelMessage> messages,
    int index,
  ) {
    final message = messages[index];
    // A provider can use a call's id again, so only the last message is meant.
    if (index != messages.length - 1 || !ScaffoldTranscript.isAround(context)) {
      return message;
    }
    final waiting = {
      for (final request in widget.controller.pendingApprovalRequests)
        request.toolCall.toolCallId,
    };
    bool waits(LanguageModelV4ContentPart part) =>
        part is LanguageModelV4ToolCallPart &&
        waiting.contains(part.toolCallId);
    final parts = message.parts;
    if (parts == null || !parts.any(waits)) return message;
    return ModelMessage.parts(
      role: message.role,
      parts: [
        for (final part in parts)
          if (!waits(part)) part,
      ],
    );
  }

  /// Whether [AssistantMessageView] draws anything for [message].
  static bool _hasContent(ModelMessage message) =>
      message.parts?.any(
        (part) => switch (part) {
          LanguageModelV4TextPart(:final text) => text.isNotEmpty,
          LanguageModelV4RedactedReasoningPart() ||
          LanguageModelV4ToolResultPart() ||
          LanguageModelV4ToolApprovalResponse() ||
          LanguageModelV4OpaquePart() => false,
          _ => true,
        },
      ) ??
      (message.content ?? '').isNotEmpty;

  /// Tool results for `messages[index]`: inline results on the message itself
  /// plus immediately following [ModelMessageRole.tool] messages.
  List<LanguageModelV4ToolResultPart> _toolResultsFor(
    List<ModelMessage> messages,
    int index,
  ) {
    final parts = messages[index].parts;
    if (parts == null || !parts.any((p) => p is LanguageModelV4ToolCallPart)) {
      return const [];
    }
    final byId = <String, LanguageModelV4ToolResultPart>{};
    for (
      var i = index;
      i < messages.length &&
          (i == index || messages[i].role == ModelMessageRole.tool);
      i++
    ) {
      if (messages[i].parts case final rowParts?) {
        for (final part
            in rowParts.whereType<LanguageModelV4ToolResultPart>()) {
          byId[part.toolCallId] = part;
        }
      }
    }
    return byId.values.toList(growable: false);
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
