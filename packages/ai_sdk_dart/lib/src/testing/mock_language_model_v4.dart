import 'dart:async';
import 'dart:convert';

import 'package:ai_sdk_provider/ai_sdk_provider.dart';

import '../utils/utils.dart';

/// A controllable mock language model for testing.
///
/// Mirrors `MockLanguageModelV1` from the JS AI SDK v6 `ai/test` sub-path.
///
/// ```dart
/// final model = MockLanguageModelV4(response: [mockText('Hello!')]);
/// final result = await generateText(model: model, prompt: 'Hi');
/// expect(result.text, 'Hello!');
/// ```
///
/// Use [responses] to play a tool loop, where the model first calls a tool and
/// then answers:
///
/// ```dart
/// final model = MockLanguageModelV4(
///   responses: [
///     [mockToolCall(toolName: 'getWeather', input: {'city': 'Paris'})],
///     [mockText('It is sunny.')],
///   ],
/// );
/// ```
///
/// Use [respond] when the order of the calls is not known, for example on a
/// server. It chooses the answer from the prompt:
///
/// ```dart
/// final model = MockLanguageModelV4(
///   respond: (options) =>
///       options.prompt.messages.last.role == LanguageModelV4Role.tool
///       ? [mockText('It is sunny.')]
///       : [mockToolCall(toolName: 'getWeather', input: {'city': 'Paris'})],
/// );
/// ```
///
/// Set [delay] to try a Stop button or a time limit.
class MockLanguageModelV4 extends LanguageModelV4 {
  /// Creates a mock that answers with [response] on every call, with the next
  /// entry of [responses], or with what [respond] returns.
  ///
  /// Set only one of the three. Asserts that, and that [responses] is not empty.
  MockLanguageModelV4({
    this.response = const [],
    this.responses,
    this.respond,
    this.delay = Duration.zero,
    this.finishReason = LanguageModelV4FinishReason.stop,
    this.rawFinishReason = 'stop',
    this.usage,
    this.warnings = const [],
    this.providerMetadata,
    this.doGenerateError,
    this.doStreamError,
    this.provider = 'mock',
    this.modelId = 'mock-language-model',
  }) : assert(
         responses == null || response.isEmpty,
         'Set response or responses, not both.',
       ),
       assert(
         responses == null || responses.isNotEmpty,
         'responses needs at least one entry.',
       ),
       assert(
         respond == null || (response.isEmpty && responses == null),
         'Set respond, response or responses, not more than one.',
       );

  /// Content parts to return from every call. Ignored when [responses] is set.
  final List<LanguageModelV4ContentPart> response;

  /// Content parts to return from each call, one entry per call.
  ///
  /// [doGenerate] and [doStream] share one position in the list, and a call
  /// that throws [doGenerateError] or [doStreamError] does not move it. After
  /// the last entry, every call returns the last entry again.
  ///
  /// An entry with a tool call finishes as
  /// [LanguageModelV4FinishReason.toolCalls], with `tool_calls` as the raw
  /// reason. The other entries finish as [finishReason].
  final List<List<LanguageModelV4ContentPart>>? responses;

  /// Returns the content parts for one call, from its prompt and options.
  ///
  /// The mock keeps no position for it, so several conversations can share one
  /// mock. An answer with a tool call finishes as in [responses].
  final List<LanguageModelV4ContentPart> Function(
    LanguageModelV4CallOptions options,
  )?
  respond;

  /// The wait before a generated answer, and before each content part of a
  /// streamed one. Zero by default.
  ///
  /// Give a streamed answer several parts, such as `[mockText('Hel'),
  /// mockText('lo')]`, to see it grow. The wait ends early with an
  /// [AiOperationCancelledError] when the run is cancelled or times out. An error
  /// from [doGenerateError] or [doStreamError] comes after the wait.
  final Duration delay;

  /// Finish reason to report. See [responses] for its exception.
  final LanguageModelV4FinishReason finishReason;

  /// The provider's own text for the finish reason. See [responses] for its
  /// exception.
  final String? rawFinishReason;

  /// Token usage to report.
  final LanguageModelV4Usage? usage;

  /// Warnings to report.
  final List<String> warnings;

  /// Data to report as the provider's own, by provider name.
  final ProviderMetadata? providerMetadata;

  /// If set, [doGenerate] throws this error instead of returning a response.
  final Object? doGenerateError;

  /// If set, [doStream] throws this error instead of returning a stream.
  final Object? doStreamError;

  @override
  final String provider;

  @override
  final String modelId;

  @override
  String get specificationVersion => 'v4';

  /// All call options passed to [doGenerate] in the order they were called.
  final List<LanguageModelV4CallOptions> generateCalls = [];

  /// All call options passed to [doStream] in the order they were called.
  final List<LanguageModelV4CallOptions> streamCalls = [];

  var _position = 0;

  ({
    List<LanguageModelV4ContentPart> content,
    LanguageModelV4FinishReason finishReason,
    String? rawFinishReason,
  })
  _nextAnswer(LanguageModelV4CallOptions options) {
    var content = respond?.call(options) ?? response;
    if (responses case final responses?) {
      content = responses[_position];
      if (_position < responses.length - 1) _position++;
    }
    if (respond != null || responses != null) {
      if (content.any((part) => part is LanguageModelV4ToolCallPart)) {
        return (
          content: content,
          finishReason: LanguageModelV4FinishReason.toolCalls,
          rawFinishReason: 'tool_calls',
        );
      }
    }
    return (
      content: content,
      finishReason: finishReason,
      rawFinishReason: rawFinishReason,
    );
  }

  @override
  Future<LanguageModelV4GenerateResult> doGenerate(
    LanguageModelV4CallOptions options,
  ) async {
    generateCalls.add(options);
    // Taken before the wait, so that the order of the calls counts.
    final answer = doGenerateError == null ? _nextAnswer(options) : null;
    if (delay > Duration.zero) await _Pause().wait(delay, options.abortSignal);
    if (answer == null) throw doGenerateError!;
    return LanguageModelV4GenerateResult(
      content: answer.content,
      finishReason: answer.finishReason,
      rawFinishReason: answer.rawFinishReason,
      usage: usage,
      warnings: warnings
          .map((warning) => LanguageModelV4OtherWarning(message: warning))
          .toList(growable: false),
      providerMetadata: providerMetadata,
    );
  }

  @override
  Future<LanguageModelV4StreamResult> doStream(
    LanguageModelV4CallOptions options,
  ) async {
    streamCalls.add(options);
    if (doStreamError != null) {
      if (delay > Duration.zero) {
        await _Pause().wait(delay, options.abortSignal);
      }
      throw doStreamError!;
    }
    final answer = _nextAnswer(options);

    final textId = generateId();
    final parts = <LanguageModelV4StreamPart>[];
    final streamWarnings = warnings
        .map((warning) => LanguageModelV4OtherWarning(message: warning))
        .toList(growable: false);

    parts.add(StreamPartStreamStart(warnings: streamWarnings));

    final pauses = <int>{if (answer.content.isEmpty) parts.length};
    for (final part in answer.content) {
      pauses.add(parts.length);
      if (part is LanguageModelV4TextPart) {
        parts.add(StreamPartTextStart(id: textId));
        parts.add(StreamPartTextDelta(id: textId, delta: part.text));
        parts.add(StreamPartTextEnd(id: textId));
      } else if (part is LanguageModelV4ReasoningPart) {
        parts.add(const StreamPartReasoningStart(id: 'mock-reasoning'));
        parts.add(
          StreamPartReasoningDelta(id: 'mock-reasoning', delta: part.text),
        );
        final providerMetadata = <String, Map<String, dynamic>>{};
        part.providerOptions?.forEach((provider, options) {
          if (options is Map) {
            providerMetadata[provider] = options.cast<String, dynamic>();
          }
        });
        parts.add(
          StreamPartReasoningEnd(
            id: 'mock-reasoning',
            signature: part.signature,
            providerMetadata: providerMetadata.isEmpty
                ? null
                : providerMetadata,
          ),
        );
      } else if (part is LanguageModelV4ToolCallPart) {
        parts.add(
          StreamPartToolInputStart(
            id: part.toolCallId,
            toolName: part.toolName,
          ),
        );
        parts.add(
          StreamPartToolInputDelta(
            id: part.toolCallId,
            delta: jsonEncode(part.input),
          ),
        );
        parts.add(StreamPartToolInputEnd(id: part.toolCallId));
        parts.add(StreamPartToolCall(toolCall: part));
      }
    }

    parts.add(
      StreamPartFinish(
        finishReason: answer.finishReason,
        rawFinishReason: answer.rawFinishReason,
        usage: usage ?? const LanguageModelV4Usage(),
        providerMetadata: providerMetadata,
      ),
    );

    return LanguageModelV4StreamResult(
      stream: delay > Duration.zero
          ? _spaced(parts, pauses, options.abortSignal)
          : Stream.fromIterable(parts),
      warnings: streamWarnings,
    );
  }

  /// Gives [parts] with a wait before each place in [pauses].
  Stream<LanguageModelV4StreamPart> _spaced(
    List<LanguageModelV4StreamPart> parts,
    Set<int> pauses,
    AbortSignal? signal,
  ) {
    final pause = _Pause();
    late final StreamController<LanguageModelV4StreamPart> controller;
    controller = StreamController(
      onListen: () async {
        try {
          for (var i = 0; i < parts.length; i++) {
            if (pauses.contains(i)) await pause.wait(delay, signal);
            if (pause.isStopped) break;
            controller.add(parts[i]);
          }
        } catch (error, stackTrace) {
          controller.addError(error, stackTrace);
        }
        await controller.close();
      },
      onCancel: pause.stop,
    );
    return controller.stream;
  }
}

/// A wait that ends early, and then leaves no timer behind.
class _Pause {
  Timer? _timer;
  Completer<void>? _done;
  bool isStopped = false;

  Future<void> wait(Duration duration, AbortSignal? signal) {
    if (signal?.isCancelled ?? false) {
      return Future.error(const AiOperationCancelledError());
    }
    final done = _done = Completer<void>();
    _timer = Timer(duration, () {
      if (!done.isCompleted) done.complete();
    });
    signal?.onCancelled.then((_) {
      if (done.isCompleted) return;
      _timer?.cancel();
      done.completeError(const AiOperationCancelledError());
    });
    return done.future;
  }

  /// Ends the current wait, when nobody listens any more.
  void stop() {
    isStopped = true;
    _timer?.cancel();
    if (_done case final done? when !done.isCompleted) done.complete();
  }
}

/// Convenience constructor for a mock text content part.
///
/// ```dart
/// final model = MockLanguageModelV4(
///   response: [mockText('Hello!')],
/// );
/// ```
LanguageModelV4TextPart mockText(String text) =>
    LanguageModelV4TextPart(text: text);

/// Convenience constructor for a mock reasoning content part.
LanguageModelV4ReasoningPart mockReasoning(String text) =>
    LanguageModelV4ReasoningPart(text: text);

/// Convenience constructor for a mock tool call content part.
LanguageModelV4ToolCallPart mockToolCall({
  required String toolName,
  required Object input,
  String? toolCallId,
}) => LanguageModelV4ToolCallPart(
  toolCallId: toolCallId ?? generateId(),
  toolName: toolName,
  input: input,
);
