import 'dart:convert';

import '../language_model/language_model_v4_generate_result.dart';
import '../language_model/language_model_v4_usage.dart';

/// Base class for all AI SDK errors.
sealed class AiSdkError implements Exception {
  const AiSdkError(this.message);

  final String message;

  @override
  String toString() => '$runtimeType: $message';
}

/// A provider returned embeddings that cannot be associated with every input.
class AiInvalidEmbeddingResponseError extends AiSdkError {
  const AiInvalidEmbeddingResponseError(
    super.message, {
    required this.expectedCount,
    required this.actualCount,
    this.index,
  });

  final int expectedCount;
  final int actualCount;
  final int? index;
}

/// Thrown when a provider API call fails.
///
/// For non-2xx HTTP responses this carries the provider's parsed [message]
/// along with the [statusCode], request [url], raw [responseBody], parsed
/// provider [type]/[code] fields, [responseHeaders], whether the failure
/// [isRetryable], and the underlying [cause] (typically the `DioException`).
///
/// Mirrors `APICallError` from the JS AI SDK. Use [AiApiCallError.fromResponse]
/// to build one from a raw provider error response.
class AiApiCallError extends AiSdkError {
  const AiApiCallError(
    super.message, {
    this.statusCode,
    this.url,
    this.responseBody,
    this.responseHeaders,
    this.type,
    this.code,
    this.isRetryable = false,
    this.cause,
  });

  /// HTTP status code of the failing response, if known.
  final int? statusCode;

  /// The request URL that failed, if known.
  final String? url;

  /// The raw response body (decoded to a string) for debugging.
  final String? responseBody;

  /// The response headers, if captured.
  final Map<String, String>? responseHeaders;

  /// Provider-specific error `type` (e.g. `invalid_request_error`), or the
  /// Google `status` string, when present.
  final String? type;

  /// Provider-specific error `code` (e.g. `unknown_parameter`), when present.
  final String? code;

  /// Whether the request can reasonably be retried (408/409/429/5xx).
  final bool isRetryable;

  /// The underlying error (typically a `DioException`), when wrapped.
  final Object? cause;

  /// Has the [message] and the [statusCode], for a log. An error without a
  /// status, such as a failed connection, has its [cause] instead.
  ///
  /// It does not have the [url], the [responseHeaders] or the [responseBody]. A
  /// body that is not JSON is the [message], and its text is cut here.
  @override
  String toString() {
    final status = statusCode;
    if (status == null) return _withCause(this, cause);
    final own = _ownText(
      this,
      maxLength: message == responseBody?.trim() ? 200 : 500,
    );
    return RegExp('\\b$status\\b').hasMatch(own)
        ? own
        : '$own (status $status)';
  }

  static bool isInstance(Object error) => error is AiApiCallError;

  /// Builds an [AiApiCallError] from a materialized provider HTTP error
  /// response. Transport-agnostic: [body] may be a decoded JSON [Map], a raw
  /// JSON or plain [String], a `List<int>` of bytes, or `null`.
  ///
  /// Handles the error-body shapes used across providers:
  /// - OpenAI / openai-compatible / Groq / Mistral: `{error:{message,type,code}}`
  /// - Anthropic: `{type:"error",error:{type,message}}`
  /// - Google: `{error:{code,message,status}}` (status preserved as [type])
  /// - Cohere: `{message}`
  /// - Ollama: `{error:"..."}`
  factory AiApiCallError.fromResponse({
    required int? statusCode,
    String? url,
    Object? body,
    Map<String, String>? responseHeaders,
    String? provider,
    Object? cause,
  }) {
    String? rawBody;
    Map<String, dynamic>? map;

    Object? decoded = body;
    if (decoded is List<int>) {
      try {
        decoded = utf8.decode(decoded);
      } catch (_) {
        decoded = null;
      }
    }
    if (decoded is String) {
      rawBody = decoded;
      final trimmed = decoded.trim();
      if (trimmed.isNotEmpty) {
        try {
          final parsed = jsonDecode(trimmed);
          if (parsed is Map) map = parsed.cast<String, dynamic>();
        } catch (_) {
          // Not JSON — keep [rawBody] as the message fallback below.
        }
      }
    } else if (decoded is Map) {
      map = decoded.cast<String, dynamic>();
      rawBody = jsonEncode(decoded);
    }

    String? message;
    String? type;
    String? code;

    if (map != null) {
      final error = map['error'];
      if (error is Map) {
        final e = error.cast<String, dynamic>();
        message = e['message']?.toString();
        type = e['type']?.toString() ?? e['status']?.toString();
        code = e['code']?.toString();
      } else if (error is String) {
        message = error;
      }
      message ??= map['message']?.toString();
    }

    if (message == null || message.isEmpty) {
      if (map == null && rawBody != null && rawBody.trim().isNotEmpty) {
        // Non-JSON string body — surface it verbatim.
        message = rawBody.trim();
      } else {
        final label = provider != null ? '$provider ' : '';
        message =
            '${label}API error${statusCode != null ? ' ($statusCode)' : ''}';
      }
    }

    final retryable =
        statusCode != null &&
        (statusCode == 408 ||
            statusCode == 409 ||
            statusCode == 429 ||
            statusCode >= 500);

    return AiApiCallError(
      message,
      statusCode: statusCode,
      url: url,
      responseBody: rawBody,
      responseHeaders: responseHeaders,
      type: type,
      code: code,
      isRetryable: retryable,
      cause: cause,
    );
  }
}

/// Thrown when a requested tool is not found.
class AiNoSuchToolError extends AiSdkError {
  const AiNoSuchToolError(super.message);
}

/// Thrown when tool input fails validation.
class AiInvalidToolInputError extends AiSdkError {
  const AiInvalidToolInputError(super.message);
}

/// Thrown when the model produces no content.
class AiNoContentGeneratedError extends AiSdkError {
  const AiNoContentGeneratedError(super.message);
}

/// Thrown when the caller aborts an in-flight SDK operation.
class AiOperationCancelledError extends AiSdkError {
  const AiOperationCancelledError([super.message = 'Operation cancelled.']);

  static bool isInstance(Object error) => error is AiOperationCancelledError;
}

/// Thrown when structured object generation fails.
///
/// Contains [text], [response], [usage], and [cause].
/// Use [isInstance] to check if an error is this type.
class AiNoObjectGeneratedError extends AiSdkError {
  const AiNoObjectGeneratedError({
    required String message,
    required this.text,
    required this.response,
    required this.usage,
    this.cause,
  }) : super(message);

  final String text;
  final LanguageModelV4ResponseMetadata? response;
  final LanguageModelV4Usage? usage;
  final Object? cause;

  /// Has the [message] and the [cause] on one line, for a log.
  ///
  /// It does not have what the model wrote. Read [text] for that.
  @override
  String toString() => _withCause(this, cause, modelText: text);

  static bool isInstance(Object error) => error is AiNoObjectGeneratedError;
}

/// Thrown when image generation produces no output.
///
/// Mirrors `AI_NoImageGeneratedError` from the JS AI SDK v6.
class AiNoImageGeneratedError extends AiSdkError {
  const AiNoImageGeneratedError({required String message, this.cause})
    : super(message);

  final Object? cause;

  /// Has the [message] and the [cause] on one line, for a log.
  @override
  String toString() => _withCause(this, cause);

  static bool isInstance(Object error) => error is AiNoImageGeneratedError;
}

/// Thrown when speech synthesis produces no audio output.
///
/// Mirrors `AI_NoSpeechGeneratedError` from the JS AI SDK v6.
class AiNoSpeechGeneratedError extends AiSdkError {
  const AiNoSpeechGeneratedError({required String message, this.cause})
    : super(message);

  final Object? cause;

  /// Has the [message] and the [cause] on one line, for a log.
  @override
  String toString() => _withCause(this, cause);

  static bool isInstance(Object error) => error is AiNoSpeechGeneratedError;
}

/// Thrown when audio transcription produces no text output.
///
/// Mirrors `AI_NoTranscriptGeneratedError` from the JS AI SDK v6.
class AiNoTranscriptGeneratedError extends AiSdkError {
  const AiNoTranscriptGeneratedError({required String message, this.cause})
    : super(message);

  final Object? cause;

  /// Has the [message] and the [cause] on one line, for a log.
  @override
  String toString() => _withCause(this, cause);

  static bool isInstance(Object error) => error is AiNoTranscriptGeneratedError;
}

/// Thrown when all retry attempts are exhausted.
///
/// Mirrors `AI_RetryError` from the JS AI SDK v6.
/// [errors] contains the errors from each attempt in order.
class AiRetryError extends AiSdkError {
  const AiRetryError({
    required String message,
    required this.attempts,
    required this.lastError,
    this.errors = const [],
  }) : super(message);

  /// Number of attempts made (including the first try).
  final int attempts;

  /// The error from the final attempt.
  final Object lastError;

  /// The errors from each attempt, in order.
  ///
  /// The SDK populates this list when [withRetry] exhausts retryable provider
  /// failures. It is optional for compatibility with manually constructed
  /// errors from earlier releases.
  final List<Object> errors;

  /// Has the [message], the number of [attempts] and the [lastError] on one
  /// line, for a log.
  @override
  String toString() =>
      '${_ownText(this)} ($attempts ${attempts == 1 ? 'attempt' : 'attempts'}, '
      'last error: ${_causeText(lastError)})';

  static bool isInstance(Object error) => error is AiRetryError;
}

/// The type and the message of [error]. A long message is cut.
String _ownText(AiSdkError error, {int maxLength = 500}) =>
    '${error.runtimeType}: ${_cut(_stripUrlSecrets(error.message), maxLength)}';

String _withCause(AiSdkError error, Object? cause, {String modelText = ''}) {
  final own = _ownText(error);
  if (cause == null) return own;
  final text = _causeText(cause, said: error.message, modelText: modelText);
  return text.isEmpty ? own : '$own (cause: $text)';
}

/// What [cause] tells a developer, on one line of limited length.
///
/// Leaves out the first line when it only repeats [said]. Leaves out the values
/// that Dart puts into its own errors, because they can come from the model or
/// from a user, and the query of a URL, because it can have a key.
String _causeText(Object cause, {String said = '', String modelText = ''}) {
  final text = switch (cause) {
    // The SDK puts what the model wrote after the colon.
    AiInvalidToolInputError(:final message) =>
      '${cause.runtimeType}: ${message.split(':').first}',
    FormatException() => _formatText(cause, modelText),
    ArgumentError(:final name, :final Object? message) => [
      '${cause.runtimeType}',
      ?name,
      if (message is String) message,
    ].join(': '),
    TypeError() => _typeText('$cause'),
    // The receiver and the arguments come later, or in brackets in JavaScript.
    NoSuchMethodError() => '$cause'.split(RegExp(r'\n| \(')).first,
    Exception() || Error() || String() => '$cause',
    // For example a decoded response.
    _ => '${cause.runtimeType}',
  };
  final repeated = said.isEmpty
      ? null
      : RegExp(
          '^[^\\n]*${RegExp.escape(said)}[ \\t]*(?:\\n|\$)',
        ).matchAsPrefix(text);
  return _cut(
    _stripUrlSecrets(
      text.substring(repeated?.end ?? 0),
    ).replaceAll(RegExp(r'\s+'), ' ').trim(),
    400,
  );
}

String _stripUrlSecrets(String text) => text.replaceAllMapped(
  RegExp(r'(\b\w+://)(?:[^\s/?#@]*@)?([^\s?#]*)(?:[?#]\S*)?'),
  (url) => '${url[1]}${url[2]}',
);

/// The fault without its source. In JavaScript, the message can quote the
/// source, or be nothing else.
String _formatText(FormatException error, String modelText) {
  final message = error.message.startsWith('SyntaxError')
      ? error.message.replaceFirst(RegExp('".*"', dotAll: true), '"…"')
      : error.message;
  return [
    '${error.runtimeType}',
    if (message.isNotEmpty && !modelText.contains(message)) ': $message',
    if (error.offset case final offset?) ' (at character ${offset + 1})',
  ].join();
}

/// The fault without the value, which JavaScript puts before the types.
String _typeText(String text) {
  final types = RegExp("type '[^']*' is not a subtype.*").stringMatch(text);
  return 'TypeError: ${types ?? text.replaceFirst('TypeError: ', '')}';
}

/// [text] as it is, or on one line and cut when it is longer than [maxLength].
String _cut(String text, int maxLength) {
  final singleLine = text.contains('\n') || text.contains('\r')
      ? text.replaceAll(RegExp(r'\s+'), ' ').trim()
      : text;
  if (singleLine.runes.length <= maxLength) return singleLine;
  final line = singleLine.replaceAll(RegExp(r'\s+'), ' ').trim().runes;
  return line.length <= maxLength
      ? String.fromCharCodes(line)
      : '${String.fromCharCodes(line.take(maxLength))}…';
}
