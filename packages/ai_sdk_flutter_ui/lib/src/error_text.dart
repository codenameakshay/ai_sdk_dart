import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_remote/ai_sdk_remote.dart';

import 'conversation_controller.dart' show ConversationFailedError;
import 'widgets/ui_strings.dart';

/// What the user reads for [error]: the text that a server wrote for them, or a
/// sentence of [strings] when the error is only good for a developer.
String errorText(Object error, AiSdkUiStrings strings) => switch (error) {
  ConversationFailedError(:final serverText) => _short(
    serverText ?? strings.requestFailed,
  ),
  // Many servers put the text of an exception into a 5xx.
  RemoteProtocolException(:final serverText?, :final statusCode?)
      when statusCode < 500 =>
    serverText,
  RemoteProtocolException() => strings.requestFailed,
  _ when isRemoteConnectionError(error) => strings.connectionFailed,
  _ => shortErrorText(error),
};

/// The text of [error] without the details that `toString` has for a log, such
/// as the cause.
String shortErrorText(Object error) => switch (error) {
  AiSdkError(:final message) => '${error.runtimeType}: $message',
  SchemaValidationException(:final issues) =>
    'Schema validation failed (${issues.length} issues).',
  _ => error.toString(),
};

/// An error text of a server has no limit on its way through a stream.
String _short(String text) => String.fromCharCodes(text.runes.take(500));

/// Whether the same request can succeed later. A server that refuses it for
/// what it is, such as for a missing sign-in, refuses it again.
bool canRetryError(Object? error) => switch (error) {
  RemoteProtocolException(:final statusCode?) =>
    statusCode < 400 ||
        statusCode >= 500 ||
        const {408, 409, 425, 429}.contains(statusCode),
  _ => true,
};
