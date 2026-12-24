import 'dart:async';

import 'package:ai_sdk_provider/ai_sdk_provider.dart';

import 'cancellation.dart';
import 'body_inclusion.dart';
import '../messages/model_message.dart';
import '../output/output.dart';
import '../stop_conditions/stop_conditions.dart';
import '../telemetry/telemetry.dart';
import '../tools/tool.dart';
import 'retry_helper.dart';
import 'shared/common_helpers.dart';
import 'shared/output_instruction.dart';
import 'shared/tool_selection.dart';
import 'shared/tool_concurrency.dart';
import 'shared/operation_scope.dart';
import 'streaming/structured_output.dart';
import 'streaming/tool_execution.dart';
import 'timeout_configuration.dart';
import 'timeout_helpers.dart';

/// Called after each step, when the tools of the step have run.
///
/// An error that it throws is ignored.
typedef GenerateTextOnStepFinish =
    void Function(GenerateTextStepFinishEvent event);

/// Called once, when a run has succeeded. A run that fails does not call it.
///
/// An error that it throws is ignored.
typedef GenerateTextOnFinish<TOutput> =
    void Function(GenerateTextFinishEvent<TOutput> event);

/// The type of `onStepEnd`, the newer name of `onStepFinish`. When you pass
/// both, only `onStepEnd` is called.
typedef GenerateTextOnStepEnd = GenerateTextOnStepFinish;

/// The type of `onEnd`, the newer name of `onFinish`. When you pass both, only
/// `onEnd` is called.
typedef GenerateTextOnEnd<TOutput> = GenerateTextOnFinish<TOutput>;

/// Called before each step. It can change the model, tools or messages of the
/// step.
///
/// Return null to change nothing. An error that it throws ends the run.
typedef GenerateTextPrepareStep =
    FutureOr<GenerateTextPrepareStepResult?> Function(
      GenerateTextPrepareStepContext context,
    );

/// Experimental callback invoked once when generation starts.
typedef GenerateTextExperimentalOnStart =
    void Function(GenerateTextExperimentalStartEvent event);

/// Experimental callback invoked before each step starts.
typedef GenerateTextExperimentalOnStepStart =
    void Function(GenerateTextExperimentalStepStartEvent event);

/// Experimental callback invoked right before a tool's execute runs.
typedef GenerateTextExperimentalOnToolCallStart =
    void Function(GenerateTextExperimentalToolCallStartEvent event);

/// Experimental callback invoked right after a tool's execute completes.
typedef GenerateTextExperimentalOnToolCallFinish =
    void Function(GenerateTextExperimentalToolCallFinishEvent event);

/// Context passed to [GenerateTextPrepareStep] for step-level overrides.
///
/// Use this to change the model, tool choice, active tools, messages, or
/// provider options for the upcoming step.
class GenerateTextPrepareStepContext {
  /// Creates a context. The SDK makes these; create one yourself only in a
  /// test.
  const GenerateTextPrepareStepContext({
    required this.model,
    required this.stepNumber,
    required this.steps,
    required this.messages,
    required this.stopConditions,
    required this.instructions,
    this.runtimeContext,
    this.generationContext,
  });

  /// The model that the run was started with, also when an earlier step used
  /// another one.
  final LanguageModelV4 model;

  /// The number of the step that is about to start. The first step is 0.
  final int stepNumber;

  /// The steps that have ended, oldest first. The list cannot be changed.
  final List<GenerateTextStep> steps;

  /// The messages that the step sends unless you replace them, with the answers
  /// and tool results of earlier steps. The list cannot be changed.
  final List<LanguageModelV4Message> messages;

  /// The conditions of `stopWhen` and `stopConditions` together. `maxSteps` is
  /// not one of them.
  final List<StopCondition> stopConditions;

  /// The system prompt for this step, or null. It is the one that an earlier
  /// step set, if one did.
  final String? instructions;

  /// The `runtimeContext` that was given to the run.
  final Map<String, Object?>? runtimeContext;

  /// The `generationContext` that was given to the run.
  final Object? generationContext;
}

/// Changes for the step that is about to start. A null field changes nothing.
///
/// [messages] and [instructions] also hold for the later steps. The other
/// fields hold for this step only.
class GenerateTextPrepareStepResult {
  /// Creates a result with the changes for one step.
  const GenerateTextPrepareStepResult({
    this.model,
    this.toolChoice,
    this.activeTools,
    this.messages,
    this.providerOptions,
    this.instructions,
  });

  /// The model for this step.
  final LanguageModelV4? model;

  /// The tool choice for this step.
  final LanguageModelV4ToolChoice? toolChoice;

  /// The names of the tools that the model gets in this step. An empty list
  /// gives it none. A name that is not in `tools` ends the run with an
  /// [AiNoSuchToolError].
  final List<String>? activeTools;

  /// Replaces the whole history, for example with a shorter one. Later steps go
  /// on from it.
  final List<LanguageModelV4Message>? messages;

  /// Replaces the `providerOptions` of the run. The two are not merged.
  final ProviderOptions? providerOptions;

  /// The new system prompt. It stays until another step changes it.
  final String? instructions;
}

/// Event passed to [GenerateTextOnStepFinish] when a step completes.
class GenerateTextStepFinishEvent {
  /// Creates an event. The SDK makes these; create one yourself only in a test.
  const GenerateTextStepFinishEvent({
    required this.stepNumber,
    required this.text,
    required this.toolCalls,
    required this.toolResults,
    required this.finishReason,
    this.usage,
  });

  /// The number of the step. The first step is 0.
  final int stepNumber;

  /// The text of this step only. Empty when the model only called tools.
  final String text;

  /// The calls that the model made in this step, also those that wait for
  /// approval.
  final List<LanguageModelV4ToolCallPart> toolCalls;

  /// The results of [toolCalls]. A call that waits for approval, or that the
  /// app has to run, has none.
  final List<LanguageModelV4ToolResultPart> toolResults;

  /// Why the model stopped in this step.
  final LanguageModelV4FinishReason finishReason;

  /// The tokens of this step, or null when the provider did not report them.
  final LanguageModelV4Usage? usage;
}

/// Event passed to [GenerateTextOnFinish] when generation completes.
class GenerateTextFinishEvent<TOutput> {
  /// Creates an event. The SDK makes these; create one yourself only in a test.
  const GenerateTextFinishEvent({
    required this.text,
    required this.output,
    required this.steps,
    required this.usage,
    required this.totalUsage,
    required this.finishReason,
    required this.response,
  });

  /// The text of the last step. The text of earlier steps is in [steps].
  final String text;

  /// The parsed output. With [Output.text], the default, it is [text].
  final TOutput output;

  /// All steps, oldest first.
  final List<GenerateTextStep> steps;

  /// The same value as [totalUsage]. For the last step alone, read
  /// `steps.last.usage`.
  final LanguageModelV4Usage? usage;

  /// The tokens of all steps together, or null when no step reported them.
  final LanguageModelV4Usage? totalUsage;

  /// Why the model stopped in the last step.
  final LanguageModelV4FinishReason? finishReason;

  /// The new messages of the run and the metadata of the last response.
  final GenerateTextResponse response;
}

/// What a run sent to the model.
class GenerateTextRequest {
  /// Creates a request envelope. The SDK makes these; create one yourself only
  /// in a test.
  const GenerateTextRequest({
    required this.system,
    this.instructions,
    required this.messages,
    this.body,
  });

  /// The system prompt that the first step sends when `prepareStep` does not
  /// change it. It holds [instructions] and what the SDK adds for a structured
  /// output. Empty when there is neither.
  final String? system;

  /// The `instructions` or `system` that you passed, or null.
  final String? instructions;

  /// The messages that the first step sent.
  final List<LanguageModelV4Message> messages;

  /// The request body of the last step, as the provider package reports it.
  /// Null unless [BodyInclusionPolicy.requestBody] is true.
  final Object? body;
}

/// What a run got back from the model.
class GenerateTextResponse {
  /// Creates a response envelope. The SDK makes these; create one yourself only
  /// in a test.
  const GenerateTextResponse({
    required this.messages,
    required this.body,
    required this.metadata,
  });

  /// The messages that the run added: the model's answers and the tool results.
  /// Add them to your history before the next call.
  final List<LanguageModelV4Message> messages;

  /// The response body of the last step, as the provider package reports it.
  /// Null unless [BodyInclusionPolicy.responseBody] is true.
  final Object? body;

  /// The id, model and headers of the last response, or null when the provider
  /// gave none.
  final LanguageModelV4ResponseMetadata? metadata;
}

/// What `onStart` gets, once, before the first step.
class GenerateTextExperimentalStartEvent {
  /// Creates an event. The SDK makes these; create one yourself only in a test.
  const GenerateTextExperimentalStartEvent({
    required this.model,
    required this.system,
    required this.prompt,
    required this.messages,
    this.instructions,
    this.runtimeContext,
    this.generationContext,
  });

  /// The model that the run was started with.
  final LanguageModelV4 model;

  /// The system prompt with what the SDK adds for a structured output. Empty
  /// when there is neither.
  final String? system;

  /// The `instructions` or `system` that you passed, or null.
  final String? instructions;

  /// The `prompt` that you passed, or null. It is also the first of [messages].
  final String? prompt;

  /// The `prompt`, if any, followed by the `messages` that you passed.
  final List<LanguageModelV4Message> messages;

  /// The `runtimeContext` that was given to the run.
  final Map<String, Object?>? runtimeContext;

  /// The `generationContext` that was given to the run.
  final Object? generationContext;
}

/// What `onStepStart` gets before each step, after `prepareStep` has run.
class GenerateTextExperimentalStepStartEvent {
  /// Creates an event. The SDK makes these; create one yourself only in a test.
  const GenerateTextExperimentalStepStartEvent({
    required this.stepNumber,
    required this.model,
    required this.messages,
    required this.steps,
    this.instructions,
    this.generationContext,
  });

  /// The number of the step. The first step is 0.
  final int stepNumber;

  /// The model that this step calls.
  final LanguageModelV4 model;

  /// The messages that this step sends.
  final List<LanguageModelV4Message> messages;

  /// The steps that have ended, oldest first.
  final List<GenerateTextStep> steps;

  /// The system prompt of this step, or null. It is without what the SDK adds
  /// for a structured output.
  final String? instructions;

  /// The `generationContext` that was given to the run.
  final Object? generationContext;
}

/// What `onToolExecutionStart` gets right before a tool's `execute` runs.
///
/// A call that waits for approval, was denied or has bad input does not run, so
/// it has no such event.
class GenerateTextExperimentalToolCallStartEvent {
  /// Creates an event. The SDK makes these; create one yourself only in a test.
  const GenerateTextExperimentalToolCallStartEvent({
    required this.toolCall,
    required this.messages,
    required this.options,
  });

  /// The call, with its input as the model sent it.
  final LanguageModelV4ToolCallPart toolCall;

  /// The history up to the call, with the message that holds it.
  final List<LanguageModelV4Message> messages;

  /// The options that the tool gets.
  final ToolExecutionOptions options;
}

/// What `onToolExecutionEnd` gets after a tool's `execute` has returned or
/// thrown.
class GenerateTextExperimentalToolCallFinishEvent {
  /// Creates an event. The SDK makes these; create one yourself only in a test.
  const GenerateTextExperimentalToolCallFinishEvent({
    required this.toolCall,
    required this.durationMs,
    required this.success,
    this.output,
    this.error,
    this.toolResult,
  });

  /// The call that ran.
  final LanguageModelV4ToolCallPart toolCall;

  /// How long `execute` ran, in milliseconds.
  final int durationMs;

  /// False when `execute` threw, was cancelled or timed out.
  final bool success;

  /// What `execute` returned, before it becomes text for the model. For a
  /// stream, it is the last value. Null when [success] is false.
  final Object? output;

  /// What `execute` threw. Null when [success] is true.
  final Object? error;

  /// The result that the model gets for [toolCall], also when the tool failed.
  ///
  /// Null when the call was cancelled or timed out: the run ends without a
  /// result, and the tool may still have done its work. Keep this value to know
  /// which tools have run when a later part of the run fails.
  final LanguageModelV4ToolResultPart? toolResult;
}

/// Per-step details from [generateText] multi-step execution.
///
/// Each step contains the content, tool calls, tool results, response,
/// text, finish reason, and usage for that generation step.
class GenerateTextStep {
  /// Creates a step. The SDK makes these; create one yourself only in a test.
  const GenerateTextStep({
    required this.stepNumber,
    required this.content,
    required this.toolCalls,
    required this.toolResults,
    required this.toolApprovalRequests,
    required this.response,
    required this.text,
    required this.finishReason,
    this.usage,
    this.responseMessages = const [],
  });

  /// The number of the step. The first step is 0.
  final int stepNumber;

  /// Everything of this step in order: the model's parts, then its approval
  /// requests, then the results of your tools.
  final List<LanguageModelV4ContentPart> content;

  /// The calls that the model made in this step.
  final List<LanguageModelV4ToolCallPart> toolCalls;

  /// The results of this step, from your tools and from tools that the provider
  /// ran. A failed tool has a result with `isError` true.
  final List<LanguageModelV4ToolResultPart> toolResults;

  /// The calls of this step that wait for the user. When there are any, the run
  /// stops after this step.
  final List<LanguageModelV4ToolApprovalRequestPart> toolApprovalRequests;

  /// The provider's result for this step, without the results of your tools.
  final LanguageModelV4GenerateResult response;

  /// The text of this step only.
  final String text;

  /// Why the model stopped in this step.
  final LanguageModelV4FinishReason finishReason;

  /// The tokens of this step, or null when the provider did not report them.
  final LanguageModelV4Usage? usage;

  /// The messages that this step added: the model's answer and, if tools ran, a
  /// message with their results.
  final List<LanguageModelV4Message> responseMessages;

  /// The provider's own text for [finishReason], or null.
  String? get rawFinishReason => response.rawFinishReason;

  /// The reasoning parts of this step. Parts that the provider redacted are
  /// only in [content].
  List<LanguageModelV4ReasoningPart> get reasoning =>
      content.whereType<LanguageModelV4ReasoningPart>().toList(growable: false);

  /// The text of [reasoning], joined with no separator. Empty when there is
  /// none.
  String get reasoningText => reasoning.map((part) => part.text).join();

  /// The web sources that the model cited in this step.
  List<LanguageModelV4SourcePart> get sources =>
      content.whereType<LanguageModelV4SourcePart>().toList(growable: false);

  /// The documents that the model cited in this step.
  List<LanguageModelV4DocumentSourcePart> get documentSources => content
      .whereType<LanguageModelV4DocumentSourcePart>()
      .toList(growable: false);

  /// The files that the model made in this step.
  List<LanguageModelV4FilePart> get files =>
      content.whereType<LanguageModelV4FilePart>().toList(growable: false);

  /// The files that belong to the model's reasoning in this step.
  List<LanguageModelV4ReasoningFilePart> get reasoningFiles => content
      .whereType<LanguageModelV4ReasoningFilePart>()
      .toList(growable: false);

  /// What the provider package warns about, such as a setting that the model
  /// does not support.
  List<LanguageModelV4Warning> get warnings => response.warnings;

  /// What was sent for this step, or null when the provider did not report it.
  /// Its body is null unless [BodyInclusionPolicy.requestBody] is true.
  LanguageModelV4RequestMetadata? get request => response.request;

  /// The id, model and headers of this step's response, or null when the
  /// provider gave none.
  LanguageModelV4ResponseMetadata? get responseMetadata => response.response;

  /// Data that only this provider returns, by provider name, or null.
  ProviderMetadata? get providerMetadata => response.providerMetadata;
}

/// Result returned by [generateText].
///
/// Contains the generated text, parsed output, steps, tool calls/results,
/// usage, finish reason, request/response envelopes, and provider metadata.
/// Mirrors the result object from the JS AI SDK v6.
class GenerateTextResult<TOutput> {
  /// Creates a result. The SDK makes these; create one yourself only in a test.
  const GenerateTextResult({
    required this.text,
    required this.output,
    required this.content,
    required this.toolCalls,
    required this.toolResults,
    required this.toolApprovalRequests,
    required this.steps,
    required this.sources,
    required this.documentSources,
    required this.files,
    required this.reasoningFiles,
    required this.reasoning,
    required this.reasoningText,
    required this.requestMessages,
    required this.responseMessages,
    required this.request,
    required this.responseInfo,
    this.response,
    this.usage,
    this.totalUsage,
    this.finishReason,
    this.rawFinishReason,
    this.warnings = const [],
    this.providerMetadata,
  });

  /// The text of the last step. The text of earlier steps is in [steps].
  final String text;

  /// The parsed output. With [Output.text], the default, it is [text].
  final TOutput output;

  /// The content of all steps in order, with the tool results.
  final List<LanguageModelV4ContentPart> content;

  /// The tool calls of all steps. A call that the app has to run has no entry
  /// in [toolResults].
  final List<LanguageModelV4ToolCallPart> toolCalls;

  /// The tool results of all steps. A failed tool has a result with `isError`
  /// true.
  final List<LanguageModelV4ToolResultPart> toolResults;

  /// The calls that wait for the user. When there are any, the run has stopped.
  /// To go on with the user's answers, use [ToolLoopAgent.resume].
  final List<LanguageModelV4ToolApprovalRequestPart> toolApprovalRequests;

  /// All steps, oldest first. There is always at least one.
  final List<GenerateTextStep> steps;

  /// The web sources that the model cited, from all steps.
  final List<LanguageModelV4SourcePart> sources;

  /// The documents that the model cited, from all steps.
  final List<LanguageModelV4DocumentSourcePart> documentSources;

  /// The files that the model made, from all steps.
  final List<LanguageModelV4FilePart> files;

  /// The files that belong to the model's reasoning, from all steps.
  final List<LanguageModelV4ReasoningFilePart> reasoningFiles;

  /// The reasoning parts of the last step.
  final List<LanguageModelV4ReasoningPart> reasoning;

  /// The reasoning text of the last step. A part that the provider redacted
  /// shows as `[REDACTED]`.
  final String reasoningText;

  /// The messages that the first step sent.
  final List<LanguageModelV4Message> requestMessages;

  /// The messages that the run added: the model's answers and the tool results.
  /// Add them to your history before the next call.
  final List<LanguageModelV4Message> responseMessages;

  /// What the run sent.
  final GenerateTextRequest request;

  /// The new messages, the body and the metadata of the last response.
  final GenerateTextResponse responseInfo;

  /// The provider's result for the last step.
  final LanguageModelV4GenerateResult? response;

  /// The same value as [totalUsage]. For the last step alone, read
  /// `finalStep.usage`.
  final LanguageModelV4Usage? usage;

  /// The tokens of all steps together, or null when no step reported them.
  final LanguageModelV4Usage? totalUsage;

  /// Why the model stopped in the last step.
  final LanguageModelV4FinishReason? finishReason;

  /// The provider's own text for [finishReason], or null.
  final String? rawFinishReason;

  /// What the provider package warns about, from all steps, such as a setting
  /// that the model does not support.
  final List<LanguageModelV4Warning> warnings;

  /// Data that only this provider returns, by provider name, from the last
  /// step. Null when there is none.
  final ProviderMetadata? providerMetadata;

  /// The last generated step, including its request, response and content.
  GenerateTextStep get finalStep => steps.last;
}

/// Asks a model and returns when the whole answer is there.
///
/// It can call your [tools] and send their results back, for up to [maxSteps]
/// steps. To show the answer while the model writes it, use [streamText].
///
/// ```dart
/// final result = await generateText(
///   model: model,
///   prompt: 'What should I wear in Paris today?',
///   tools: {'getWeather': getWeather},
///   maxSteps: 5,
/// );
/// print(result.text);
/// ```
///
/// With an [output], the answer is parsed for you:
///
/// ```dart
/// final result = await generateText(
///   model: model,
///   output: Output.object(schema: recipeSchema),
///   prompt: 'Write a vegetarian lasagna recipe for 4 people.',
/// );
/// print(result.output);
/// ```
///
/// What to send:
///
/// - [prompt] is one user message, and [messages] is a whole conversation. With
///   both, the prompt comes first.
/// - [instructions] is the system prompt. [system] is its older name, and is
///   ignored when both are set. A system message in [messages] throws an
///   [ArgumentError] unless [allowSystemInMessages] is true.
/// - [output] is the form of the answer. It is [Output.text] by default.
/// - [providerOptions] are settings that only one provider knows, by provider
///   name.
///
/// When to stop:
///
/// - [maxSteps] is the most model calls in the run. It is 1 by default, so the
///   model never reads a tool's result. Without [tools], a run always has one
///   step.
/// - [stopWhen] is a [StopCondition] or a list of them. When it is set,
///   [maxSteps] is ignored, and the run ends at [stopWhenStepSafetyCap] steps
///   at the latest.
/// - [stopConditions] are more conditions. They stop a run early, and
///   [maxSteps] still counts.
/// - A run also ends after a step without tool results, and when a call waits
///   for approval.
///
/// Tools:
///
/// - [maxToolConcurrency] is how many tools of a step run at the same time. It
///   is 1 by default. Below 1, it throws an [ArgumentError].
/// - [activeToolNames] limits which of the [tools] the model gets. An empty
///   list, the default, means all.
/// - [approvalPolicyFor], then [approvalPolicy], win over the policy of the
///   tool itself. [toolApprovalResponses] are the user's answers. An answer
///   counts only when the model makes the same call again, with the same id,
///   arguments and [approvalPolicyRevision]. It counts for one call: when the
///   model repeats the call later in the run, the run asks again. To run a
///   waiting call without asking the model again, use [ToolLoopAgent.resume].
/// - [generationContext] and [runtimeContext] reach your tools in
///   [ToolExecutionOptions], and never the model.
/// - [stopOnToolWithoutExecute] says what happens when the model calls a tool
///   that has no `execute`. With false, the default, the call gets the error
///   result "Tool has no executor." and the loop goes on. With true, the run
///   stops after the step, whatever [stopWhen] and [maxSteps] say, so that the
///   app can run the tool: the call is in `toolCalls` and has no result, and
///   the other tools of the step still run. To go on, call again with the
///   messages so far, `responseMessages`, and a tool message with the result of
///   each such call. The approval policy of a tool without `execute` is then
///   ignored, because the app decides when to run it. Not for the chats of
///   `ai_sdk_server`, which refuses results that a client adds. When the same
///   step also waits for an approval, the run goes on after the answer, and the
///   model reads that the app's call was interrupted. With an [output] other
///   than text, [generateText] throws when the run stops at such a call.
///
/// Callbacks:
///
/// - [prepareStep] runs before each step and can change it.
/// - [onStepEnd] runs after each step, and [onEnd] once, after a run that
///   succeeded.
///
/// Errors:
///
/// - An [AiApiCallError] that is retryable, such as a 429, is tried again up to
///   [maxRetries] times. Then it becomes an [AiRetryError].
/// - A tool that throws does not end the run. The model reads the error text.
///   Only a [TimeoutException] or an [AiOperationCancelledError] from a tool
///   ends the run.
/// - [abortSignal] ends the run with an [AiOperationCancelledError], and
///   [timeout] with a [TimeoutException].
/// - An answer that does not fit [output] throws an [AiNoObjectGeneratedError].
Future<GenerateTextResult<TOutput>> generateText<TOutput>({
  required LanguageModelV4 model,
  String? instructions,
  String? system,
  String? prompt,
  List<ModelMessage>? messages,
  int? maxOutputTokens,
  double? temperature,
  double? topP,
  int? topK,
  double? presencePenalty,
  double? frequencyPenalty,
  List<String> stopSequences = const [],
  int? seed,
  Map<String, String>? headers,
  int maxRetries = 2,
  List<String> activeToolNames = const [],
  ProviderOptions? providerOptions,
  LanguageModelV4Reasoning reasoning = LanguageModelV4Reasoning.providerDefault,
  Output<TOutput>? output,
  ToolSet tools = const {},
  ToolApprovalPolicy? approvalPolicy,
  ToolApprovalPolicySelector? approvalPolicyFor,
  String approvalPolicyRevision = 'default',
  List<LanguageModelV4ProviderDefinedTool> providerDefinedTools = const [],
  int maxSteps = 1,
  int maxToolConcurrency = 1,
  bool stopOnToolWithoutExecute = false,
  List<StopCondition> stopConditions = const [],
  Object? stopWhen, // StopCondition | List<StopCondition>
  LanguageModelV4ToolChoice? toolChoice,
  List<LanguageModelV4ToolApprovalResponse> toolApprovalResponses = const [],
  CancellationToken? abortSignal,
  TimeoutConfiguration? timeout,
  Map<String, Object?>? runtimeContext,
  Object? generationContext,
  bool allowSystemInMessages = false,
  GenerateTextOnStepEnd? onStepEnd,
  GenerateTextOnEnd<TOutput>? onEnd,
  GenerateTextExperimentalOnStart? onStart,
  GenerateTextExperimentalOnStepStart? onStepStart,
  GenerateTextExperimentalOnToolCallStart? onToolExecutionStart,
  GenerateTextExperimentalOnToolCallFinish? onToolExecutionEnd,
  GenerateTextOnStepFinish? onStepFinish,
  GenerateTextOnFinish<TOutput>? onFinish,
  GenerateTextPrepareStep? prepareStep,
  GenerateTextExperimentalOnStart? experimentalOnStart,
  GenerateTextExperimentalOnStepStart? experimentalOnStepStart,
  GenerateTextExperimentalOnToolCallStart? experimentalOnToolCallStart,
  GenerateTextExperimentalOnToolCallFinish? experimentalOnToolCallFinish,
  TelemetrySettings? telemetry,
  BodyInclusionPolicy bodyInclusion = const BodyInclusionPolicy.none(),
}) async {
  if (maxToolConcurrency < 1) {
    throw ArgumentError.value(
      maxToolConcurrency,
      'maxToolConcurrency',
      'must be positive',
    );
  }
  final telemetrySpan = startTelemetrySpan(
    telemetry,
    spanName: 'ai.generateText',
    attributes: {
      AiTelemetryKeys.modelProvider: model.provider,
      AiTelemetryKeys.modelId: model.modelId,
      if (telemetry?.captureInputs == true && prompt != null)
        'ai.prompt': prompt,
    },
  );
  final scope = OperationScope(
    abortSignal: abortSignal,
    timeout: timeout?.total,
  );
  final metricStopwatch = Stopwatch()..start();
  var retryCount = 0;
  var metricProvider = model.provider;
  var metricModelId = model.modelId;
  void recordMetric(
    String name,
    num value, {
    Map<String, TelemetryAttributeValue> attributes = const {},
  }) {
    recordTelemetryMetric(
      telemetry,
      TelemetryMetric(
        name: name,
        value: value,
        attributes: {
          AiTelemetryKeys.modelProvider: metricProvider,
          AiTelemetryKeys.modelId: metricModelId,
          AiTelemetryKeys.operation: 'generateText',
          ...attributes,
        },
      ),
    );
  }

  try {
    final overallStopwatch = Stopwatch()..start();
    final outputSpec = output ?? (Output.text() as Output<TOutput>);
    final responseMessages = <LanguageModelV4Message>[];
    var normalizedMessages = <LanguageModelV4Message>[
      if (prompt != null)
        LanguageModelV4Message(
          role: LanguageModelV4Role.user,
          content: [LanguageModelV4TextPart(text: prompt)],
        ),
      ...?messages?.map(toLanguageModelMessage),
    ];

    rejectSystemMessages(
      messages ?? const [],
      allowSystemInMessages: allowSystemInMessages,
    );

    var currentInstructions = instructions ?? system;
    final initialInstructions = currentInstructions;
    final approvalById = indexApprovalResponses(toolApprovalResponses);

    safeInvoke(
      () => (onStart ?? experimentalOnStart)?.call(
        GenerateTextExperimentalStartEvent(
          model: model,
          system: buildOutputSystemInstruction(currentInstructions, outputSpec),
          instructions: currentInstructions,
          prompt: prompt,
          messages: List.unmodifiable(normalizedMessages),
          runtimeContext: runtimeContext,
          generationContext: generationContext,
        ),
      ),
    );

    final steps = <GenerateTextStep>[];
    var lastContent = <LanguageModelV4ContentPart>[];
    List<LanguageModelV4Message>? firstRequestMessages;
    LanguageModelV4GenerateResult? lastResponse;

    final allStopConditions = resolveStopConditions(stopWhen, stopConditions);
    final totalSteps = resolveStepBudget(
      hasTools: tools.isNotEmpty,
      stopWhen: stopWhen,
      maxSteps: maxSteps,
    );

    for (var stepNumber = 0; stepNumber < totalSteps; stepNumber++) {
      final responseMessageStart = responseMessages.length;
      throwIfCancelled(scope.signal);
      final prepareResult = await scope.run(
        () async => prepareStep?.call(
          GenerateTextPrepareStepContext(
            model: model,
            stepNumber: stepNumber,
            steps: List.unmodifiable(steps),
            messages: List.unmodifiable(normalizedMessages),
            stopConditions: allStopConditions,
            instructions: currentInstructions,
            runtimeContext: runtimeContext,
            generationContext: generationContext,
          ),
        ),
        raceCancellation: true,
      );

      if (prepareResult?.instructions case final override?) {
        currentInstructions = override;
      }

      final stepModel = prepareResult?.model ?? model;
      metricProvider = stepModel.provider;
      metricModelId = stepModel.modelId;
      final stepToolChoice = prepareResult?.toolChoice ?? toolChoice;
      final stepMessages = prepareResult?.messages ?? normalizedMessages;
      if (!allowSystemInMessages &&
          stepMessages.any(
            (message) => message.role == LanguageModelV4Role.system,
          )) {
        throw ArgumentError(
          'System-role messages are rejected by default. Set '
          'allowSystemInMessages: true for trusted legacy histories.',
        );
      }
      firstRequestMessages ??= List<LanguageModelV4Message>.from(stepMessages);
      final stepProviderOptions =
          prepareResult?.providerOptions ?? providerOptions;
      final activeTools = selectActiveTools(
        tools,
        prepareResult?.activeTools ??
            (activeToolNames.isNotEmpty ? activeToolNames : null),
      );
      final toolSelection = resolveToolSelection(
        tools: activeTools,
        toolChoice: stepToolChoice,
      );

      safeInvoke(
        () => (onStepStart ?? experimentalOnStepStart)?.call(
          GenerateTextExperimentalStepStartEvent(
            stepNumber: stepNumber,
            model: stepModel,
            messages: List.unmodifiable(stepMessages),
            steps: List.unmodifiable(steps),
            instructions: currentInstructions,
            generationContext: generationContext,
          ),
        ),
      );

      final callOptions = LanguageModelV4CallOptions(
        prompt: LanguageModelV4Prompt(
          system: buildOutputSystemInstruction(currentInstructions, outputSpec),
          messages: stepMessages,
        ),
        tools: [
          ...toolSelection.exposedTools.entries.map(
            (entry) => LanguageModelV4FunctionTool(
              name: entry.key,
              description: entry.value.description,
              inputSchema: entry.value.inputSchema.jsonSchema,
              strict: entry.value.strict,
              inputExamples: entry.value.inputExamples
                  .map((example) => example.input)
                  .toList(),
            ),
          ),
          ...providerDefinedTools,
        ],
        toolChoice: toolSelection.toolChoice,
        maxOutputTokens: maxOutputTokens,
        temperature: temperature,
        topP: topP,
        topK: topK,
        presencePenalty: presencePenalty,
        frequencyPenalty: frequencyPenalty,
        stopSequences: stopSequences,
        seed: seed,
        headers: headers,
        providerOptions: stepProviderOptions,
        responseFormat: buildResponseFormat(outputSpec),
        abortSignal: scope.signal,
        reasoning: reasoning,
      );
      final response = await scope.run(
        () => withRetry(
          maxRetries: maxRetries,
          totalTimeout: remainingTimeout(
            timeout: timeout?.total,
            elapsed: overallStopwatch.elapsed,
          ),
          stepTimeout: timeout?.step,
          abortSignal: scope.signal,
          onRetry: () => retryCount++,
          fn: (attemptTimeout) {
            final call = stepModel.doGenerate(callOptions);
            unawaited(call.then((_) {}, onError: (_) {}));
            if (attemptTimeout == null) return call;
            return call.timeout(
              attemptTimeout,
              onTimeout: () {
                scheduleMicrotask(scope.signal.cancel);
                throw TimeoutException('Model step timed out.', attemptTimeout);
              },
            );
          },
        ),
      );

      validateToolChoiceForCalls(
        toolCalls: response.content.whereType<LanguageModelV4ToolCallPart>(),
        tools: toolSelection.exposedTools,
        toolChoice: toolSelection.toolChoice,
        stepNumber: stepNumber,
      );

      lastResponse = response;
      final toolCalls = response.content
          .whereType<LanguageModelV4ToolCallPart>();
      final providerToolResults = response.content
          .whereType<LanguageModelV4ToolResultPart>()
          .toList(growable: false);
      final toolResults = <LanguageModelV4ToolResultPart>[];
      final approvalRequests = <LanguageModelV4ToolApprovalRequestPart>[];
      final stepContent = <LanguageModelV4ContentPart>[...response.content];
      var leftToApp = false;

      normalizedMessages = [
        ...stepMessages,
        LanguageModelV4Message(
          role: LanguageModelV4Role.assistant,
          content: stepContent,
        ),
      ];
      responseMessages.add(normalizedMessages.last);

      if (toolCalls.isNotEmpty) {
        final executableCalls = toolCalls
            .where((call) => !isProviderExecutedToolCall(call))
            .toList(growable: false);
        final executions = await scope.run(
          () => executeToolCallsBounded(
            calls: executableCalls,
            maxConcurrency: maxToolConcurrency,
            abortSignal: scope.signal,
            execute: (call) => executeToolCall(
              tools: toolSelection.exposedTools,
              call: call,
              messages: normalizedMessages,
              approvalById: approvalById,
              abortSignal: scope.signal,
              timeout: minTimeout(
                remainingTimeout(
                  timeout: timeout?.total,
                  elapsed: overallStopwatch.elapsed,
                ),
                timeout?.toolTimeoutFor(call.toolName),
              ),
              approvalPolicy:
                  approvalPolicyFor?.call(call.toolName, call.input) ??
                  approvalPolicy,
              policyRevision: approvalPolicyRevision,
              generationContext: generationContext ?? runtimeContext,
              runtimeContext: runtimeContext,
              requireExactApprovalBinding: true,
              leaveToAppWithoutExecutor: stopOnToolWithoutExecute,
              onToolCallStart:
                  onToolExecutionStart ?? experimentalOnToolCallStart,
              onToolCallFinish:
                  onToolExecutionEnd ?? experimentalOnToolCallFinish,
            ),
          ),
        );
        for (final execution in executions) {
          if (execution.approvalRequest != null) {
            approvalRequests.add(execution.approvalRequest!);
            stepContent.add(execution.approvalRequest!);
          }
          leftToApp |= execution.isLeftToApp;
          if (execution.toolResult != null) {
            toolResults.add(execution.toolResult!);
          }
        }
      }

      if (toolResults.isNotEmpty) {
        normalizedMessages = [
          ...normalizedMessages,
          LanguageModelV4Message(
            role: LanguageModelV4Role.tool,
            content: toolResults,
          ),
        ];
        responseMessages.add(normalizedMessages.last);
      }

      final stepText = _contentToText(stepContent);
      final publicResponse = _bodyFilteredResult(response, bodyInclusion);
      final step = GenerateTextStep(
        stepNumber: stepNumber,
        content: [...stepContent, ...toolResults],
        toolCalls: toolCalls.toList(),
        toolResults: [...providerToolResults, ...toolResults],
        toolApprovalRequests: approvalRequests,
        response: publicResponse,
        responseMessages: List.unmodifiable(
          responseMessages.skip(responseMessageStart),
        ),
        text: stepText,
        finishReason: response.finishReason,
        usage: response.usage,
      );
      steps.add(step);

      safeInvoke(
        () => (onStepEnd ?? onStepFinish)?.call(
          GenerateTextStepFinishEvent(
            stepNumber: stepNumber,
            text: stepText,
            toolCalls: step.toolCalls,
            toolResults: step.toolResults,
            finishReason: step.finishReason,
            usage: step.usage,
          ),
        ),
      );

      lastContent = stepContent;
      final snapshot = StepSnapshot(
        stepCount: stepNumber + 1,
        toolCallNames: toolCalls.map((call) => call.toolName).toList(),
        finishReason: response.finishReason,
      );
      final shouldStop = shouldStopAfterStep(
        toolResultsEmpty:
            toolResults.isEmpty &&
            !(providerToolResults.isNotEmpty &&
                response.finishReason == LanguageModelV4FinishReason.toolCalls),
        hasApprovalRequests: approvalRequests.isNotEmpty,
        snapshot: snapshot,
        conditions: allStopConditions,
      );
      if (shouldStop || leftToApp) {
        break;
      }
    }

    final text = _contentToText(lastContent);
    throwIfCancelled(scope.signal);
    scope.checkDeadline();
    final parsedOutput = parseOutputWithNoObjectError(
      output: outputSpec,
      text: text,
      usage: lastResponse?.usage,
      response: filterResponseMetadata(lastResponse?.response, bodyInclusion),
    );
    scope.checkDeadline();
    final totalUsage = sumUsage(steps.map((step) => step.usage));
    final aggregateContent = steps
        .expand((step) => step.content)
        .toList(growable: false);
    final aggregateToolCalls = steps
        .expand((step) => step.toolCalls)
        .toList(growable: false);
    final aggregateToolResults = steps
        .expand((step) => step.toolResults)
        .toList(growable: false);
    final aggregateSources = steps
        .expand((step) => step.sources)
        .toList(growable: false);
    final aggregateFiles = steps
        .expand((step) => step.files)
        .toList(growable: false);
    final aggregateWarnings = steps
        .expand((step) => step.warnings)
        .toList(growable: false);
    final request = GenerateTextRequest(
      system: buildOutputSystemInstruction(initialInstructions, outputSpec),
      instructions: initialInstructions,
      messages: List.unmodifiable(firstRequestMessages ?? normalizedMessages),
      body: bodyInclusion.requestBody ? lastResponse?.request?.body : null,
    );
    final responseInfo = GenerateTextResponse(
      messages: List.unmodifiable(responseMessages),
      body: bodyInclusion.responseBody ? lastResponse?.response?.body : null,
      metadata: filterResponseMetadata(lastResponse?.response, bodyInclusion),
    );

    final result = GenerateTextResult<TOutput>(
      text: text,
      output: parsedOutput,
      content: List.unmodifiable(aggregateContent),
      toolCalls: List.unmodifiable(aggregateToolCalls),
      toolResults: List.unmodifiable(aggregateToolResults),
      toolApprovalRequests: List.unmodifiable(
        aggregateContent.whereType<LanguageModelV4ToolApprovalRequestPart>(),
      ),
      steps: steps,
      sources: List.unmodifiable(aggregateSources),
      documentSources: List.unmodifiable(
        steps.expand((step) => step.documentSources),
      ),
      files: List.unmodifiable(aggregateFiles),
      reasoningFiles: List.unmodifiable(
        steps.expand((step) => step.reasoningFiles),
      ),
      reasoning: List.unmodifiable(
        lastContent.whereType<LanguageModelV4ReasoningPart>(),
      ),
      reasoningText: lastContent
          .where(
            (part) =>
                part is LanguageModelV4ReasoningPart ||
                part is LanguageModelV4RedactedReasoningPart,
          )
          .map(
            (part) =>
                part is LanguageModelV4ReasoningPart ? part.text : '[REDACTED]',
          )
          .join(),
      requestMessages: List.unmodifiable(
        firstRequestMessages ?? normalizedMessages,
      ),
      responseMessages: List.unmodifiable(responseMessages),
      request: request,
      responseInfo: responseInfo,
      response: lastResponse == null
          ? null
          : _bodyFilteredResult(lastResponse, bodyInclusion),
      usage: totalUsage,
      totalUsage: totalUsage,
      finishReason: lastResponse?.finishReason,
      rawFinishReason: lastResponse?.rawFinishReason,
      warnings: List.unmodifiable(aggregateWarnings),
      providerMetadata: lastResponse?.providerMetadata,
    );

    safeInvoke(
      () => (onEnd ?? onFinish)?.call(
        GenerateTextFinishEvent<TOutput>(
          text: result.text,
          output: result.output,
          steps: List.unmodifiable(result.steps),
          usage: result.usage,
          totalUsage: result.totalUsage,
          finishReason: result.finishReason,
          response: result.responseInfo,
        ),
      ),
    );
    throwIfCancelled(scope.signal);
    scope.checkDeadline();

    telemetrySpan
      ..setAttribute(
        AiTelemetryKeys.promptTokens,
        result.totalUsage?.inputTokens.total,
      )
      ..setAttribute(
        AiTelemetryKeys.completionTokens,
        result.totalUsage?.outputTokens.total,
      );
    telemetrySpan
      ..setAttribute(AiTelemetryKeys.stepCount, result.steps.length)
      ..setAttribute('ai.finishReason', result.finishReason?.name ?? 'unknown')
      ..end();
    recordMetric(
      AiTelemetryMetrics.totalMs,
      metricStopwatch.elapsedMicroseconds / 1000,
      attributes: {AiTelemetryKeys.operationStatus: 'success'},
    );
    recordMetric(AiTelemetryMetrics.stepCount, result.steps.length);
    recordMetric(AiTelemetryMetrics.toolCount, result.toolCalls.length);
    recordMetric(AiTelemetryMetrics.retryCount, retryCount);
    recordMetric(
      AiTelemetryMetrics.usageKnown,
      result.totalUsage == null ? 0 : 1,
    );
    recordMetric(AiTelemetryMetrics.success, 1);

    return result;
  } catch (e, st) {
    final filtered = filterBodyBearingError(e, bodyInclusion);
    final cancelled = isCallerCancellation(abortSignal);
    recordMetric(
      AiTelemetryMetrics.totalMs,
      metricStopwatch.elapsedMicroseconds / 1000,
      attributes: {
        AiTelemetryKeys.operationStatus: cancelled ? 'cancelled' : 'failure',
      },
    );
    recordMetric(
      cancelled ? AiTelemetryMetrics.cancelled : AiTelemetryMetrics.failure,
      1,
    );
    telemetrySpan
      ..recordException(filtered, stackTrace: st)
      ..end(error: filtered);
    Error.throwWithStackTrace(filtered, st);
  } finally {
    scope.close();
  }
}

LanguageModelV4GenerateResult _bodyFilteredResult(
  LanguageModelV4GenerateResult result,
  BodyInclusionPolicy policy,
) => LanguageModelV4GenerateResult(
  content: result.content,
  finishReason: result.finishReason,
  rawFinishReason: result.rawFinishReason,
  usage: result.usage,
  warnings: result.warnings,
  request: result.request == null
      ? null
      : LanguageModelV4RequestMetadata(
          body: policy.requestBody ? result.request!.body : null,
        ),
  response: result.response == null
      ? null
      : LanguageModelV4ResponseMetadata(
          id: result.response!.id,
          modelId: result.response!.modelId,
          timestamp: result.response!.timestamp,
          headers: result.response!.headers,
          body: policy.responseBody ? result.response!.body : null,
        ),
  providerMetadata: result.providerMetadata,
);

String _contentToText(List<LanguageModelV4ContentPart> content) {
  return content.whereType<LanguageModelV4TextPart>().map((p) => p.text).join();
}
