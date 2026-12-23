import 'package:ai_sdk_provider/ai_sdk_provider.dart';

/// Says which raw provider data a result keeps. By default it keeps none,
/// because the data can hold prompts, files and other private content.
///
/// The bodies are for finding faults. Think before you log them.
class BodyInclusionPolicy {
  /// Creates a policy. Without arguments, it is the same as
  /// [BodyInclusionPolicy.none].
  const BodyInclusionPolicy({
    this.requestBody = false,
    this.responseBody = false,
    this.rawChunks = false,
  });

  /// Keeps nothing. This is the default.
  const BodyInclusionPolicy.none()
    : requestBody = false,
      responseBody = false,
      rawChunks = false;

  /// Keeps everything.
  const BodyInclusionPolicy.all()
    : requestBody = true,
      responseBody = true,
      rawChunks = true;

  /// Whether `request.body` of a result has what was sent.
  final bool requestBody;

  /// Whether `response.body` of a result, and the `responseBody` of an
  /// [AiApiCallError], have what came back.
  final bool responseBody;

  /// Whether the streams also give the provider's own chunks. See
  /// [StreamTextRawEvent].
  final bool rawChunks;
}

/// Strips the response body from [metadata] unless retained by [policy].
LanguageModelV4ResponseMetadata? filterResponseMetadata(
  LanguageModelV4ResponseMetadata? metadata,
  BodyInclusionPolicy policy,
) => metadata == null
    ? null
    : LanguageModelV4ResponseMetadata(
        id: metadata.id,
        modelId: metadata.modelId,
        timestamp: metadata.timestamp,
        headers: metadata.headers,
        body: policy.responseBody ? metadata.body : null,
      );

/// Removes provider payloads from actionable API errors unless explicitly
/// retained by the caller's response-body policy.
Object filterBodyBearingError(Object error, BodyInclusionPolicy policy) {
  if (policy.responseBody) return error;
  if (error is AiApiCallError) {
    return AiApiCallError(
      error.message,
      statusCode: error.statusCode,
      url: error.url,
      responseHeaders: error.responseHeaders,
      type: error.type,
      code: error.code,
      isRetryable: error.isRetryable,
    );
  }
  if (error is AiRetryError) {
    return AiRetryError(
      message: error.message,
      attempts: error.attempts,
      lastError: filterBodyBearingError(error.lastError, policy),
      errors: error.errors
          .map((attempt) => filterBodyBearingError(attempt, policy))
          .toList(growable: false),
    );
  }
  return error;
}
