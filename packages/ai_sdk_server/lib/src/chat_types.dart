import 'package:ai_sdk_dart/ai_sdk_dart.dart';

/// An HTTP request in a form that no web framework owns.
class ChatRequest {
  /// Creates a request. Header names may have any case; [headers] stores them
  /// in lower case.
  ChatRequest({
    required this.method,
    required Map<String, String> headers,
    required this.body,
  }) : headers = {
         for (final MapEntry(:key, :value) in headers.entries)
           key.toLowerCase(): value,
       };

  /// The HTTP method, such as `POST`.
  final String method;

  /// The request headers, with lower-case names.
  final Map<String, String> headers;

  /// The raw request body. It is read only after authentication.
  final Stream<List<int>> body;
}

/// The answer to a [ChatRequest].
class ChatResponse {
  /// Creates a response.
  const ChatResponse({
    required this.statusCode,
    required this.headers,
    required this.body,
  });

  /// 200 for a chat stream, or a 4xx or 5xx status with a JSON body of the
  /// form `{"error": "..."}`.
  final int statusCode;

  /// The response headers, with lower-case names.
  final Map<String, String> headers;

  /// The response body.
  ///
  /// Send each event as it arrives, without output buffering. The model call
  /// starts when you listen. Cancel the subscription when the client is gone:
  /// that stops the model call and the tools.
  final Stream<List<int>> body;
}

/// One checked chat request, ready to run.
class ChatTurn {
  /// Creates a turn. The handler makes these; create one yourself only in a
  /// test.
  ChatTurn({
    required this.userId,
    required List<ModelMessage> messages,
    required this.tools,
    required this.abortSignal,
    required Map<String, dynamic> body,
    Map<String, String> headers = const {},
  }) : messages = List.unmodifiable(messages),
       body = Map.unmodifiable(body),
       headers = Map.unmodifiable(headers);

  /// The id that the `authenticate` callback returned.
  final String userId;

  /// The conversation so far, with approved tool calls already run.
  final List<ModelMessage> messages;

  /// Your tools, wrapped so that their errors reach neither the model nor the
  /// client. Pass these to the run, not the originals.
  final ToolSet tools;

  /// Cancelled when the client disconnects before the answer is complete, and
  /// when the run fails. Pass it to the run.
  ///
  /// You can cancel it yourself too. The client then sees an aborted answer.
  final CancellationToken abortSignal;

  /// The request's JSON body, with any extra fields that the client sent.
  ///
  /// Nothing in it is checked. Treat it as untrusted input: compare a value
  /// with a list of allowed ones, and take the user from [userId] only.
  final Map<String, dynamic> body;

  /// The request's headers, with lower-case names.
  ///
  /// They are as untrusted as [body]. They can hold the user's credentials, so
  /// do not log them.
  final Map<String, String> headers;
}

/// A refusal whose [message] the client may see.
///
/// Throw it from `authenticate` or `tools` to answer with [statusCode]. Thrown
/// from `run` or from a tool, only [message] reaches the client, because the
/// response has already started.
///
/// Use a 4xx status for a text that the user should read, such as 429 for a full
/// quota. The chat widgets of `ai_sdk_flutter_ui` show no text of a 5xx refusal,
/// because other servers put exceptions there.
class ChatException implements Exception {
  /// Creates a refusal. [statusCode] is a 4xx or 5xx status.
  const ChatException(this.message, {this.statusCode = 400, this.code});

  /// The text that the client sees.
  final String message;

  /// The HTTP status of the response. It has no meaning for an error that comes
  /// after the response has started, such as the `approval-` ones of [code].
  final int statusCode;

  /// What happened, for code that must not depend on the English [message], such
  /// as `ChatHandler.errorText` in an app that translates.
  ///
  /// The handler itself uses these, and they do not change:
  ///
  /// | Code | Meaning |
  /// | --- | --- |
  /// | `sign-in-required` | `authenticate` returned no user |
  /// | `unverified-chat` | The history has a part that this server did not sign, such as after a new secret. The chat cannot go on |
  /// | `approval-not-open` | The answer to a question from another instance, or from before a restart |
  /// | `approval-too-late` | The answer came after `approvalLifetime` |
  /// | `denial-not-open` | A denial came too late, or from before a restart. The call may have run |
  /// | `approval-already-used` | The question was answered before. The call may have run |
  /// | `tool-unavailable` | The user approved a tool that `tools` no longer has |
  /// | `too-many-messages` | More messages than `maxMessages` |
  /// | `body-too-large` | More bytes than `maxBodyBytes` |
  /// | `body-timeout` | The body took longer than `bodyTimeout` |
  /// | `invalid-request` | A fault of the client: its method, its content type, its JSON or the form of its messages |
  ///
  /// Null for an exception of the app, unless the app sets it.
  final String? code;

  @override
  String toString() => 'ChatException($statusCode): $message';
}
