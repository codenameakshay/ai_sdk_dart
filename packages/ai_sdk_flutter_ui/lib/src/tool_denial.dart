import 'package:ai_sdk_conversation/ai_sdk_conversation.dart'
    show ApprovalPart, ApprovalStatus;
import 'package:ai_sdk_provider/ai_sdk_provider.dart';

/// What the SDK says for a denied call when nobody gave a reason: the core, the
/// provider interface and the remote transport. Saved chats have them too.
const _defaultReasons = {
  'Tool execution denied.',
  'Tool execution denied',
  'Tool call execution denied.',
};

/// The reason that a person or the app gave for the denial in [output], an empty
/// string when there is none, and null when [output] is no denial.
String? denialReason(LanguageModelV4ToolResultOutput output) =>
    switch (output) {
      ToolResultOutputExecutionDenied(:final reason) =>
        _defaultReasons.contains(reason) ? '' : reason,
      // How the core tells the model of a denial without a reason.
      ToolResultOutputText(:final text) when text == 'Tool execution denied.' =>
        '',
      _ => null,
    };

/// [result] as a denial for [reason], or without one. Only for the screen: the
/// model and a saved chat keep the result that they have.
LanguageModelV4ToolResultPart asDenied(
  LanguageModelV4ToolResultPart result, {
  String? reason,
  String? approvalId,
}) => LanguageModelV4ToolResultPart(
  toolCallId: result.toolCallId,
  toolName: result.toolName,
  output: ToolResultOutputExecutionDenied(reason ?? '', approvalId),
  isError: true,
  isDynamic: result.isDynamic,
  providerOptions: result.providerOptions,
);

/// [result] as a denial when the user turned its call down in [approval], or
/// when it says itself that the call was denied.
///
/// A call that was approved first and denied later may have run. Its server
/// answers with an error text, and that stays an error.
LanguageModelV4ToolResultPart withDenial(
  LanguageModelV4ToolResultPart result,
  ApprovalPart? approval,
) {
  if (!result.isError) return result;
  final isRejected = approval?.status == ApprovalStatus.rejected;
  final reason = switch (result.output) {
    // The core gives the model the reason itself as the text of the error.
    ToolResultOutputText(:final text) when isRejected =>
      denialReason(result.output) ?? text,
    ToolResultOutputExecutionDenied() => denialReason(result.output)!,
    _ => null,
  };
  if (reason == null) return result;
  return asDenied(
    result,
    // A server does not send back the reason that the user gave.
    reason: switch (approval?.extra['reason']) {
      final String own when isRejected && own.isNotEmpty => own,
      _ => reason,
    },
    approvalId: approval?.approvalId,
  );
}
