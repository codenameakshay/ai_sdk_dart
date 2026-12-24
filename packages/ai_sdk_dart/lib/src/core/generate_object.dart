import 'package:ai_sdk_provider/ai_sdk_provider.dart';

import '../messages/model_message.dart';
import '../output/output.dart';
import '../tools/tool.dart';
import 'shared/common_helpers.dart';
import 'shared/output_instruction.dart';
import 'shared/operation_scope.dart';
import 'shared/strict_json.dart';
import 'body_inclusion.dart';
import 'retry_helper.dart';

/// What [generateObject] returns.
class GenerateObjectResult<T> {
  /// Creates a result. The SDK makes these; create one yourself only in a test.
  const GenerateObjectResult({
    required this.object,
    required this.response,
    required this.rawJson,
  });

  /// The answer, converted with your schema.
  final T object;

  /// The provider's whole result, with the tokens and the finish reason.
  final LanguageModelV4GenerateResult response;

  /// The JSON that [object] was made from.
  final Map<String, dynamic> rawJson;
}

/// Asks a model for one JSON object and converts it with [schema].
///
/// ```dart
/// final result = await generateObject(
///   model: model,
///   schema: recipeSchema,
///   prompt: 'Write a vegetarian lasagna recipe for 4 people.',
/// );
/// print(result.object.name);
/// ```
///
/// It is a short form without tools. [generateText] with [Output.object] does
/// the same, and also has tools and callbacks.
///
/// A retryable [AiApiCallError], such as a 529, is tried again up to
/// [maxRetries] times. Then it becomes an [AiRetryError], whose `lastError` is
/// the original. The wait before a try is as long as the provider's
/// `Retry-After` says, or else below a second. [timeout] covers all tries and
/// waits; there is none by default. An answer that does not fit is not asked
/// for again.
///
/// Throws an [AiNoObjectGeneratedError] when the answer is not a JSON object,
/// or when [schema] refuses it. The error holds the model's text.
Future<GenerateObjectResult<T>> generateObject<T>({
  required LanguageModelV4 model,
  required Schema<T> schema,
  String? instructions,
  String? system,
  String? prompt,
  List<ModelMessage>? messages,
  int? maxOutputTokens,
  double? temperature,
  double? topP,
  int maxRetries = 2,
  Duration? timeout,
  CancellationToken? abortSignal,
  bool allowSystemInMessages = false,
  BodyInclusionPolicy bodyInclusion = const BodyInclusionPolicy.none(),
}) async {
  rejectSystemMessages(
    messages ?? const [],
    allowSystemInMessages: allowSystemInMessages,
  );
  final normalizedMessages = <LanguageModelV4Message>[
    if (prompt != null)
      LanguageModelV4Message(
        role: LanguageModelV4Role.user,
        content: [LanguageModelV4TextPart(text: prompt)],
      ),
    ...?messages?.map(toLanguageModelMessage),
  ];

  final output = Output.object(schema: schema);

  try {
    return await runOperation(
      abortSignal: abortSignal,
      timeout: timeout,
      operation: (signal) async {
        final options = LanguageModelV4CallOptions(
          prompt: LanguageModelV4Prompt(
            system: buildOutputSystemInstruction(
              instructions ?? system,
              output,
            ),
            messages: normalizedMessages,
          ),
          maxOutputTokens: maxOutputTokens,
          temperature: temperature,
          topP: topP,
          responseFormat: buildResponseFormat(output),
          abortSignal: signal,
        );
        final response = await withRetry(
          maxRetries: maxRetries,
          totalTimeout: timeout,
          stepTimeout: null,
          abortSignal: signal,
          fn: (_) => model.doGenerate(options),
        );
        final text = response.content
            .whereType<LanguageModelV4TextPart>()
            .map((part) => part.text)
            .join();
        try {
          final jsonMap = parseCompleteJsonObject(text);
          return GenerateObjectResult<T>(
            object: schema.fromJson(jsonMap),
            response: _filterObjectResult(response, bodyInclusion),
            rawJson: jsonMap,
          );
        } catch (error) {
          throw AiNoObjectGeneratedError(
            message: 'Failed to generate a valid object.',
            text: text,
            response: filterResponseMetadata(response.response, bodyInclusion),
            usage: response.usage,
            cause: error,
          );
        }
      },
    );
  } catch (error, stackTrace) {
    final filtered = filterBodyBearingError(error, bodyInclusion);
    Error.throwWithStackTrace(filtered, stackTrace);
  }
}

LanguageModelV4GenerateResult _filterObjectResult(
  LanguageModelV4GenerateResult response,
  BodyInclusionPolicy policy,
) => LanguageModelV4GenerateResult(
  content: response.content,
  finishReason: response.finishReason,
  rawFinishReason: response.rawFinishReason,
  usage: response.usage,
  warnings: response.warnings,
  request: response.request == null
      ? null
      : LanguageModelV4RequestMetadata(
          body: policy.requestBody ? response.request!.body : null,
        ),
  response: response.response == null
      ? null
      : LanguageModelV4ResponseMetadata(
          id: response.response!.id,
          modelId: response.response!.modelId,
          timestamp: response.response!.timestamp,
          headers: response.response!.headers,
          body: policy.responseBody ? response.response!.body : null,
        ),
  providerMetadata: response.providerMetadata,
);
