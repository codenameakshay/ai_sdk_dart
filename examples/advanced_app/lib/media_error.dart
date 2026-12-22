import 'dart:async';

import 'package:ai_sdk_provider/ai_sdk_provider.dart';

/// Longest wait for one media request before the page reports a timeout.
///
/// Image models can take up to about two minutes for a complex prompt.
const mediaRequestTimeout = Duration(minutes: 3);

/// Turns a failed media request into text that a person can act on.
///
/// Providers retire media models often. When the provider no longer serves
/// [modelId], the text names the model and ends with [unavailableAdvice].
String mediaErrorMessage(
  Object error, {
  required String modelId,
  required String unavailableAdvice,
}) => switch (error) {
  AiRetryError(:final lastError) => mediaErrorMessage(
    lastError,
    modelId: modelId,
    unavailableAdvice: unavailableAdvice,
  ),
  AiApiCallError(:final statusCode, :final code, isRetryable: false)
      when statusCode == 404 ||
          statusCode == 410 ||
          (code?.contains('model') ?? false) =>
    'The model "$modelId" is not available. The provider may have shut it '
        'down, or your account has no access to it. $unavailableAdvice',
  AiApiCallError(statusCode: null) =>
    'Could not reach the provider. Check your connection and try again.',
  AiApiCallError(:final statusCode, :final message) =>
    'The provider rejected the request ($statusCode): $message',
  AiNoImageGeneratedError() =>
    'The model returned no image. Try a different prompt.',
  AiNoSpeechGeneratedError() =>
    'The model returned no audio. Try different text or check the speech '
        'server settings.',
  AiNoTranscriptGeneratedError() =>
    'No speech was heard in the recording. Try recording again.',
  AiSdkError(:final message) => message,
  TimeoutException() =>
    'The provider did not answer in time. Try again in a moment.',
  _ => 'The request failed. Try again.',
};
