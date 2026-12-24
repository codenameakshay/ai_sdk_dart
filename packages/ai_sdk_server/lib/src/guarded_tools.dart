import 'package:ai_sdk_dart/ai_sdk_dart.dart';

/// A tool failure in words that the model and the client may both read.
///
/// The core turns a tool error into text with `toString`, so this text is all
/// that either of them sees.
class SafeToolError implements Exception {
  const SafeToolError(this.text);

  final String text;

  @override
  String toString() => text;
}

/// The model called a tool with an input that does not fit the tool's schema.
///
/// `ChatHandler.errorText` and `ChatHandler.onError` get it. The tool did not
/// run.
class InvalidToolInput implements Exception {
  /// Creates an error around what the schema threw.
  const InvalidToolInput(this.cause);

  /// What the schema threw. Its text can hold parts of the input, so do not
  /// show it to the client.
  final Object cause;

  @override
  String toString() => 'Invalid tool input: $cause';
}

/// Wraps [tools] so that an error reaches the model as the text from [describe].
///
/// The error is replaced before the model sees it. Masking it only on the way
/// to the client would leave the model free to repeat it in its answer, and
/// would make the client's history differ from what the model read.
ToolSet guardTools(
  ToolSet tools,
  String Function(Object error, StackTrace stackTrace) describe,
) {
  Never fail(Object error, StackTrace stackTrace) => throw SafeToolError(
    error is SafeToolError ? error.text : describe(error, stackTrace),
  );

  Tool<dynamic, dynamic> guard(Tool<dynamic, dynamic> tool) {
    final execute = tool.executeDynamic;
    final needsApproval = tool.needsApprovalDynamic;
    final schema = tool.inputSchema;
    return Tool<dynamic, dynamic>(
      description: tool.description,
      strict: tool.strict,
      inputExamples: tool.inputExamples,
      approvalPolicy: tool.approvalPolicy,
      dynamic: tool.dynamic,
      toolContext: tool.toolContext,
      toolContextIsBound: tool.toolContextIsBound,
      inputSchema: Schema<Object?>(
        jsonSchema: schema.jsonSchema,
        fromJson: (json) {
          try {
            return schema.fromJson(json);
          } catch (error, stackTrace) {
            fail(InvalidToolInput(error), stackTrace);
          }
        },
      ),
      needsApprovalDynamic: needsApproval == null
          ? null
          : (input, options) async {
              try {
                return await needsApproval(input, options);
              } on AiOperationCancelledError {
                rethrow;
              } catch (error, stackTrace) {
                fail(error, stackTrace);
              }
            },
      executeDynamic: execute == null
          ? null
          : (input, options) async {
              try {
                final output = await execute(input, options);
                return output is Stream<Object?>
                    ? output.handleError(
                        fail,
                        test: (error) => error is! AiOperationCancelledError,
                      )
                    : output;
              } on AiOperationCancelledError {
                rethrow;
              } catch (error, stackTrace) {
                fail(error, stackTrace);
              }
            },
    );
  }

  return {
    for (final MapEntry(:key, :value) in tools.entries) key: guard(value),
  };
}
