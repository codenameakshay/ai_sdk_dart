import 'dart:async';
import 'dart:convert';

import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:meta/meta.dart';

import '../cancellation.dart';
import '../generate_text.dart';
import '../shared/common_helpers.dart';
import '../shared/short_line.dart';
import '../shared/stream_outcome.dart';
import '../timeout_helpers.dart';
import '../../tools/schema_validation.dart';
import '../../tools/tool.dart';

@internal
class ToolExecutionResult {
  const ToolExecutionResult({
    this.toolResult,
    this.approvalRequest,
    this.toolError,
  });

  final LanguageModelV4ToolResultPart? toolResult;
  final LanguageModelV4ToolApprovalRequestPart? approvalRequest;
  final Object? toolError;

  /// Whether the app has to run the call. It then has no result.
  bool get isLeftToApp => toolResult == null && approvalRequest == null;
}

/// Indexes approval responses without allowing ambiguous duplicate IDs.
@internal
Map<String, LanguageModelV4ToolApprovalResponse> indexApprovalResponses(
  List<LanguageModelV4ToolApprovalResponse> responses,
) {
  final indexed = <String, LanguageModelV4ToolApprovalResponse>{};
  for (final response in responses) {
    if (indexed.containsKey(response.approvalId)) {
      throw ArgumentError(
        'Duplicate tool approval response ID: ${response.approvalId}',
      );
    }
    indexed[response.approvalId] = response;
  }
  return indexed;
}

@internal
bool approvalMatchesToolCall(
  LanguageModelV4ToolApprovalResponse response, {
  required LanguageModelV4ToolApprovalRequestPart request,
}) =>
    response.approvalId == request.approvalId &&
    response.toolCallId == request.toolCall.toolCallId &&
    response.toolName == request.toolCall.toolName &&
    request.argumentsFingerprint ==
        _argumentsFingerprint(request.toolCall.input) &&
    response.argumentsFingerprint ==
        _argumentsFingerprint(request.toolCall.input) &&
    response.policyRevision == request.policyRevision;

@internal
Future<ToolExecutionResult> executeToolCall({
  required ToolSet tools,
  required LanguageModelV4ToolCallPart call,
  required List<LanguageModelV4Message> messages,
  required Map<String, LanguageModelV4ToolApprovalResponse> approvalById,
  String? approvalId,
  CancellationToken? abortSignal,
  Duration? timeout,
  ToolApprovalPolicy? approvalPolicy,
  String policyRevision = 'default',
  Object? generationContext,
  Map<String, Object?>? runtimeContext,
  bool requireExactApprovalBinding = false,
  bool leaveToAppWithoutExecutor = false,
  void Function(Object? value)? onPreliminaryResult,
  GenerateTextExperimentalOnToolCallStart? onToolCallStart,
  GenerateTextExperimentalOnToolCallFinish? onToolCallFinish,
}) async {
  final tool = tools[call.toolName];
  // Defensive: unknown tool names are rejected by tool-choice validation
  // before any call reaches here.
  // coverage:ignore-start
  if (tool == null) {
    final error = 'Tool not found.';
    return ToolExecutionResult(
      toolResult: LanguageModelV4ToolResultPart(
        toolCallId: call.toolCallId,
        toolName: call.toolName,
        isError: true,
        output: ToolResultOutputText(error),
      ),
      toolError: error,
    );
  }
  // coverage:ignore-end

  final effectiveApprovalId = approvalId ?? 'approval_${call.toolCallId}';
  final rawInput = call.input;

  try {
    final timeoutStopwatch = Stopwatch()..start();
    final Object? parsedInput;
    try {
      parsedInput = parseToolInput(tool: tool, rawInput: rawInput);
    } on SchemaValidationException catch (error) {
      // Only the validator speaks about the model's own input. The conversion
      // and the tool can throw the same exception about data that the model
      // must not see.
      final issues =
          tool.inputSchema.validator?.validate(
            (rawInput as Map).cast<String, dynamic>(),
          ) ??
          const <SchemaValidationIssue>[];
      return ToolExecutionResult(
        toolResult: issues.isEmpty
            ? _errorResult(call, error)
            : _failedResult(
                call,
                describeInputIssues(SchemaValidationException(issues)),
              ),
        toolError: error,
      );
    }
    if (leaveToAppWithoutExecutor && tool.executeDynamic == null) {
      return const ToolExecutionResult();
    }
    final options = ToolExecutionOptions(
      toolCallId: call.toolCallId,
      messages: messages,
      abortSignal: abortSignal,
      runtimeContext: runtimeContext,
      generationContext: generationContext,
      toolContext: tool.toolContextIsBound
          ? ToolExecutionContext<Object?>(tool.toolContext)
          : null,
    );

    final approvalEvaluator = tool.needsApprovalDynamic;
    final rawApprovalResponse = approvalById[effectiveApprovalId];
    final approvalResponse = _matchingApproval(
      rawApprovalResponse,
      call: call,
      policyRevision: policyRevision,
      requireExactBinding: requireExactApprovalBinding,
    );
    // One answer is for one call. When the model repeats the call with the
    // same id, the user is asked again. Taken out before the first await, so
    // that two calls of one step cannot both read it.
    if (approvalResponse != null) approvalById.remove(effectiveApprovalId);
    throwIfCancelled(abortSignal);
    final needsApproval = switch (approvalPolicy ?? tool.approvalPolicy) {
      ToolApprovalPolicy.never => false,
      ToolApprovalPolicy.always => true,
      ToolApprovalPolicy.conditional =>
        approvalEvaluator == null
            ? false
            : await _awaitToolOperation(
                () => approvalEvaluator(parsedInput, options),
                toolName: call.toolName,
                abortSignal: abortSignal,
                timeout: _remainingToolTimeout(timeout, timeoutStopwatch),
              ),
    };
    if (requireExactApprovalBinding &&
        rawApprovalResponse != null &&
        approvalResponse == null) {
      return ToolExecutionResult(
        approvalRequest: LanguageModelV4ToolApprovalRequestPart(
          approvalId: effectiveApprovalId,
          toolCall: call,
          policyRevision: policyRevision,
          argumentsFingerprint: _argumentsFingerprint(call.input),
        ),
      );
    }
    if (needsApproval && approvalResponse == null) {
      return ToolExecutionResult(
        approvalRequest: LanguageModelV4ToolApprovalRequestPart(
          approvalId: effectiveApprovalId,
          toolCall: call,
          policyRevision: policyRevision,
          argumentsFingerprint: _argumentsFingerprint(call.input),
        ),
      );
    }
    if (approvalResponse != null && !approvalResponse.approved) {
      return ToolExecutionResult(
        toolResult: LanguageModelV4ToolResultPart(
          toolCallId: call.toolCallId,
          toolName: call.toolName,
          isError: true,
          output: ToolResultOutputText(
            approvalResponse.reason ?? 'Tool execution denied.',
          ),
        ),
        toolError: approvalResponse.reason ?? 'Tool execution denied.',
      );
    }

    final executor = tool.executeDynamic;
    if (executor == null) {
      const error = 'Tool has no executor.';
      return ToolExecutionResult(
        toolResult: LanguageModelV4ToolResultPart(
          toolCallId: call.toolCallId,
          toolName: call.toolName,
          isError: true,
          output: ToolResultOutputText(error),
        ),
        toolError: error,
      );
    }

    safeInvoke(
      () => onToolCallStart?.call(
        GenerateTextExperimentalToolCallStartEvent(
          toolCall: call,
          messages: List.unmodifiable(messages),
          options: options,
        ),
      ),
    );
    final stopwatch = Stopwatch()..start();
    try {
      final output = await _awaitToolOperation(
        () => executor(parsedInput, options),
        toolName: call.toolName,
        abortSignal: abortSignal,
        timeout: _remainingToolTimeout(timeout, timeoutStopwatch),
      );
      final finalOutput = await _resolveFinalToolOutput(
        output,
        onPreliminaryResult: onPreliminaryResult,
        abortSignal: abortSignal,
        timeout: timeout,
        timeoutStopwatch: timeoutStopwatch,
      );
      stopwatch.stop();
      final toolResult = LanguageModelV4ToolResultPart(
        toolCallId: call.toolCallId,
        toolName: call.toolName,
        output: ToolResultOutputText(stringifyToolOutput(finalOutput)),
      );
      safeInvoke(
        () => onToolCallFinish?.call(
          GenerateTextExperimentalToolCallFinishEvent(
            toolCall: call,
            durationMs: stopwatch.elapsedMilliseconds,
            success: true,
            output: finalOutput,
            toolResult: toolResult,
          ),
        ),
      );
      return ToolExecutionResult(toolResult: toolResult);
    } catch (error) {
      stopwatch.stop();
      safeInvoke(
        () => onToolCallFinish?.call(
          GenerateTextExperimentalToolCallFinishEvent(
            toolCall: call,
            durationMs: stopwatch.elapsedMilliseconds,
            success: false,
            error: error,
            toolResult: _endsRun(error) ? null : _errorResult(call, error),
          ),
        ),
      );
      rethrow;
    }
  } catch (error) {
    if (_endsRun(error)) rethrow;
    return ToolExecutionResult(
      toolResult: _errorResult(call, error),
      toolError: error,
    );
  }
}

/// Whether a tool's [error] ends the run instead of going to the model.
bool _endsRun(Object error) =>
    error is AiOperationCancelledError || error is TimeoutException;

LanguageModelV4ToolResultPart _errorResult(
  LanguageModelV4ToolCallPart call,
  Object error,
) => _failedResult(call, _shortText(error));

/// The text of [error] for the model. It also reaches the user and a stored
/// chat, so it leaves out the details that `toString` has for a log.
String _shortText(Object error) => switch (error) {
  AiApiCallError(:final message, :final responseBody) =>
    '${error.runtimeType}: '
        '${shortLine(message, message == responseBody?.trim() ? 200 : 500)}',
  AiSdkError(:final message) =>
    '${error.runtimeType}: ${shortLine(message, 500)}',
  SchemaValidationException(:final issues) =>
    'Schema validation failed (${issues.length} issues).',
  _ => error.toString(),
};

LanguageModelV4ToolResultPart _failedResult(
  LanguageModelV4ToolCallPart call,
  String text,
) => LanguageModelV4ToolResultPart(
  toolCallId: call.toolCallId,
  toolName: call.toolName,
  isError: true,
  output: ToolResultOutputText(text),
);

/// Tells the model what is wrong with its input, so that it can correct it.
///
/// Leaves out [SchemaValidationIssue.schemaPath], which can name a file.
@internal
String describeInputIssues(SchemaValidationException error) {
  const maxIssues = 10;
  final issues = error.issues;
  return [
    _shortText(error),
    for (final issue in issues.take(maxIssues))
      '- ${issue.path.isEmpty ? 'The input' : shortLine(issue.path, 100)}: '
          '${shortLine(stripSchemaPathPrefix(issue.message), 200)}',
    if (issues.length > maxIssues) 'And ${issues.length - maxIssues} more.',
  ].join('\n');
}

Future<Object?> _resolveFinalToolOutput(
  Object? output, {
  void Function(Object? value)? onPreliminaryResult,
  CancellationToken? abortSignal,
  Duration? timeout,
  Stopwatch? timeoutStopwatch,
}) async {
  if (output is Stream) {
    Object? previous;
    var seenAny = false;
    final iterator = StreamIterator<StreamOutcome<Object?>>(
      captureStreamErrors(output.cast<Object?>()),
    );
    Object? primaryError;
    StackTrace? primaryStack;
    try {
      while (await _moveNextWithToolTimeout(
        iterator,
        abortSignal: abortSignal,
        timeout: timeout,
        timeoutStopwatch: timeoutStopwatch,
      )) {
        final item = iterator.current.unwrap();
        if (seenAny) {
          onPreliminaryResult?.call(previous);
        }
        previous = item;
        seenAny = true;
      }
    } catch (error, stackTrace) {
      primaryError = error;
      primaryStack = stackTrace;
    } finally {
      try {
        await iterator.cancel();
      } catch (cleanupError, cleanupStack) {
        if (primaryError == null) {
          primaryError = cleanupError;
          primaryStack = cleanupStack;
        }
      }
    }
    if (primaryError != null) {
      Error.throwWithStackTrace(primaryError, primaryStack!);
    }
    if (!seenAny) {
      return null;
    }
    return previous;
  }
  return output;
}

Future<T> _awaitToolOperation<T>(
  FutureOr<T> Function() operation, {
  required String toolName,
  CancellationToken? abortSignal,
  Duration? timeout,
}) {
  throwIfCancelled(abortSignal);
  final guarded = raceWithCancellation(Future.sync(operation), abortSignal);
  if (timeout == null) return guarded;
  return guarded.timeout(
    timeout,
    onTimeout: () {
      if (abortSignal case final signal?) scheduleMicrotask(signal.cancel);
      throw TimeoutException('Tool "$toolName" timed out.', timeout);
    },
  );
}

Duration? _remainingToolTimeout(Duration? timeout, Stopwatch stopwatch) {
  return remainingTimeout(timeout: timeout, elapsed: stopwatch.elapsed);
}

LanguageModelV4ToolApprovalResponse? _matchingApproval(
  LanguageModelV4ToolApprovalResponse? response, {
  required LanguageModelV4ToolCallPart call,
  required String policyRevision,
  bool requireExactBinding = false,
}) {
  if (response == null) return null;
  if (requireExactBinding &&
      (response.toolCallId == null ||
          response.toolName == null ||
          response.argumentsFingerprint == null ||
          response.policyRevision == null)) {
    return null;
  }
  if (response.toolCallId != null && response.toolCallId != call.toolCallId) {
    return null;
  }
  if (response.toolName != null && response.toolName != call.toolName) {
    return null;
  }
  if (response.policyRevision != null &&
      response.policyRevision != policyRevision) {
    return null;
  }
  if (response.argumentsFingerprint != null &&
      response.argumentsFingerprint != _argumentsFingerprint(call.input)) {
    return null;
  }
  return response;
}

String _argumentsFingerprint(Object input) => jsonEncode(_canonical(input));

Object? _canonical(Object? value) {
  if (value is Map) {
    final entries = value.entries.toList()
      ..sort((a, b) => a.key.toString().compareTo(b.key.toString()));
    return {
      for (final entry in entries)
        entry.key.toString(): _canonical(entry.value),
    };
  }
  if (value is Iterable) return value.map(_canonical).toList(growable: false);
  return value;
}

Future<bool> _moveNextWithToolTimeout(
  StreamIterator<Object?> iterator, {
  CancellationToken? abortSignal,
  Duration? timeout,
  Stopwatch? timeoutStopwatch,
}) {
  final moveNext = raceWithCancellation(iterator.moveNext(), abortSignal);
  final remaining = timeoutStopwatch == null
      ? timeout
      : _remainingToolTimeout(timeout, timeoutStopwatch);
  if (remaining == null) return moveNext;
  return moveNext.timeout(
    remaining,
    onTimeout: () {
      if (abortSignal case final signal?) scheduleMicrotask(signal.cancel);
      throw TimeoutException('Tool stream timed out.', remaining);
    },
  );
}
