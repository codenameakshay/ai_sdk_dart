import 'dart:async';
import 'dart:convert';

import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/test.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// A value that always throws when JSON-encoded, to drive a `prettyJson`
/// fallback, but has a recognizable [toString].
class Unencodable {
  const Unencodable();

  @override
  String toString() => 'UNENCODABLE';

  Map<String, dynamic> toJson() => throw StateError('not encodable');
}

/// Builds a [ToolLoopAgent] whose model streams [text] as a single text part.
ToolLoopAgent textAgent(String text) {
  return ToolLoopAgent(model: MockLanguageModelV4(response: [mockText(text)]));
}

/// A language model that emits a text delta and then *holds* the stream open
/// (no finish part) until [finish] is called — useful for asserting transient
/// streaming UI (e.g. the optimistic in-flight bubble) that an immediate mock
/// would race past.
class HoldingTextModel extends LanguageModelV4 {
  HoldingTextModel(this.text);

  final String text;
  final _controller = StreamController<LanguageModelV4StreamPart>();

  /// Streams [more] after [text].
  void add(String more) => _controller
    ..add(const StreamPartTextStart(id: 'text-2'))
    ..add(StreamPartTextDelta(id: 'text-2', delta: more))
    ..add(const StreamPartTextEnd(id: 'text-2'));

  /// Emits the finish part and closes the stream.
  void finish() {
    if (_controller.isClosed) return;
    _controller.add(
      const StreamPartFinish(
        finishReason: LanguageModelV4FinishReason.stop,
        rawFinishReason: 'stop',
      ),
    );
    _controller.close();
  }

  /// Emits [error] as a stream error part and closes the stream, simulating a
  /// failure after [text] has already streamed.
  void fail(Object error) {
    if (_controller.isClosed) return;
    _controller.add(StreamPartError(error: error));
    _controller.close();
  }

  @override
  String get provider => 'mock';
  @override
  String get modelId => 'holding-text';
  @override
  String get specificationVersion => 'v4';

  @override
  Future<LanguageModelV4GenerateResult> doGenerate(
    LanguageModelV4CallOptions options,
  ) async {
    return LanguageModelV4GenerateResult(
      content: [LanguageModelV4TextPart(text: text)],
      finishReason: LanguageModelV4FinishReason.stop,
    );
  }

  @override
  Future<LanguageModelV4StreamResult> doStream(
    LanguageModelV4CallOptions options,
  ) async {
    const id = 'text-1';
    _controller
      ..add(const StreamPartTextStart(id: id))
      ..add(StreamPartTextDelta(id: id, delta: text))
      ..add(const StreamPartTextEnd(id: id));
    return LanguageModelV4StreamResult(stream: _controller.stream);
  }
}

/// Pumps the event loop until [condition] is true or [tries] is exhausted.
///
/// The controllers drive `streamText`, which delivers stream events on later
/// microtasks/timer ticks — so awaiting a `sendMessage`/`complete` call only
/// guarantees the stream *started*, not that it finished. Use this to wait for
/// a terminal state in tests.
Future<void> pumpUntil(bool Function() condition, {int tries = 200}) async {
  for (var i = 0; i < tries; i++) {
    if (condition()) return;
    await Future<void>.delayed(Duration.zero);
  }
}

/// Pumps [tester] until [condition] is true or [maxPumps] is exhausted.
///
/// Use this (rather than [pumpUntil]) in widget tests, where advancing time
/// requires pumping the tester rather than just the event loop.
Future<void> pumpTesterUntil(
  WidgetTester tester,
  bool Function() condition, {
  int maxPumps = 200,
  Duration step = const Duration(milliseconds: 1),
}) async {
  for (var i = 0; i < maxPumps; i++) {
    if (condition()) return;
    await tester.pump(step);
  }
  throw TestFailure('Condition not met after $maxPumps pumps.');
}

/// Builds a [ToolLoopAgent] whose model throws on stream, to exercise error
/// paths.
ToolLoopAgent erroringAgent(Object error) {
  return ToolLoopAgent(model: MockLanguageModelV4(doStreamError: error));
}

/// A language model that throws [error] synchronously from `doStream`, before
/// any stream is opened — so the `await agent.stream(...)` call itself rejects
/// and is handled by the controller's surrounding try/catch rather than its
/// stream-error listener.
class _SyncThrowingModel extends LanguageModelV4 {
  _SyncThrowingModel(this.error);

  final Object error;

  @override
  String get provider => 'mock';
  @override
  String get modelId => 'sync-throwing';
  @override
  String get specificationVersion => 'v4';

  @override
  Future<LanguageModelV4GenerateResult> doGenerate(
    LanguageModelV4CallOptions options,
  ) {
    throw error;
  }

  @override
  Future<LanguageModelV4StreamResult> doStream(
    LanguageModelV4CallOptions options,
  ) {
    throw error;
  }
}

/// Builds a [ToolLoopAgent] whose model throws synchronously, so the
/// `agent.stream()` future rejects (exercising the controller's try/catch).
ToolLoopAgent syncThrowingAgent(Object error) {
  return ToolLoopAgent(model: _SyncThrowingModel(error));
}

/// An agent whose `stream(...)` itself throws synchronously — so the awaited
/// `agent.stream(...)` call rejects and is handled by the controller's
/// surrounding try/catch (rather than its stream-error listener).
class ThrowingStreamAgent extends ToolLoopAgent {
  ThrowingStreamAgent(this.error) : super(model: MockLanguageModelV4());

  final Object error;

  @override
  Future<StreamTextResult> stream({
    String? prompt,
    List<ModelMessage>? messages,
    List<LanguageModelV4ToolApprovalResponse> toolApprovalResponses = const [],
    CancellationToken? abortSignal,
    TimeoutConfiguration? timeout,
    ToolApprovalPolicy? approvalPolicy,
    ToolApprovalPolicySelector? approvalPolicyFor,
    String? approvalPolicyRevision,
    Object? generationContext,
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
  }) async {
    throw error;
  }
}

class RecordedStreamInvocation {
  RecordedStreamInvocation({
    required this.abortSignal,
    required this.prompt,
    required this.messages,
    required this.toolApprovalResponses,
    this.approvalReplay,
  });

  final CancellationToken? abortSignal;
  final String? prompt;
  final List<ModelMessage>? messages;
  final List<LanguageModelV4ToolApprovalResponse> toolApprovalResponses;
  final ToolApprovalReplay? approvalReplay;

  late final StreamController<String> _textController =
      StreamController<String>(
        onCancel: () {
          textSubscriptionCancelled = true;
        },
      );
  late final StreamController<StreamTextEvent> _fullController =
      StreamController<StreamTextEvent>(
        onCancel: () {
          fullStreamSubscriptionCancelled = true;
        },
      );
  final Completer<String> _textCompleter = Completer<String>();
  final Completer<Object?> _outputCompleter = Completer<Object?>();
  final Completer<List<LanguageModelV4ContentPart>> _contentCompleter =
      Completer<List<LanguageModelV4ContentPart>>();
  final Completer<String> _reasoningTextCompleter = Completer<String>();
  final Completer<List<GenerateTextStep>> _stepsCompleter =
      Completer<List<GenerateTextStep>>();
  final Completer<LanguageModelV4Usage?> _usageCompleter =
      Completer<LanguageModelV4Usage?>();
  final Completer<LanguageModelV4Usage?> _totalUsageCompleter =
      Completer<LanguageModelV4Usage?>();
  final Completer<List<LanguageModelV4SourcePart>> _sourcesCompleter =
      Completer<List<LanguageModelV4SourcePart>>();
  final Completer<List<LanguageModelV4ToolCallPart>> _toolCallsCompleter =
      Completer<List<LanguageModelV4ToolCallPart>>();
  final Completer<List<LanguageModelV4ToolResultPart>> _toolResultsCompleter =
      Completer<List<LanguageModelV4ToolResultPart>>();

  bool textSubscriptionCancelled = false;
  bool fullStreamSubscriptionCancelled = false;

  StreamTextResult<Object?> buildResult() {
    return StreamTextResult<Object?>(
      stream: _fullController.stream,
      providerStream: const Stream.empty(),
      textStream: _textController.stream,
      partialOutputStream: const Stream.empty(),
      elementStream: const Stream.empty(),
      text: _textCompleter.future,
      output: _outputCompleter.future,
      content: _contentCompleter.future,
      reasoning: Future.value(const []),
      reasoningText: _reasoningTextCompleter.future,
      files: Future.value(const []),
      reasoningFiles: Future.value(const []),
      sources: _sourcesCompleter.future,
      documentSources: Future.value(const []),
      toolCalls: _toolCallsCompleter.future,
      toolResults: _toolResultsCompleter.future,
      finishReason: Future.value(LanguageModelV4FinishReason.stop),
      rawFinishReason: Future.value('stop'),
      usage: _usageCompleter.future,
      totalUsage: _totalUsageCompleter.future,
      warnings: Future.value(const <LanguageModelV4Warning>[]),
      steps: _stepsCompleter.future,
      request: Future.value(
        const GenerateTextRequest(system: null, messages: []),
      ),
      response: Future.value(
        const GenerateTextResponse(messages: [], body: null, metadata: null),
      ),
      providerMetadata: Future.value(null),
      finish: Future.value(
        const StreamPartFinish(
          finishReason: LanguageModelV4FinishReason.stop,
          rawFinishReason: 'stop',
        ),
      ),
      finalStep: Future.value(
        const GenerateTextStep(
          stepNumber: 0,
          content: [],
          toolCalls: [],
          toolResults: [],
          toolApprovalRequests: [],
          response: LanguageModelV4GenerateResult(),
          text: '',
          finishReason: LanguageModelV4FinishReason.stop,
        ),
      ),
    );
  }

  void emitText(String delta) {
    _textController.add(delta);
  }

  void emitReasoning(String delta, {String id = 'reasoning-1'}) {
    _fullController.add(StreamTextReasoningDeltaEvent(id: id, delta: delta));
  }

  void emitError(Object error) {
    _fullController.add(StreamTextErrorEvent(error: error));
  }

  void emitToolResult(
    LanguageModelV4ToolResultPart toolResult, {
    bool preliminary = false,
  }) {
    _fullController.add(
      StreamTextToolResultEvent(
        toolResult: toolResult,
        preliminary: preliminary,
      ),
    );
  }

  void emitToolInputEnd({
    required String toolCallId,
    required String toolName,
    required Object input,
  }) {
    _fullController.add(
      StreamTextToolInputEndEvent(
        toolCallId: toolCallId,
        toolName: toolName,
        input: input,
        inputBuffer: jsonEncode(input),
      ),
    );
  }

  void emitToolError({
    required String toolCallId,
    required String toolName,
    required Object error,
  }) {
    _fullController.add(
      StreamTextToolErrorEvent(
        toolCallId: toolCallId,
        toolName: toolName,
        error: error,
      ),
    );
  }

  void emitFullStreamFailure(Object error) {
    _fullController.addError(error);
  }

  void failUsage(Object error) {
    _usageCompleter.future.catchError((_) => null);
    _totalUsageCompleter.future.catchError((_) => null);
    if (!_usageCompleter.isCompleted) _usageCompleter.completeError(error);
    if (!_totalUsageCompleter.isCompleted) {
      _totalUsageCompleter.completeError(error);
    }
  }

  Future<void> finish({
    String finalText = '',
    String reasoningText = '',
    LanguageModelV4Usage? usage,
    List<GenerateTextStep> steps = const [],
    List<LanguageModelV4SourcePart> sources = const [],
    List<LanguageModelV4ToolCallPart> toolCalls = const [],
    List<LanguageModelV4ToolResultPart> toolResults = const [],
    bool closeTextStream = true,
  }) async {
    if (!_textCompleter.isCompleted) _textCompleter.complete(finalText);
    if (!_outputCompleter.isCompleted) _outputCompleter.complete(finalText);
    if (!_contentCompleter.isCompleted) {
      _contentCompleter.complete([
        if (finalText.isNotEmpty) LanguageModelV4TextPart(text: finalText),
      ]);
    }
    if (!_reasoningTextCompleter.isCompleted) {
      _reasoningTextCompleter.complete(reasoningText);
    }
    if (!_stepsCompleter.isCompleted) _stepsCompleter.complete(steps);
    if (!_usageCompleter.isCompleted) _usageCompleter.complete(usage);
    if (!_totalUsageCompleter.isCompleted) _totalUsageCompleter.complete(usage);
    if (!_sourcesCompleter.isCompleted) _sourcesCompleter.complete(sources);
    if (!_toolCallsCompleter.isCompleted) {
      _toolCallsCompleter.complete(toolCalls);
    }
    if (!_toolResultsCompleter.isCompleted) {
      _toolResultsCompleter.complete(toolResults);
    }
    await _fullController.close();
    if (closeTextStream) {
      await _textController.close();
    } else {
      unawaited(_textController.close());
    }
  }
}

class RecordingStreamAgent extends ToolLoopAgent {
  RecordingStreamAgent() : super(model: MockLanguageModelV4());

  final List<RecordedStreamInvocation> invocations = [];

  @override
  Future<StreamTextResult> stream({
    String? prompt,
    List<ModelMessage>? messages,
    List<LanguageModelV4ToolApprovalResponse> toolApprovalResponses = const [],
    CancellationToken? abortSignal,
    TimeoutConfiguration? timeout,
    ToolApprovalPolicy? approvalPolicy,
    ToolApprovalPolicySelector? approvalPolicyFor,
    String? approvalPolicyRevision,
    Object? generationContext,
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
  }) async {
    final invocation = RecordedStreamInvocation(
      abortSignal: abortSignal,
      prompt: prompt,
      messages: messages,
      toolApprovalResponses: toolApprovalResponses,
    );
    invocations.add(invocation);
    return invocation.buildResult();
  }

  @override
  Future<StreamTextResult> resume({
    required ToolApprovalReplay replay,
    List<ModelMessage>? messages,
    List<LanguageModelV4ToolApprovalResponse> toolApprovalResponses = const [],
    CancellationToken? abortSignal,
    TimeoutConfiguration? timeout,
    ToolApprovalPolicy? approvalPolicy,
    ToolApprovalPolicySelector? approvalPolicyFor,
    String? approvalPolicyRevision,
    Object? generationContext,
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
    final invocation = RecordedStreamInvocation(
      abortSignal: abortSignal,
      prompt: null,
      messages: messages,
      toolApprovalResponses: toolApprovalResponses,
      approvalReplay: replay,
    );
    invocations.add(invocation);
    return invocation.buildResult();
  }
}

/// A simple object schema returning the JSON map unchanged.
final Schema<Map<String, dynamic>> mapSchema = Schema<Map<String, dynamic>>(
  jsonSchema: const {
    'type': 'object',
    'properties': {
      'title': {'type': 'string'},
    },
  },
  fromJson: (json) => json,
);

/// Builds a [ToolLoopAgent] that streams [text] and reports [usage] on finish.
ToolLoopAgent textAgentWithUsage(String text, LanguageModelV4Usage usage) {
  return ToolLoopAgent(
    model: MockLanguageModelV4(response: [mockText(text)], usage: usage),
  );
}

/// Builds a [ToolLoopAgent] that streams a reasoning part then [text].
ToolLoopAgent reasoningAgent({
  required String reasoning,
  required String text,
}) {
  return ToolLoopAgent(
    model: MockLanguageModelV4(
      response: [mockReasoning(reasoning), mockText(text)],
    ),
  );
}

/// A language model that returns a different scripted response on each
/// `doStream` call, repeating the last entry once exhausted.
///
/// Lets a test drive a multi-step tool loop — e.g. `[[toolCall], [toolCall],
/// [text]]` models "call a tool, re-issue it after approval, then answer".
class QueuedStreamModel extends LanguageModelV4 {
  QueuedStreamModel(this.responses, {this.usage});

  final List<List<LanguageModelV4ContentPart>> responses;
  final LanguageModelV4Usage? usage;
  int _call = 0;

  @override
  String get provider => 'mock';
  @override
  String get modelId => 'queued';
  @override
  String get specificationVersion => 'v4';

  List<LanguageModelV4ContentPart> _nextResponse() {
    final index = _call < responses.length ? _call : responses.length - 1;
    _call++;
    return responses[index];
  }

  @override
  Future<LanguageModelV4GenerateResult> doGenerate(
    LanguageModelV4CallOptions options,
  ) async {
    return LanguageModelV4GenerateResult(
      content: _nextResponse(),
      finishReason: LanguageModelV4FinishReason.stop,
      usage: usage,
    );
  }

  @override
  Future<LanguageModelV4StreamResult> doStream(
    LanguageModelV4CallOptions options,
  ) async {
    final response = _nextResponse();
    final parts = <LanguageModelV4StreamPart>[];
    var i = 0;
    for (final part in response) {
      final id = 'text-$_call-$i';
      if (part is LanguageModelV4TextPart) {
        parts
          ..add(StreamPartTextStart(id: id))
          ..add(StreamPartTextDelta(id: id, delta: part.text))
          ..add(StreamPartTextEnd(id: id));
      } else if (part is LanguageModelV4ReasoningPart) {
        parts
          ..add(StreamPartReasoningStart(id: id))
          ..add(StreamPartReasoningDelta(id: id, delta: part.text))
          ..add(StreamPartReasoningEnd(id: id));
      } else if (part is LanguageModelV4ToolCallPart) {
        parts
          ..add(
            StreamPartToolInputStart(
              id: part.toolCallId,
              toolName: part.toolName,
            ),
          )
          ..add(
            StreamPartToolInputDelta(
              id: part.toolCallId,
              delta: jsonEncode(part.input),
            ),
          )
          ..add(StreamPartToolInputEnd(id: part.toolCallId))
          ..add(StreamPartToolCall(toolCall: part));
      }
      i++;
    }
    parts.add(
      StreamPartFinish(
        finishReason: LanguageModelV4FinishReason.stop,
        rawFinishReason: 'stop',
        usage: usage,
      ),
    );
    return LanguageModelV4StreamResult(stream: Stream.fromIterable(parts));
  }
}

/// A tool that always requires approval and returns [output] when executed.
Tool<Map<String, dynamic>, String> approvalTool(String output) {
  return Tool<Map<String, dynamic>, String>(
    inputSchema: Schema<Map<String, dynamic>>(
      jsonSchema: const {'type': 'object'},
      fromJson: (json) => json,
    ),
    approvalPolicy: ToolApprovalPolicy.always,
    executeDynamic: (input, options) async => output,
  );
}

/// An agent that calls [toolName] (which needs approval), then — once the call
/// is approved — replies with [finalText].
ToolLoopAgent approvalAgent({
  String toolName = 'deleteFile',
  String finalText = 'final answer',
  String toolCallId = 'c1',
  bool repeatCallAfterApproval = true,
  bool continuationOnly = false,
}) {
  final call = mockToolCall(
    toolName: toolName,
    input: const {'path': '/x'},
    toolCallId: toolCallId,
  );
  return ToolLoopAgent(
    model: QueuedStreamModel([
      if (!continuationOnly) [call],
      if (repeatCallAfterApproval) [call],
      [mockText(finalText)],
    ]),
    tools: {toolName: approvalTool('done')},
    maxSteps: 5,
  );
}

class FakeFrameNotificationScheduler implements FrameNotificationScheduler {
  final Map<int, VoidCallback> _callbacks = <int, VoidCallback>{};
  int _nextId = 0;

  int get pendingCallbackCount => _callbacks.length;

  @override
  CancelFrameNotification schedule(VoidCallback callback) {
    final id = ++_nextId;
    _callbacks[id] = callback;
    return () {
      _callbacks.remove(id);
    };
  }

  void flush() {
    final callbacks = _callbacks.values.toList();
    _callbacks.clear();
    for (final callback in callbacks) {
      callback();
    }
  }
}

/// A minimal, configurable [ConversationBackend] fake shared across
/// lifecycle and widget tests: a change stream, dispose/cancel tracking, and
/// helpers to push a full snapshot or a fresh conversation by id.
class FakeConversationBackend implements ConversationBackend {
  factory FakeConversationBackend({
    Conversation? initial,
    bool broadcast = true,
    Future<void>? onCancelDelay,
  }) {
    late final FakeConversationBackend backend;
    FutureOr<void> onCancel() {
      backend.cancelCount++;
      return onCancelDelay;
    }

    final controller = broadcast
        ? StreamController<Conversation>.broadcast(onCancel: onCancel)
        : StreamController<Conversation>(onCancel: onCancel);
    return backend = FakeConversationBackend._(
      initial ?? Conversation(id: 'chat-1', messages: const []),
      controller,
    );
  }

  FakeConversationBackend._(this._conversation, this.streamController);

  Conversation _conversation;
  final StreamController<Conversation> streamController;
  int cancelCount = 0;
  int disposeCount = 0;
  final disposeSignal = Completer<void>();

  @override
  Conversation get conversation => _conversation;
  @override
  Stream<Conversation> get changes => streamController.stream;

  /// Publishes a fresh, empty conversation with the given [id].
  void emit(String id) => publish(Conversation(id: id, messages: const []));

  /// Publishes an arbitrary snapshot.
  void publish(Conversation value) {
    _conversation = value;
    streamController.add(value);
  }

  @override
  Future<void> send(String text) async {}
  @override
  Future<void> interrupt() async {}
  @override
  Future<void> restore(Map<String, dynamic> encoded) async {}
  @override
  Future<void> respondToApproval({
    required String approvalId,
    required bool approved,
    String? reason,
  }) async {}
  @override
  Future<void> dispose() async {
    disposeCount++;
    if (!disposeSignal.isCompleted) disposeSignal.complete();
  }
}
