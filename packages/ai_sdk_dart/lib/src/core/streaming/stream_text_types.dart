import 'dart:async';

import 'package:ai_sdk_provider/ai_sdk_provider.dart';

import '../generate_text.dart';

/// Called for each piece of the answer, at the time it arrives.
///
/// An error that it throws ends the run.
typedef StreamTextOnChunk = void Function(StreamTextChunk chunk);

/// Called once, when the run fails, is cancelled or times out.
///
/// An error that it throws is ignored.
typedef StreamTextOnError = void Function(Object error);

/// Called once, when a run has succeeded. A run that fails calls `onError`
/// instead.
///
/// An error that it throws is ignored.
typedef StreamTextOnFinish<TOutput> =
    void Function(StreamTextFinishEvent<TOutput> event);

/// The type of `onEnd`, the newer name of `onFinish`. When you pass both, only
/// `onEnd` is called.
typedef StreamTextOnEnd<TOutput> = StreamTextOnFinish<TOutput>;

/// The type of `onStepEnd`, the newer name of `onStepFinish`. When you pass
/// both, only `onStepEnd` is called.
typedef StreamTextOnStepEnd = GenerateTextOnStepFinish;

/// Called when your `abortSignal` cancels a run that has not ended.
///
/// A timeout does not call it. `onError` is called for both.
typedef StreamTextOnAbort = void Function();

/// Called when the model starts to write the input of a tool call.
///
/// An error that it throws ends the run.
typedef StreamTextOnInputStart =
    void Function(StreamTextToolInputStartEvent event);

/// Called for each piece of the input of a tool call.
///
/// An error that it throws ends the run.
typedef StreamTextOnInputDelta =
    void Function(StreamTextToolInputDeltaEvent event);

/// Called when the input of a tool call is complete, before the tool runs.
///
/// An error that it throws ends the run.
typedef StreamTextOnInputAvailable =
    void Function(StreamTextToolInputEndEvent event);

/// Turns one text delta of the model into the deltas that the app gets.
///
/// The result replaces the text everywhere, also in `text` and in the history.
/// The next delta waits until the returned stream is done.
typedef StreamTextTransform = Stream<String> Function(String delta);

/// Splits the model's text into small pieces, so that it appears more evenly.
///
/// Pass it to [streamText] as `experimentalTransform`:
///
/// ```dart
/// final result = await streamText(
///   model: model,
///   prompt: 'Tell me a story.',
///   experimentalTransform: smoothStream(chunkSize: 4, delayInMs: 10),
/// );
/// ```
///
/// A delta longer than [chunkSize] UTF-16 code units is cut, even inside a word
/// or an emoji. Short deltas are not joined. With a [chunkSize] of 0 or less,
/// nothing changes. [delayInMs] is the time between two pieces of the same
/// delta, so it makes the whole run longer.
StreamTextTransform smoothStream({int chunkSize = 12, int delayInMs = 0}) {
  if (chunkSize <= 0) {
    return (delta) => Stream.value(delta);
  }
  return (delta) async* {
    if (delta.isEmpty) return;
    var first = true;
    for (var i = 0; i < delta.length; i += chunkSize) {
      if (!first && delayInMs > 0) {
        await Future<void>.delayed(Duration(milliseconds: delayInMs));
      }
      final end = (i + chunkSize) > delta.length ? delta.length : i + chunkSize;
      yield delta.substring(i, end);
      first = false;
    }
  };
}

/// One piece of a streamed answer, for the `onChunk` callback of [streamText].
///
/// [StreamTextResult.stream] has more kinds of events, such as the start and
/// end of a step.
sealed class StreamTextChunk {
  /// For the subclasses.
  const StreamTextChunk();
}

/// A piece of the answer's text.
class StreamTextTextChunk extends StreamTextChunk {
  /// Creates a chunk. The SDK makes these; create one yourself only in a test.
  const StreamTextTextChunk({required this.id, required this.text});

  /// The text block that the piece belongs to. One step can have several.
  final String id;

  /// The new text only, after `experimentalTransform`.
  final String text;
}

/// A piece of the model's reasoning.
class StreamTextReasoningChunk extends StreamTextChunk {
  /// Creates a chunk. The SDK makes these; create one yourself only in a test.
  const StreamTextReasoningChunk({required this.delta});

  /// The new text only.
  final String delta;
}

/// A complete tool call, before the tool runs.
class StreamTextToolCallChunk extends StreamTextChunk {
  /// Creates a chunk. The SDK makes these; create one yourself only in a test.
  const StreamTextToolCallChunk({required this.toolCall});

  /// The call, with its whole input.
  final LanguageModelV4ToolCallPart toolCall;
}

/// The result of a tool, from your code or from the provider.
class StreamTextToolResultChunk extends StreamTextChunk {
  /// Creates a chunk. The SDK makes these; create one yourself only in a test.
  const StreamTextToolResultChunk({
    required this.toolResult,
    required this.preliminary,
  });

  /// The result as the model reads it.
  final LanguageModelV4ToolResultPart toolResult;

  /// Whether a newer result follows. A tool that returns a [Stream] gives one
  /// for each value but the last.
  final bool preliminary;
}

/// A chunk as the provider sent it. It comes only with `includeRawChunks` or
/// [BodyInclusionPolicy.rawChunks].
class StreamTextRawChunk extends StreamTextChunk {
  /// Creates a chunk. The SDK makes these; create one yourself only in a test.
  const StreamTextRawChunk({required this.rawValue});

  /// The provider's data. Its form can change without notice.
  final Object? rawValue;
}

/// A web source that the model cites.
class StreamTextSourceChunk extends StreamTextChunk {
  /// Creates a chunk. The SDK makes these; create one yourself only in a test.
  const StreamTextSourceChunk({required this.source});

  /// The source, with its URL.
  final LanguageModelV4SourcePart source;
}

/// A document that the model cites.
class StreamTextDocumentSourceChunk extends StreamTextChunk {
  /// Creates a chunk. The SDK makes these; create one yourself only in a test.
  const StreamTextDocumentSourceChunk({required this.source});

  /// The document, with its title and media type.
  final LanguageModelV4DocumentSourcePart source;
}

/// A file that the model made, such as an image.
class StreamTextFileChunk extends StreamTextChunk {
  /// Creates a chunk. The SDK makes these; create one yourself only in a test.
  const StreamTextFileChunk({required this.file});

  /// The whole file.
  final LanguageModelV4FilePart file;
}

/// A file that belongs to the model's reasoning, not to its answer.
class StreamTextReasoningFileChunk extends StreamTextChunk {
  /// Creates a chunk. The SDK makes these; create one yourself only in a test.
  const StreamTextReasoningFileChunk({required this.file});

  /// The whole file.
  final LanguageModelV4ReasoningFilePart file;
}

/// The model starts to write the input of a tool call.
class StreamTextToolInputStartChunk extends StreamTextChunk {
  /// Creates a chunk. The SDK makes these; create one yourself only in a test.
  const StreamTextToolInputStartChunk({
    required this.toolCallId,
    required this.toolName,
  });

  /// The id of the call. The later chunks and the result have the same one.
  final String toolCallId;

  /// The key of the tool in `tools`.
  final String toolName;
}

/// A piece of the input of a tool call.
class StreamTextToolInputDeltaChunk extends StreamTextChunk {
  /// Creates a chunk. The SDK makes these; create one yourself only in a test.
  const StreamTextToolInputDeltaChunk({
    required this.toolCallId,
    required this.toolName,
    required this.delta,
    required this.inputBuffer,
  });

  /// The id of the call.
  final String toolCallId;

  /// The key of the tool, or an empty string when the provider did not announce
  /// the call first.
  final String toolName;

  /// The new JSON text only.
  final String delta;

  /// All JSON text of the input so far. It is usually not valid JSON yet.
  final String inputBuffer;
}

/// The tokens of one step, when the model has finished it.
class StreamTextUsageChunk extends StreamTextChunk {
  /// Creates a chunk. The SDK makes these; create one yourself only in a test.
  const StreamTextUsageChunk({required this.usage});

  /// The tokens of this step, not of the whole run.
  final LanguageModelV4Usage usage;
}

/// One event of [StreamTextResult.stream].
///
/// A run starts with a [StreamTextStartEvent] and ends with a
/// [StreamTextFinishEvent] or a [StreamTextErrorEvent]. Between them, each step
/// starts with a [StreamTextStartStepEvent] and ends with a
/// [StreamTextFinishStepEvent].
sealed class StreamTextEvent {
  /// For the subclasses.
  const StreamTextEvent();
}

/// The run has started. It comes once, before the first step.
class StreamTextStartEvent extends StreamTextEvent {
  /// Creates an event. The SDK makes these; create one yourself only in a test.
  const StreamTextStartEvent();
}

/// A step starts. It comes before `prepareStep` runs and before the model is
/// called.
class StreamTextStartStepEvent extends StreamTextEvent {
  /// Creates an event. The SDK makes these; create one yourself only in a test.
  const StreamTextStartStepEvent({required this.stepNumber});

  /// The number of the step. The first step is 0.
  final int stepNumber;
}

/// A block of text starts.
class StreamTextTextStartEvent extends StreamTextEvent {
  /// Creates an event. The SDK makes these; create one yourself only in a test.
  const StreamTextTextStartEvent({required this.id, this.providerMetadata});

  /// The id of the block. Blocks can overlap, so match their events by it.
  final String id;

  /// Data that only this provider sends, by provider name, or null.
  final ProviderMetadata? providerMetadata;
}

/// A piece of a text block.
class StreamTextTextDeltaEvent extends StreamTextEvent {
  /// Creates an event. The SDK makes these; create one yourself only in a test.
  const StreamTextTextDeltaEvent({
    required this.id,
    required this.delta,
    this.providerMetadata,
  });

  /// The id of the block.
  final String id;

  /// The new text only, after `experimentalTransform`.
  final String delta;

  /// Data that only this provider sends, by provider name, or null.
  final ProviderMetadata? providerMetadata;
}

/// A block of text is complete.
class StreamTextTextEndEvent extends StreamTextEvent {
  /// Creates an event. The SDK makes these; create one yourself only in a test.
  const StreamTextTextEndEvent({required this.id, this.providerMetadata});

  /// The id of the block.
  final String id;

  /// Data that only this provider sends, by provider name, or null.
  final ProviderMetadata? providerMetadata;
}

/// A block of reasoning starts.
class StreamTextReasoningStartEvent extends StreamTextEvent {
  /// Creates an event. The SDK makes these; create one yourself only in a test.
  const StreamTextReasoningStartEvent({
    required this.id,
    this.providerMetadata,
  });

  /// The id of the block.
  final String id;

  /// Data that only this provider sends, by provider name, or null.
  final ProviderMetadata? providerMetadata;
}

/// A piece of a reasoning block.
class StreamTextReasoningDeltaEvent extends StreamTextEvent {
  /// Creates an event. The SDK makes these; create one yourself only in a test.
  const StreamTextReasoningDeltaEvent({
    required this.id,
    required this.delta,
    this.providerMetadata,
  });

  /// The id of the block.
  final String id;

  /// The new text only.
  final String delta;

  /// Data that only this provider sends, by provider name, or null.
  final ProviderMetadata? providerMetadata;
}

/// A block of reasoning is complete.
class StreamTextReasoningEndEvent extends StreamTextEvent {
  /// Creates an event. The SDK makes these; create one yourself only in a test.
  const StreamTextReasoningEndEvent({
    required this.id,
    this.providerMetadata,
    this.signature,
  });

  /// The id of the block.
  final String id;

  /// Data that only this provider sends, by provider name, or null.
  final ProviderMetadata? providerMetadata;

  /// The provider's proof that the reasoning is its own, or null. Keep it when
  /// you store the message: some providers refuse the reasoning without it.
  final String? signature;
}

/// The model cites a web source.
class StreamTextSourceEvent extends StreamTextEvent {
  /// Creates an event. The SDK makes these; create one yourself only in a test.
  const StreamTextSourceEvent({required this.source});

  /// The source, with its URL.
  final LanguageModelV4SourcePart source;
}

/// The model cites a document.
class StreamTextDocumentSourceEvent extends StreamTextEvent {
  /// Creates an event. The SDK makes these; create one yourself only in a test.
  const StreamTextDocumentSourceEvent({required this.source});

  /// The document, with its title and media type.
  final LanguageModelV4DocumentSourcePart source;
}

/// The model made a file, such as an image.
class StreamTextFileEvent extends StreamTextEvent {
  /// Creates an event. The SDK makes these; create one yourself only in a test.
  const StreamTextFileEvent({required this.file});

  /// The whole file.
  final LanguageModelV4FilePart file;
}

/// A file that belongs to the model's reasoning, not to its answer.
class StreamTextReasoningFileEvent extends StreamTextEvent {
  /// Creates an event. The SDK makes these; create one yourself only in a test.
  const StreamTextReasoningFileEvent({required this.file});

  /// The whole file.
  final LanguageModelV4ReasoningFilePart file;
}

/// A provider item that the SDK does not read. It stays in the history, so that
/// the provider gets it back in the next request.
class StreamTextOpaqueEvent extends StreamTextEvent {
  /// Creates an event. The SDK makes these; create one yourself only in a test.
  const StreamTextOpaqueEvent({required this.opaque});

  /// The provider's item.
  final LanguageModelV4OpaquePart opaque;
}

/// The model starts to write the input of a tool call.
class StreamTextToolInputStartEvent extends StreamTextEvent {
  /// Creates an event. The SDK makes these; create one yourself only in a test.
  const StreamTextToolInputStartEvent({
    required this.toolCallId,
    required this.toolName,
  });

  /// The id of the call. The later events and the result have the same one.
  final String toolCallId;

  /// The key of the tool in `tools`.
  final String toolName;
}

/// A piece of the input of a tool call.
class StreamTextToolInputDeltaEvent extends StreamTextEvent {
  /// Creates an event. The SDK makes these; create one yourself only in a test.
  const StreamTextToolInputDeltaEvent({
    required this.toolCallId,
    required this.toolName,
    required this.delta,
    required this.inputBuffer,
  });

  /// The id of the call.
  final String toolCallId;

  /// The key of the tool, or an empty string when the provider did not announce
  /// the call first.
  final String toolName;

  /// The new JSON text only.
  final String delta;

  /// All JSON text of the input so far. It is usually not valid JSON yet.
  final String inputBuffer;
}

/// The input of a tool call is complete. The tool has not run yet, and the
/// input has not been checked against its schema.
class StreamTextToolInputEndEvent extends StreamTextEvent {
  /// Creates an event. The SDK makes these; create one yourself only in a test.
  const StreamTextToolInputEndEvent({
    required this.toolCallId,
    required this.toolName,
    required this.input,
    required this.inputBuffer,
  });

  /// The id of the call.
  final String toolCallId;

  /// The key of the tool, or an empty string when the provider did not announce
  /// the call first.
  final String toolName;

  /// The decoded JSON of [inputBuffer]. An empty map when there was no text,
  /// and the text itself when it is not valid JSON.
  final Object input;

  /// The JSON text as the model wrote it.
  final String inputBuffer;
}

/// A tool has a result, from your code or from the provider.
///
/// A failed or denied call has one too, with `isError` true. A
/// [StreamTextToolErrorEvent] follows it.
class StreamTextToolResultEvent extends StreamTextEvent {
  /// Creates an event. The SDK makes these; create one yourself only in a test.
  const StreamTextToolResultEvent({
    required this.toolResult,
    required this.preliminary,
  });

  /// The result as the model reads it.
  final LanguageModelV4ToolResultPart toolResult;

  /// Whether a newer result follows. A tool that returns a [Stream] gives one
  /// for each value but the last.
  final bool preliminary;
}

/// One of your tools failed, or the user denied its call. The run goes on, and
/// the model reads the error.
///
/// A tool that times out or is cancelled ends the run with a
/// [StreamTextErrorEvent] instead.
class StreamTextToolErrorEvent extends StreamTextEvent {
  /// Creates an event. The SDK makes these; create one yourself only in a test.
  const StreamTextToolErrorEvent({
    required this.toolCallId,
    required this.toolName,
    required this.error,
  });

  /// The id of the call.
  final String toolCallId;

  /// The key of the tool in `tools`.
  final String toolName;

  /// The error, or a text when the user denied the call or the tool has no
  /// `execute`.
  final Object error;
}

/// A chunk as the provider sent it. It comes only with `includeRawChunks` or
/// [BodyInclusionPolicy.rawChunks].
class StreamTextRawEvent extends StreamTextEvent {
  /// Creates an event. The SDK makes these; create one yourself only in a test.
  const StreamTextRawEvent({required this.rawValue});

  /// The provider's data. Its form can change without notice.
  final Object? rawValue;
}

/// The run failed, was cancelled or timed out. It is the last event, and the
/// stream then gives the same error.
class StreamTextErrorEvent extends StreamTextEvent {
  /// Creates an event. The SDK makes these; create one yourself only in a test.
  const StreamTextErrorEvent({required this.error});

  /// What went wrong. An [AiOperationCancelledError] when the run was
  /// cancelled.
  final Object error;
}

/// A step has ended, and its tools have run.
class StreamTextFinishStepEvent extends StreamTextEvent {
  /// Creates an event. The SDK makes these; create one yourself only in a test.
  const StreamTextFinishStepEvent({required this.step});

  /// The text, calls, results and tokens of the step.
  final GenerateTextStepFinishEvent step;
}

/// The model has finished a step. The step's tools have not run yet.
class StreamTextUsageEvent extends StreamTextEvent {
  /// Creates an event. The SDK makes these; create one yourself only in a test.
  const StreamTextUsageEvent({required this.usage});

  /// The tokens of this step, not of the whole run.
  final LanguageModelV4Usage usage;
}

/// The run has succeeded. It is the last event, and `onFinish` gets the same
/// object.
class StreamTextFinishEvent<TOutput> extends StreamTextEvent {
  /// Creates an event. The SDK makes these; create one yourself only in a test.
  const StreamTextFinishEvent({
    required this.text,
    required this.output,
    required this.finishReason,
    required this.steps,
    required this.reasoning,
    required this.reasoningText,
    required this.sources,
    required this.documentSources,
    required this.files,
    required this.reasoningFiles,
    required this.responseMessages,
    required this.request,
    required this.response,
    required this.finalStep,
    this.rawFinishReason,
    this.usage,
    this.totalUsage,
    this.warnings = const [],
    this.providerMetadata,
  });

  /// The text of the last step. The text of earlier steps is in [steps].
  final String text;

  /// The parsed output. With [Output.text], the default, it is [text].
  final TOutput output;

  /// Why the model stopped in the last step.
  final LanguageModelV4FinishReason finishReason;

  /// The provider's own text for [finishReason], or null.
  final String? rawFinishReason;

  /// The same value as [totalUsage]. For the last step alone, read
  /// `finalStep.usage`.
  final LanguageModelV4Usage? usage;

  /// The tokens of all steps together, or null when no step reported them.
  final LanguageModelV4Usage? totalUsage;

  /// Data that only this provider returns, by provider name, from the last
  /// step. Null when there is none.
  final ProviderMetadata? providerMetadata;

  /// All steps, oldest first.
  final List<GenerateTextStep> steps;

  /// The reasoning parts of the last step.
  final List<LanguageModelV4ReasoningPart> reasoning;

  /// The reasoning text of the last step. A part that the provider redacted
  /// shows as `[REDACTED]`.
  final String reasoningText;

  /// The web sources that the model cited, from all steps.
  final List<LanguageModelV4SourcePart> sources;

  /// The documents that the model cited, from all steps.
  final List<LanguageModelV4DocumentSourcePart> documentSources;

  /// The files that the model made, from all steps.
  final List<LanguageModelV4FilePart> files;

  /// The files that belong to the model's reasoning, from all steps.
  final List<LanguageModelV4ReasoningFilePart> reasoningFiles;

  /// The messages that the run added: the model's answers and the tool results.
  /// Add them to your history before the next call.
  final List<LanguageModelV4Message> responseMessages;

  /// What the run sent.
  final GenerateTextRequest request;

  /// The new messages, the body and the metadata of the last response.
  final GenerateTextResponse response;

  /// The last of [steps].
  final GenerateTextStep finalStep;

  /// What the provider package warns about, from all steps, such as a setting
  /// that the model does not support.
  final List<LanguageModelV4Warning> warnings;
}

/// A run of [streamText] that is under way.
///
/// The streams give the answer while it arrives. Listen to them as soon as you
/// have the result: events that nobody hears are lost. You can listen more than
/// once, but a late listener gets only what is still to come. When the run has
/// ended, it gets nothing, or the error of a failed run.
///
/// The futures complete when the whole run has ended. When it fails, is
/// cancelled, or gives an answer that does not fit the `output`, they all
/// complete with the error. You do not have to await them: an error in one that
/// you ignore is not reported as unhandled.
///
/// The run does not wait for a listener and does not stop when you stop
/// listening. To stop it, cancel the `abortSignal`.
class StreamTextResult<TOutput> {
  /// Creates a result. The SDK makes these; create one yourself only in a test.
  const StreamTextResult({
    required this.stream,
    required this.providerStream,
    required this.textStream,
    required this.partialOutputStream,
    required this.elementStream,
    required this.text,
    required this.output,
    required this.content,
    required this.reasoning,
    required this.reasoningText,
    required this.files,
    required this.reasoningFiles,
    required this.sources,
    required this.documentSources,
    required this.toolCalls,
    required this.toolResults,
    required this.finishReason,
    required this.rawFinishReason,
    required this.usage,
    required this.totalUsage,
    required this.warnings,
    required this.steps,
    required this.request,
    required this.response,
    required this.providerMetadata,
    required this.finish,
    required this.finalStep,
  });

  /// The events of the run, from start to end.
  ///
  /// Two things have no event of their own. A complete tool call shows as a
  /// [StreamTextToolInputEndEvent], if the provider streams the input, and is
  /// in [toolCalls] and [providerStream]. A call that waits for approval is in
  /// the `toolApprovalRequests` of its step, in [steps].
  final Stream<StreamTextEvent> stream;

  /// The parts as the provider package gives them, for adapters and to find
  /// faults. They are from before `experimentalTransform`, and without the
  /// results of your tools.
  final Stream<LanguageModelV4StreamPart> providerStream;

  /// Deprecated migration alias for [stream].
  ///
  /// This getter intentionally returns the canonical stream instance. It is
  /// kept as a source migration aid and does not create a second broadcast
  /// subscription or event producer.
  @Deprecated('Use stream instead.')
  Stream<StreamTextEvent> get fullStream => stream;

  /// The new pieces of text of all steps, with nothing between two steps. Join
  /// them to get the whole text.
  final Stream<String> textStream;

  /// The structured output so far, while the model writes it.
  ///
  /// - With [Output.object] and [Output.json], each event is the JSON so far.
  ///   It is not checked, and not converted with your schema. To save work, an
  ///   event comes after 16 characters, then each time that the length has
  ///   doubled, and when the JSON is complete.
  /// - With [Output.array], each event is the list of complete elements,
  ///   converted with your schema.
  /// - With [Output.text] and [Output.choice], there are no events. The same
  ///   goes for an [Output.json] answer that is not an object or a list.
  final Stream<Object?> partialOutputStream;

  /// The elements of an [Output.array], one by one, converted with your schema.
  /// Empty for any other output.
  ///
  /// An element that does not fit the schema is left out here, and [output]
  /// then fails.
  final Stream<Object?> elementStream;

  /// The text of the last step. The text of earlier steps is in [steps].
  final Future<String> text;

  /// The parsed output. With [Output.text], the default, it is [text]. Fails
  /// with an [AiNoObjectGeneratedError] when the answer does not fit.
  final Future<TOutput> output;

  /// The content of all steps in order, with the tool results.
  final Future<List<LanguageModelV4ContentPart>> content;

  /// The reasoning parts of the last step.
  final Future<List<LanguageModelV4ReasoningPart>> reasoning;

  /// The reasoning text of the last step. A part that the provider redacted
  /// shows as `[REDACTED]`.
  final Future<String> reasoningText;

  /// The files that the model made, from all steps.
  final Future<List<LanguageModelV4FilePart>> files;

  /// The files that belong to the model's reasoning, from all steps.
  final Future<List<LanguageModelV4ReasoningFilePart>> reasoningFiles;

  /// The web sources that the model cited, from all steps.
  final Future<List<LanguageModelV4SourcePart>> sources;

  /// The documents that the model cited, from all steps.
  final Future<List<LanguageModelV4DocumentSourcePart>> documentSources;

  /// The tool calls of all steps. A call that the app has to run has no entry
  /// in [toolResults].
  final Future<List<LanguageModelV4ToolCallPart>> toolCalls;

  /// The tool results of all steps. A failed tool has a result with `isError`
  /// true.
  final Future<List<LanguageModelV4ToolResultPart>> toolResults;

  /// Why the model stopped in the last step.
  final Future<LanguageModelV4FinishReason?> finishReason;

  /// The provider's own text for [finishReason], or null.
  final Future<String?> rawFinishReason;

  /// The same value as [totalUsage]. For the last step alone, read `usage` of
  /// [finalStep].
  final Future<LanguageModelV4Usage?> usage;

  /// The tokens of all steps together, or null when no step reported them.
  final Future<LanguageModelV4Usage?> totalUsage;

  /// What the provider package warns about, from all steps, such as a setting
  /// that the model does not support.
  final Future<List<LanguageModelV4Warning>> warnings;

  /// All steps, oldest first.
  final Future<List<GenerateTextStep>> steps;

  /// What the run sent.
  final Future<GenerateTextRequest> request;

  /// The new messages, the body and the metadata of the last response. Add its
  /// `messages` to your history before the next call.
  final Future<GenerateTextResponse> response;

  /// Data that only this provider returns, by provider name, from the last
  /// step. Null when there is none.
  final Future<ProviderMetadata?> providerMetadata;

  /// The provider's last part of the last step, or null when it sent none.
  final Future<StreamPartFinish?> finish;

  /// The last of [steps].
  final Future<GenerateTextStep> finalStep;
}
