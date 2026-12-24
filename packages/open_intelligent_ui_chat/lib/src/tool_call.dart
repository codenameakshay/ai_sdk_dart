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
///
/// A [ConversationChatController] has the calls of every message. A plain
/// [ChatController] has those of every answer that it wrote itself, but none
/// while an answer runs or waits for approval: it adds the answer when the turn
/// is complete. Of messages that the app gave it, such as those of a saved chat,
/// it has only the calls in their parts.
@immutable
final class OpenUiToolCall {
  const OpenUiToolCall(
    this.call, {
    this.result,
    this.approvalId,
    this.approvalStatus,
  });

  /// The tool's name and input, as the model sent them.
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

/// The tool calls of [message] that [controller] knows, in order.
List<OpenUiToolCall> toolCallsOf(
  ChatController controller,
  ChatMessage message,
) {
  final calls = [
    ...?message.message.parts?.whereType<LanguageModelV4ToolCallPart>(),
  ];
  if (calls.isEmpty && message.toolCalls.isNotEmpty) {
    return _answered(message.toolCalls, message.toolResults);
  }
  if (calls.isEmpty) {
    if (controller is ConversationChatController ||
        controller.isLoading ||
        controller.chatMessages.lastOrNull?.id != message.id) {
      return const [];
    }
    return _answered(controller.lastToolCalls, controller.lastToolResults);
  }
  // A result can be in a tool message after this one. Some providers use the
  // ids again, so a later call with the same id has the results after it.
  final open = {for (final call in calls) call.toolCallId};
  final results = <LanguageModelV4ToolResultPart>[];
  final from = controller.chatMessages.indexWhere((e) => e.id == message.id);
  for (final (i, entry) in controller.messages.skip(from).indexed) {
    final parts = entry.parts ?? const <LanguageModelV4ContentPart>[];
    if (i > 0) {
      for (final part in parts.whereType<LanguageModelV4ToolCallPart>()) {
        open.remove(part.toolCallId);
      }
    }
    results.addAll(
      parts.whereType<LanguageModelV4ToolResultPart>().where(
        (part) => open.contains(part.toolCallId),
      ),
    );
  }
  return _answered(calls, results, {
    if (controller is ConversationChatController)
      for (final entry
          in controller.conversationController.conversation.messages)
        for (final part in entry.parts)
          if (part is ApprovalPart) part.callId: part,
  });
}

/// [calls] with their [results]. The second call with an id has the second
/// result with it.
List<OpenUiToolCall> _answered(
  List<LanguageModelV4ToolCallPart> calls,
  List<LanguageModelV4ToolResultPart> results, [
  Map<String, ApprovalPart> approvals = const {},
]) {
  final byId = <String, List<LanguageModelV4ToolResultPart>>{};
  for (final result in results) {
    final known = byId[result.toolCallId] ??= [];
    if (known.lastOrNull?.preliminary ?? false) known.removeLast();
    known.add(result);
  }
  final seen = <String, int>{};
  return [
    for (final call in calls)
      () {
        final id = call.toolCallId;
        final nth = seen[id] = (seen[id] ?? -1) + 1;
        final approval = approvals[id];
        return OpenUiToolCall(
          call,
          result: byId[id]?.elementAtOrNull(nth),
          approvalId: approval == null
              ? null
              : approval.approvalId ?? approval.id,
          approvalStatus: approval?.status,
        );
      }(),
  ];
}
