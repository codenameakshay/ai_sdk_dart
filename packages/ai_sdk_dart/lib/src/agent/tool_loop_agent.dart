import 'package:ai_sdk_provider/ai_sdk_provider.dart';

import '../core/generate_text.dart';
import '../core/body_inclusion.dart';
import '../core/stream_text.dart';
import '../core/streaming/tool_execution.dart';
import '../core/timeout_configuration.dart';
import '../core/shared/common_helpers.dart';
import '../core/shared/operation_scope.dart';
import '../core/timeout_helpers.dart';
import '../messages/model_message.dart';
import '../stop_conditions/stop_conditions.dart';
import '../tools/tool.dart';

/// The conversation state needed to resume a paused approval turn.
///
/// [messages] contains the assistant/tool messages produced during the paused
/// turn, without the client-only approval request parts. [requests] keeps each
/// stable approval ID associated with the exact tool call that requested it.
class ToolApprovalReplay {
  /// Creates a replay from the step that stopped for the approval.
  const ToolApprovalReplay({required this.messages, required this.requests});

  /// Creates a replay from the messages that a run added: the
  /// `responseMessages` of [generateText], or the `messages` of
  /// [StreamTextResult.response].
  ///
  /// A request whose call already has a result is left out, so you can also pass
  /// the messages of several runs of one turn. When [requests] is empty, no call
  /// waits for the user.
  factory ToolApprovalReplay.fromResponse(
    List<LanguageModelV4Message> responseMessages,
  ) => ToolApprovalReplay(
    messages: [
      for (final message in responseMessages)
        ModelMessage.fromProvider(
          LanguageModelV4Message(
            role: message.role,
            content: [
              for (final part in message.content)
                if (part is! LanguageModelV4ToolApprovalRequestPart) part,
            ],
          ),
        ),
    ],
    requests: _pendingRequests(responseMessages),
  );

  static List<LanguageModelV4ToolApprovalRequestPart> _pendingRequests(
    List<LanguageModelV4Message> responseMessages,
  ) {
    final pending = <LanguageModelV4ToolApprovalRequestPart>[];
    for (final (index, message) in responseMessages.indexed) {
      final approvals = message.content
          .whereType<LanguageModelV4ToolApprovalRequestPart>()
          .toList(growable: false);
      if (approvals.isEmpty) continue;
      final followingResults = responseMessages
          .skip(index + 1)
          .takeWhile((next) => next.role == LanguageModelV4Role.tool)
          .expand((next) => next.content)
          .whereType<LanguageModelV4ToolResultPart>();
      final resultCounts = <(String, String), int>{};
      for (final result in followingResults) {
        final key = (result.toolCallId, result.toolName);
        resultCounts[key] = (resultCounts[key] ?? 0) + 1;
      }
      final callCounts = <(String, String), int>{};
      for (final part in message.content) {
        if (part is LanguageModelV4ToolCallPart && !part.providerExecuted) {
          final key = (part.toolCallId, part.toolName);
          callCounts[key] = (callCounts[key] ?? 0) + 1;
        }
      }
      final approvalCounts = <(String, String), int>{};
      for (final request in approvals) {
        final key = (request.toolCall.toolCallId, request.toolCall.toolName);
        approvalCounts[key] = (approvalCounts[key] ?? 0) + 1;
      }
      final resolvedCounts = <(String, String), int>{};
      for (final MapEntry(:key, value: approvalCount)
          in approvalCounts.entries) {
        final calls = callCounts[key] ?? 0;
        final effectiveCalls = calls > approvalCount ? calls : approvalCount;
        final alreadyRanInStep = effectiveCalls - approvalCount;
        final results = resultCounts[key] ?? 0;
        resolvedCounts[key] = results > alreadyRanInStep
            ? results - alreadyRanInStep
            : 0;
      }
      for (final request in approvals) {
        final key = (request.toolCall.toolCallId, request.toolCall.toolName);
        final resolved = resolvedCounts[key] ?? 0;
        if (resolved > 0) {
          resolvedCounts[key] = resolved - 1;
        } else {
          pending.add(request);
        }
      }
    }
    return pending;
  }

  /// The messages of the paused turn, without its approval requests.
  final List<ModelMessage> messages;

  /// The calls that wait, as `toolApprovalRequests` of the step had them.
  final List<LanguageModelV4ToolApprovalRequestPart> requests;
}

/// Makes the user's answer to an approval request.
extension AnswerToolApproval on LanguageModelV4ToolApprovalRequestPart {
  /// Answers this request, for the `toolApprovalResponses` of
  /// [ToolLoopAgent.resume].
  ///
  /// The answer counts only for this call with these arguments. With [approved]
  /// false, the tool does not run, and the model reads the [reason].
  LanguageModelV4ToolApprovalResponse answer({
    required bool approved,
    String? reason,
  }) => LanguageModelV4ToolApprovalResponse(
    approvalId: approvalId,
    approved: approved,
    reason: reason,
    toolCallId: toolCall.toolCallId,
    toolName: toolCall.toolName,
    argumentsFingerprint: argumentsFingerprint,
    policyRevision: policyRevision,
  );
}

/// Signals that a replayed approval no longer authorizes its exact call.
///
/// Callers should present [requests] as a fresh pending approval and collect a
/// new bound response. No tool or provider call is made before this error.
class ToolApprovalRenewalRequiredError extends ArgumentError {
  /// Creates the error. [ToolLoopAgent.resume] throws it.
  ToolApprovalRenewalRequiredError({
    required List<LanguageModelV4ToolApprovalRequestPart> requests,
  }) : requests = List.unmodifiable(requests),
       super('Tool approval binding changed; renewal is required.');

  /// The calls that need a new answer.
  final List<LanguageModelV4ToolApprovalRequestPart> requests;
}

/// Signals that an approval replay contains a provider-executed tool call.
///
/// Hosted calls cannot be resumed through the local tool executor. The whole
/// replay is rejected before any client-owned tool is run.
class ToolApprovalProviderExecutedError extends ArgumentError {
  /// Creates the error. [ToolLoopAgent.resume] throws it.
  ToolApprovalProviderExecutedError({
    required List<LanguageModelV4ToolApprovalRequestPart> requests,
  }) : requests = List.unmodifiable(requests),
       super(
         'Cannot resume provider-executed tool approval through local tools.',
       );

  /// The calls that the provider runs itself.
  final List<LanguageModelV4ToolApprovalRequestPart> requests;
}

/// A model with its instructions and tools, to use for many runs.
///
/// ```dart
/// final agent = ToolLoopAgent(
///   model: model,
///   instructions: 'You help people to pack for a trip.',
///   tools: {'getWeather': getWeather},
///   maxSteps: 5,
/// );
/// final result = await agent.generate(prompt: 'What do I need in Paris?');
/// print(result.text);
/// ```
///
/// It keeps no history. Pass the whole conversation as `messages` each time.
/// One agent can do several runs at once. For settings that it does not have,
/// such as the temperature, use [generateText] or [streamText].
class ToolLoopAgent {
  /// Creates an agent. Throws an [ArgumentError] when [maxToolConcurrency] is
  /// below 1.
  ToolLoopAgent({
    required this.model,
    this.instructions,
    this.tools = const {},
    this.maxSteps = 1,
    this.maxToolConcurrency = 1,
    this.stopOnToolWithoutExecute = false,
    this.stopConditions = const [],
    this.approvalPolicy,
    this.approvalPolicyFor,
    this.approvalPolicyRevision = 'default',
    this.generationContext,
  }) {
    if (maxToolConcurrency < 1) {
      throw ArgumentError.value(
        maxToolConcurrency,
        'maxToolConcurrency',
        'must be positive',
      );
    }
  }

  /// The model for each run. The agent does not dispose its provider.
  final LanguageModelV4 model;

  /// The system prompt, or null.
  final String? instructions;

  /// The tools that the model can call, by name.
  final ToolSet tools;

  /// The most model calls in one run. It is 1 by default, so the model never
  /// reads a tool's result. Set it higher when the agent has tools.
  final int maxSteps;

  /// Maximum number of tool calls admitted concurrently for each step.
  final int maxToolConcurrency;

  /// Whether a run stops when the model calls a tool without `execute`, so that
  /// the app can run it. False by default: the call gets the error result "Tool
  /// has no executor." and the loop goes on. See [streamText].
  ///
  /// Leave it false for an agent behind an `ai_sdk_server` chat. A client cannot
  /// send the result back, because the server refuses results that it did not
  /// sign.
  final bool stopOnToolWithoutExecute;

  /// Conditions that end a run before [maxSteps].
  final List<StopCondition> stopConditions;

  /// When to ask the user before a tool runs, for all tools. Null uses the
  /// policy of each tool.
  final ToolApprovalPolicy? approvalPolicy;

  /// Chooses the policy for each call. It wins over [approvalPolicy] when it
  /// does not return null.
  final ToolApprovalPolicySelector? approvalPolicyFor;

  /// The version of your approval rules. Change it when the rules change:
  /// answers that users gave under the old rules are then asked for again.
  final String approvalPolicyRevision;

  /// A value for the tools, in [ToolExecutionOptions.generationContext]. The
  /// model never sees it.
  final Object? generationContext;

  /// Runs the agent and returns when the whole answer is there. See
  /// [generateText].
  ///
  /// An approval setting or a [generationContext] here wins over the one of the
  /// agent.
  Future<GenerateTextResult> generate({
    String? prompt,
    List<ModelMessage>? messages,
    CancellationToken? abortSignal,
    TimeoutConfiguration? timeout,
    bool allowSystemInMessages = false,
    GenerateTextExperimentalOnStart? onStart,
    GenerateTextExperimentalOnStepStart? onStepStart,
    GenerateTextExperimentalOnToolCallStart? onToolExecutionStart,
    GenerateTextExperimentalOnToolCallFinish? onToolExecutionEnd,
    GenerateTextOnEnd? onEnd,
    GenerateTextOnStepEnd? onStepEnd,
    GenerateTextPrepareStep? prepareStep,
    List<LanguageModelV4ToolApprovalResponse> toolApprovalResponses = const [],
    ToolApprovalPolicy? approvalPolicy,
    ToolApprovalPolicySelector? approvalPolicyFor,
    String? approvalPolicyRevision,
    Object? generationContext,
    BodyInclusionPolicy bodyInclusion = const BodyInclusionPolicy.none(),
  }) {
    return generateText(
      model: model,
      instructions: instructions,
      prompt: prompt,
      messages: messages,
      tools: tools,
      maxSteps: maxSteps,
      maxToolConcurrency: maxToolConcurrency,
      stopOnToolWithoutExecute: stopOnToolWithoutExecute,
      stopConditions: stopConditions,
      abortSignal: abortSignal,
      timeout: timeout,
      allowSystemInMessages: allowSystemInMessages,
      onStart: onStart,
      onStepStart: onStepStart,
      onToolExecutionStart: onToolExecutionStart,
      onToolExecutionEnd: onToolExecutionEnd,
      onEnd: onEnd,
      onStepEnd: onStepEnd,
      prepareStep: prepareStep,
      toolApprovalResponses: toolApprovalResponses,
      approvalPolicy: approvalPolicy ?? this.approvalPolicy,
      approvalPolicyFor: approvalPolicyFor ?? this.approvalPolicyFor,
      approvalPolicyRevision:
          approvalPolicyRevision ?? this.approvalPolicyRevision,
      generationContext: generationContext ?? this.generationContext,
      bodyInclusion: bodyInclusion,
    );
  }

  /// Runs the agent and gives you the answer while the model writes it. See
  /// [streamText].
  ///
  /// An approval setting or a [generationContext] here wins over the one of the
  /// agent. To go on after the user has answered an approval, use [resume]:
  /// [toolApprovalResponses] count only when the model makes the same call
  /// again.
  Future<StreamTextResult> stream({
    String? prompt,
    List<ModelMessage>? messages,
    List<LanguageModelV4ToolApprovalResponse> toolApprovalResponses = const [],
    ToolApprovalPolicy? approvalPolicy,
    ToolApprovalPolicySelector? approvalPolicyFor,
    String? approvalPolicyRevision,
    Object? generationContext,
    CancellationToken? abortSignal,
    TimeoutConfiguration? timeout,
    bool allowSystemInMessages = false,
    GenerateTextExperimentalOnStart? onStart,
    GenerateTextExperimentalOnStepStart? onStepStart,
    GenerateTextExperimentalOnToolCallStart? onToolExecutionStart,
    GenerateTextExperimentalOnToolCallFinish? onToolExecutionEnd,
    StreamTextOnEnd? onEnd,
    StreamTextOnStepEnd? onStepEnd,
    GenerateTextPrepareStep? prepareStep,
    StreamTextOnChunk? onChunk,
    BodyInclusionPolicy bodyInclusion = const BodyInclusionPolicy.none(),
  }) {
    return streamText(
      model: model,
      instructions: instructions,
      prompt: prompt,
      messages: messages,
      tools: tools,
      maxSteps: maxSteps,
      maxToolConcurrency: maxToolConcurrency,
      stopOnToolWithoutExecute: stopOnToolWithoutExecute,
      stopConditions: stopConditions,
      toolApprovalResponses: toolApprovalResponses,
      approvalPolicy: approvalPolicy ?? this.approvalPolicy,
      approvalPolicyFor: approvalPolicyFor ?? this.approvalPolicyFor,
      approvalPolicyRevision:
          approvalPolicyRevision ?? this.approvalPolicyRevision,
      generationContext: generationContext ?? this.generationContext,
      abortSignal: abortSignal,
      timeout: timeout,
      allowSystemInMessages: allowSystemInMessages,
      onStart: onStart,
      onStepStart: onStepStart,
      onToolExecutionStart: onToolExecutionStart,
      onToolExecutionEnd: onToolExecutionEnd,
      onEnd: onEnd,
      onStepEnd: onStepEnd,
      prepareStep: prepareStep,
      onChunk: onChunk,
      bodyInclusion: bodyInclusion,
    );
  }

  /// Goes on with a turn that waited for the user's approval.
  ///
  /// ```dart
  /// final paused = await agent.generate(messages: history);
  /// final replay = ToolApprovalReplay.fromResponse(paused.responseMessages);
  /// final result = await agent.resume(
  ///   messages: history,
  ///   replay: replay,
  ///   toolApprovalResponses: [
  ///     for (final request in replay.requests)
  ///       request.answer(approved: askTheUser(request.toolCall)),
  ///   ],
  /// );
  /// ```
  ///
  /// The new turn can ask again, so repeat this until the replay has no
  /// requests. `example/approval_cli.dart` shows the whole loop.
  ///
  /// It runs the approved calls first, one after the other, and then asks the
  /// model to go on with the results. For a denied call, the model reads the
  /// reason. So the call returns only after the tools have run, and it throws
  /// when [abortSignal] or [timeout] ends the run before that.
  ///
  /// The results of these calls are in the messages of
  /// [StreamTextResult.response]. [StreamTextResult.toolResults] has only those
  /// of later calls.
  ///
  /// [messages] is the history before the paused turn, and [replay] is that
  /// turn. [toolApprovalResponses] needs an answer for each request of the
  /// [replay].
  ///
  /// Throws before any tool runs:
  ///
  /// - an [ArgumentError] when an answer is missing or given twice.
  /// - a [ToolApprovalRenewalRequiredError] when an answer does not match its
  ///   call, or was given under another [approvalPolicyRevision].
  /// - a [ToolApprovalProviderExecutedError] when the provider runs one of the
  ///   calls itself.
  ///
  /// The agent does not remember answers: the same [replay] and answer given
  /// twice run the tool twice. When a request can arrive twice, as on a server,
  /// use the `ChatHandler` of `ai_sdk_server` with its `claimApproval`. In an
  /// app, the `LocalConversationBackend` of `ai_sdk_flutter_ui` takes each
  /// answer once.
  Future<StreamTextResult> resume({
    required ToolApprovalReplay replay,
    List<ModelMessage>? messages,
    List<LanguageModelV4ToolApprovalResponse> toolApprovalResponses = const [],
    ToolApprovalPolicy? approvalPolicy,
    ToolApprovalPolicySelector? approvalPolicyFor,
    String? approvalPolicyRevision,
    Object? generationContext,
    CancellationToken? abortSignal,
    TimeoutConfiguration? timeout,
    bool allowSystemInMessages = false,
    GenerateTextExperimentalOnStart? onStart,
    GenerateTextExperimentalOnStepStart? onStepStart,
    GenerateTextExperimentalOnToolCallStart? onToolExecutionStart,
    GenerateTextExperimentalOnToolCallFinish? onToolExecutionEnd,
    StreamTextOnEnd? onEnd,
    StreamTextOnStepEnd? onStepEnd,
    GenerateTextPrepareStep? prepareStep,
    BodyInclusionPolicy bodyInclusion = const BodyInclusionPolicy.none(),
  }) async {
    final effectivePolicy = approvalPolicy ?? this.approvalPolicy;
    final effectiveSelector = approvalPolicyFor ?? this.approvalPolicyFor;
    final effectiveRevision =
        approvalPolicyRevision ?? this.approvalPolicyRevision;
    final approvalById = indexApprovalResponses(toolApprovalResponses);
    final missingApprovalIds = replay.requests
        .map((request) => request.approvalId)
        .where((approvalId) => !approvalById.containsKey(approvalId))
        .toSet();
    if (missingApprovalIds.isNotEmpty) {
      throw ArgumentError(
        'Missing tool approval response for approval ID(s): '
        '${missingApprovalIds.join(', ')}',
      );
    }
    final seenCallIds = <String>{};
    final hasInvalidBinding = replay.requests.any((request) {
      final response = approvalById[request.approvalId]!;
      return !seenCallIds.add(request.toolCall.toolCallId) ||
          request.policyRevision != effectiveRevision ||
          !approvalMatchesToolCall(response, request: request);
    });
    if (hasInvalidBinding) {
      throw ToolApprovalRenewalRequiredError(requests: replay.requests);
    }
    final providerExecuted = replay.requests
        .where((request) => request.toolCall.providerExecuted)
        .toList(growable: false);
    if (providerExecuted.isNotEmpty) {
      throw ToolApprovalProviderExecutedError(requests: providerExecuted);
    }
    rejectSystemMessages([
      ...?messages,
      ...replay.messages,
    ], allowSystemInMessages: allowSystemInMessages);
    final scope = OperationScope(
      abortSignal: abortSignal,
      timeout: timeout?.total,
    );
    var handedOff = false;
    try {
      final replayMessages = <ModelMessage>[...?messages, ...replay.messages];
      final providerMessages = replayMessages
          .map(toLanguageModelMessage)
          .toList(growable: true);
      final results = <LanguageModelV4ToolResultPart>[];
      for (final request in replay.requests) {
        final execution = await scope.run(
          () => executeToolCall(
            tools: tools,
            call: request.toolCall,
            messages: providerMessages,
            approvalById: approvalById,
            approvalId: request.approvalId,
            abortSignal: scope.signal,
            timeout: timeout?.toolTimeoutFor(request.toolCall.toolName),
            approvalPolicy:
                effectiveSelector?.call(
                  request.toolCall.toolName,
                  request.toolCall.input,
                ) ??
                effectivePolicy,
            policyRevision: request.policyRevision ?? effectiveRevision,
            generationContext: generationContext ?? this.generationContext,
            requireExactApprovalBinding: true,
            onToolCallStart: onToolExecutionStart,
            onToolCallFinish: onToolExecutionEnd,
          ),
        );
        if (execution.approvalRequest != null) {
          throw ToolApprovalRenewalRequiredError(
            requests: [execution.approvalRequest!],
          );
        }
        if (execution.toolResult case final result?) {
          results.add(result);
        }
      }
      if (results.isNotEmpty) {
        replayMessages.add(
          ModelMessage.parts(role: ModelMessageRole.tool, parts: results),
        );
      }
      final remainingTotal = remainingTimeout(
        timeout: timeout?.total,
        elapsed: scope.elapsed,
      );
      scope.handOverDeadline();
      final responseMessagesPrefix = results.isEmpty
          ? const <LanguageModelV4Message>[]
          : [
              LanguageModelV4Message(
                role: LanguageModelV4Role.tool,
                content: List.unmodifiable(results),
              ),
            ];
      final result = await streamText(
        model: model,
        instructions: instructions,
        messages: replayMessages,
        tools: tools,
        maxSteps: maxSteps,
        maxToolConcurrency: maxToolConcurrency,
        stopOnToolWithoutExecute: stopOnToolWithoutExecute,
        stopConditions: stopConditions,
        toolApprovalResponses: const [],
        abortSignal: scope.signal,
        timeout: timeout == null
            ? null
            : TimeoutConfiguration(
                total: remainingTotal,
                step: timeout.step,
                firstChunk: timeout.firstChunk,
                chunk: timeout.chunk,
                tool: timeout.tool,
                tools: timeout.tools,
              ),
        approvalPolicy: effectivePolicy,
        approvalPolicyFor: effectiveSelector,
        approvalPolicyRevision: effectiveRevision,
        generationContext: generationContext ?? this.generationContext,
        allowSystemInMessages: allowSystemInMessages,
        onStart: onStart,
        onStepStart: onStepStart,
        onToolExecutionStart: onToolExecutionStart,
        onToolExecutionEnd: onToolExecutionEnd,
        onEnd: onEnd == null
            ? null
            : (event) =>
                  onEnd(_prependResponseHistory(event, responseMessagesPrefix)),
        onStepEnd: onStepEnd,
        prepareStep: prepareStep,
        bodyInclusion: bodyInclusion,
      );
      handedOff = true;
      result.finish.whenComplete(scope.close).ignore();
      return responseMessagesPrefix.isEmpty
          ? result
          : _prependResponseHistoryToResult(result, responseMessagesPrefix);
    } finally {
      if (!handedOff) scope.close();
    }
  }
}

StreamTextFinishEvent<TOutput> _prependResponseHistory<TOutput>(
  StreamTextFinishEvent<TOutput> event,
  List<LanguageModelV4Message> prefix,
) {
  final response = GenerateTextResponse(
    messages: List.unmodifiable([...prefix, ...event.response.messages]),
    body: event.response.body,
    metadata: event.response.metadata,
  );
  return StreamTextFinishEvent<TOutput>(
    text: event.text,
    output: event.output,
    finishReason: event.finishReason,
    rawFinishReason: event.rawFinishReason,
    usage: event.usage,
    totalUsage: event.totalUsage,
    providerMetadata: event.providerMetadata,
    steps: event.steps,
    reasoning: event.reasoning,
    reasoningText: event.reasoningText,
    sources: event.sources,
    documentSources: event.documentSources,
    files: event.files,
    reasoningFiles: event.reasoningFiles,
    responseMessages: List.unmodifiable([...prefix, ...event.responseMessages]),
    request: event.request,
    response: response,
    finalStep: event.finalStep,
    warnings: event.warnings,
  );
}

StreamTextResult<TOutput> _prependResponseHistoryToResult<TOutput>(
  StreamTextResult<TOutput> result,
  List<LanguageModelV4Message> prefix,
) {
  final response = result.response.then(
    (value) => GenerateTextResponse(
      messages: List.unmodifiable([...prefix, ...value.messages]),
      body: value.body,
      metadata: value.metadata,
    ),
  );
  response.ignore();
  return StreamTextResult<TOutput>(
    stream: result.stream.map(
      (event) => event is StreamTextFinishEvent<TOutput>
          ? _prependResponseHistory(event, prefix)
          : event,
    ),
    providerStream: result.providerStream,
    textStream: result.textStream,
    partialOutputStream: result.partialOutputStream,
    elementStream: result.elementStream,
    text: result.text,
    output: result.output,
    content: result.content,
    reasoning: result.reasoning,
    reasoningText: result.reasoningText,
    files: result.files,
    reasoningFiles: result.reasoningFiles,
    sources: result.sources,
    documentSources: result.documentSources,
    toolCalls: result.toolCalls,
    toolResults: result.toolResults,
    finishReason: result.finishReason,
    rawFinishReason: result.rawFinishReason,
    usage: result.usage,
    totalUsage: result.totalUsage,
    warnings: result.warnings,
    steps: result.steps,
    request: result.request,
    response: response,
    providerMetadata: result.providerMetadata,
    finish: result.finish,
    finalStep: result.finalStep,
  );
}
