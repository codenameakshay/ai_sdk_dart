import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:flutter/widgets.dart';

import '../chat_controller.dart';
import 'chat_message_list.dart' show ChatToolCallBuilder;

/// Around the message list of an `AiChatScaffold`.
///
/// The list then shows the tool calls that a `ChatController` knows, except for
/// those that wait for an answer: the scaffold shows the open questions below
/// it. A list that an app uses by itself stays as it is, because the app can
/// show both on its own.
class ScaffoldTranscript extends InheritedWidget {
  const ScaffoldTranscript({super.key, required super.child});

  static bool isAround(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ScaffoldTranscript>() != null;

  @override
  bool updateShouldNotify(ScaffoldTranscript oldWidget) => false;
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
