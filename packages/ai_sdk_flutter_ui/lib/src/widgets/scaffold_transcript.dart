import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:flutter/widgets.dart';

import '../chat_controller.dart';
import 'chat_message_list.dart' show ChatToolCallBuilder;

/// Around the message list of an `AiChatScaffold`.
///
/// The list then shows the tool calls that a `ChatController` knows, except for
/// those that wait for an answer: the scaffold shows the open questions below
/// it. A list that an app uses by itself stays as it is, because the app can
/// show both on its own. That includes a list with another controller inside a
/// row of this one.
class ScaffoldTranscript extends InheritedWidget {
  const ScaffoldTranscript({
    super.key,
    required this.controller,
    required super.child,
  });

  final ChatController controller;

  static bool isAround(BuildContext context, ChatController controller) =>
      identical(
        context
            .dependOnInheritedWidgetOfExactType<ScaffoldTranscript>()
            ?.controller,
        controller,
      );

  @override
  bool updateShouldNotify(ScaffoldTranscript oldWidget) =>
      controller != oldWidget.controller;
}

/// The ids of the calls that the list of an `AiChatScaffold` has from
/// [ChatMessage.toolCalls]. A controller of the app can have [ChatMessage]s
/// that do not fit its messages, and the list leaves out the calls of those.
Set<String> transcriptCallIds(ChatController controller) {
  final messages = controller.messages;
  return {
    for (final (i, entry)
        in controller.chatMessages.take(messages.length).indexed)
      if (identical(entry.message, messages[i]))
        for (final call in entry.toolCalls) call.toolCallId,
  };
}

/// The questions that an `AiChatScaffold` shows below its list.
///
/// Next to an error, a question is open only when its answer did not reach the
/// server. After a stop, or when the answer failed, it is not asked again.
List<LanguageModelV4ToolApprovalRequestPart> openQuestions(
  ChatController controller,
) => switch (controller.status) {
  ChatStatus.awaitingApproval => controller.pendingApprovalRequests,
  ChatStatus.error
      when controller.chatMessages.lastOrNull?.status ==
          ConversationMessageStatus.pendingApproval =>
    controller.pendingApprovalRequests,
  _ => const [],
};

/// Gives [builder] to the tool cards of an `AssistantMessageView` below.
class ToolCallBuilderScope extends InheritedWidget {
  const ToolCallBuilderScope({
    super.key,
    required this.builder,
    required super.child,
  });

  final ChatToolCallBuilder? builder;

  static ChatToolCallBuilder? of(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<ToolCallBuilderScope>()
      ?.builder;

  @override
  bool updateShouldNotify(ToolCallBuilderScope oldWidget) =>
      builder != oldWidget.builder;
}
