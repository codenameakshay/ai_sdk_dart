import 'package:ai_sdk_dart/ai_sdk_dart.dart';

// `ai_sdk_server` tells the model the same.

/// For a call that a stop or an error cut off.
const interruptedCallText =
    'This tool call was interrupted. It is not known whether it ran.';

/// For a call that the user never approved or refused.
const unansweredCallText = 'The user did not answer the approval request.';

/// For a call that the user refused.
String deniedCallText(String? reason) => reason == null || reason.isEmpty
    ? 'The user denied this tool call.'
    : 'The user denied this tool call. Reason: $reason';

/// Whether [result] only fills in for one that never came.
bool isCutOff(LanguageModelV4ToolResultPart result) => switch (result.output) {
  ToolResultOutputText(:final text) =>
    result.isError &&
        (text == interruptedCallText || text == unansweredCallText),
  _ => false,
};

/// The result that says [text] about a [call] that has no result of its own.
LanguageModelV4ToolResultPart failedCallResult(
  LanguageModelV4ToolCallPart call,
  String text,
) => LanguageModelV4ToolResultPart(
  toolCallId: call.toolCallId,
  toolName: call.toolName,
  isError: true,
  output: ToolResultOutputText(text),
);

/// The calls in [message] that the app runs, not the provider.
Iterable<LanguageModelV4ToolCallPart> localCalls(ModelMessage message) =>
    message.role == ModelMessageRole.assistant
    ? (message.parts ?? const [])
          .whereType<LanguageModelV4ToolCallPart>()
          .where((call) => !call.providerExecuted)
    : const [];

/// Sorts [results] like [calls]. An approved call runs after the other calls of
/// its step, so its result arrives late. Some providers use a call's id again,
/// and then the second call has the second result. Two calls of one step can
/// share an id too, so a result with the name of the call comes first.
List<LanguageModelV4ToolResultPart> resultsInCallOrder(
  List<LanguageModelV4ToolCallPart> calls,
  List<LanguageModelV4ToolResultPart> results,
) {
  final left = [...results];
  LanguageModelV4ToolResultPart? take(LanguageModelV4ToolCallPart call) {
    final own = left.where((r) => r.toolCallId == call.toolCallId);
    final result =
        own.where((r) => r.toolName == call.toolName).firstOrNull ??
        own.firstOrNull;
    left.remove(result);
    return result;
  }

  return [for (final call in calls) ?take(call), ...left];
}

/// Gives each call in [messages] exactly one result, because providers refuse a
/// history with an open call or with two results for one call.
///
/// A result that comes only after later messages moves to its call. For a call
/// that has none, [answer] makes one, or leaves the call open with null.
///
/// A step that is already complete stays as it is. In any other step, the
/// results come in the order of the calls.
List<ModelMessage> answerOpenCalls(
  List<ModelMessage> messages,
  LanguageModelV4ToolResultPart? Function(LanguageModelV4ToolCallPart call)
  answer,
) {
  final answered = <ModelMessage>[];
  messages = [...messages];
  for (var i = 0; i < messages.length;) {
    final message = messages[i++];
    if (message.role == ModelMessageRole.tool &&
        (message.parts?.isEmpty ?? false)) {
      continue;
    }
    answered.add(message);
    final calls = [...localCalls(message)];
    if (calls.isEmpty) continue;
    final replies = <ModelMessage>[];
    while (i < messages.length && messages[i].role == ModelMessageRole.tool) {
      replies.add(messages[i++]);
    }
    final parts = [for (final reply in replies) ...?reply.parts];
    final results = parts.whereType<LanguageModelV4ToolResultPart>().toList();
    final byId = <String, LanguageModelV4ToolResultPart>{};
    for (final result in results) {
      if (result.preliminary) continue;
      byId.putIfAbsent(result.toolCallId, () => result);
    }
    if (results.length == byId.length &&
        calls.every((call) => byId.containsKey(call.toolCallId))) {
      answered.addAll(replies);
      continue;
    }
    final settled = <LanguageModelV4ContentPart>[
      for (final call in calls)
        ?(byId.remove(call.toolCallId) ??
            _takeLateResult(messages, i, call.toolCallId) ??
            answer(call)),
      ...byId.values,
      ...parts.where((part) => part is! LanguageModelV4ToolResultPart),
    ];
    if (settled.isEmpty) continue;
    answered.add(
      ModelMessage.parts(role: ModelMessageRole.tool, parts: settled),
    );
  }
  return answered;
}

/// Removes the result of [callId] from the messages after [start] and returns
/// it. Stops at a later call that has the same id.
LanguageModelV4ToolResultPart? _takeLateResult(
  List<ModelMessage> messages,
  int start,
  String callId,
) {
  for (var i = start; i < messages.length; i++) {
    final message = messages[i];
    if (localCalls(message).any((call) => call.toolCallId == callId)) break;
    if (message.role != ModelMessageRole.tool) continue;
    final parts = message.parts ?? const <LanguageModelV4ContentPart>[];
    final result = parts
        .whereType<LanguageModelV4ToolResultPart>()
        .where((part) => part.toolCallId == callId && !part.preliminary)
        .firstOrNull;
    if (result == null) continue;
    messages[i] = ModelMessage.parts(
      role: ModelMessageRole.tool,
      parts: [...parts.where((part) => !identical(part, result))],
    );
    return result;
  }
  return null;
}

/// The messages of [replay], with a result for each open call that does not wait
/// for approval.
List<ModelMessage> settledReplayMessages(ToolApprovalReplay replay) {
  final waiting = {
    for (final request in replay.requests) request.toolCall.toolCallId,
  };
  return answerOpenCalls(
    replay.messages,
    (call) => waiting.contains(call.toolCallId)
        ? null
        : failedCallResult(call, interruptedCallText),
  );
}
