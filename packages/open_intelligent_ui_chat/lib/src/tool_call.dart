import 'package:ai_sdk_conversation/ai_sdk_conversation.dart'
    show ApprovalPart, ApprovalStatus;
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:flutter/widgets.dart';

/// Builds what the chat shows for [call], a tool call of [message]. Null shows
/// nothing.
typedef OpenUiToolCallBuilder =
    Widget? Function(
      BuildContext context,
      ChatMessage message,
      OpenUiToolCall call,
    );

/// A tool call of an answer, with what is known about it so far.
@immutable
final class OpenUiToolCall {
  const OpenUiToolCall(
    this.call, {
    this.result,
    this.approvalId,
    this.approvalStatus,
  });

  final LanguageModelV4ToolCallPart call;

  /// Null while the tool runs, waits for approval or was stopped.
  final LanguageModelV4ToolResultPart? result;

  /// The id for `ChatController.addToolApprovalResponse`. Null when the call
  /// needed no approval.
  final String? approvalId;

  /// Whether the user has answered: pending, approved or rejected. Null when
  /// the call needed no approval.
  final ApprovalStatus? approvalStatus;
}

/// The tool calls of [message], in order.
///
/// A [ConversationChatController] has them for every message. A plain
/// [ChatController] keeps only those of its last answer, and none while that
/// waits for approval: it adds the answer when the turn is complete.
List<OpenUiToolCall> toolCallsOf(
  ChatController controller,
  ChatMessage message,
) {
  if (controller is! ConversationChatController) {
    if (controller.isLoading ||
        controller.chatMessages.lastOrNull?.id != message.id) {
      return const [];
    }
    final results = {
      for (final result in controller.lastToolResults)
        result.toolCallId: result,
    };
    return [
      for (final call in controller.lastToolCalls)
        OpenUiToolCall(call, result: results[call.toolCallId]),
    ];
  }
  final calls =
      message.message.parts?.whereType<LanguageModelV4ToolCallPart>() ??
      const [];
  if (calls.isEmpty) return const [];
  // The result can be in a tool message after this one.
  final later = controller.messages.skip(
    controller.chatMessages.indexWhere((entry) => entry.id == message.id),
  );
  final results = {
    for (final entry in later)
      for (final part in entry.parts ?? const <LanguageModelV4ContentPart>[])
        if (part is LanguageModelV4ToolResultPart) part.toolCallId: part,
  };
  final approvals = {
    for (final entry in controller.conversationController.conversation.messages)
      for (final part in entry.parts)
        if (part is ApprovalPart) part.callId: part,
  };
  return [
    for (final call in calls)
      OpenUiToolCall(
        call,
        result: results[call.toolCallId],
        approvalId: approvals[call.toolCallId]?.approvalId,
        approvalStatus: approvals[call.toolCallId]?.status,
      ),
  ];
}
